import copy
import importlib.util
import ipaddress
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from jinja2 import Environment, StrictUndefined
import yaml

ROOT = Path(__file__).resolve().parents[1]
ROLE = ROOT / "ansible/roles/tpe_ai_worker"

def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

acl = load("ai_acl", ROLE / "files/build_acl.py")
listeners = load("ai_listeners", ROLE / "files/audit_listeners.py")
validators = load("ai_validation", ROLE / "filter_plugins/tpe_ai.py")

def permitted(policy, src, dst, port, proto="tcp"):
    source, target = ipaddress.ip_address(src), ipaddress.ip_address(dst)
    def contains(value, address):
        network = ipaddress.ip_network(value, strict=False)
        return network.version == address.version and address in network
    for rule in policy["acls"]:
        if "proto" in rule and rule["proto"] != proto:
            continue
        if any(contains(value, source) for value in rule["src"]):
            for value in rule["dst"]:
                net, ports = value.rsplit(":", 1)
                if contains(net, target) and (ports == "*" or int(ports) == port):
                    return True
    return False

class PolicyTests(unittest.TestCase):
    def data(self):
        return {"name": "tpe-ai-worker-1", "prefixes": ["100.64.0.0/10"], "worker": {
            "addresses": ["100.64.0.10"], "admin_ips": ["100.64.0.1", "100.64.0.5"],
            "control_ip": "100.64.0.1", "gateway_ip": "100.64.0.2"}}

    def test_worker_is_not_a_lateral_access_path(self):
        policy = acl.build(self.data())["policy"]
        for dst, port in [("100.64.0.3", 5432), ("100.64.0.3", 3306), ("100.64.0.2", 8120), ("100.64.0.1", 22), ("100.64.0.5", 22)]:
            self.assertFalse(permitted(policy, "100.64.0.10", dst, port))
        self.assertTrue(permitted(policy, "100.64.0.10", "100.64.0.1", 53, "udp"))
        self.assertTrue(permitted(policy, "100.64.0.10", "100.64.0.1", 53, "tcp"))
        self.assertFalse(permitted(policy, "100.64.0.10", "100.64.0.1", 53, "icmp"))
        self.assertTrue(permitted(policy, "100.64.0.10", "100.64.0.2", 19999))

    def test_only_gateway_and_explicit_admins_can_ssh_to_worker(self):
        policy = acl.build(self.data())["policy"]
        for src in ("100.64.0.1", "100.64.0.2", "100.64.0.5"):
            self.assertTrue(permitted(policy, src, "100.64.0.10", 22))
            self.assertFalse(permitted(policy, src, "100.64.0.10", 11434))
        self.assertFalse(permitted(policy, "100.64.0.6", "100.64.0.10", 22))

    def test_existing_nonworker_connections_are_preserved(self):
        policy = acl.build(self.data())["policy"]
        for src, dst in [("100.64.0.1", "100.64.0.2"), ("100.64.0.5", "100.64.0.3"), ("100.127.255.254", "100.64.0.11")]:
            for port in (22, 443, 5432, 8120):
                self.assertTrue(permitted(policy, src, dst, port))

    def test_ipv6_and_multiple_workers_are_excluded_from_broad_rules(self):
        data = self.data()
        data["prefixes"].append("fd7a:115c:a1e0::/48")
        data["worker"]["addresses"].append("fd7a:115c:a1e0::10")
        first = acl.build(data)
        data["registry"] = first["registry"]
        data["name"] = "tpe-ai-worker-2"
        data["worker"]["addresses"] = ["100.64.0.11", "fd7a:115c:a1e0::11"]
        policy = acl.build(data)["policy"]
        self.assertFalse(permitted(policy, "100.64.0.10", "100.64.0.11", 22))
        self.assertFalse(permitted(policy, "fd7a:115c:a1e0::10", "fd7a:115c:a1e0::1", 22))
        self.assertTrue(permitted(policy, "fd7a:115c:a1e0::2", "fd7a:115c:a1e0::3", 443))

    def test_collisions_unknown_prefixes_and_silent_identity_changes_fail(self):
        for ip in ("80.81.54.20", "100.64.0.1", "fd7a:115c:a1e0::10"):
            data = self.data(); data["worker"]["addresses"] = [ip]
            with self.subTest(ip=ip), self.assertRaises(ValueError): acl.build(data)
        data = self.data(); data["registry"] = acl.build(data)["registry"]
        data["worker"]["addresses"] = ["100.64.0.11"]
        with self.assertRaises(ValueError): acl.build(data)

    def test_repeat_build_is_idempotent(self):
        data = self.data(); first = acl.build(data)
        data["registry"] = first["registry"]
        self.assertEqual(first, acl.build(data))

class ListenerTests(unittest.TestCase):
    def line(self, endpoint, process="*:*"):
        return f"LISTEN 0 128 {endpoint} 0.0.0.0:* {process}"
    def test_private_and_loopback_listeners_are_accepted(self):
        lines = "\n".join(self.line(x) for x in ("127.0.0.1:11434", "127.0.0.53:53", "[::1]:631", "100.64.0.10:22", "100.64.0.10:19999"))
        self.assertEqual(listeners.audit(lines, "100.64.0.10"), [])
    def test_wildcard_public_and_raw_vpn_ollama_fail(self):
        for endpoint in ("0.0.0.0:22", "*:8080", "[::]:22", "80.81.54.20:11434", "[2001:db8::1]:8080", "100.64.0.10:11434"):
            with self.subTest(endpoint=endpoint):
                self.assertEqual(listeners.audit(self.line(endpoint), "100.64.0.10"), [endpoint])
    def test_unparseable_audit_fails_closed(self):
        with self.assertRaises(ValueError): listeners.audit("unexpected format", "100.64.0.10")

    def _status(self, **overrides):
        base = {
            "BackendState": "Running",
            "TUN": False,
            "Self": {
                "TailscaleIPs": ["100.64.0.13"],
                "PeerAPIURL": ["http://100.64.0.13:43119"],
            },
        }
        base.update({k: v for k, v in overrides.items() if k not in ("Self",)})
        if "Self" in overrides:
            base["Self"] = {**base["Self"], **overrides["Self"]}
        return base

    def _peerapi_line(self, port=43119, pid=906):
        return self.line(f"0.0.0.0:{port}",
                         f'users:(("tailscaled",pid={pid},fd=14))')

    def test_container_userspace_peerapi_is_permitted_with_verified_evidence(self):
        exe_calls = []
        def exe_fn(pid):
            exe_calls.append(pid)
            return "tailscaled"
        self.assertEqual(
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=self._status, exe_fn=exe_fn),
            [],
        )
        self.assertEqual(exe_calls, [906])

    def test_container_kvm_wildcard_tailscaled_still_rejected(self):
        line = self._peerapi_line()
        self.assertEqual(
            listeners.audit(line, "100.64.0.13", runtime="kvm",
                            status_fn=lambda: (_ for _ in ()).throw(AssertionError("must not call")),
                            exe_fn=lambda pid: (_ for _ in ()).throw(AssertionError("must not call"))),
            ["0.0.0.0:43119"],
        )

    def test_container_peerapi_wrong_port_is_rejected(self):
        # Port :22 claimed by "tailscaled" bind on 0.0.0.0 must not slip
        # through — peerapi publishes a different port in status.
        line = self._peerapi_line(port=22)
        self.assertEqual(
            listeners.audit(line, "100.64.0.13", runtime="container",
                            status_fn=self._status,
                            exe_fn=lambda pid: "tailscaled"),
            ["0.0.0.0:22"],
        )

    def test_container_peerapi_wrong_process_is_rejected(self):
        line = self.line("0.0.0.0:43119", 'users:(("evil",pid=100,fd=3))')
        self.assertEqual(
            listeners.audit(line, "100.64.0.13", runtime="container",
                            status_fn=lambda: (_ for _ in ()).throw(AssertionError("must not call")),
                            exe_fn=lambda pid: (_ for _ in ()).throw(AssertionError("must not call"))),
            ["0.0.0.0:43119"],
        )

    def test_container_peerapi_exe_mismatch_fails_closed(self):
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=self._status,
                            exe_fn=lambda pid: "bash")

    def test_container_peerapi_backend_not_running_fails_closed(self):
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=lambda: self._status(BackendState="Stopped"),
                            exe_fn=lambda pid: "tailscaled")

    def test_container_peerapi_tun_true_fails_closed(self):
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=lambda: self._status(TUN=True),
                            exe_fn=lambda pid: "tailscaled")

    def test_container_peerapi_vpn_ip_mismatch_fails_closed(self):
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.99", runtime="container",
                            status_fn=self._status,
                            exe_fn=lambda pid: "tailscaled")

    def test_container_peerapi_missing_peerapiurl_fails_closed(self):
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=lambda: self._status(Self={"PeerAPIURL": []}),
                            exe_fn=lambda pid: "tailscaled")

    def test_container_peerapi_status_unavailable_fails_closed(self):
        def bad_status():
            raise ValueError("tailscale not running")
        with self.assertRaises(ValueError):
            listeners.audit(self._peerapi_line(), "100.64.0.13", runtime="container",
                            status_fn=bad_status,
                            exe_fn=lambda pid: "tailscaled")

@unittest.skipUnless(shutil.which("sshd") and shutil.which("ssh-keygen"), "OpenSSH is required")
class EffectiveSSHTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.path = Path(self.tmp.name)
        key = self.path / "host_key"
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)], check=True)
        rendered = Environment(undefined=StrictUndefined).from_string((ROLE / "templates/sshd_config.j2").read_text()).render(vpn_ip="100.64.0.10", _ai_admin_ips=["100.64.0.1", "100.64.0.5"], _ai_gateway_ip="100.64.0.2")
        self.conf = self.path / "sshd_config"
        self.conf.write_text(rendered.replace("/etc/ssh/ssh_host_ed25519_key", str(key)))
    def effective(self, user, addr):
        r = subprocess.run([shutil.which("sshd"), "-T", "-f", str(self.conf), "-C", f"user={user},addr={addr},host=test"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout.splitlines()
    def test_gateway_has_only_local_ollama_forwarding_and_no_shell(self):
        lines = self.effective("tpe-ai-tunnel", "100.64.0.2")
        for setting in ("allowtcpforwarding local", "permitopen 127.0.0.1:11434", "permitlisten none", "maxsessions 0", "permittty no", "passwordauthentication no", "forcecommand /usr/bin/false"):
            self.assertIn(setting, lines)
    def test_administrator_cannot_open_arbitrary_forwarding(self):
        lines = self.effective("root", "100.64.0.1")
        self.assertIn("allowtcpforwarding no", lines)
        self.assertIn("listenaddress 100.64.0.10:22", lines)
        self.assertFalse(any("listenaddress 0.0.0.0" in l or "listenaddress [::]" in l for l in lines))
        self.assertEqual([l for l in lines if l.startswith("allowusers ")], ["allowusers root@100.64.0.1", "allowusers root@100.64.0.5", "allowusers tpe-ai-tunnel@100.64.0.2"])

class ConfigurationTests(unittest.TestCase):
    def test_yaml_parses(self):
        for path in (ROOT / "ansible").rglob("*.yml"):
            if path.name == "vault.yml": continue
            with self.subTest(path=path): yaml.safe_load(path.read_text())
    def test_public_addresses_and_ssh_key_options_are_rejected(self):
        self.assertTrue(validators.headscale_ipv4("100.64.0.10"))
        for value in ("80.81.54.20", "100.64.0.256", "100.064.0.10", "worker.tpe", "127.0.0.1", "::1"):
            self.assertFalse(validators.headscale_ipv4(value))
        for value in ("ssh-ed25519 invalid", 'command="sh" ssh-ed25519 AAAA', "ssh-ed25519 AAAA\nssh-ed25519 AAAA"):
            self.assertFalse(validators.ssh_public_key(value))
    def test_main_inventory_cannot_target_the_public_worker(self):
        # The tracked inventory may carry the live rental under ai_workers.hosts
        # but only via its private Headscale address; no public bootstrap IP
        # and no tpe_ai_bootstrap=true may ever be committed, and ai_workers
        # must stay out of tpe_all so --limit tpe_all cannot reach a worker.
        inventory = yaml.safe_load((ROOT / "ansible/inventory/hosts.yml").read_text())
        hosts = inventory["all"]["children"]["ai_workers"]["hosts"] or {}
        self.assertNotIn("ai_workers", inventory["all"]["children"]["tpe_all"]["children"])
        for name, host in hosts.items():
            with self.subTest(host=name):
                self.assertTrue(validators.headscale_ipv4(host["ansible_host"]),
                    f"{name}.ansible_host {host['ansible_host']!r} is not a private Headscale IPv4")
                self.assertEqual(host.get("vpn_ip"), host["ansible_host"],
                    f"{name}.vpn_ip must equal ansible_host (both private)")
                self.assertFalse(host.get("tpe_ai_bootstrap", False),
                    f"{name} must not ship tpe_ai_bootstrap=true in tracked inventory")

if __name__ == "__main__": unittest.main()

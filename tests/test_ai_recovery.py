"""Recovery regressions: actual guard execution and Ansible admission failures."""
import base64
import importlib.util
import json
import os
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from jinja2 import Environment, StrictUndefined
import yaml

ROOT = Path(__file__).resolve().parents[1]
ROLE = ROOT / "ansible/roles/tpe_ai_worker"
spec = importlib.util.spec_from_file_location("capacity", ROLE / "files/check_capacity.py")
capacity = importlib.util.module_from_spec(spec)
spec.loader.exec_module(capacity)


class CapacityTests(unittest.TestCase):
    def data(self, profile="h200"):
        return {"gpu_csv": "\n".join(["NVIDIA H200, 143771"] * 4),
                "ram_mib": 500000, "cpus": 32, "disk_total": 1024**4,
                "disk_free": 900 * 1024**3, "existing_model_bytes": 0,
                "hardware_profile": profile}

    def test_h200_reviewed_profile_and_partial_download_capacity_pass(self):
        capacity.validate(self.data())
        data = self.data()
        data.update(disk_free=50 * 1024**3, existing_model_bytes=capacity.MODEL_BYTES)
        capacity.validate(data)

    def test_h200_small_gpu_ram_cpu_and_disk_fail_before_provisioning(self):
        for values in ({"gpu_csv": "NVIDIA RTX 3090, 24576"},
                       {"gpu_csv": "NVIDIA H200, 143771"}, {"ram_mib": 64000},
                       {"cpus": 8}, {"disk_total": 130 * 1024**3}, {"disk_free": 10 * 1024**3}):
            data = self.data(); data.update(values)
            with self.subTest(values=values), self.assertRaises(ValueError):
                capacity.validate(data)

    def hybrid_data(self):
        return {"gpu_csv": "\n".join(["NVIDIA GeForce RTX 4090, 24564"] * 4),
                "ram_mib": 403 * 1024, "cpus": 48, "disk_total": 1834 * 1024**3,
                "disk_free": 1600 * 1024**3, "existing_model_bytes": 0,
                "hardware_profile": "hybrid_4x_rtx4090"}

    def test_hybrid_4x_rtx4090_passes_on_target_rental_shape(self):
        # Reconciles with the published ~297.9 GB non-Engram slice plus
        # ~30 GB KV/OS/working headroom. 403 GB RAM on the Finland host fits.
        capacity.validate(self.hybrid_data())

    def test_hybrid_4x_rtx4090_refuses_insufficient_resources(self):
        for values in (
            {"gpu_csv": "\n".join(["NVIDIA GeForce RTX 3090, 24576"] * 4)},
            {"gpu_csv": "\n".join(["NVIDIA GeForce RTX 4090, 24564"] * 3)},
            {"gpu_csv": "\n".join(["NVIDIA GeForce RTX 4090, 16384"] * 4)},
            {"ram_mib": 240 * 1024},                       # H200-sized RAM is too small for CPU-resident experts
            {"ram_mib": (capacity.NON_ENGRAM_BYTES // (1024 ** 3) + 29) * 1024},
            {"cpus": 16},
            {"disk_total": 900 * 1024**3},
        ):
            data = self.hybrid_data(); data.update(values)
            with self.subTest(values=values), self.assertRaises(ValueError):
                capacity.validate(data)

    def test_unknown_hardware_profile_is_refused(self):
        data = self.data(); data["hardware_profile"] = "rtx3090"
        with self.assertRaises(ValueError):
            capacity.validate(data)


class VPNGuardTests(unittest.TestCase):
    def guard(self, **changes):
        data = {
            "status": {"BackendState": "Running", "Self": {"TailscaleIPs": ["100.64.0.10"]}},
            "prefs": {"ControlURL": "https://headscale.example.test", "CorpDNS": False},
            "interfaces": [{"addr_info": [{"local": "100.64.0.10"}]}]
        }
        data.update(changes)
        template = (ROLE / "templates/wait-vpn.sh.j2").read_text()
        rendered = Environment(undefined=StrictUndefined).from_string(template).render(
            vpn_ip="100.64.0.10", tpe_ai_headscale_url="https://headscale.example.test")
        code = rendered.split("<<'PY'\n", 1)[1].rsplit("\nPY", 1)[0]
        def output(command, **kwargs):
            key = "status" if "status" in command else "prefs" if "prefs" in command else "interfaces"
            return json.dumps(data[key]).encode()
        with patch("subprocess.check_output", side_effect=output), patch("time.sleep"), \
                self.assertRaises(SystemExit) as result:
            exec(compile(code, "rendered-wait-vpn", "exec"), {})
        return result.exception.code

    def test_enrolled_identity_and_kernel_interface_allow_startup(self):
        self.assertEqual(self.guard(), 0)

    def test_ip_alone_wrong_control_server_or_stopped_daemon_cannot_allow_startup(self):
        for changes in (
            {"status": {"BackendState": "Stopped", "Self": {"TailscaleIPs": ["100.64.0.10"]}}},
            {"prefs": {"ControlURL": "https://login.tailscale.com", "CorpDNS": False}},
            {"prefs": {"ControlURL": "https://headscale.example.test", "CorpDNS": True}},
            {"interfaces": []},
            {"status": {"BackendState": "Running", "Self": {"TailscaleIPs": ["100.64.0.11"]}}},
        ):
            with self.subTest(changes=changes):
                self.assertNotEqual(self.guard(**changes), 0)

    def test_server_and_download_units_both_require_the_guard(self):
        for name in ("tpe-ai-model", "tpe-ai-llama"):
            unit = (ROLE / f"templates/{name}.service.j2").read_text()
            self.assertIn("ExecStartPre=+/usr/local/sbin/tpe-ai-wait-vpn", unit)
            self.assertIn("tailscaled.service", unit)
        unit = (ROLE / "templates/tpe-ai-llama.service.j2").read_text()
        self.assertIn("Requires=tpe-ai-model.service", unit)


class SequenceTests(unittest.TestCase):
    def test_private_tcp_and_listener_gates_precede_runtime(self):
        tasks = yaml.safe_load((ROLE / "tasks/main.yml").read_text())
        runtime = next(i for i, t in enumerate(tasks) if t.get("ansible.builtin.import_tasks") == "runtime.yml")
        network = next(i for i, t in enumerate(tasks) if t.get("ansible.builtin.import_tasks") == "network_verify.yml")
        tcp = next(i for i, t in enumerate(tasks) if "ansible.builtin.wait_for" in t)
        self.assertLess(tcp, runtime)
        self.assertLess(network, runtime)

    def test_updated_model_stops_server_before_downloading(self):
        tasks = yaml.safe_load((ROLE / "tasks/reconcile.yml").read_text())
        kvm_tasks = [t for t in tasks if "ansible.builtin.systemd" in t]
        self.assertTrue(all(t["when"] == "tpe_ai_runtime == 'kvm'" for t in kvm_tasks))
        operations = [t["ansible.builtin.systemd"] for t in kvm_tasks]
        self.assertEqual([(t["name"], t["state"]) for t in operations],
                         [("tpe-ai-llama", "stopped"), ("tpe-ai-model", "restarted"),
                          ("tpe-ai-llama", "started")])

    def test_bootstrap_example_is_explicit_and_unconfigured(self):
        # The separate inventory/ai-worker-bootstrap.example.yml was folded
        # into the operator runbook so one tracked file describes the shape
        # of a fresh enrolment overlay. The embedded fenced snippet must
        # still use RFC 5737 TEST-NET-1 (192.0.2.10) as the placeholder
        # endpoint and keep tpe_ai_bootstrap: true on display, so operators
        # cannot copy-paste the example into production without edits.
        runbook = (ROOT / "docs/tpe-ai-worker-runbook.md").read_text()
        start = runbook.index(".local/ai-worker-bootstrap.yml")
        block = runbook[start:]
        fence = block.index("```yaml")
        end = block.index("```", fence + 7)
        snippet = yaml.safe_load(block[fence + len("```yaml"):end])
        hosts = snippet["all"]["children"]["ai_workers"]["hosts"]
        self.assertEqual(len(hosts), 1)
        host = next(iter(hosts.values()))
        self.assertTrue(host["tpe_ai_bootstrap"])
        self.assertEqual(host["ansible_host"], "192.0.2.10")


ANSIBLE = Path(sys.executable).with_name("ansible-playbook")

@unittest.skipUnless(ANSIBLE.exists(), "Ansible is required for actual admission checks")
class AnsibleAdmissionTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Modern Ansible uses a local Unix-domain RPC listener even for --check.
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM):
                pass
        except PermissionError:
            raise unittest.SkipTest("Ansible execution requires Unix sockets; unavailable in this workspace")

    def run_preflight(self, bootstrap):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            def key(byte):
                blob = b"\x00\x00\x00\x0bssh-ed25519\x00\x00\x00 " + bytes([byte]) * 32
                return "ssh-ed25519 " + base64.b64encode(blob).decode()
            inventory = {"all": {"children": {
                "control": {"hosts": {"controller": {"vpn_ip": "100.64.0.1"}}},
                "compute": {"hosts": {"gateway": {"vpn_ip": "100.64.0.2"}}},
                "ai_workers": {"hosts": {"worker": {
                    "ansible_host": "192.0.2.10", "ansible_connection": "local",
                    "tpe_ai_bootstrap": bootstrap, "tpe_ai_stack_revision": "0" * 40,
                    "tpe_ai_stack_source_dir": str(ROOT.parent / "tpe-ai-stack"),
                    "tpe_ai_admin_authorized_keys": [key(1)], "tpe_ai_tunnel_public_key": key(2)
                }}}}}}
            (directory / "inventory.yml").write_text(yaml.safe_dump(inventory))
            (directory / "play.yml").write_text(yaml.safe_dump([{
                "hosts": "ai_workers", "gather_facts": False,
                "tasks": [{"ansible.builtin.import_role": {"name": "tpe_ai_worker", "tasks_from": "preflight"}}]
            }]))
            env = dict(os.environ, ANSIBLE_ROLES_PATH=str(ROOT / "ansible/roles"), ANSIBLE_NOCOLOR="1")
            result = subprocess.run([str(ANSIBLE), "-i", str(directory / "inventory.yml"),
                                     str(directory / "play.yml"), "--check"],
                                    env=env, capture_output=True, text=True, timeout=30)
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertNotIn("Gather the worker's actual capabilities", result.stdout)
            return result.stdout + result.stderr

    def test_public_steady_state_inventory_is_rejected_before_any_connection(self):
        self.assertIn("Public SSH is accepted only with the explicit", self.run_preflight(False))

    def test_unpublished_or_wrong_stack_pin_is_rejected_before_worker_changes(self):
        self.assertIn("Require the exact clean runtime checkout", self.run_preflight(True))


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Fail when a VM has a public TCP listener, even if its firewall currently drops it."""
import ipaddress
import json
import os
import re
import subprocess
import sys
from urllib.parse import urlparse


def _tailscale_status():
    try:
        r = subprocess.run(
            ["tailscale", "status", "--json"],
            text=True, capture_output=True, check=True, timeout=10,
        )
        return json.loads(r.stdout)
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired,
            json.JSONDecodeError, FileNotFoundError, OSError) as exc:
        raise ValueError(f"tailscale status unavailable: {exc!r}")


def _proc_exe_basename(pid):
    try:
        target = os.readlink(f"/proc/{int(pid)}/exe")
    except (OSError, ValueError) as exc:
        raise ValueError(f"cannot resolve pid {pid!r} executable: {exc!r}")
    return os.path.basename(target)


def _tailscaled_peerapi_ports(status, expected_vpn_ip):
    if not isinstance(status, dict):
        raise ValueError("tailscale status: not an object")
    if status.get("BackendState") != "Running":
        raise ValueError(f"tailscale BackendState not Running: {status.get('BackendState')!r}")
    if status.get("TUN") is not False:
        raise ValueError(f"tailscale TUN is not false: {status.get('TUN')!r}")
    self_node = status.get("Self")
    if not isinstance(self_node, dict):
        raise ValueError("tailscale status: Self missing or malformed")
    addresses = self_node.get("TailscaleIPs")
    if not isinstance(addresses, list) or expected_vpn_ip not in addresses:
        raise ValueError(
            f"tailscale Self.TailscaleIPs {addresses!r} does not include {expected_vpn_ip!r}"
        )
    urls = self_node.get("PeerAPIURL")
    if not isinstance(urls, list) or not urls:
        raise ValueError("tailscale Self.PeerAPIURL missing or empty")
    ports = set()
    for url in urls:
        if not isinstance(url, str):
            raise ValueError(f"tailscale PeerAPIURL entry not a string: {url!r}")
        parsed = urlparse(url)
        if parsed.port is None:
            raise ValueError(f"tailscale PeerAPIURL {url!r} has no port")
        ports.add(str(parsed.port))
    return ports


def _pid_from_process_field(process):
    match = re.search(r'pid=(\d+)', process)
    if not match:
        raise ValueError(f"no pid in ss process field {process!r}")
    return int(match.group(1))


def _peerapi_exemption(ip, port, process, vpn_ip, runtime,
                       status_fn=_tailscale_status,
                       exe_fn=_proc_exe_basename):
    # Narrow exception: only container mode, only the wildcard-IPv4 bind
    # tailscaled falls back to in --tun=userspace-networking, only the port
    # that `tailscale status` currently publishes as peerapi, only after
    # confirming via /proc that the owning PID really is the tailscaled
    # binary. Any evidence gap raises (fail closed) rather than permits.
    if runtime != "container":
        return False
    if str(ip) != "0.0.0.0":
        return False
    if not re.search(r'"tailscaled"', process):
        return False
    status = status_fn()
    peerapi_ports = _tailscaled_peerapi_ports(status, vpn_ip)
    pid = _pid_from_process_field(process)
    if exe_fn(pid) != "tailscaled":
        raise ValueError(
            f"ss reported pid={pid} as tailscaled but /proc/{pid}/exe disagrees"
        )
    return port in peerapi_ports


def audit(lines, vpn_ip, runtime="kvm",
          status_fn=_tailscale_status, exe_fn=_proc_exe_basename):
    vpn = str(ipaddress.ip_address(vpn_ip))
    violations = []
    for line in lines.splitlines():
        if not line.strip():
            continue
        fields = line.split()
        if len(fields) < 5:
            raise ValueError("Unrecognized ss output; refusing an incomplete audit")
        local = fields[3]
        process = fields[5] if len(fields) >= 6 else ""
        raw, port = local.rsplit(":", 1)
        raw = raw.strip("[]").split("%", 1)[0]
        try:
            ip = ipaddress.ip_address(raw)
        except ValueError:
            violations.append(local)
            continue
        if ip.is_loopback:
            continue
        if str(ip) == vpn and port in {"22", "19999"}:
            continue
        # KVM path: tailscaled binds peerapi directly on the tailnet IP.
        if str(ip) == vpn and re.search(r'"tailscaled"', process):
            continue
        if _peerapi_exemption(ip, port, process, vpn, runtime,
                              status_fn=status_fn, exe_fn=exe_fn):
            continue
        violations.append(local)
    return violations


if __name__ == "__main__":
    if len(sys.argv) != 3:
        print(json.dumps({"error": "usage: tpe-ai-audit-listeners VPN_IP RUNTIME"}))
        sys.exit(2)
    vpn_ip, runtime = sys.argv[1], sys.argv[2]
    result = subprocess.run(["ss", "-H", "-ltnp"], text=True, capture_output=True, check=True)
    bad = audit(result.stdout, vpn_ip, runtime)
    print(json.dumps({"public_or_unexpected_tcp_listeners": bad}))
    sys.exit(1 if bad else 0)

#!/usr/bin/env python3
"""Fail when a VM has a public TCP listener, even if its firewall currently drops it."""
import ipaddress
import json
import subprocess
import sys

def audit(lines, vpn_ip):
    vpn = str(ipaddress.ip_address(vpn_ip))
    violations = []
    for line in lines.splitlines():
        if not line.strip():
            continue
        fields = line.split()
        if len(fields) < 5:
            raise ValueError("Unrecognized ss output; refusing an incomplete audit")
        local = fields[3]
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
        violations.append(local)
    return violations

if __name__ == "__main__":
    result = subprocess.run(["ss", "-H", "-ltn"], text=True, capture_output=True, check=True)
    bad = audit(result.stdout, sys.argv[1])
    print(json.dumps({"public_or_unexpected_tcp_listeners": bad}))
    sys.exit(1 if bad else 0)

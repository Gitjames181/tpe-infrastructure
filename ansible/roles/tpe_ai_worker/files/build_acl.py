#!/usr/bin/env python3
"""Preserve peer-to-peer access outside the explicitly registered AI workers.

The fleet previously had the default allow-all policy. This managed policy is
only installed over that baseline or its own prior version, never a custom ACL.
IP exclusion is deliberate: a wildcard accept rule would also admit the rental.
"""
import ipaddress
import json
import sys

def address(value):
    ip = ipaddress.ip_address(value)
    if str(ip) != value:
        raise ValueError("Addresses must use canonical literal notation")
    return ip

def build(data):
    registry = data.get("registry", {"schema": 1, "workers": {}})
    if registry.get("schema") != 1:
        raise ValueError("Unknown worker registry schema")
    registry = json.loads(json.dumps(registry))
    worker = data["worker"]
    name = data["name"]
    if not name or any(c not in "abcdefghijklmnopqrstuvwxyz0123456789-_" for c in name):
        raise ValueError("Invalid inventory name")
    previous = registry["workers"].get(name)
    if previous and previous["addresses"] != worker["addresses"]:
        raise ValueError("Worker identity/address changed; revoke and remove the previous node explicitly")
    registry["workers"][name] = json.loads(json.dumps(worker))
    prefixes = [ipaddress.ip_network(x, strict=True) for x in data["prefixes"]]
    if not prefixes or any(a.overlaps(b) for i,a in enumerate(prefixes) for b in prefixes[i+1:] if a.version == b.version):
        raise ValueError("Non-overlapping configured Headscale prefixes are required")
    all_ips = []
    all_protected = []
    for item in registry["workers"].values():
        if not item["addresses"] or not item["admin_ips"]:
            raise ValueError("Worker and administrator addresses are required")
        protected = [address(x) for x in item["admin_ips"] + [item["gateway_ip"], item["control_ip"]]]
        all_protected.extend(protected)
        for ip in protected:
            if not any(ip.version == n.version and ip in n for n in prefixes):
                raise ValueError("A permitted peer is outside the configured Headscale prefixes")
        for raw in item["addresses"]:
            ip = address(raw)
            if ip in protected or ip in all_ips or not any(ip.version == n.version and ip in n for n in prefixes):
                raise ValueError("Worker address collision or address outside Headscale")
            all_ips.append(ip)
    if any(ip in all_protected for ip in all_ips):
        raise ValueError("A worker cannot be an administrator, gateway or resolver for another worker")
    # Keep every other node's previous access; never use '*' as a source/destination.
    outside = prefixes[:]
    for ip in sorted(all_ips, key=lambda x: (x.version, int(x))):
        single = ipaddress.ip_network(f"{ip}/{ip.max_prefixlen}")
        outside = [part for n in outside for part in
                   (list(n.address_exclude(single)) if n.version == ip.version and ip in n else [n])]
    peers = [str(n) for n in sorted(outside, key=lambda n: (n.version, int(n.network_address), n.prefixlen))]
    rules = [{"action": "accept", "src": peers, "dst": [f"{n}:*" for n in peers]}]
    for name, item in sorted(registry["workers"].items()):
        targets = item["addresses"]
        rules += [
            {"action": "accept", "src": sorted(set(item["admin_ips"] + [item["gateway_ip"]])),
             "dst": [f"{ip}:22" for ip in targets], "proto": "tcp"},
            {"action": "accept", "src": targets, "dst": [f"{item['control_ip']}:53"], "proto": "udp"},
            {"action": "accept", "src": targets, "dst": [f"{item['control_ip']}:53"], "proto": "tcp"},
            {"action": "accept", "src": targets, "dst": [f"{item['gateway_ip']}:19999"], "proto": "tcp"},
            {"action": "accept", "src": [item["gateway_ip"],item["control_ip"]],
             "dst": [f"{ip}:19999" for ip in targets], "proto": "tcp"},
        ]
    return {"registry": registry, "policy": {"acls": rules}}

if __name__ == "__main__":
    try:
        print(json.dumps(build(json.load(sys.stdin)), sort_keys=True))
    except (ValueError, KeyError, TypeError) as error:
        print(f"ACL generation refused: {error}", file=sys.stderr)
        sys.exit(2)

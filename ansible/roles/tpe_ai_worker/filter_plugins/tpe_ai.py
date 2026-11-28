"""Strict public-input validation for the AI worker; no third-party dependencies."""
import base64
import ipaddress
import re

def headscale_ipv4(value):
    try:
        ip = ipaddress.ip_address(value)
        return ip.version == 4 and ip in ipaddress.ip_network("100.64.0.0/10")
    except (ValueError, TypeError):
        return False

def ssh_public_key(value):
    if not isinstance(value, str) or "\n" in value.strip():
        return False
    parts = value.strip().split()
    if len(parts) < 2 or parts[0] != "ssh-ed25519":
        return False
    try:
        data = base64.b64decode(parts[1], validate=True)
        return (len(data) == 51 and data[:4] == b"\x00\x00\x00\x0b"
                and data[4:15] == b"ssh-ed25519" and data[15:19] == b"\x00\x00\x00 ")
    except (ValueError, TypeError):
        return False

class FilterModule:
    def filters(self):
        return {"tpe_headscale_ipv4": headscale_ipv4, "tpe_ssh_public_key": ssh_public_key}

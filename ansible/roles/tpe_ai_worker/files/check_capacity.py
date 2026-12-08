#!/usr/bin/env python3
"""Read-only capacity gate; profile-switched for reviewed hardware targets.

The role hands this script a JSON payload describing the guest's detected
GPU, RAM, CPU and hardware_profile. For the h200 profile this matches the
original reviewed recovery; the hybrid_4x_rtx4090 profile adds a second
budget sized against actual non-Engram weights plus KV cache and leaves
Engram on NVMe by design.
"""
import csv
import json
import shutil
import sys
from pathlib import Path

MODEL_BYTES = 500_707_576_573
MODEL_REVISION = "dfcee0ec8d6b874c6663eca0fc55d90ab32534c8"
# Shard 8 is the MXFP8 Engram (per_layer_token_embd.weight). It is not
# required to be resident; the launcher maps it from NVMe.
ENGRAM_BYTES = 202_758_032_592
NON_ENGRAM_BYTES = MODEL_BYTES - ENGRAM_BYTES  # ~297.95 GB across shards 1-7 + 9.


def _validate_h200(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 4 or any("H200" not in row[0] or float(row[1]) < 130000 for row in rows):
        raise ValueError("The h200 profile needs four dedicated H200 141 GB GPUs")
    if data["ram_mib"] < 240_000 or data["cpus"] < 16:
        raise ValueError("Allocate at least 256 GB host RAM and 16 vCPUs (512 GB RAM recommended)")
    if data["disk_total"] < 650 * 1024 ** 3:
        raise ValueError("Allocate at least 650 GiB model filesystem capacity (1 TB recommended)")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024 ** 3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


def _validate_hybrid_4x_rtx4090(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 4:
        raise ValueError("The hybrid_4x_rtx4090 profile needs exactly four dedicated GPUs")
    for row in rows:
        if "RTX 4090" not in row[0]:
            raise ValueError("The hybrid_4x_rtx4090 profile needs four RTX 4090 24 GB GPUs")
        if float(row[1]) < 23_000:
            raise ValueError("Each RTX 4090 must expose at least ~23 GB usable VRAM")
    # The resident-RAM claim is the non-Engram slice (~297.95 GB) plus an
    # allowance for the KV cache, Engram page-cache working set, OS and
    # Python overhead. Engram itself (~202.8 GB) stays on NVMe; requiring
    # it resident would defeat the lazy-load design.
    required_ram_gib = (NON_ENGRAM_BYTES // (1024 ** 3)) + 30
    if data["ram_mib"] // 1024 < required_ram_gib:
        raise ValueError(
            f"The hybrid_4x_rtx4090 profile needs at least {required_ram_gib} GiB host RAM; "
            "this covers non-Engram weights plus KV, OS and Engram page-cache headroom"
        )
    if data["cpus"] < 32:
        raise ValueError("Allocate at least 32 vCPUs to keep MoE expert routing fast on CPU")
    if data["disk_total"] < 1000 * 1024 ** 3:
        raise ValueError("Allocate at least 1 TB model filesystem capacity for NVMe-backed Engram")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024 ** 3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


_VALIDATORS = {
    "h200": _validate_h200,
    "hybrid_4x_rtx4090": _validate_hybrid_4x_rtx4090,
}


def validate(data):
    profile = data.get("hardware_profile", "h200")
    if profile not in _VALIDATORS:
        raise ValueError(f"Unknown hardware_profile: {profile!r}")
    _VALIDATORS[profile](data)


def main():
    data = json.load(sys.stdin)
    root = Path("/var/lib/tpe-ai/models")
    filesystem = root
    while not filesystem.exists():
        filesystem = filesystem.parent
    usage = shutil.disk_usage(filesystem)
    # Existing partial/final shards reduce required *additional* capacity. Integrity
    # is verified separately before any inference starts.
    model = root / MODEL_REVISION / "UD-Q4_K_XL"
    existing = sum(p.stat().st_size for p in model.glob("*.gguf*")
                   if p.is_file() and not p.is_symlink()) if model.exists() else 0
    data.update(disk_total=usage.total, disk_free=usage.free, existing_model_bytes=existing)
    validate(data)
    print(json.dumps({"status": "capacity_passed",
                      "profile": data.get("hardware_profile", "h200"),
                      "model_bytes": MODEL_BYTES,
                      "disk_free": usage.free, "existing_model_bytes": existing}))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Read-only capacity gate for the reviewed four-H200 model profile."""
import csv
import json
import os
import shutil
import sys
from pathlib import Path

MODEL_BYTES = 500707576573
MODEL_REVISION = "dfcee0ec8d6b874c6663eca0fc55d90ab32534c8"


def validate(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 4 or any("H200" not in row[0] or float(row[1]) < 130000 for row in rows):
        raise ValueError("This reviewed profile needs four dedicated H200 141 GB GPUs")
    if data["ram_mib"] < 240000 or data["cpus"] < 16:
        raise ValueError("Allocate at least 256 GB host RAM and 16 vCPUs (512 GB RAM recommended)")
    if data["disk_total"] < 650 * 1024**3:
        raise ValueError("Allocate at least 650 GiB model filesystem capacity (1 TB recommended)")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024**3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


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
    print(json.dumps({"status": "capacity_passed", "model_bytes": MODEL_BYTES,
                      "disk_free": usage.free, "existing_model_bytes": existing}))


if __name__ == "__main__":
    main()

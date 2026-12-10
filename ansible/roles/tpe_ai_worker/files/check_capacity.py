#!/usr/bin/env python3
"""Read-only capacity gate; profile-switched for reviewed hardware targets.

The role hands this script a JSON payload describing the guest's detected
GPU, RAM, CPU and hardware_profile. For the h200 profile this matches the
original reviewed recovery; the hybrid_4x_rtx4090 profile adds a second
budget sized against actual non-expert weights plus KV cache and leaves
FFN experts on NVMe by design.
"""
import csv
import json
import shutil
import sys
from pathlib import Path

MODEL_BYTES = 849_683_927_055
MODEL_REVISION = "6d053616d152293da72569f56b861466f10ace7d"
# DeepSeek-V4-Pro-0813 UD-Q4_K_XL has no single large Engram shard; FFN expert
# weights (the bulk of the model) are overridden to CPU and streamed from NVMe
# via mmap + lazy_mode. The split below sizes the resident working set at the
# non-expert tensors plus KV/overhead; the rest pages in on demand.
ENGRAM_BYTES = 550_000_000_000
NON_ENGRAM_BYTES = MODEL_BYTES - ENGRAM_BYTES  # ~299.68 GB of attention/embedding weights kept resident.


def _validate_h200(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 4 or any("H200" not in row[0] or float(row[1]) < 130000 for row in rows):
        raise ValueError("The h200 profile needs four dedicated H200 141 GB GPUs")
    if data["ram_mib"] < 240_000 or data["cpus"] < 16:
        raise ValueError("Allocate at least 256 GB host RAM and 16 vCPUs (512 GB RAM recommended)")
    if data["disk_total"] < 900 * 1024 ** 3:
        raise ValueError("Allocate at least 900 GiB model filesystem capacity (1.2 TB recommended)")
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
    # The resident-RAM claim is the non-expert slice (~299.68 GB) plus an
    # allowance for the KV cache, expert page-cache working set, OS and
    # Python overhead. FFN experts (~550 GB) stay on NVMe; requiring them
    # resident would defeat the lazy-load design.
    required_ram_gib = (NON_ENGRAM_BYTES // (1024 ** 3)) + 30
    if data["ram_mib"] // 1024 < required_ram_gib:
        raise ValueError(
            f"The hybrid_4x_rtx4090 profile needs at least {required_ram_gib} GiB host RAM; "
            "this covers non-Engram weights plus KV, OS and Engram page-cache headroom"
        )
    if data["cpus"] < 32:
        raise ValueError("Allocate at least 32 vCPUs to keep MoE expert routing fast on CPU")
    if data["disk_total"] < 1200 * 1024 ** 3:
        raise ValueError("Allocate at least 1.2 TB model filesystem capacity for NVMe-backed experts")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024 ** 3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


def _validate_rtx_pro_6000_x8(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 8:
        raise ValueError("The rtx_pro_6000_x8 profile needs exactly eight dedicated GPUs")
    for row in rows:
        if "RTX PRO 6000" not in row[0]:
            raise ValueError("The rtx_pro_6000_x8 profile needs eight RTX PRO 6000 Blackwell GPUs")
        if float(row[1]) < 95_000:
            raise ValueError("Each RTX PRO 6000 must expose at least ~95 GB usable VRAM")
    # 8x ~97.9 GB = ~783 GB total VRAM. The 850 GB model leaves ~67 GB that
    # mmap-spills to page cache; require at least 512 GiB host RAM to keep
    # the spilled slice resident plus KV cache and OS overhead.
    if data["ram_mib"] // 1024 < 512:
        raise ValueError(
            "The rtx_pro_6000_x8 profile needs at least 512 GiB host RAM; "
            "covers mmap-spilled weights plus KV cache and OS overhead"
        )
    if data["cpus"] < 32:
        raise ValueError("Allocate at least 32 vCPUs to keep I/O and eviction fast during warmup")
    if data["disk_total"] < 1200 * 1024 ** 3:
        raise ValueError("Allocate at least 1.2 TB model filesystem capacity for the pinned weights")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024 ** 3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


def _validate_rtx_5090_x8(data):
    rows = list(csv.reader(data["gpu_csv"].splitlines()))
    if len(rows) != 8:
        raise ValueError("The rtx_5090_x8 profile needs exactly eight dedicated GPUs")
    for row in rows:
        if "RTX 5090" not in row[0]:
            raise ValueError("The rtx_5090_x8 profile needs eight RTX 5090 32 GB GPUs")
        if float(row[1]) < 30_000:
            raise ValueError("Each RTX 5090 must expose at least ~30 GB usable VRAM")
    # 8x ~32 GB = ~255 GB VRAM. Only ~30% of the 850 GB model fits VRAM; the
    # remaining experts page from host RAM, so require an 800 GiB RAM floor
    # to keep the whole weight set in page cache in steady state.
    if data["ram_mib"] // 1024 < 800:
        raise ValueError(
            "The rtx_5090_x8 profile needs at least 800 GiB host RAM; "
            "covers the ~600 GB of weights that stay off-GPU plus KV cache and OS overhead"
        )
    if data["cpus"] < 32:
        raise ValueError("Allocate at least 32 vCPUs to keep expert routing fast")
    if data["disk_total"] < 1200 * 1024 ** 3:
        raise ValueError("Allocate at least 1.2 TB model filesystem capacity for the pinned weights")
    if data["disk_free"] + data["existing_model_bytes"] < MODEL_BYTES + 20 * 1024 ** 3:
        raise ValueError("Insufficient free space for the model plus 20 GiB working reserve")


_VALIDATORS = {
    "h200": _validate_h200,
    "hybrid_4x_rtx4090": _validate_hybrid_4x_rtx4090,
    "rtx_pro_6000_x8": _validate_rtx_pro_6000_x8,
    "rtx_5090_x8": _validate_rtx_5090_x8,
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

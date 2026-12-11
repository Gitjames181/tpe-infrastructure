#!/usr/bin/env python3
"""Require Vast's /workspace volume behind the worker's stable state path."""
import argparse
import json
from pathlib import Path
import re
import stat
import sys

VOLUME = Path("/workspace")
STATE = VOLUME / "tpe-ai-state"
ALIAS = Path("/var/lib/tpe-ai")
VOLATILE_FILESYSTEMS = {"overlay", "tmpfs", "ramfs", "proc", "sysfs", "devtmpfs", "devpts"}


def unescape_mount_path(value):
    return re.sub(r"\\([0-7]{3})", lambda match: chr(int(match[1], 8)), value)


def mounted_filesystem(path, mountinfo):
    # st_dev/os.path.ismount cannot reliably detect a bind mount whose source
    # and parent share a filesystem. The kernel mount table identifies it.
    matches = []
    for line in mountinfo.splitlines():
        before, separator, after = line.partition(" - ")
        fields = before.split()
        extra = after.split()
        if separator and len(fields) >= 6 and extra:
            if unescape_mount_path(fields[4]) == str(path):
                matches.append((extra[0], fields[5].split(",")))
    if len(matches) != 1:
        raise ValueError(f"{path} must be exactly one mounted volume; launch with --link-volume <ID> --mount-path /workspace")
    filesystem, options = matches[0]
    if filesystem in VOLATILE_FILESYSTEMS or "rw" not in options:
        raise ValueError(f"{path} must be a writable persistent filesystem, not {filesystem} ({','.join(options)})")
    return filesystem


def check_state_volume(prepare=False, *, volume=VOLUME, state=STATE, alias=ALIAS,
                       mountinfo_path=Path("/proc/self/mountinfo")):
    volume, state, alias = Path(volume), Path(state), Path(alias)
    if volume.is_symlink() or not volume.is_dir() or volume.resolve() != volume:
        raise ValueError(f"{volume} must be a real directory without symlink ancestors")
    filesystem = mounted_filesystem(volume, Path(mountinfo_path).read_text())
    if state.parent != volume or state.is_symlink():
        raise ValueError(f"{state} must be a real directory immediately inside {volume}")
    if not alias.is_symlink() or alias.readlink() != state:
        raise ValueError(f"{alias} must be the image's symlink to {state}; refusing container-local state")
    if prepare:
        state.mkdir(mode=0o755, exist_ok=True)
    if not state.exists() or not stat.S_ISDIR(state.lstat().st_mode):
        raise ValueError(f"{state} is not a prepared state directory")
    if alias.resolve(strict=True) != state:
        raise ValueError(f"{alias} does not resolve to the on-volume state directory")
    return {"mount": str(volume), "state": str(state), "alias": str(alias),
            "filesystem": filesystem}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--prepare", action="store_true", help="Create the state directory after verifying the mount and image symlink")
    args = parser.parse_args()
    try:
        result = check_state_volume(args.prepare)
    except (OSError, ValueError) as error:
        print(f"[state-volume] FATAL: {error}", file=sys.stderr)
        return 1
    print(json.dumps(result))
    return 0


if __name__ == "__main__":
    sys.exit(main())

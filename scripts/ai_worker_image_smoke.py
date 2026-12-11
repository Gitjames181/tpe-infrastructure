#!/usr/bin/env python3
"""Run inside a disposable worker to test one GPU with a pinned small GGUF."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import socket
import stat
import subprocess
import time
import urllib.error
import urllib.request

REPOSITORY = "Qwen/Qwen2.5-0.5B-Instruct-GGUF"
FILENAME = "qwen2.5-0.5b-instruct-q4_k_m.gguf"
BINARY = "/opt/tpe-ai/llama/current/llama-server"
STATE = Path("/var/lib/tpe-ai")
PORT = 11439


def read_manifest(path):
    manifest = json.loads(Path(path).read_text())
    if manifest.get("repository") != REPOSITORY:
        raise ValueError("This diagnostic accepts only the small Qwen smoke model")
    if not re.fullmatch(r"[0-9a-f]{40}", manifest.get("revision", "")):
        raise ValueError("An immutable model revision is required")
    files = manifest.get("files", [])
    if len(files) != 1 or manifest.get("entrypoint") != FILENAME:
        raise ValueError("Exactly one reviewed smoke GGUF is required")
    item = files[0]
    if item.get("path") != FILENAME or not re.fullmatch(r"[0-9a-f]{64}", item.get("sha256", "")):
        raise ValueError("Invalid smoke filename or SHA256")
    if type(item.get("size")) is not int or not 0 < item["size"] < 1024**3:
        raise ValueError("Smoke model must be smaller than 1 GiB")
    return manifest, item


def verify_file(path, item):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    if not stat.S_ISREG(info.st_mode) or info.st_size != item["size"]:
        return False
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest() == item["sha256"]


def run(manifest_path):
    manifest, item = read_manifest(manifest_path)
    # The baked guard checks /workspace's real mount and the stable state
    # alias. os.path.ismount cannot validate a subdirectory or every bind mount.
    subprocess.run(["python3", "/opt/tpe-ai/bin/check-state-volume.py"], check=True)
    env = dict(os.environ, CUDA_VISIBLE_DEVICES="0")
    subprocess.run(["nvidia-smi", "--query-gpu=name", "--format=csv,noheader"], check=True, env=env)
    devices = subprocess.run([BINARY, "--list-devices"], check=True, env=env,
                             capture_output=True, text=True)
    if "CUDA0:" not in devices.stdout + devices.stderr:
        raise RuntimeError("The baked binary cannot see CUDA0; refusing the download")
    with socket.socket() as check:
        check.bind(("127.0.0.1", PORT))

    directory = STATE / "smoke" / manifest["revision"]
    for path in (STATE / "smoke", directory):
        if path.is_symlink():
            raise RuntimeError("Smoke directories must not be symlinks")
        path.mkdir(mode=0o755, exist_ok=True)
    with (directory / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        model = directory / FILENAME
        partial = directory / (FILENAME + ".part")
        for path in (model, partial):
            if path.is_symlink() or (path.exists() and not path.is_file()):
                raise RuntimeError("Smoke cache entries must be regular files")
        if not verify_file(model, item) and verify_file(partial, item):
            partial.replace(model)
        if not verify_file(model, item):
            if partial.exists() and partial.stat().st_size >= item["size"]:
                partial.unlink()
            if shutil.disk_usage(directory).free < item["size"] + 512 * 1024**2:
                raise RuntimeError("Insufficient smoke storage")
            url = f"https://huggingface.co/{REPOSITORY}/resolve/{manifest['revision']}/{FILENAME}"
            subprocess.run([
                "curl", "--fail", "--location", "--retry", "3", "--connect-timeout", "20",
                "--max-time", "900", "--max-filesize", str(item["size"]),
                "--continue-at", "-", "--output", str(partial), url,
            ], check=True)
            if not verify_file(partial, item):
                partial.unlink(missing_ok=True)
                raise RuntimeError("Smoke model failed its size/SHA256 check")
            partial.replace(model)

        log_path = directory / ("server-" + str(time.time_ns()) + ".log")
        with log_path.open("w") as log:
            process = subprocess.Popen([
                BINARY, "--model", str(model), "--alias", "tpe-image-smoke",
                "--host", "127.0.0.1", "--port", str(PORT), "--ctx-size", "2048",
                "--parallel", "1", "--n-gpu-layers", "99",
            ], env=env, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
            try:
                base = f"http://127.0.0.1:{PORT}"
                deadline = time.monotonic() + 300
                while time.monotonic() < deadline:
                    if process.poll() is not None:
                        raise RuntimeError("Smoke server exited: " + log_path.read_text()[-4000:])
                    try:
                        with urllib.request.urlopen(base + "/health", timeout=5) as response:
                            if json.load(response).get("status") == "ok":
                                break
                    except (urllib.error.URLError, TimeoutError):
                        pass
                    time.sleep(1)
                else:
                    raise RuntimeError("Smoke server did not become healthy within five minutes")
                request = urllib.request.Request(
                    base + "/v1/chat/completions",
                    data=json.dumps({
                        "model": "tpe-image-smoke",
                        "messages": [{"role": "user", "content": "Reply with one short greeting."}],
                        "max_tokens": 32, "temperature": 0,
                    }).encode(),
                    headers={"Content-Type": "application/json"},
                )
                with urllib.request.urlopen(request, timeout=60) as response:
                    result = json.load(response)
                reply = result["choices"][0]["message"].get("content", "")
                if not isinstance(reply, str) or not reply.strip():
                    raise RuntimeError("The smoke model returned no generated text")
                placements = re.findall(r"offloaded (\d+)/(\d+) layers to GPU", log_path.read_text())
                if not placements or int(placements[-1][0]) == 0 or placements[-1][0] != placements[-1][1]:
                    raise RuntimeError("The smoke log does not prove full GPU layer placement")
                print(json.dumps({
                    "smoke": "passed", "repository": REPOSITORY,
                    "revision": manifest["revision"], "gpu_layers": "/".join(placements[-1]),
                    "reply": reply, "log": str(log_path), "production_model_tested": False,
                }))
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=15)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", help="Path to the reviewed smoke-manifest.json")
    args = parser.parse_args()
    run(args.manifest)

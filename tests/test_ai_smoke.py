import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("image_smoke", ROOT / "scripts/ai_worker_image_smoke.py")
smoke = importlib.util.module_from_spec(spec)
spec.loader.exec_module(smoke)


class ImageSmokeTests(unittest.TestCase):
    def test_reviewed_fixture_is_pinned_and_small(self):
        manifest, item = smoke.read_manifest(ROOT / "tests/fixtures/smoke-manifest.json")
        self.assertEqual(manifest["revision"], "9217f5db79a29953eb74d5343926648285ec7e67")
        self.assertEqual(item["size"], 491400032)
        self.assertEqual(item["sha256"], "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db")

    def test_production_and_oversized_manifests_are_rejected(self):
        fixture = json.loads((ROOT / "tests/fixtures/smoke-manifest.json").read_text())
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "manifest.json"
            for change in ("production", "oversized", "traversal"):
                data = json.loads(json.dumps(fixture))
                if change == "production":
                    data["repository"] = "unsloth/DeepSeek-V4-Pro-0813-GGUF"
                elif change == "oversized":
                    data["files"][0]["size"] = 849683927055
                else:
                    data["files"][0]["path"] = "../production.gguf"
                path.write_text(json.dumps(data))
                with self.subTest(change=change), self.assertRaises(ValueError):
                    smoke.read_manifest(path)

    def test_cache_requires_matching_hash_and_regular_file(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "model.gguf"
            payload = b"GGUF-test"
            item = {"size": len(payload), "sha256": hashlib.sha256(payload).hexdigest()}
            path.write_bytes(payload)
            self.assertTrue(smoke.verify_file(path, item))
            path.write_bytes(b"GGUF-fail")
            self.assertFalse(smoke.verify_file(path, item))
            link = Path(directory) / "link.gguf"
            link.symlink_to(path)
            self.assertFalse(smoke.verify_file(link, item))


if __name__ == "__main__":
    unittest.main()

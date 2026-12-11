"""State-volume guards, including optional real Linux bind-mount tests."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("state_volume", ROOT / "docker/tpe-ai-worker/check-state-volume.py")
volume_guard = importlib.util.module_from_spec(spec)
spec.loader.exec_module(volume_guard)


class StateVolumeTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name).resolve()
        self.volume = self.root / "volume with spaces"
        self.volume.mkdir()
        self.state = self.volume / "tpe-ai-state"
        self.alias = self.root / "application-state"
        self.alias.symlink_to(self.state)
        self.mountinfo = self.root / "mountinfo"
        self.write_mount()

    def write_mount(self, filesystem="ext4", options="rw,relatime"):
        target = str(self.volume).replace(" ", r"\040")
        self.mountinfo.write_text(f"40 20 8:1 /volume-source {target} {options} - {filesystem} /dev/test rw\n")

    def check(self, prepare=False):
        return volume_guard.check_state_volume(prepare, volume=self.volume,
                    state=self.state, alias=self.alias, mountinfo_path=self.mountinfo)

    def test_prepare_and_recreation_preserve_models_and_identity(self):
        self.check(prepare=True)
        for name in ("models/revision/shard.gguf", "state/ssh/host-key", "state/tailscaled/tailscaled.state", "state/authorized_keys/root"):
            path = self.alias / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(name)
        self.alias.unlink()
        self.alias.symlink_to(self.state)
        self.check(prepare=True)
        for path in self.state.rglob("*"):
            if path.is_file():
                self.assertEqual(path.read_text(), str(path.relative_to(self.state)))

    def test_plain_directory_does_not_prepare_state(self):
        self.mountinfo.write_text("1 0 0:1 / / rw - overlay overlay rw\n")
        with self.assertRaisesRegex(ValueError, "mounted volume"):
            self.check(prepare=True)
        self.assertFalse(self.state.exists())

    def test_container_local_alias_directory_is_rejected(self):
        self.alias.unlink()
        self.alias.mkdir()
        with self.assertRaisesRegex(ValueError, "container-local"):
            self.check(prepare=True)
        self.assertFalse(self.state.exists())

    def test_redirected_alias_is_rejected(self):
        self.alias.unlink()
        self.alias.symlink_to(self.root / "outside")
        with self.assertRaisesRegex(ValueError, "container-local"):
            self.check(prepare=True)
        self.assertFalse(self.state.exists())

    def test_symlink_inside_volume_cannot_escape(self):
        outside = self.root / "outside"
        outside.mkdir()
        self.state.symlink_to(outside)
        with self.assertRaisesRegex(ValueError, "real directory"):
            self.check(prepare=True)
        self.assertEqual(list(outside.iterdir()), [])

    def test_unprepared_volume_is_rejected_by_read_only_check(self):
        with self.assertRaisesRegex(ValueError, "not a prepared"):
            self.check()

    def test_read_only_or_volatile_mount_is_rejected(self):
        for filesystem, options in (("ext4", "ro,relatime"), ("overlay", "rw"), ("tmpfs", "rw")):
            with self.subTest(filesystem=filesystem, options=options):
                self.write_mount(filesystem, options)
                with self.assertRaisesRegex(ValueError, "writable persistent"):
                    self.check(prepare=True)
                self.assertFalse(self.state.exists())

    def test_regular_file_cannot_replace_state_directory(self):
        self.state.write_text("not a directory")
        with self.assertRaises((OSError, ValueError)):
            self.check(prepare=True)

    def test_same_filesystem_bind_mount_and_escaped_path_are_accepted(self):
        self.check(prepare=True)
        self.assertEqual(self.check()["mount"], str(self.volume))


@unittest.skipUnless(os.environ.get("TPE_AI_TEST_MOUNTS") == "1",
                     "Enable only inside a disposable mount namespace")
class RealBindMountTests(unittest.TestCase):
    def test_mount_removal_and_reattach_keep_state_on_the_volume(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            source, mount, alias = root / "source", root / "mount", root / "alias"
            source.mkdir()
            mount.mkdir()
            state = mount / "tpe-ai-state"
            alias.symlink_to(state)
            def check(prepare=False):
                return volume_guard.check_state_volume(prepare, volume=mount, state=state, alias=alias)
            with self.assertRaises(ValueError):
                check(True)
            subprocess.run(["mount", "--bind", str(source), str(mount)], check=True)
            try:
                check(True)
                # The entrypoint normalizes this parent chain for sshd
                # StrictModes; GNU install must preserve the state alias.
                subprocess.run(["install", "-d", "-m", "0755", "-o", "root", "-g", "root", str(mount), str(alias)], check=True)
                self.assertTrue(alias.is_symlink())
                self.assertEqual(state.stat().st_mode & 0o777, 0o755)
                (alias / "identity").write_text("persisted")
                self.assertEqual((source / "tpe-ai-state/identity").read_text(), "persisted")
            finally:
                subprocess.run(["umount", str(mount)], check=True)
            with self.assertRaises(ValueError):
                check()
            self.assertFalse((mount / "tpe-ai-state").exists())
            subprocess.run(["mount", "--bind", str(source), str(mount)], check=True)
            try:
                check(True)
                self.assertEqual((alias / "identity").read_text(), "persisted")
            finally:
                subprocess.run(["umount", str(mount)], check=True)


if __name__ == "__main__":
    unittest.main()

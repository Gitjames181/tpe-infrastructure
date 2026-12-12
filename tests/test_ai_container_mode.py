"""Container structure checks and Ansible runtime-reconciliation regressions.

Static checks cover runtime gates and the image's s6 service definitions.
Lifecycle tests execute the actual Ansible tasks with a test s6 executable
to exercise ordering and failure propagation without a live Vast rental.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parents[1]
ROLE = ROOT / "ansible/roles/tpe_ai_worker"
IMAGE = ROOT / "docker/tpe-ai-worker"


def load(path):
    return yaml.safe_load(path.read_text()) or []


def task_name(task):
    return task.get("name", "") or ""


def task_when(task):
    w = task.get("when")
    if w is None:
        return []
    if isinstance(w, list):
        return [str(item) for item in w]
    return [str(w)]


def all_tasks(paths):
    out = []
    for path in paths:
        for task in load(path):
            out.append((path.name, task))
    return out


class DefaultsTests(unittest.TestCase):
    def setUp(self):
        self.defaults = load(ROLE / "defaults/main.yml")

    def test_runtime_declares_container_default_and_image_ref(self):
        self.assertEqual(self.defaults["tpe_ai_runtime"], "container")
        self.assertRegex(self.defaults["tpe_ai_image_ref"], r"^ghcr\.io/.+/tpe-ai-worker:")

    def test_image_digest_default_is_empty_string(self):
        # Empty means "follow the mutable tag"; a sha256@ can be pasted here
        # by inventory for an immutable deploy without changing defaults.
        self.assertEqual(self.defaults["tpe_ai_image_digest"], "")


class RuntimeGatingTests(unittest.TestCase):
    KVM_ONLY_TASK_SUBSTRINGS = [
        "Install Tailscale signing key",
        "Install the fleet's Tailscale repository",
        "Install the VPN client pinned",
        "Hold Tailscale at the fleet version",
        "Start the VPN daemon",
        "Install native inference prerequisites",
        "Install llama.cpp source-build prerequisites",
        "Fetch the NVIDIA CUDA keyring",
        "Install the NVIDIA CUDA keyring",
        "Install the pinned CUDA toolkit",
        "Build llama-server from the pinned source",
        "Clone the pinned llama.cpp source",
        "Create SSH boot-order override directory",
        "Install VPN readiness guard",
        "Apply a complete SSH policy",
        "Install native inference units",
        "Verify tailscale0 owns the address",
    ]

    def test_kvm_only_tasks_gate_on_tpe_ai_runtime_kvm(self):
        tasks = all_tasks(sorted((ROLE / "tasks").glob("*.yml")))
        hits = {}
        for substring in self.KVM_ONLY_TASK_SUBSTRINGS:
            hits[substring] = False
        for _file, task in tasks:
            name = task_name(task)
            for substring in self.KVM_ONLY_TASK_SUBSTRINGS:
                if substring in name:
                    hits[substring] = True
                    whens = " ".join(task_when(task))
                    self.assertIn(
                        "tpe_ai_runtime == 'kvm'", whens,
                        f"task {name!r} missing tpe_ai_runtime == 'kvm' gate "
                        f"(found when: {whens!r})",
                    )
        missing = [k for k, v in hits.items() if not v]
        self.assertFalse(missing, f"expected task substrings not found: {missing}")

    def test_container_cutover_tasks_gate_on_tpe_ai_runtime_container(self):
        private = load(ROLE / "tasks/private_access.yml")
        found = {
            "tailscale serve": False,
            "cutover_complete": False,
            "sshd_config.private": False,
        }
        for task in private:
            name = task_name(task).lower()
            whens = " ".join(task_when(task))
            if "tailscale userspace serve" in name:
                found["tailscale serve"] = True
                self.assertIn("tpe_ai_runtime == 'container'", whens)
            if "cutover_complete" in name:
                found["cutover_complete"] = True
                self.assertIn("tpe_ai_runtime == 'container'", whens)
            if "private variant" in name:
                found["sshd_config.private"] = True
                self.assertIn("tpe_ai_runtime == 'container'", whens)
        missing = [k for k, v in found.items() if not v]
        self.assertFalse(missing, f"expected container cutover tasks not found: {missing}")


class VramFloorTests(unittest.TestCase):
    def test_vram_gate_uses_per_profile_floor_not_hardcoded_32768(self):
        verify_text = (ROLE / "tasks/verify.yml").read_text()
        # The old shared ">32768" threshold is impossible on 32 GB RTX 5090s
        # and must be gone.
        self.assertNotIn("| min) > 32768", verify_text)
        # Per-profile floor via a fact dict.
        self.assertIn("rtx_5090_x8", verify_text)
        self.assertIn("_ai_vram_floor_mib", verify_text)
        self.assertRegex(
            verify_text,
            r"rtx_5090_x8.*?25000",
            msg="rtx_5090_x8 threshold must be set (~25000 MiB) to be achievable on 32 GB cards",
        )


class HandlerDualRuntimeTests(unittest.TestCase):
    def test_restart_private_ai_ssh_has_kvm_and_container_handlers(self):
        handlers = load(ROLE / "handlers/main.yml")
        kvm = container = False
        for handler in handlers:
            whens = " ".join(task_when(handler))
            name = task_name(handler)
            listen = handler.get("listen", "") or ""
            # KVM handler uses systemd module; container uses s6-svc command.
            if name == "Restart private AI SSH" and "ansible.builtin.systemd" in str(handler):
                self.assertIn("tpe_ai_runtime == 'kvm'", whens)
                kvm = True
            if "container" in name.lower() or listen == "Restart private AI SSH":
                if "s6-svc" in str(handler):
                    self.assertIn("tpe_ai_runtime == 'container'", whens)
                    container = True
        self.assertTrue(kvm, "KVM Restart private AI SSH handler not found")
        self.assertTrue(container, "container Restart private AI SSH handler not found")


@unittest.skipUnless(shutil.which("ansible-playbook"), "Ansible is required for lifecycle checks")
class ReconcileLifecycleTests(unittest.TestCase):
    """Execute the real handler tasks; only the s6 executable is a test double."""

    def reconcile(self, fail_direction="", seed_job_record=None):
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            log = directory / "calls.jsonl"
            executable = directory / "s6-rc"
            executable.write_text(
                f"#!{sys.executable}\n"
                "import json, os, sys\n"
                "with open(os.environ['S6_TEST_LOG'], 'a') as log:\n"
                "    log.write(json.dumps(sys.argv[1:]) + '\\n')\n"
                "sys.exit(1 if sys.argv[1] == os.environ['S6_FAIL_DIRECTION'] else 0)\n"
            )
            executable.chmod(0o755)
            manifest_path = directory / "manifest.json"
            manifest_path.write_text(json.dumps({"repository": "x", "revision": "r", "files": []}))
            worker_config_path = directory / "worker.json"
            worker_config_path.write_text(json.dumps({"source_model": "x"}))
            job_record_path = directory / "model-chain.job"
            if seed_job_record is not None:
                job_record_path.write_text(json.dumps(seed_job_record))
            play = [{
                "hosts": "localhost",
                "connection": "local",
                "gather_facts": False,
                "vars": {
                    "tpe_ai_runtime": "container",
                    "ansible_python_interpreter": sys.executable,
                    "_ai_s6_rc": "s6-rc",
                    "_ai_manifest_path": str(manifest_path),
                    "_ai_worker_config_path": str(worker_config_path),
                    "_ai_job_record_path": str(job_record_path),
                    "_ai_job_record_owner": os.environ.get("USER", "root"),
                    "_ai_job_record_group": __import__("grp").getgrgid(os.getgid()).gr_name,
                },
                "environment": {
                    "PATH": str(directory) + os.pathsep + os.environ["PATH"],
                    "S6_TEST_LOG": str(log),
                    "S6_FAIL_DIRECTION": fail_direction,
                },
                "tasks": [{
                    "ansible.builtin.include_tasks": str(ROLE / "tasks/reconcile.yml"),
                }],
            }]
            play_path = directory / "play.yml"
            play_path.write_text(yaml.safe_dump(play))
            result = subprocess.run(
                [shutil.which("ansible-playbook"), "-i", "localhost,", str(play_path)],
                capture_output=True, text=True, timeout=60,
                env=dict(os.environ, ANSIBLE_NOCOLOR="1"),
            )
            calls = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
            job_record = json.loads(job_record_path.read_text()) if job_record_path.exists() else None
            return result, calls, job_record

    def test_container_reconcile_resets_model_oneshot_before_start(self):
        result, calls, job = self.reconcile()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(calls, [
            ["-d", "change", "model-chain"], ["-u", "change", "model-chain"],
        ])
        self.assertIsNotNone(job, "job record must be persisted on fresh activation")
        self.assertIn("job_id", job)
        self.assertIn("identity", job)
        self.assertIn("started_at", job)

    def test_failed_stop_prevents_model_or_server_start(self):
        result, calls, _ = self.reconcile("-d")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls, [["-d", "change", "model-chain"]])

    def test_failed_model_preparation_is_a_fatal_deployment_failure(self):
        result, calls, _ = self.reconcile("-u")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertEqual(calls, [
            ["-d", "change", "model-chain"], ["-u", "change", "model-chain"],
        ])

    def test_stale_job_record_with_mismatched_identity_is_rejected(self):
        # A record from a previous (manifest, worker.json) pair must not
        # cause this run to reconnect to a now-irrelevant background job.
        result, calls, job = self.reconcile(seed_job_record={
            "job_id": "stale-does-not-exist",
            "identity": "sha256-of-a-different-pair",
            "started_at": "2020-01-01T00:00:00Z",
        })
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        # Fresh stop + start must still fire; no reuse.
        self.assertEqual(calls, [
            ["-d", "change", "model-chain"], ["-u", "change", "model-chain"],
        ])
        # Record is overwritten with the new job_id (not the stale one).
        self.assertNotEqual(job["job_id"], "stale-does-not-exist")


class PrivateSshPolicyTests(unittest.TestCase):
    def test_tunnel_key_source_matches_the_runtime_network(self):
        from jinja2 import Environment, StrictUndefined
        tasks = load(ROLE / "tasks/private_access.yml")
        task = next(t for t in tasks if "forwarding-only key" in task_name(t))
        template = Environment(undefined=StrictUndefined).from_string(
            task["ansible.builtin.copy"]["content"]
        )
        values = {"_ai_gateway_ip": "100.64.0.2", "tpe_ai_tunnel_public_key": "ssh-ed25519 test"}
        kvm = template.render(tpe_ai_runtime="kvm", **values)
        container = template.render(tpe_ai_runtime="container", **values)
        self.assertIn('from="100.64.0.2"', kvm)
        self.assertNotIn("from=", container)
        for key in (kvm, container):
            self.assertIn('restrict,port-forwarding,', key)
            self.assertIn('permitopen="127.0.0.1:11434"', key)

    def test_private_connection_and_listener_proof_precede_persisted_cutover(self):
        names = [task_name(t) for t in load(ROLE / "tasks/private_access.yml")]
        proof = names.index("Prove fresh authenticated private SSH before lockdown (container)")
        switch = names.index("Repoint /etc/ssh/sshd_config at the private variant (container)")
        recheck = names.index("Verify private administration survived the cutover")
        listeners = names.index("Confirm SSH is listening only on loopback before recording cutover (container)")
        marker = names.index("Write cutover_complete marker after private SSH succeeds (container)")
        self.assertLess(proof, switch)
        self.assertLess(switch, recheck)
        self.assertLess(recheck, listeners)
        self.assertLess(listeners, marker)

    def effective_policy(self, user):
        sshd = shutil.which("sshd") or ("/usr/sbin/sshd" if Path("/usr/sbin/sshd").exists() else None)
        if not sshd or not shutil.which("ssh-keygen"):
            self.skipTest("OpenSSH is required for effective-policy checks")
        with tempfile.TemporaryDirectory() as directory:
            directory = Path(directory)
            key = directory / "host_key"
            subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-f", str(key)],
                           check=True, capture_output=True)
            config = (IMAGE / "sshd_config.private").read_text()
            config = re.sub(r"^HostKey .*$", "", config, flags=re.MULTILINE)
            config = "HostKey " + str(key) + "\n" + config
            path = directory / "sshd_config"
            path.write_text(config)
            result = subprocess.run(
                [sshd, "-T", "-f", str(path), "-C", f"user={user},addr=127.0.0.1,host=worker"],
                capture_output=True, text=True, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            return result.stdout.splitlines()

    def test_real_sshd_limits_tunnel_to_local_inference_forwarding(self):
        policy = self.effective_policy("tpe-ai-tunnel")
        for line in (
            "listenaddress 127.0.0.1:22", "allowtcpforwarding local",
            "permitopen 127.0.0.1:11434", "permitlisten none",
            "maxsessions 0", "permittty no", "passwordauthentication no",
            "forcecommand /usr/bin/false",
        ):
            self.assertIn(line, policy)

    def test_real_sshd_does_not_grant_tunnel_forwarding_to_admin(self):
        policy = self.effective_policy("root")
        self.assertIn("allowtcpforwarding no", policy)
        self.assertIn("authenticationmethods publickey", policy)


class ImageSkeletonTests(unittest.TestCase):
    def test_dockerfile_targets_blackwell_and_covers_ada_hopper(self):
        dockerfile = (IMAGE / "Dockerfile").read_text()
        # SM120 is the arch for RTX 5090 / RTX PRO 6000 (Blackwell). Must be
        # baked into the build alongside SM89 (Ada) and SM90 (Hopper).
        self.assertIn('CUDA_ARCHS=89;90;120', dockerfile)
        self.assertIn('CMAKE_CUDA_ARCHITECTURES="${CUDA_ARCHS}"', dockerfile)

    def test_entrypoint_is_s6_init_directly(self):
        dockerfile = (IMAGE / "Dockerfile").read_text()
        # Reviewer caught: don't nest tini on top of s6-overlay.
        self.assertIn('ENTRYPOINT ["/init"]', dockerfile)

    def test_s6_default_bundle_does_not_include_model_chain(self):
        # The model chain must stay out of the default boot path so Ansible
        # can gate activation on cutover + worker.json emission.
        user = IMAGE / "s6-rc.d/user/contents.d"
        model_chain = IMAGE / "s6-rc.d/model-chain/contents.d"
        user_services = {p.name for p in user.iterdir()}
        chain_services = {p.name for p in model_chain.iterdir()}
        self.assertEqual(user_services,
                         {"entrypoint-check", "sshd", "tailscaled", "tailscaled-up"})
        self.assertEqual(chain_services, {"tpe-ai-model", "tpe-ai-llama"})
        self.assertFalse(user_services & chain_services,
                         "model-chain services must not also be in the default user bundle")

    def test_oneshots_and_longruns_are_correctly_typed(self):
        types = {}
        for svc in (IMAGE / "s6-rc.d").iterdir():
            type_file = svc / "type"
            if type_file.is_file():
                types[svc.name] = type_file.read_text().strip()
        self.assertEqual(types["entrypoint-check"], "oneshot")
        self.assertEqual(types["tailscaled-up"], "oneshot")
        self.assertEqual(types["tpe-ai-model"], "oneshot")
        self.assertEqual(types["sshd"], "longrun")
        self.assertEqual(types["tailscaled"], "longrun")
        self.assertEqual(types["tpe-ai-llama"], "longrun")
        self.assertEqual(types["user"], "bundle")
        self.assertEqual(types["model-chain"], "bundle")

    def test_sshd_bootstrap_listens_public_and_private_listens_loopback(self):
        boot = (IMAGE / "sshd_config.bootstrap").read_text()
        private = (IMAGE / "sshd_config.private").read_text()
        self.assertIn("ListenAddress 0.0.0.0", boot)
        self.assertIn("ListenAddress 127.0.0.1", private)
        # Both variants must point AuthorizedKeysFile at the persistent volume.
        for cfg in (boot, private):
            self.assertIn("AuthorizedKeysFile /var/lib/tpe-ai/state/authorized_keys/%u", cfg)


if __name__ == "__main__":
    unittest.main()

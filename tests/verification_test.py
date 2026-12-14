"""Run the installed command shape against disposable Git repositories."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class Verification(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.agents = self.root / "agents"
        self.agents.symlink_to(ROOT / "agents/verify.py")
        self.head = self.root / "head"
        self.base = self.root / "base"
        self.head.mkdir()
        self.env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
        for k in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
            self.env.pop(k, None)
        self.git("init", "-q")
        (self.head / "value").write_text("bug")
        (self.head / "test_value.py").touch()
        self.commit()
        self.git("clone", "-q", ".", self.base)
        (self.head / "value").write_text("fix")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.head, env=self.env, check=True)

    def commit(self):
        self.git("add", ".")
        self.git("-c", "user.name=Tester", "-c", "user.email=t@example.invalid",
                 "commit", "-qm", "example")

    def cli(self, *args, status=0):
        proc = subprocess.run([self.agents, "verify", *args], cwd=self.head, env=self.env,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.assertEqual(proc.returncode, status, (proc.stdout, proc.stderr))
        return proc

    def test_command_names(self):
        help_text = self.cli("--help").stdout
        self.assertIn(b"usage: agents verify", help_text)
        for action in (b"plan", b"setup", b"cache", b"prove", b"bench"):
            self.assertIn(action, help_text)
        for command in ([ROOT / "dotfiles", "verify", "--help"], [self.agents, "plan", "HEAD"]):
            result = subprocess.run(command, cwd=self.head, env=self.env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"usage:", result.stderr)

    def test_change_plan_is_advisory_and_includes_each_layer(self):
        self.commit()
        self.git("mv", "value", "other name")
        (self.head / "new\nfile").touch()
        (self.head / "test_value.py").write_text("new")
        (self.head / ".git/info/verification.md").write_text("Project proof\n")
        p = self.cli("plan", "HEAD~1")
        for token in (b"value", b"other name", b"new\\nfile", b"test_value.py",
                      b"Project proof", b"untracked", b"staged", b"unstaged"):
            self.assertIn(token, p.stdout)
        self.cli("plan", "nonexistent", status=2)

    def test_setup_keeps_streams_and_status(self):
        p = self.cli("setup", "--", sys.executable, "-c",
                     "import os; os.write(1,b'out'); os.write(2,b'err'); exit(37)", status=37)
        self.assertEqual((p.stdout, p.stderr), (b"out", b"err"))

    def test_setup_lock_is_held_by_launcher(self):
        cmd = [self.agents, "verify", "setup", "--", sys.executable, "-c",
               "import os; os.closerange(3,128); print('ready', flush=True); input()"]
        with subprocess.Popen(cmd, cwd=self.head, env=self.env, stdout=subprocess.PIPE,
                              stdin=subprocess.PIPE) as child:
            try:
                self.assertEqual(child.stdout.readline(), b"ready\n")
                self.cli("setup", "--", "true", status=2)
                subprocess.run([self.agents, "verify", "setup", "--", "true"],
                               cwd=self.base, env=self.env, check=True)
            finally:
                child.communicate(b"go\n", timeout=10)
        self.cli("setup", "--", "true")
        self.cli("setup", "--", "does-not-exist-123987", status=127)

    def test_preset_requires_local_install_and_propagates_errors(self):
        (self.head / "uv.lock").touch()
        tool = self.root / "uv"
        tool.write_text('#!/bin/sh\nprintf "%s\\n" "$@"\nexit 33\n')
        tool.chmod(0o700)
        redirects = ("UV_PROJECT", "UV_WORKING_DIR", "UV_PROJECT_ENVIRONMENT")
        for key in redirects:
            self.env.pop(key, None)
        self.env["PATH"] = str(self.root) + os.pathsep + self.env["PATH"]
        p = self.cli("setup", "--preset", "uv-all", status=33)
        self.assertEqual(p.stdout.splitlines(), [b"sync", b"--locked", b"--all-groups"])
        for key in redirects:
            self.env[key] = str(self.base)
            result = self.cli("setup", "--preset", "uv-all", status=2)
            self.assertIn(key.encode(), result.stderr)
            self.assertEqual(result.stdout, b"")
            del self.env[key]
        (self.head / ".venv").symlink_to(self.base)
        self.cli("setup", "--preset", "uv-all", status=2)
        self.cli("setup", "--preset", "pnpm", status=2)

    def test_pnpm_redirects_never_start_installer(self):
        (self.head / "pnpm-lock.yaml").touch()
        tool = self.root / "pnpm"
        tool.write_text("#!/bin/sh\nexit 39\n")
        tool.chmod(0o700)
        self.env["PATH"] = str(self.root) + os.pathsep + self.env["PATH"]
        for key in ("PNPM_CONFIG_MODULES_DIR", "pnpm_config_virtual_store_dir"):
            self.env[key] = str(self.base)
            for preset in ("pnpm", "pnpm-no-hooks"):
                self.cli("setup", "--preset", preset, status=2)
            del self.env[key]

    def test_proof_preserves_the_invocation_path(self):
        executable = self.root / "probe"
        executable.write_text(
            '#!/bin/sh\n[ "$0" = "$1" ] || exit 9\n'
            'case "$(cat value)" in bug) echo reproduced;; fix) echo fixed;; esac > "$DOTFILES_OBSERVATION"\n')
        executable.chmod(0o700)
        link = self.root / "alternate"
        link.symlink_to(executable)
        self.cli("prove", self.base, "--", link, link)

    def test_cache_clues_are_read_only(self):
        log = self.root / "test.log"
        data = b"start\nFROM-CACHE\ncache miss\xff\nok (cached)\n"
        log.write_bytes(data)
        p = self.cli("cache", log)
        self.assertIn(b"2 FROM-CACHE\n3 cache miss\xff\n4 ok (cached)", p.stdout)
        self.assertEqual(log.read_bytes(), data)
        log.write_text("done")
        self.assertIn(b"unknown", self.cli("cache", log).stdout)

    def test_specific_reproduction_required(self):
        probe = ("import os,pathlib; p=pathlib.Path; "
                 "p(os.environ['DOTFILES_OBSERVATION']).write_text("
                 "'reproduced' if p('value').read_text()=='bug' else 'fixed')")
        self.cli("prove", self.base, "--", sys.executable, "-c", probe)
        self.cli("prove", self.base, "--", "/usr/bin/true", status=2)
        self.cli("prove", self.base, "--", "./probe", status=2)
        mutate = probe + "; p('value').write_text('bug')"
        self.cli("prove", self.base, "--", sys.executable, "-c", mutate, status=2)
        (self.head / "value").write_text("fix")
        self.cli("prove", self.base, "--", "/bin/sh", "-c", "exit 21", status=21)
        (self.head / "value").write_text("bug")
        self.cli("prove", self.base, "--", sys.executable, "-c", probe, status=2)
        self.cli("prove", self.head, "--", "true", status=2)

    def test_comparison_runs_all_samples_and_rejects_dirty_base(self):
        p = self.cli("bench", self.base, "--", "cat", "value")
        self.assertEqual(p.stdout, b"bugfixfixbugbugfix")
        self.assertIn(b"median", p.stderr)
        self.cli("bench", self.base, "--", "sh", "-c", "exit 17", status=17)
        (self.base / "value").write_text("wrong")
        self.cli("bench", self.base, "--", "true", status=2)


if __name__ == "__main__":
    unittest.main()

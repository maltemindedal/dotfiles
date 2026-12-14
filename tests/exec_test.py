"""Exercise the compatibility commands through the real entry point."""

import os
import select
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CLI = str(Path(__file__).resolve().parents[1] / "dotfiles")


class DirectCommands(unittest.TestCase):
    def test_commands_overlap_and_replace_the_launcher(self):
        command = [sys.executable, "-c", "import os; print(os.getpid(), flush=True); input()"]
        children = []
        try:
            for mode in ("heavy", "test", "heavy"):
                proc = subprocess.Popen(
                    [CLI, mode, "--timeout", "0", "--", *command],
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                )
                children.append(proc)
                self.assertTrue(select.select([proc.stdout], [], [], 5)[0], "command did not start")
                self.assertEqual(proc.stdout.readline(), b"%d\n" % proc.pid)
            for proc in children:
                self.assertEqual(proc.communicate(b"go\n", timeout=5), (b"", b""))
                self.assertEqual(proc.returncode, 0)
        finally:
            for proc in children:
                if proc.poll() is None:
                    proc.kill()
                proc.communicate(timeout=5)

    def test_arguments_environment_and_streams(self):
        command = ["-c", """
import os, sys
print(sorted(os.environ.items()), sys.argv[1:])
os.write(int(sys.argv[1]), b"log")
sys.stderr.buffer.write(sys.stdin.buffer.read())
sys.exit(75)
"""]
        with tempfile.TemporaryFile() as log:
            fd = log.fileno()
            args = [*command, str(fd), "", "two words", "*", "--", "--timeout"]
            env = dict(PATH=os.environ["PATH"], DOTFILES_TEST_JOBS="13", CUSTOM="a b", EMPTY="")

            def run(prefix):
                return subprocess.run([*prefix, *args], env=env, input=b"input\x00\xff",
                                      capture_output=True, pass_fds=(fd,), timeout=5)

            # Use Apple's python3 launcher only once per path. It prepends
            # SDK paths each time it starts the interpreter.
            direct = run(["python3"])
            self.assertEqual(direct.returncode, 75, direct.stderr)
            for prefix in ([CLI, "test", "--"], [CLI, "heavy", "--timeout=3600", "--"]):
                result = run([*prefix, sys.executable])
                self.assertEqual(result.returncode, 75, result.stderr)
                self.assertEqual(result.stdout, direct.stdout)
                self.assertEqual(result.stderr, b"input\x00\xff")
            log.seek(0)
            self.assertEqual(log.read(), b"log" * 3)

    def test_legacy_integer_timeouts(self):
        for value in ("+5", "-0", "1_000", " 30"):
            result = subprocess.run([CLI, "test", "--timeout", value, "--", "true"],
                                    capture_output=True, timeout=5)
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, b"", b""))

    def test_errors_and_signal_status(self):
        for args in ([], ["--"], ["--", ""], ["true"], ["--bad", "--", "true"],
                     ["--timeout", "--", "true"], ["--timeout", "-1", "--", "true"],
                     ["--timeout=x", "--", "true"], ["--timeout", str(sys.maxsize + 1), "--", "true"],
                     ["--timeout", "1", "--timeout", "2", "--", "true"]):
            result = subprocess.run([CLI, "test", *args], capture_output=True, timeout=5)
            self.assertEqual(result.returncode, 2, args)
            self.assertEqual(result.stdout, b"")
            self.assertIn(b"usage:", result.stderr)
        for command, status in ((["./absent"], 127), (["."], 126)):
            result = subprocess.run([CLI, "heavy", "--", *command], capture_output=True, timeout=5)
            self.assertEqual(result.returncode, status, result.stderr)
        for name in ("PIPE", "XFSZ"):
            if hasattr(signal, "SIG" + name):
                command = ["sh", "-c", f"kill -{name} $$; exit 42"]
                result = subprocess.run([CLI, "heavy", "--", *command], capture_output=True, timeout=5)
                self.assertEqual(result.returncode, -getattr(signal, "SIG" + name), result.stderr)


if __name__ == "__main__":
    unittest.main()

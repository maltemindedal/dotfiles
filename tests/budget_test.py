"""Use independent runner processes with a private queue and simulated pressure."""

import os
import select
import signal
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNNER = [sys.executable, "-B", "-c", """
import os, sys, time
sys.path.insert(0, sys.argv.pop(1))
import budget
budget.QUEUE = "queue"
if os.getenv("MISSING_PROBE"):
    sys.modules["ctypes"] = None
elif os.getenv("SLOW_PROBE"):
    budget.under_pressure = lambda: time.sleep(1.05)
else:
    budget.under_pressure = lambda: bool(os.getenv("PRESSURE"))
sys.platform = os.getenv("PLATFORM", "darwin")
sys.exit(budget.main())
""", str(ROOT / "agents")]
READY = ["sh", "-c", "echo ready"]
HOLD = ["sh", "-c", "echo ready; read -r line"]


class Budget(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def start(self, mode="test", command=HOLD, timeout=10, terminal=None, pass_fds=(), **env):
        proc = subprocess.Popen(
            [*RUNNER, mode, "--timeout", str(timeout), "--", *command],
            cwd=self.root, env={"PATH": os.environ["PATH"], **env},
            stdin=subprocess.PIPE if terminal is None else terminal,
            start_new_session=terminal is not None, pass_fds=pass_fds,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        self.addCleanup(proc.communicate, timeout=5)
        self.addCleanup(proc.terminate)
        return proc

    def finish(self, proc, code=0):
        out, err = proc.communicate("\n", timeout=5)
        self.assertEqual(proc.returncode, code, err)
        return out.strip()

    def assert_queue_timeout(self, proc):
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 75, err)
        self.assertEqual(out, "")
        self.assertIn("dotfiles: queue timeout, command did not start", err.splitlines())

    def line(self, stream):
        self.assertTrue(select.select([stream], [], [], 5)[0], "no response from runner")
        return stream.readline().strip()

    def running(self, **env):
        proc = self.start(**env)
        self.assertEqual(self.line(proc.stdout), "ready")
        return proc

    def queued(self, mode="test", **env):
        proc = self.start(mode, **env)
        self.assertIn("waiting", self.line(proc.stderr))
        return proc

    def test_concurrent_tests_preserve_child_environment(self):
        command = [sys.executable, "-c", "import os; print(sorted(os.environ.items()))"]
        settings = {"DOTFILES_TEST_JOBS": "12", "CUSTOM": "a b", "EMPTY": ""}
        expected = subprocess.check_output(
            command, env={"PATH": os.environ["PATH"], "DOTFILES_BUDGET_ACTIVE": "test", **settings},
            text=True,
        ).strip()
        for _ in range(6):
            self.running()
        self.assertEqual(self.finish(self.start(command=command, **settings)), expected)

    def test_waiters_and_barrier(self):
        first = self.running()
        heavy = self.queued("heavy")
        later = [self.queued() for _ in range(6)]
        self.finish(first)
        self.assertEqual(self.line(heavy.stdout), "ready")
        self.assert_queue_timeout(self.start(command=READY, timeout=0))
        self.finish(heavy)
        for proc in later:
            self.assertEqual(self.line(proc.stdout), "ready")

    def test_pressure_cancellation_and_stale_tickets(self):
        first = self.running()
        self.assert_queue_timeout(self.start(PRESSURE="1", timeout=0))
        waiting = self.queued("heavy")
        waiting.kill()
        waiting.wait(timeout=5)
        second = self.running(MISSING_PROBE="1")
        for proc in (first, second):
            proc.terminate()
            self.assertEqual(proc.wait(timeout=5), 143)
        self.finish(self.start("heavy", command=READY, timeout=0))

    def test_terminal_interrupt(self):
        master, slave = os.openpty()
        self.addCleanup(os.close, master)
        self.addCleanup(os.close, slave)
        command = [sys.executable, "-c", """
import signal
signal.signal(signal.SIGINT, lambda *_: print("interrupt", flush=True))
print("ready", flush=True)
input()
raise SystemExit(42)
"""]
        proc = self.start("heavy", command, terminal=slave)
        self.assertEqual(self.line(proc.stdout), "ready")
        # Let the child handle the group interrupt before the wrapper resumes.
        # This prevents two SIGINTs coalescing and hiding a duplicate delivery.
        proc.send_signal(signal.SIGSTOP)
        try:
            os.waitpid(proc.pid, os.WUNTRACED)
            os.killpg(proc.pid, signal.SIGINT)
            self.assertEqual(self.line(proc.stdout), "interrupt")
        finally:
            proc.send_signal(signal.SIGCONT)
        self.assert_queue_timeout(self.start(timeout=0, command=READY))
        os.write(master, b"done\n")
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 42, err)
        self.assertEqual(out, "")
        self.finish(self.start(timeout=0, command=READY))

    def test_killed_wrapper_and_deadline(self):
        heavy = self.running(mode="heavy")
        heavy.kill()
        heavy.wait(timeout=5)
        self.assert_queue_timeout(self.start("heavy", command=READY, timeout=0))
        # Release the surviving foreground shell and wait for EOF.
        self.finish(heavy, -9)
        self.assert_queue_timeout(self.start(timeout=1, command=READY, SLOW_PROBE="1"))
        self.finish(self.start(timeout=0, command=READY))

    def test_bypass(self):
        self.running(mode="heavy")
        for env in ({"CI": "1"}, {"PLATFORM": "linux"}):
            self.assertEqual(self.finish(self.start(command=READY, timeout=0, **env)), "ready")

    def test_nested_command(self):
        nested = [str(ROOT / "dotfiles"), "heavy", "--timeout", "0", "--",
                  "sh", "-c", 'echo "$DOTFILES_BUDGET_ACTIVE"']
        self.assertEqual(self.finish(self.start(command=nested)), "test")

    def test_streams(self):
        command = ["sh", "-c", 'read -r line; echo "out: $line"; echo "err: $line" >&2']
        proc = self.start("heavy", command)
        out, err = proc.communicate("input with spaces\n", timeout=5)
        self.assertEqual(proc.returncode, 0, err)
        self.assertEqual(out, "out: input with spaces\n")
        self.assertEqual(err, "err: input with spaces\n")

    def test_inherited_descriptor_and_child_exit_75(self):
        command = [sys.executable, "-c", """
import os, sys
os.write(int(sys.argv[1]), b"evidence")
print("child failed", file=sys.stderr)
sys.exit(75)
"""]
        with tempfile.TemporaryFile() as log:
            fd = log.fileno()
            proc = self.start(command=[*command, str(fd)], pass_fds=(fd,))
            out, err = proc.communicate(timeout=5)
            self.assertEqual(proc.returncode, 75, err)
            self.assertEqual(out, "")
            self.assertEqual(err, "child failed\n")
            log.seek(0)
            self.assertEqual(log.read(), b"evidence")

    def test_child_can_close_output_before_reading_input(self):
        proc = self.start(command=["sh", "-c", "echo done; exec 1>&- 2>&-; read -r line"])
        self.assertEqual(self.line(proc.stdout), "done")
        for stream in (proc.stdout, proc.stderr):
            self.assertEqual(self.line(stream), "")
        self.finish(proc)

    def test_closed_stderr_does_not_redirect_diagnostics_to_stdout(self):
        self.running(mode="heavy")
        result = subprocess.run(
            ["sh", "-c", 'exec 2>&-; exec "$@"', "sh", *RUNNER, "test", "--timeout", "0", "--", *READY],
            cwd=self.root, env={"PATH": os.environ["PATH"]}, stdout=subprocess.PIPE, timeout=5,
        )
        self.assertEqual(result.returncode, 75)
        self.assertEqual(result.stdout, b"")

    def test_closed_streams_stay_closed(self):
        command = [sys.executable, "-c", """
import os, sys
if any(stream is not None for stream in (sys.stdin, sys.stdout, sys.stderr)):
    sys.exit(1)
for name in os.listdir("/dev/fd"):
    fd = int(name)
    if fd > 2 and os.path.samestat(os.fstat(fd), os.stat("queue/1.test.running")):
        sys.exit(0)
sys.exit(2)
"""]
        result = subprocess.run(
            ["sh", "-c", 'exec 0<&- 1>&- 2>&-; exec "$@"', "sh", *RUNNER, "test", "--", *command],
            cwd=self.root, env={"PATH": os.environ["PATH"]}, timeout=5,
        )
        self.assertEqual(result.returncode, 0)

    def test_inherited_pipe_reaches_eof(self):
        command = [sys.executable, "-c", """
import os, select, sys
reader, writer = map(int, sys.argv[1:])
os.write(writer, b"!")
os.close(writer)
if os.read(reader, 1) != b"!":
    raise SystemExit("lost pipe data")
if not select.select([reader], [], [], 2)[0] or os.read(reader, 1):
    raise SystemExit("pipe did not reach EOF")
"""]
        reader, writer = os.pipe()
        try:
            proc = self.start(command=[*command, str(reader), str(writer)], pass_fds=(reader, writer))
        finally:
            os.close(reader)
            os.close(writer)
        self.finish(proc)

    def test_forwarding(self):
        command = ["sh", "-c", 'printf "<%s>" "$@"; exit 42', "sh", "", "a b", "--", "*"]
        self.assertEqual(self.finish(self.start(command=command), 42), "<><a b><--><*>")
        self.finish(self.start(command=["./absent"]), 127)
        self.finish(self.start(command=["."]), 126)
        self.finish(self.start(command=["sh", "-c", "kill -TERM $$"]), 143)
        self.finish(self.start(command=[]), 2)
        self.finish(self.start(timeout=-1), 2)

    def test_child_cannot_write_ticket(self):
        command = [sys.executable, "-c", """
import fcntl, os
for fd in range(3, 32):
    try:
        info = os.fstat(fd)
    except OSError:
        continue
    if os.path.samestat(info, os.stat("queue/1.test.running")):
        assert fcntl.fcntl(fd, fcntl.F_GETFL) & os.O_ACCMODE == os.O_RDONLY
        break
else:
    raise SystemExit("ticket missing")
"""]
        self.finish(self.start(command=command))
        self.finish(self.start("heavy", command=READY, timeout=0))

    def test_missing_python_fails_suite(self):
        result = subprocess.run(
            ["/bin/sh", str(ROOT / "tests/budget_test.sh")], env={"PATH": str(self.root)},
            capture_output=True, text=True, timeout=5,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("require Python 3.9 or later", result.stderr)

    def test_private_directory(self):
        (self.root / "queue").symlink_to(self.root)
        self.finish(self.start(command=READY), 1)


if __name__ == "__main__":
    unittest.main()

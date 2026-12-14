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
HINT = ["sh", "-c", 'echo "${AGENT_TEST_WORKERS-unset}"']
HOLD = HINT[:-1] + [HINT[-1] + "; read -r line"]


class Budget(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)

    def start(self, mode="test", command=HOLD, timeout=10, terminal=None, **env):
        proc = subprocess.Popen(
            [*RUNNER, mode, "--timeout", str(timeout), "--", *command],
            cwd=self.root, env={"PATH": os.environ["PATH"], **env},
            stdin=subprocess.PIPE if terminal is None else terminal,
            start_new_session=terminal is not None,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
        )
        self.addCleanup(proc.communicate, timeout=5)
        self.addCleanup(proc.terminate)
        return proc

    def finish(self, proc, code=0):
        out, err = proc.communicate("\n", timeout=5)
        self.assertEqual(proc.returncode, code, err)
        return out.strip()

    def line(self, stream):
        self.assertTrue(select.select([stream], [], [], 5)[0], "no response from runner")
        return stream.readline().strip()

    def running(self, expected, **env):
        proc = self.start(**env)
        self.assertEqual(self.line(proc.stdout), expected)
        return proc

    def queued(self, mode="test", **env):
        proc = self.start(mode, **env)
        self.assertIn("waiting", self.line(proc.stderr))
        return proc

    def test_thresholds(self):
        for expected in ("unset", "unset", "4", "4", "4", "2", "2", "2"):
            self.running(expected)
        for value, expected in (("1", "1"), ("8", "2"), ("-1", "2"), ("bad", "2")):
            self.assertEqual(self.finish(self.start(command=HINT, AGENT_TEST_WORKERS=value)), expected)

    def test_waiters_and_barrier(self):
        first = self.running("unset")
        heavy = self.queued("heavy")
        later = [self.queued() for _ in range(6)]
        self.finish(first)
        self.assertEqual(self.line(heavy.stdout), "unset")
        self.finish(self.start(command=HINT, timeout=0), 75)
        self.finish(heavy)
        for proc in later:
            self.assertEqual(self.line(proc.stdout), "2")

    def test_pressure_cancellation_and_stale_tickets(self):
        first = self.running("unset")
        self.finish(self.start(PRESSURE="1", timeout=0), 75)
        waiting = self.queued("heavy")
        waiting.kill()
        waiting.wait(timeout=5)
        second = self.running("unset", MISSING_PROBE="1")
        for proc in (first, second):
            proc.terminate()
            self.assertEqual(proc.wait(timeout=5), 143)
        self.finish(self.start("heavy", command=HINT, timeout=0))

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
        self.finish(self.start(timeout=0, command=HINT), 75)
        os.write(master, b"done\n")
        out, err = proc.communicate(timeout=5)
        self.assertEqual(proc.returncode, 42, err)
        self.assertEqual(out, "")
        self.finish(self.start(timeout=0, command=HINT))

    def test_killed_wrapper_and_deadline(self):
        heavy = self.running("unset", mode="heavy")
        heavy.kill()
        heavy.wait(timeout=5)
        self.finish(self.start("heavy", command=HINT, timeout=0), 75)
        # Release the surviving foreground shell and wait for EOF.
        self.finish(heavy, -9)
        self.finish(self.start(timeout=1, command=HINT, SLOW_PROBE="1"), 75)
        self.finish(self.start(timeout=0, command=HINT))

    def test_bypass(self):
        self.running("unset", mode="heavy")
        for env in ({"CI": "1"}, {"PLATFORM": "linux"}):
            self.assertEqual(self.finish(self.start(command=HINT, timeout=0, **env)), "unset")

    def test_invalid_hint_and_nested_command(self):
        nested = [str(ROOT / "dotfiles"), "heavy", "--timeout", "0", "--", *HINT]
        self.assertEqual(self.finish(self.start(command=nested, AGENT_TEST_WORKERS="0")), "unset")
        self.assertEqual(self.finish(self.start(command=HINT, AGENT_TEST_WORKERS="1")), "1")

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
        self.finish(self.start("heavy", command=HINT, timeout=0))

    def test_private_directory(self):
        (self.root / "queue").symlink_to(self.root)
        self.finish(self.start(command=HINT), 1)


if __name__ == "__main__":
    unittest.main()

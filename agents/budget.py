"""Cooperative admission for foreground commands on one Mac."""

import argparse
import errno
import fcntl
import os
import re
import signal
import stat
import subprocess
import sys
import time

QUEUE = f"/private/tmp/dotfiles-budget-{os.getuid()}"


def diagnostic(message):
    # print(file=None) would send diagnostics to the child's output stream.
    if sys.stderr is not None:
        print(f"dotfiles: {message}", file=sys.stderr)


def under_pressure():
    # Waiting jobs poll repeatedly. Read the same value as sysctl -n
    # without starting a subprocess on each poll.
    try:
        import ctypes as c
        level = c.c_int()
        size = c.c_size_t(c.sizeof(level))
        result = c.CDLL(None).sysctlbyname(
            b"kern.memorystatus_vm_pressure_level", c.byref(level), c.byref(size),
            None, c.c_size_t(0),
        )
        return result == 0 and level.value in (2, 4)
    except (ImportError, OSError, AttributeError):
        return False


def discard_stale(directory, name):
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    try:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid()
                or info.st_nlink != 1 or info.st_size):
            raise PermissionError("unexpected ticket")
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return False
        os.unlink(name, dir_fd=directory)
        return True
    finally:
        os.close(fd)


def live_jobs(directory, own):
    # The directory lock serialises registration and reclamation. A separate
    # ticket lock tracks each command without a PID file or a daemon.
    jobs = {}
    for name in os.listdir(directory):
        match = re.fullmatch(r"([0-9]+)\.(test|heavy)(\.running)?", name)
        if not match:
            continue
        number = int(match[1])
        if number != own and discard_stale(directory, name):
            continue
        jobs[number] = (match[2], bool(match[3]))
    return jobs


def ready(jobs, number, exclusive):
    if exclusive:
        return number == min(jobs) and not any(running for _, running in jobs.values())
    # Tests can pass earlier tests. A waiting heavy command forms a barrier
    # so a stream of tests cannot starve it.
    return all(kind == "test" or n > number for n, (kind, _) in jobs.items())


def admit(mode, timeout):
    deadline = time.monotonic() + timeout
    expired = TimeoutError("queue timeout, command did not start")
    try:
        os.mkdir(QUEUE, 0o700)
    except FileExistsError:
        pass
    directory = os.open(QUEUE, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    number = ticket = None
    try:
        info = os.fstat(directory)
        if info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise PermissionError("queue must be private and owned by you")
        while True:
            exclusive = mode == "heavy" or under_pressure()
            try:
                fcntl.flock(directory, fcntl.LOCK_EX | fcntl.LOCK_NB)
            except BlockingIOError:
                delay = 0.005
            else:
                try:
                    jobs = live_jobs(directory, number)
                    if timeout and time.monotonic() >= deadline:
                        raise expired
                    registering = number is None
                    if registering:
                        number = max(jobs, default=0) + 1
                        name = f"{number}.{mode}"
                        ticket = os.open(name, os.O_RDONLY | os.O_CREAT | os.O_EXCL,
                                         0o600, dir_fd=directory)
                        # Do not reopen a standard stream the caller closed.
                        if ticket < 3:
                            low = ticket
                            ticket = fcntl.fcntl(low, fcntl.F_DUPFD_CLOEXEC, 3)
                            os.close(low)
                        fcntl.flock(ticket, fcntl.LOCK_EX)
                        jobs[number] = (mode, False)
                    if ready(jobs, number, exclusive):
                        os.rename(name, name + ".running", src_dir_fd=directory, dst_dir_fd=directory)
                        return ticket
                finally:
                    fcntl.flock(directory, fcntl.LOCK_UN)
                if registering and timeout:
                    diagnostic(f"waiting for {mode} capacity")
                delay = 0.2
            left = deadline - time.monotonic()
            if left > 0:
                time.sleep(min(left, delay))
            if time.monotonic() >= deadline:
                raise expired
    except BaseException:
        if ticket is not None:
            os.close(ticket)
        raise
    finally:
        os.close(directory)


def inherited_fds():
    # Keep the caller's logs and jobserver pipes. Python opens the queue
    # ticket and other internal descriptors with close-on-exec set.
    for name in os.listdir("/dev/fd"):
        fd = int(name)
        try:
            if fd > 2 and os.get_inheritable(fd):
                yield fd
        except OSError as error:
            # listdir's own descriptor has already closed.
            if error.errno != errno.EBADF:
                raise


def run(command, env, ticket):
    # Keep interactive children in the foreground terminal group. In an
    # agent pipe, forward cancellation to the whole command tree.
    separate = not os.isatty(0)
    pending = []
    child = None

    def forward(sig, frame):
        # Ctrl-C already reaches the entire foreground process group.
        # Wait for the child's cleanup without sending a second interrupt.
        if not separate and sig == signal.SIGINT:
            return
        if child is None:
            pending.append(sig)
            return
        try:
            if separate:
                os.killpg(child.pid, sig)
            else:
                os.kill(child.pid, sig)
        except ProcessLookupError:
            pass

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, forward)
    # Flush before handing off the streams so shutdown has nothing to write.
    for stream in (sys.stdout, sys.stderr):
        if stream is not None:
            stream.flush()
    # A killed wrapper cannot forward SIGKILL. Keep its reservation while
    # the foreground command still has the ticket open.
    inherited = tuple(inherited_fds())
    child = subprocess.Popen(command, env=env, start_new_session=separate,
                             pass_fds=(*inherited, ticket))
    # Only the child should hold the caller's pipe ends while we wait.
    os.closerange(0, 3)
    for fd in inherited:
        os.close(fd)
    for sig in pending:
        forward(sig, None)
    status = child.wait()
    return status if status >= 0 else 128 - status


def main():
    parser = argparse.ArgumentParser(usage="dotfiles {test,heavy} [--timeout SECONDS] -- COMMAND ...")
    parser.add_argument("mode", choices=("test", "heavy"))
    parser.add_argument("--timeout", type=int, default=900, help="maximum queue seconds")
    options, command = sys.argv[1:], []
    if "--" in options:
        pos = options.index("--")
        options, command = options[:pos], options[pos + 1:]
    args = parser.parse_args(options)
    if not command or not command[0] or not 0 <= args.timeout <= sys.maxsize:
        parser.error("requires a command and a non-negative timeout within system limits")

    env = os.environ.copy()
    ticket = None
    if sys.platform == "darwin" and not env.get("CI") and not env.get("DOTFILES_BUDGET_ACTIVE"):
        try:
            ticket = admit(args.mode, args.timeout)
        except TimeoutError as error:
            diagnostic(error)
            return 75
        except OSError as error:
            diagnostic(f"cannot use queue: {error}")
            return 1
        env["DOTFILES_BUDGET_ACTIVE"] = args.mode
    try:
        if ticket is None:
            signal.signal(signal.SIGPIPE, signal.SIG_DFL)
            os.execvpe(command[0], command, env)
        return run(command, env, ticket)
    except OSError as error:
        diagnostic(error)
        return 127 if isinstance(error, FileNotFoundError) else 126
    finally:
        if ticket is not None:
            os.close(ticket)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)

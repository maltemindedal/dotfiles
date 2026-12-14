#!/usr/bin/env python3
"""Personal verification helpers. Run from the checkout being verified."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import stat
import statistics
import subprocess
import sys
import tempfile
import time


def git(root, *args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=root)


def line(root, *args):
    return os.fsdecode(git(root, *args).removesuffix(b"\n"))


def checkout(path):
    return Path(line(path, "rev-parse", "--show-toplevel")).resolve()


def paths(root, *args):
    return {os.fsdecode(p) for p in git(root, *args).split(b"\0") if p}


def plan(root, ref):
    common = root / line(root, "rev-parse", "--git-common-dir")
    guide = common / "info" / "verification.md"
    if guide.exists():
        print(guide.read_text(encoding="utf-8"))
    docs = ["AGENTS.md", "CLAUDE.md", "CONTRIBUTING.md", "docs/architecture/overview.md",
            "docs/agents/domain.md", "docs/guides/testing.md", "docs/STACK.md",
            ".agents/skills/verify*/SKILL.md", ".agents/skills/verify*/features/README.md"]
    for pattern in docs:
        for path in sorted(root.glob(pattern)):
            print("guidance", repr(str(path.relative_to(root))))
    tip = line(root, "rev-parse", "--verify", "--end-of-options", ref + "^{commit}")
    base = line(root, "merge-base", tip, "HEAD")
    print("base", base, "head", line(root, "rev-parse", "HEAD"))
    for manifest, directory in [("pnpm-lock.yaml", "node_modules"), ("uv.lock", ".venv")]:
        if (root / manifest).is_file():
            state = "present, check freshness" if (root / directory).is_dir() else "missing"
            print("setup", directory, state)
    diff = ["diff", "--name-only", "--no-renames", "-z"]
    new = paths(root, "ls-files", "-z", "--others", "--exclude-standard")
    changed = set()
    for label, files in [
        ("committed", paths(root, *diff, base, "HEAD", "--")),
        ("staged", paths(root, *diff, "--cached", "HEAD", "--")),
        ("unstaged", paths(root, *diff, "--")),
        ("untracked", new),
    ]:
        changed.update(files)
        for filename in sorted(files):
            print(label, repr(filename))
    # A name match is only a lead. Cross-package callers and generated inputs
    # can require checks that cannot be inferred from filenames.
    def stem(path):
        name = re.sub(r"^test_|(_test|Test)$", "", Path(path).name.split(".")[0])
        return name.replace("-", "_").lower()

    names = {stem(file) for file in changed}
    names.update(Path(file).parent.name + "_" + stem(file) for file in changed)
    inputs = re.compile(r"lock|manifest|config|^\.env|^package\.json|^go\.(mod|sum)|toml$|gradle|dockerfile", re.I)
    for file in sorted(changed):
        if inputs.search(Path(file).name):
            print("check cache inputs", repr(file))
    tests = re.compile(r"(^test_|[._](test|spec)\.|Test\.|_test\.)")
    if changed:
        for file in sorted(paths(root, "ls-files", "-z") | new):
            if tests.search(Path(file).name) and stem(file) in names and (root / file).is_file():
                print("possible test", repr(file))
    print("Advisory only. Check callers and shared inputs. No tests ran. Keep full project gates.")


def run(command, root, env):
    try:
        subprocess.run(command, cwd=root, env=dict(env, PWD=str(root)), check=True, close_fds=False)
    except OSError as error:
        print(error, file=sys.stderr)
        raise SystemExit(127 if isinstance(error, FileNotFoundError) else 126)


# Presets are explicit, trusted choices. Never execute commands from a guide.
PRESETS = {
    "pnpm": ["pnpm", "install", "--frozen-lockfile"],
    "pnpm-no-hooks": ["pnpm", "install", "--frozen-lockfile", "--ignore-scripts"],
    "uv": ["uv", "sync", "--locked"],
    "uv-all": ["uv", "sync", "--locked", "--all-groups"],
    "uv-speedups": ["uv", "sync", "--locked", "--group", "dev", "--extra", "speedups"],
}


def setup(root, command, preset):
    import fcntl
    # Hold the lock in the parent only. Installers may close descriptors
    # or pass them on to long-lived background processes.
    fd = os.open(root, os.O_RDONLY)
    try:
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("setup already running in this checkout, check its result")
        if preset:
            uv = preset.startswith("uv")
            lock, directory = ("uv.lock", ".venv") if uv else ("pnpm-lock.yaml", "node_modules")
            target = root / directory
            if not (root / lock).is_file() or target.is_symlink():
                raise ValueError(f"check {lock} and ensure {directory} is local to the checkout")
            redirects = (("UV_PROJECT", "UV_WORKING_DIR", "UV_PROJECT_ENVIRONMENT") if uv else
                         ("npm_config_dir", "npm_config_modules_dir", "npm_config_virtual_store_dir",
                          "npm_config_prefix", "pnpm_config_dir", "pnpm_config_modules_dir",
                          "pnpm_config_virtual_store_dir"))
            unsafe = {item.lower() for item in redirects}
            for key, value in os.environ.items():
                if value and key.lower() in unsafe:
                    raise ValueError(f"check {key} before using a preset")
            if target.exists():
                raise ValueError(f"{directory} already exists. Verify freshness or use explicit setup -- COMMAND")
            command = PRESETS[preset]
            print("Preparing", root, "with", *command, file=sys.stderr)
        run(command, root, os.environ)
    finally:
        os.close(fd)


def cache_reports(logs):
    # Point to the original native diagnostics. A matching line alone
    # cannot prove what ran, and a quiet log says nothing about reuse.
    markers = re.compile(
        rb"cache[ d:-]*(hit|miss|invalid|bypass|read|restore|replay)|from-cache|up-to-date"
        rb"|\(cached\)|\bCACHED\b|\bFresh |reused [0-9]+|read .* from the cache|"
        rb"cache key|not cached|already present", re.I)
    for path in logs:
        if not path.is_file():
            raise ValueError(f"expected a regular log file: {path!r}")
        print("Native cache clues in", repr(str(path)), flush=True)
        found = False
        with path.open("rb") as stream:
            for n, data in enumerate(stream, 1):
                if markers.search(data):
                    found = True
                    sys.stdout.buffer.write(str(n).encode() + b" " + data.rstrip(b"\n") + b"\n")
        if not found:
            print("Cache use unknown. No recognised diagnostics.")
    print("Inspect the original exit, counts and inputs. These lines cannot certify fresh execution.")


def fingerprint(path):
    info = path.lstat()
    if stat.S_ISLNK(info.st_mode):
        return info.st_mode, os.readlink(path)
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"cannot compare special file {path!r}")
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return info.st_mode, digest.digest()


def inputs(root):
    # Include pending edits without writing their contents into the Git object store.
    pending = paths(root, "diff", "--no-renames", "--name-only", "-z", "HEAD", "--")
    pending.update(paths(root, "ls-files", "-z", "--others", "--exclude-standard"))
    return {f: fingerprint(root / f) if os.path.lexists(root / f) else None for f in pending}


def compare(mode, base, head, command):
    if base == head:
        raise ValueError("use a separate clean base checkout")
    revisions = {root: line(root, "rev-parse", "--verify", "HEAD") for root in (base, head)}
    if line(head, "merge-base", revisions[base], "HEAD") != revisions[base]:
        raise ValueError("base revision must be an ancestor of HEAD")

    if mode == "prove":
        probe = Path(command[0])
        if not probe.is_absolute() or any(probe.resolve().is_relative_to(root) for root in revisions):
            raise ValueError("use an absolute executable probe outside both checkouts")
        # Preserve invocation via a virtual environment's interpreter symlink.
        target = probe.resolve()
        original = fingerprint(target)
    snapshot = inputs(head)
    if snapshot:
        print("Head includes pending files", sorted(snapshot), file=sys.stderr)

    def check_inputs():
        if mode == "prove" and (probe.resolve() != target or fingerprint(target) != original):
            raise ValueError("probe changed during comparison")
        if inputs(head) != snapshot:
            raise ValueError("working files changed during comparison")
        if git(base, "status", "--porcelain", "--untracked-files=all"):
            raise ValueError("base checkout is dirty")
        for root, revision in revisions.items():
            if line(root, "rev-parse", "HEAD") != revision:
                raise ValueError("revision changed during comparison")

    check_inputs()
    times = {"base": [], "head": []}
    pairs = [("base", base), ("head", head)]
    for i in range(3 if mode == "bench" else 1):
        for label, root in pairs[::1 if i % 2 == 0 else -1]:
            print(label, revisions[root], repr(str(root)), file=sys.stderr, flush=True)
            with tempfile.TemporaryDirectory() as tmp:
                observation = Path(tmp) / "observation"
                env = os.environ.copy()
                if mode == "prove":
                    env["DOTFILES_OBSERVATION"] = str(observation)
                start = time.perf_counter()
                run(command, root, env)
                elapsed = time.perf_counter() - start
                check_inputs()
                if mode == "prove":
                    expected = "reproduced" if label == "base" else "fixed"
                    if not observation.is_file() or observation.read_text().strip() != expected:
                        raise ValueError(f"{label} did not confirm {expected}")
                    print(label, expected, file=sys.stderr)
                else:
                    times[label].append(elapsed)
                    print(f"{label} elapsed {elapsed:.6f}s", file=sys.stderr)
    if mode == "bench":
        for label, samples in times.items():
            print(f"{label} median {statistics.median(samples):.6f}s", file=sys.stderr)


def main(argv):
    parser = argparse.ArgumentParser(prog="agents")
    commands = parser.add_subparsers(required=True)
    verify = commands.add_parser("verify", help="plan and verify project changes")
    sub = verify.add_subparsers(dest="action", required=True)
    sub.add_parser("plan").add_argument("ref", nargs="?", default="origin/main")
    sub.add_parser("cache").add_argument("logs", nargs="+", type=Path)
    for action in ("setup", "prove", "bench"):
        child = sub.add_parser(action)
        if action == "setup":
            child.add_argument("--preset", choices=PRESETS)
        else:
            child.add_argument("base", type=Path)
        child.add_argument("command", nargs=argparse.REMAINDER)
    args = parser.parse_args(argv)
    try:
        if any(os.environ.get(key) for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")):
            raise ValueError("run outside Git hooks with no checkout overrides")
        if args.action == "cache":
            return cache_reports(args.logs)
        root = checkout(".")
        if args.action == "plan":
            plan(root, args.ref)
        else:
            command = args.command
            if command[:1] == ["--"]:
                command = command[1:]
            if args.action == "setup" and args.preset:
                if command:
                    verify.error("choose either a preset or a command")
                return setup(root, None, args.preset)
            if not command or not command[0]:
                verify.error("provide a command after --")
            if args.action == "setup":
                return setup(root, command, None)
            compare(args.action, checkout(args.base), root, command)
    except subprocess.CalledProcessError as error:
        if error.output is not None:
            return 2
        return error.returncode if error.returncode > 0 else 128 - error.returncode
    except (OSError, ValueError) as error:
        verify.error(str(error))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

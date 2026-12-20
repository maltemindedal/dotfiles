"""Plan changes to existing app settings and publish only validated files."""
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
from decimal import Decimal
from pathlib import Path

try:
    import tomllib
except ImportError:
    try:
        import tomli as tomllib
    except ImportError:
        tomllib = None

LIMIT = "project_doc_max_bytes"
POLICY = {"permissions", "approvalMode", "sandbox", "autoAcceptWebSearch", "network"}


def reject(message):
    raise ValueError(message)


def strict_json(text):
    def unique(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            reject("duplicate JSON key")
        return obj

    obj = json.loads(text, object_pairs_hook=unique, parse_float=Decimal,
                     parse_constant=lambda _: reject("invalid number"))
    if not isinstance(obj, dict):
        reject("expected a JSON object")
    return obj


def same(a, b):
    # Python otherwise treats true and 1 as equal, even inside lists.
    if type(a) is not type(b):
        return False
    if isinstance(a, dict):
        return a.keys() == b.keys() and all(same(v, b[k]) for k, v in a.items())
    if isinstance(a, list):
        return len(a) == len(b) and all(same(x, y) for x, y in zip(a, b))
    return a == b


def differences(actual, expected, prefix=""):
    for key, value in expected.items():
        name = prefix + key
        if isinstance(value, dict) and isinstance(actual.get(key), dict):
            yield from differences(actual[key], value, name + ".")
        elif key not in actual or not same(actual[key], value):
            yield name


def codex(text, tracked):
    if tomllib is None:
        sys.exit("Codex merge needs Python 3.11+ or tomli. No settings changed.")
    live = tomllib.loads(text)
    wanted = tomllib.loads(tracked)
    if set(wanted) != {LIMIT} or type(wanted[LIMIT]) is not int:
        reject("unsupported Codex ownership")
    if LIMIT not in live:
        newline = "\r\n" if "\r\n" in text else "\n"
        result = f"{LIMIT} = {wanted[LIMIT]}{newline}" + text
    elif same(live[LIMIT], wanted[LIMIT]):
        return text
    else:
        if type(live[LIMIT]) is not int:
            reject("unexpected Codex value type")
        # A complete TOML prefix containing the root key rules out lookalikes
        # inside multiline strings and child tables. Only edit the integer.
        pattern = rf"""(?m)^[ \t]*(?:{LIMIT}|"{LIMIT}"|'{LIMIT}')[ \t]*=[ \t]*([+-]?[0-9_]+)[ \t]*(?:#[^\n]*)?\r?$"""
        for match in re.finditer(pattern, text):
            try:
                prefix = tomllib.loads(text[:match.end()].rstrip("\r"))
            except ValueError:
                continue
            if LIMIT in prefix:
                result = text[:match.start(1)] + str(wanted[LIMIT]) + text[match.end(1):]
                break
        else:
            reject("unsupported Codex syntax")
    if not same(tomllib.loads(result), {**live, **wanted}):
        reject("unexpected Codex change")
    return result


def overlay(live, wanted):
    result = live.copy()
    for key, value in wanted.items():
        if key in live and (isinstance(live[key], dict) or isinstance(value, dict)):
            if not isinstance(live[key], dict) or not isinstance(value, dict):
                reject("conflicting object types")
            value = overlay(live[key], value)
        result[key] = value
    return result


def cursor(text, tracked, approved):
    live, wanted = strict_json(text), strict_json(tracked)
    changes = list(differences(live, wanted))
    if not changes:
        return text
    policy = [key for key in changes if key.split(".")[0] in POLICY]
    if policy and not approved:
        sys.exit("Review Cursor policy changes (" + ", ".join(policy)
                 + ") before using --apply-policy.")
    expected = overlay(live, wanted)
    result = subprocess.run(
        ["jq", "-s", ".[0] * .[1]"], input=(text + "\n" + tracked).encode(),
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=True,
    ).stdout.decode()
    if not same(strict_json(result), expected):
        reject("unexpected Cursor change")
    return result


def snapshot(path):
    info = path.lstat()
    if (not stat.S_ISREG(info.st_mode) or info.st_nlink != 1
            or info.st_uid != os.getuid() or not info.st_mode & stat.S_IWUSR):
        reject("unsafe settings file")
    return info, path.read_bytes()


def publish(path, original, data, stamp):
    info, before = original
    # Keep incomplete writes out of both the live path and the backup list.
    with tempfile.TemporaryDirectory(dir=path.parent, prefix=".dotfiles-") as work:
        candidate = Path(work) / "new"
        saved = Path(work) / "before"
        candidate.write_bytes(data)
        saved.write_bytes(before)
        saved.chmod(0o600)
        if candidate.read_bytes() != data or saved.read_bytes() != before:
            reject("staging verification failed")
        candidate.chmod(stat.S_IMODE(info.st_mode))

        suffix = 0
        while True:
            extra = f".{suffix}" if suffix else ""
            backup = path.with_name(f"{path.name}.{stamp}{extra}.bak")
            try:
                os.link(saved, backup)
                break
            except FileExistsError:
                suffix += 1
        if backup.read_bytes() != before:
            reject("backup verification failed")
        print(f"backed up {path} to {backup}", flush=True)
        # Reading the snapshot can update its access time.
        current, content = snapshot(path)
        if (not os.path.samestat(info, current) or current.st_mode != info.st_mode
                or current.st_mtime_ns != info.st_mtime_ns or content != before):
            reject("settings changed during installation")
        os.replace(candidate, path)
        if path.read_bytes() != data:
            reject("publication verification failed")
        print(f"{path!s:45} <- merged")


def main(stamp, approved, *files):
    plans = []
    for kind, source, target in zip(files[::3], files[1::3], files[2::3]):
        path = Path(target)
        try:
            original = snapshot(path)
            text = original[1].decode()
            tracked = Path(source).read_bytes().decode()
            result = (codex(text, tracked) if kind == "toml"
                      else cursor(text, tracked, approved == "yes"))
            if result == text:
                print(f"{path!s:45} <- {source} (up to date)")
            else:
                plans.append((path, original, result.encode()))
        except (ValueError, OSError, subprocess.CalledProcessError, RecursionError):
            sys.exit(f"Cannot safely merge {path}. Check syntax, ownership and permissions.")
    for path, original, data in plans:
        try:
            publish(path, original, data, stamp)
        except (ValueError, OSError):
            sys.exit(f"Cannot publish {path}. Check the file and any reported backups.")


if __name__ == "__main__":
    main(*sys.argv[1:])

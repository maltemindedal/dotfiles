"""Plan GitHub changes from complete reads. Only one explicit target may be written."""
import argparse
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import quote, unquote

ROOT = Path(__file__).resolve().parent
NAME = re.compile(r"(?!\.{1,2}$)[a-zA-Z0-9_.][a-zA-Z0-9_.-]*")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def read_json(text):
    def unique(pairs):
        obj = dict(pairs)
        require(len(obj) == len(pairs), "duplicate JSON key")
        return obj

    def invalid_number(_):
        raise ValueError("invalid JSON number")

    return json.loads(text, object_pairs_hook=unique, parse_constant=invalid_number)


def valid_id(value):
    return type(value) is int and value > 0


def account():
    login = api("user")["login"]
    require(isinstance(login, str) and login and not any(c.isspace() for c in login),
            "missing or invalid account login")
    return login


def api(endpoint, *, pages=False, method="GET", body=None):
    cmd = ["gh", "api", "--hostname", "github.com", endpoint]
    if pages:
        cmd.extend(["--paginate", "--slurp"])
    if body is not None:
        cmd.extend(["-X", method, "--input", "-"])
    result = subprocess.run(cmd, input=json.dumps(body) if body is not None else "",
                            capture_output=True, text=True, timeout=90)
    if result.returncode:
        reason = "request failed"
        if "Upgrade to GitHub" in result.stdout + result.stderr:
            reason = "rulesets unavailable on this plan"
        raise ValueError(f"{method} {endpoint} {reason}")
    data = read_json(result.stdout)
    if pages:
        require(isinstance(data, list) and data and all(isinstance(p, list) for p in data),
                "incomplete pagination")
        return [item for page in data for item in page]
    require(isinstance(data, dict), "expected a JSON object")
    return data


def targets(names):
    if not names:
        rows = api("user/repos?affiliation=owner,organization_member&per_page=100", pages=True)
        return [r["full_name"] for r in rows if not r["archived"] and not r["fork"]
                and r["permissions"]["admin"]]
    result = []
    for name in names:
        if "/" in name:
            result.append(name)
        else:
            # Keep gh's authenticated owner lookup, including private repositories.
            rows = read_json(subprocess.check_output([
                "gh", "repo", "list", name, "--limit", "1000", "--no-archived",
                "--source", "--json", "nameWithOwner"], timeout=90))
            require(len(rows) < 1000, "owner listing reached its limit, specify repositories")
            result.extend(r["nameWithOwner"] for r in rows)
    return list(dict.fromkeys(result))


def labels(base):
    have = {}
    for row in api(base + "/labels?per_page=100", pages=True):
        name = row["name"].casefold()
        require(name and name not in have and re.fullmatch("[0-9a-fA-F]{6}", row["color"])
                and isinstance(row["description"], (str, type(None))), "invalid label list")
        have[name] = row
    changes = []
    seen = set()
    for line in (ROOT / "labels.tsv").read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        name, colour, desc = line.split("\t")
        require(name and name.casefold() not in seen and re.fullmatch("[0-9a-f]{6}", colour)
                and desc, "invalid label definition")
        seen.add(name.casefold())
        old = have.get(name.casefold())
        body = {"color": colour, "description": desc}
        if old is None:
            changes.append(("POST", base + "/labels", dict(body, name=name), "create " + name))
        elif (old["color"].lower(), old["description"]) != (colour, desc):
            changes.append(("PATCH", base + "/labels/" + quote(old["name"], safe=""),
                            body, "update " + name))
    return have, changes


def settings(base, repo):
    desired = read_json((ROOT / "repo-settings.json").read_text())
    rule = read_json((ROOT / "ruleset.json").read_text())
    require(isinstance(desired, dict) and desired
            and all(isinstance(v, bool) for v in desired.values())
            and rule["bypass_actors"] == [] and rule["enforcement"] == "active",
            "review the requested policy before extending sync")
    current = {key: repo[key] for key in desired}
    require(all(type(current[k]) is type(v) for k, v in desired.items()), "bad repo setting")
    changes = []
    if current != desired:
        changes.append(("PATCH", base, desired, "set " + ", ".join(
            k for k in desired if current[k] != desired[k])))
    entries = api(base + "/rulesets?includes_parents=false&per_page=100", pages=True)
    require(all(r["source_type"] in ("Organization", "Repository")
                and isinstance(r["name"], str) and r["name"] and valid_id(r["id"])
                for r in entries), "invalid ruleset list")
    require(len({r["id"] for r in entries}) == len(entries), "duplicate ruleset id")
    ids = [r["id"] for r in entries
           if r["source_type"] == "Repository" and r["name"] == rule["name"]]
    require(len(ids) <= 1, "ambiguous ruleset name")
    old = None
    if not ids:
        changes.append(("POST", base + "/rulesets", rule, "create ruleset " + rule["name"]))
    else:
        endpoint = base + "/rulesets/" + str(ids[0])
        old = api(endpoint)
        require(valid_id(old["id"]) and old["id"] == ids[0] and old["source_type"] == "Repository"
                and all(old[key] == rule[key] for key in
                        ("name", "target", "conditions", "bypass_actors")),
                "ruleset ownership or scope conflict")
        require(isinstance(old["rules"], list) and all(r in rule["rules"] for r in old["rules"]),
                "refusing to remove or replace unmanaged rules")
        require(old["enforcement"] in ("active", "disabled", "evaluate"), "unexpected enforcement")
        if old["enforcement"] != rule["enforcement"] or any(
                r not in old["rules"] for r in rule["rules"]):
            changes.append(("PUT", endpoint, rule, "update ruleset " + rule["name"]))
    return {"settings": current, "ruleset": old}, changes


def plan(kind, name):
    base = "repos/" + name
    repo = api(base)
    require(repo["full_name"].casefold() == name.casefold() and valid_id(repo["id"])
            and repo["archived"] is False and repo["fork"] is False, "unexpected repository")
    state, changes = labels(base) if kind == "labels" else settings(base, repo)
    return repo["id"], state, changes


def expected_change(kind, method, endpoint, body, before, after):
    # The same action can still be pending after a different administrator
    # changes its target. Check the original data as well as the action list.
    if kind == "labels":
        name = body["name"] if method == "POST" else unquote(endpoint.rsplit("/", 1)[1])
        key = name.casefold()
        row = after.get(key)
        if (not row or row["name"] != name or row["color"].lower() != body["color"]
                or row["description"] != body["description"]):
            return False
        if method == "PATCH" and row.get("id") != before[key].get("id"):
            return False
        return after == {**before, key: row}

    if method == "PATCH":
        return after["settings"] == body and after["ruleset"] == before["ruleset"]
    rule = after["ruleset"]
    if not rule or after["settings"] != before["settings"]:
        return False
    if method == "PUT" and rule["id"] != before["ruleset"]["id"]:
        return False
    return (all(rule[k] == v for k, v in body.items() if k != "rules")
            and len(rule["rules"]) == len(body["rules"])
            and all(r in rule["rules"] for r in body["rules"]))


def sync(kind, name, apply):
    identity, state, changes = plan(kind, name)
    if not changes:
        print(f"ok   {name}")
        return True
    print(f"DIFF {name}")
    for _, _, _, description in changes:
        print("     " + description)
    if not apply:
        return False

    actor = account()
    with tempfile.NamedTemporaryFile(mode="w", prefix="dotfiles-github-", suffix=".json",
                                     delete=False) as record:
        json.dump(dict(account=actor, repository=name, id=identity, before=state,
                       changes=changes), record)
    print(f"Applying as {actor} on github.com. Private recovery record: {record.name}", flush=True)
    require(plan(kind, name) == (identity, state, changes), "plan changed before write")
    for index, (method, endpoint, body, description) in enumerate(changes):
        require(account() == actor, "account changed, check for partial changes")
        try:
            api(endpoint, method=method, body=body)
        except (ValueError, subprocess.SubprocessError):
            print(f"Unknown result for {description}. Rechecking without retrying.")
        after, observed, remaining = plan(kind, name)
        require(after == identity and remaining == changes[index + 1:]
                and expected_change(kind, method, endpoint, body, state, observed),
                "verification failed, check for partial changes")
        state = observed
    print(f"sync {name} verified")
    return True


def main(kind):
    require(os.environ.get("GH_HOST", "github.com") == "github.com",
            "this policy targets github.com only")
    os.environ["GH_HOST"] = "github.com"
    parser = argparse.ArgumentParser(prog=f"sync-{kind}.sh", allow_abbrev=False)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--check", action="store_true", help="report drift (default)")
    mode.add_argument("--apply", action="store_true", help="change one explicit OWNER/REPO")
    parser.add_argument("targets", nargs="*", metavar="OWNER[/REPO]")
    args = parser.parse_args()
    for name in args.targets:
        if name.count("/") > 1 or not all(NAME.fullmatch(p) for p in name.split("/")):
            parser.error("expected OWNER or OWNER/REPO")
    if args.apply and (len(args.targets) != 1 or "/" not in args.targets[0]):
        parser.error("--apply requires exactly one OWNER/REPO")
    repos = targets(args.targets)
    require(repos, "no repositories found")
    ok = True
    for name in repos:
        try:
            require(name.count("/") == 1 and all(NAME.fullmatch(p) for p in name.split("/")),
                    "invalid repository name")
            if not sync(kind, name, args.apply):
                ok = False
        except (ValueError, KeyError, TypeError, AttributeError, OSError, subprocess.SubprocessError) as e:
            print(f"FAIL {name}: {e}")
            ok = False
    return int(not ok)


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv.pop(1)))
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
        sys.exit(f"FAIL discovery: {error}")

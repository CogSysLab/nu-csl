#!/usr/bin/env python3
"""Regenerate _data/repo_cache.json, the offline fallback for the Code page.

The Jekyll plugin _plugins/github_repos.rb fetches the same data at build time
and falls back to this cache for anything it cannot reach, so keep it fresh:

    python bin/update_repo_cache.py            # uses $GITHUB_TOKEN, else `gh api`
    GITHUB_TOKEN=ghp_... python bin/update_repo_cache.py

Reading team repositories (github_team in _data/repositories.yml) needs a token
with read:org access to neu-spiral, e.g. a logged-in `gh` CLI of an org member.
Only the Python standard library is required (PyYAML is used if installed).
"""

import json
import os
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONFIG = os.path.join(ROOT, "_data", "repositories.yml")
CACHE = os.path.join(ROOT, "_data", "repo_cache.json")
API = "https://api.github.com"

REPO_FIELDS = ["full_name", "name", "owner", "description", "html_url", "homepage",
               "language", "stargazers_count", "forks_count", "pushed_at", "topics",
               "archived", "fork"]
USER_FIELDS = ["login", "name", "avatar_url", "html_url", "public_repos"]


# --------------------------------------------------------------------------- config
def _scalar(text):
    text = text.split(" #", 1)[0].strip()
    if text in ("[]", ""):
        return [] if text == "[]" else None
    if len(text) >= 2 and text[0] == text[-1] and text[0] in "'\"":
        return text[1:-1]
    return int(text) if text.isdigit() else text


def load_config(path):
    """Read repositories.yml. Falls back to a tiny parser for the simple subset it uses."""
    with open(path, encoding="utf-8") as fh:
        raw = fh.read()
    try:
        import yaml  # type: ignore
        return yaml.safe_load(raw) or {}
    except ImportError:
        pass
    data, key = {}, None
    for line in raw.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        body = line.strip()
        if indent == 0:
            key, _, rest = body.partition(":")
            key = key.strip()
            data[key] = _scalar(rest)
        elif body.startswith("- "):
            if not isinstance(data.get(key), list):
                data[key] = []
            data[key].append(_scalar(body[2:]))
        elif ":" in body:
            if not isinstance(data.get(key), dict):
                data[key] = {}
            k, _, v = body.partition(":")
            data[key][k.strip()] = _scalar(v)
    return data


# --------------------------------------------------------------------------- api
TOKEN = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
GH = shutil.which("gh")


class NotFound(Exception):
    pass


def api(path):
    """GET an API path and return parsed JSON. Raises NotFound on 404."""
    if TOKEN or not GH:
        req = urllib.request.Request(API + path, headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "csl-site-repo-cache",
            **({"Authorization": "Bearer " + TOKEN} if TOKEN else {}),
        })
        try:
            with urllib.request.urlopen(req, timeout=15) as resp:
                return json.load(resp)
        except urllib.error.HTTPError as err:
            if err.code == 404:
                raise NotFound(path)
            raise
    proc = subprocess.run([GH, "api", path.lstrip("/")], capture_output=True, text=True,
                          encoding="utf-8", timeout=60)
    if proc.returncode != 0:
        if "404" in proc.stderr or "Not Found" in proc.stdout + proc.stderr:
            raise NotFound(path)
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip())
    return json.loads(proc.stdout)


def api_paginated(path):
    out, page = [], 1
    while True:
        sep = "&" if "?" in path else "?"
        batch = api(f"{path}{sep}per_page=100&page={page}")
        out.extend(batch)
        if len(batch) < 100:
            return out
        page += 1


def norm_repo(r):
    rec = {k: r.get(k) for k in REPO_FIELDS}
    if isinstance(rec["owner"], dict):
        rec["owner"] = rec["owner"].get("login")
    rec["topics"] = list(r.get("topics") or [])
    rec["archived"] = bool(r.get("archived"))
    rec["fork"] = bool(r.get("fork"))
    rec["stargazers_count"] = int(r.get("stargazers_count") or 0)
    rec["forks_count"] = int(r.get("forks_count") or 0)
    return rec


def norm_user(u):
    return {k: u.get(k) for k in USER_FIELDS}


def as_list(value):
    return [str(v).strip() for v in (value or []) if str(v).strip()]


# --------------------------------------------------------------------------- main
def main():
    cfg = load_config(CONFIG)
    explicit = as_list(cfg.get("github_repos"))
    explicit_lc = {n.lower() for n in explicit}
    exclude = {n.lower() for n in as_list(cfg.get("exclude_repos"))}
    users = as_list(cfg.get("github_users"))

    old = {}
    if os.path.exists(CACHE):
        with open(CACHE, encoding="utf-8") as fh:
            old = json.load(fh)
    old_repos = {r["full_name"].lower(): r for r in old.get("repos", [])}
    old_users = {u["login"].lower(): u for u in old.get("users", [])}

    team_records, team_ok = {}, False
    team = cfg.get("github_team") or {}
    if isinstance(team, dict) and team.get("org") and team.get("slug"):
        try:
            for r in api_paginated(f"/orgs/{team['org']}/teams/{team['slug']}/repos"):
                if not r.get("private"):
                    team_records[r["full_name"].lower()] = r
            team_ok = True
            print(f"team {team['org']}/{team['slug']}: {len(team_records)} public repos")
        except Exception as exc:  # noqa: BLE001
            print(f"warning: team repos unavailable ({exc}); keeping cached repos", file=sys.stderr)

    candidates = list(explicit) + [r["full_name"] for r in team_records.values()]
    if not team_ok:
        candidates += [r["full_name"] for r in old_repos.values()]

    repos, seen = [], set()
    for name in candidates:
        if name.lower() in seen:
            continue
        seen.add(name.lower())
        try:
            raw = api(f"/repos/{name}")
        except NotFound:
            print(f"warning: {name} not found (deleted or private); skipped", file=sys.stderr)
            continue
        except Exception as exc:  # noqa: BLE001
            raw = old_repos.get(name.lower()) or team_records.get(name.lower())
            print(f"warning: {name}: {exc}; using cached record", file=sys.stderr)
            if not raw:
                continue
        if raw.get("private"):
            continue
        rec = norm_repo(raw)
        full = rec["full_name"].lower()
        if full != name.lower():
            if full in seen:
                continue
            seen.add(full)
        if full in exclude or name.lower() in exclude:
            continue
        if rec["archived"] and full not in explicit_lc and name.lower() not in explicit_lc:
            continue
        repos.append(rec)

    repos.sort(key=lambda r: r.get("pushed_at") or "", reverse=True)
    repos.sort(key=lambda r: r["stargazers_count"], reverse=True)

    user_recs = []
    for login in users:
        try:
            user_recs.append(norm_user(api(f"/users/{login}")))
        except Exception as exc:  # noqa: BLE001
            print(f"warning: user {login}: {exc}", file=sys.stderr)
            if login.lower() in old_users:
                user_recs.append(old_users[login.lower()])

    out = {
        "generated_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z"),
        "repos": repos,
        "users": user_recs,
    }
    with open(CACHE, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(out, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print(f"wrote {CACHE}: {len(repos)} repos, {len(user_recs)} users")


if __name__ == "__main__":
    main()

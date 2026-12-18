#!/usr/bin/env python3
"""Write prs.json for the PRs and Releases tabs of builds.pifinder.eu.

The page cannot compute this in the browser. GitHub allows 60 API requests per
hour without a login, and the page cannot ask git which commits a branch holds.

The script keeps a mirror of brickbots/PiFinder and mrosseel/PiFinder with
commits only (no trees, no files). The mirror also holds the head of every pull
request (refs/pull/*/head). Git answers these questions:

- which open PR holds the commits of another open PR,
- which merged PR is in which branch and which release tag.

The GitHub API gives only the PR data (title, state, base branch, merge
commit). The script keeps that data on disk and asks only for the PRs that
changed since the last run. One run uses 2 requests, a full refresh about 10.

The script also builds the Sphinx docs of each open testable brickbots PR when
its head commit changes (see "Docs previews" below).

Input:  GitHub (git fetch and the REST API), the update manifest.
Output: $PRS_OUT (written atomically). On a failure the old file stays.
        $PRS_DOCS_DIR/<PR number>: a link to the built docs of that PR.
"""

import datetime as dt
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path, PurePosixPath

REPOS = ["brickbots/PiFinder", "mrosseel/PiFinder"]
# Branches that the Releases tab shows, as (repo, branch).
BRANCHES = [
    ("brickbots/PiFinder", "main"),
    ("brickbots/PiFinder", "release"),
    ("mrosseel/PiFinder", "nixos"),
]
# Release tags live on brickbots/PiFinder. Show all of the newest major
# version and this many of the major version before it.
OLDER_MAJOR_TAGS = 3
MANIFEST_URL = "https://raw.githubusercontent.com/brickbots/PiFinder/nixos-manifest/update-manifest.json"
API = "https://api.github.com"
FULL_REFRESH_SECONDS = 24 * 3600
# The PRs tab shows the description of an open PR up to this length.
BODY_CHARS = 6000
# The workflow that builds testable PRs and writes them into the manifest.
BUILD_RUNS = "/repos/brickbots/PiFinder/actions/workflows/nixos-pr-build.yml/runs?per_page=100"
RUN_STATE = {
    "success": "passed",
    "failure": "failed",
    "startup_failure": "failed",
    "timed_out": "failed",
    "cancelled": "cancelled",
}
TAG_RE = re.compile(r"^v(\d+)\.(\d+)\.(\d+)(-beta)?$")
# Words in a PR description that say that the PR needs another PR.
DEPEND_RE = re.compile(
    r"\b(stacked on|depends on|based on|needs|requires|"
    r"includes|contains|merges|combines|supersedes|replaces)\b([^.\n]{0,120})",
    re.IGNORECASE,
)
REF_RE = re.compile(
    r"github\.com/(brickbots|mrosseel)/PiFinder/pull/(\d+)"
    r"|(?:\b(brickbots|mrosseel)(?:/PiFinder)?)?#(\d+)\b",
    re.IGNORECASE,
)

STATE = Path(os.environ.get("PRS_STATE", "/var/lib/pifinder-prs"))
OUT = Path(os.environ.get("PRS_OUT", "/var/www/builds.pifinder.eu/data/prs.json"))
MIRROR = STATE / "mirror.git"

# Docs previews. The docs build is off when PRS_DOCS_NIX is not set.
DOCS_NIX = os.environ.get("PRS_DOCS_NIX")
# Store paths that pifinder-docs.nix gets as build inputs.
DOCS_INPUTS = {
    "python": os.environ.get("PRS_DOCS_PYTHON", ""),
    "bash": os.environ.get("PRS_DOCS_BASH", ""),
    "coreutils": os.environ.get("PRS_DOCS_COREUTILS", ""),
}
DOCS_DIR = Path(os.environ.get("PRS_DOCS_DIR", "/var/www/builds.pifinder.eu/docs"))
# The docs of PR n are at this path on the site, relative to the page.
DOCS_URL = "docs/{}/"
DOCS_REPO = "brickbots/PiFinder"
DOCS_LABEL = "testable"
# At most this many docs builds in one run, one at a time.
DOCS_MAX_BUILDS = int(os.environ.get("PRS_DOCS_MAX_BUILDS", "3"))
# Seconds for one docs build. Nix stops the build, the script stops nix-build.
DOCS_TIMEOUT = 600
DOCS_SILENT = 300
# A failed build of a head commit gets one more try after this time.
DOCS_RETRY_SECONDS = 6 * 3600
# The docs/ tree of one commit is about 120 MB, most of it images.
DOCS_MAX_BYTES = 400 * 1024 * 1024
# The repo with the docs files starts again from empty above this size.
DOCS_GIT_MAX = 1024 * 1024 * 1024
DOCS_GIT = STATE / "docs.git"
# nix-build out-links. They keep the built docs from the Nix garbage collector.
DOCS_ROOTS = STATE / "docs-roots"
DOCS_STATE = STATE / "docs.json"
DOCS_FETCH = ["fetch", "--quiet", "--no-tags", "--no-write-fetch-head",
              "--recurse-submodules=no", "--filter=blob:none"]


def log(msg):
    print(msg, file=sys.stderr, flush=True)


def owner(repo):
    return repo.split("/")[0]


def key(repo, number):
    return f"{repo}#{number}"


# --- git ---------------------------------------------------------------------

def git(*args, check=True):
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0")
    res = subprocess.run(
        ["git", "--git-dir", str(MIRROR), *args],
        capture_output=True, text=True, env=env,
    )
    if check and res.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)}: {res.stderr.strip()}")
    return res


def mirror_update():
    if not (MIRROR / "HEAD").exists():
        MIRROR.mkdir(parents=True, exist_ok=True)
        git("init", "--quiet", "--bare")
        git("config", "fetch.writeCommitGraph", "true")
        for repo in REPOS:
            name = owner(repo)
            git("config", f"remote.{name}.url", f"https://github.com/{repo}.git")
            git("config", "--add", f"remote.{name}.fetch", f"+refs/heads/*:refs/remotes/{name}/*")
            git("config", "--add", f"remote.{name}.fetch", f"+refs/pull/*/head:refs/pull/{name}/*")
            git("config", "--add", f"remote.{name}.fetch", f"+refs/tags/*:refs/tags/{name}/*")
            git("config", f"remote.{name}.tagOpt", "--no-tags")
            # Commits only. The script never reads a tree or a file.
            git("config", f"remote.{name}.promisor", "true")
            git("config", f"remote.{name}.partialclonefilter", "tree:0")
    git("fetch", "--quiet", "--prune", "--multiple", *[owner(r) for r in REPOS])


def refs():
    """Map each ref name to its commit."""
    out = git("for-each-ref", "--format=%(refname) %(objectname) %(*objectname)").stdout
    result = {}
    for line in out.splitlines():
        name, sha, peeled = (line.split(" ") + [""])[:3]
        result[name] = peeled or sha
    return result


def reachable(sha):
    return set(git("rev-list", sha).stdout.split())


def subjects(sha):
    return set(git("log", "--format=%s", sha).stdout.splitlines())


def commit_date(sha):
    return git("log", "-1", "--format=%cI", sha).stdout.strip()


def containing_refs(sha):
    """The PR heads and branches that hold this commit."""
    res = git("for-each-ref", "--format=%(refname)", "--contains", sha,
              "refs/pull/", "refs/remotes/", check=False)
    return set(res.stdout.split())


def count(range_spec):
    res = git("rev-list", "--count", range_spec, check=False)
    return int(res.stdout.strip()) if res.returncode == 0 else None


# --- GitHub API --------------------------------------------------------------

class Api:
    def __init__(self):
        self.requests = 0
        self.errors = []

    def get(self, path, etag=None):
        req = urllib.request.Request(API + path, headers={
            "Accept": "application/vnd.github+json",
            "User-Agent": "builds.pifinder.eu",
            **({"If-None-Match": etag} if etag else {}),
        })
        self.requests += 1
        try:
            with urllib.request.urlopen(req, timeout=30) as res:
                return json.load(res), res.headers.get("ETag")
        except urllib.error.HTTPError as err:
            if err.code == 304:
                return None, etag
            raise


def slim(pr):
    head_repo = (pr["head"].get("repo") or {}).get("full_name")
    item = {
        "number": pr["number"],
        "title": pr["title"],
        "state": "merged" if pr.get("merged_at") else pr["state"],
        "draft": bool(pr.get("draft")),
        "author": (pr.get("user") or {}).get("login"),
        "labels": [l["name"] for l in pr.get("labels", [])],
        "base": pr["base"]["ref"],
        "head_repo": head_repo,
        "head_ref": pr["head"]["ref"],
        "head_sha": pr["head"]["sha"],
        "created_at": pr["created_at"],
        "updated_at": pr["updated_at"],
        "merged_at": pr.get("merged_at"),
        "closed_at": pr.get("closed_at"),
    }
    # For an open PR this is a test merge, not a commit on the base branch.
    if pr.get("merged_at"):
        item["merge_sha"] = pr.get("merge_commit_sha")
    if pr["state"] == "open":
        item["body"] = pr.get("body") or ""
    return item


def load_pulls(api, repo):
    """All PRs of a repo, from the disk cache and the PRs updated since."""
    cache_file = STATE / f"pulls-{owner(repo)}.json"
    try:
        cache = json.loads(cache_file.read_text())
    except (OSError, ValueError):
        cache = {"full_at": 0, "etag": None, "pulls": {}}
    pulls = cache["pulls"]
    full = time.time() - cache["full_at"] > FULL_REFRESH_SECONDS
    base = f"/repos/{repo}/pulls?state=all&sort=updated&direction=desc&per_page=100"
    try:
        if full:
            fresh, page = {}, 1
            while True:
                data, etag = api.get(f"{base}&page={page}")
                if page == 1:
                    cache["etag"] = etag
                for pr in data:
                    fresh[str(pr["number"])] = slim(pr)
                if len(data) < 100:
                    break
                page += 1
            pulls.clear()
            pulls.update(fresh)
            cache["full_at"] = time.time()
        else:
            # The 100 PRs changed most recently. A 304 costs no request quota.
            data, cache["etag"] = api.get(f"{base}&page=1", cache.get("etag"))
            for pr in data or []:
                pulls[str(pr["number"])] = slim(pr)
    except (urllib.error.URLError, OSError, ValueError) as err:
        api.errors.append(f"{repo}: {err}")
        log(f"API failed for {repo}: {err}. Using the cached PR list.")
    else:
        write_json(cache_file, cache)
    return {int(n): pr for n, pr in pulls.items()}


def load_runs(api):
    """The build state of each commit: the newest run that did not skip.

    A run skips when the PR has no build label. A run is cancelled when a
    newer event of the same PR starts, so an older result of the same commit
    counts before a cancel.
    """
    cache_file = STATE / "runs.json"
    try:
        cache = json.loads(cache_file.read_text())
    except (OSError, ValueError):
        cache = {"etag": None, "runs": []}
    try:
        data, cache["etag"] = api.get(BUILD_RUNS, cache.get("etag"))
        if data is not None:
            cache["runs"] = [
                {k: r.get(k) for k in ("id", "head_sha", "status", "conclusion", "created_at")}
                for r in data.get("workflow_runs", [])
            ]
            write_json(cache_file, cache)
    except (urllib.error.URLError, OSError, ValueError) as err:
        api.errors.append(f"build runs: {err}")
        log(f"API failed for the build runs: {err}. Using the cached runs.")

    by_sha = {}
    # The API gives the newest run first.
    for r in cache["runs"]:
        if r["status"] != "completed":
            state = "running"
        else:
            state = RUN_STATE.get(r["conclusion"])
        if not state:
            continue
        old = by_sha.get(r["head_sha"])
        if old and old["state"] != "cancelled":
            continue
        if old and state == "cancelled":
            continue
        by_sha[r["head_sha"]] = {"state": state, "run": r["id"], "at": r["created_at"]}
    return by_sha


def load_manifest():
    try:
        with urllib.request.urlopen(MANIFEST_URL, timeout=30) as res:
            return json.load(res)
    except (urllib.error.URLError, OSError, ValueError) as err:
        log(f"Manifest failed: {err}")
        return None


# --- Dependencies between open PRs -------------------------------------------

def ref_key(match, default_repo):
    """The PR key of a REF_RE match."""
    url_owner, url_n, o, n = match
    if url_n:
        return key(f"{url_owner.lower()}/PiFinder", int(url_n))
    return key(f"{o.lower()}/PiFinder" if o else default_repo, int(n))


def pr_ref(repo, number):
    return f"refs/pull/{owner(repo)}/{number}"


def branch_ref(repo, branch):
    return f"refs/remotes/{owner(repo)}/{branch}"


def dependencies(open_prs, all_ref):
    """Edges child -> parent between open PRs.

    base:     the child targets the head branch of the parent.
    contains: the child holds commits of the parent that its base does not
              (either the exact head commit, or most of the parent's own
              commits when the child is a few commits behind).
    text:     the description of the child names the parent.
    """
    by_head = {}
    for k, pr in open_prs.items():
        by_head.setdefault((pr["head_repo"], pr["head_ref"]), []).append(k)

    edges = {}
    for k, pr in open_prs.items():
        for parent in by_head.get((pr["repo"], pr["base"]), []):
            if parent != k:
                edges[(k, parent)] = {"kind": "base"}

    for parent, ppr in open_prs.items():
        holders = containing_refs(ppr["head_sha"])
        for child, cpr in open_prs.items():
            if child == parent or (child, parent) in edges:
                continue
            if pr_ref(cpr["repo"], cpr["number"]) not in holders:
                continue
            # The commits must be new to the child, not already on its base.
            if branch_ref(cpr["repo"], cpr["base"]) in holders:
                continue
            # The same head commit both ways: two PRs of one branch.
            if cpr["head_sha"] == ppr["head_sha"] and child < parent:
                continue
            edges[(child, parent)] = {"kind": "contains"}

    # Stale stack detection: a child PR built on another open PR loses its
    # exact-head `contains` edge as soon as the parent gets one new commit.
    # Compare each PR's own commit set (base..head) so a child that still holds
    # the bulk of a parent's unique work stays stacked under it with `behind`.
    own = {}
    for k, pr in open_prs.items():
        base = branch_ref(pr["repo"], pr["base"])
        head = pr_ref(pr["repo"], pr["number"])
        if base in all_ref and head in all_ref:
            res = git("rev-list", "--no-merges", f"{base}..{head}", check=False)
            if res.returncode == 0:
                own[k] = set(res.stdout.split())

    # A trunk is a PR whose head branch is the target of other open PRs (the
    # nixos branch). A PR built on a trunk can have less work of its own than
    # the trunk has new commits since the branch point.
    targets = {(pr["repo"], pr["base"]) for pr in open_prs.values()}
    trunks = {
        k for k, pr in open_prs.items() if (pr["head_repo"], pr["head_ref"]) in targets
    }

    stale = {}
    for parent, p_own in own.items():
        if not p_own:
            continue
        for child, c_own in own.items():
            if child == parent or (child, parent) in edges or (parent, child) in edges:
                continue
            # A trunk is never stacked on a PR that is not a trunk.
            if child in trunks and parent not in trunks:
                continue
            on_trunk = parent in trunks and child not in trunks
            shared = p_own & c_own
            if not shared:
                continue
            behind = len(p_own) - len(shared)
            extra = len(c_own) - len(shared)
            # Child must actually be behind (behind == 0 is caught above), have
            # work of its own, and hold at least two-thirds of the parent's own
            # commits within a reasonable lag. Between two PRs of the same
            # kind, the child must have strictly more work of its own than it
            # is behind (prevents cycles). The trunk rule above prevents cycles
            # for a PR on a trunk.
            if (
                behind <= 0
                or extra <= 0
                or (extra <= behind and not on_trunk)
                or len(shared) < behind * 2
                or behind > max(15, len(shared) // 5)
            ):
                continue
            stale[(child, parent)] = (shared, behind)

    # Drop sibling false positives: if every commit child shares with parent is
    # already owned by one of parent's own parents, child and parent are
    # siblings under that grandparent rather than parent/child.
    all_parents = {}
    for (c, p) in (*edges, *stale):
        all_parents.setdefault(c, set()).add(p)
    for (child, parent), (shared, behind) in stale.items():
        if any(
            g != child and g in own and shared <= own[g]
            for g in all_parents.get(parent, ())
        ):
            continue
        edges[(child, parent)] = {"kind": "contains", "behind": behind}

    # Leave out an edge that a longer path already gives.
    parents = {}
    for (c, p) in edges:
        parents.setdefault(c, set()).add(p)

    def reach(start, skip):
        seen, todo = set(), [x for x in parents.get(start, ()) if x != skip]
        while todo:
            n = todo.pop()
            if n in seen:
                continue
            seen.add(n)
            todo.extend(parents.get(n, ()))
        return seen

    for (c, p), e in list(edges.items()):
        if e["kind"] == "contains" and p in reach(c, p):
            del edges[(c, p)]

    linked = {frozenset(pair) for pair in edges}
    for k, pr in open_prs.items():
        for line in pr.get("body", "").splitlines():
            m = DEPEND_RE.search(line)
            if not m:
                continue
            # A PR named before the verb is the subject of the line, as in
            # a stack list that each PR of the stack repeats.
            subject = [ref_key(r, pr["repo"]) for r in REF_RE.findall(line[:m.start()])]
            if subject and subject[0] != k:
                continue
            refs = list(REF_RE.finditer(m.group(2)))
            # The note ends after the last PR reference, not at a cut URL.
            note = (m.group(1) + m.group(2)[:refs[-1].end()]).strip() if refs else ""
            for ref in refs:
                target = ref_key(ref.groups(), pr["repo"])
                if target == k or target not in open_prs or frozenset((k, target)) in linked:
                    continue
                edges[(k, target)] = {"kind": "text", "note": note[:140]}
                linked.add(frozenset((k, target)))

    return [{"from": c, "to": p, **e} for (c, p), e in sorted(edges.items())]


# --- Which merged PR is in which branch or release ---------------------------

def have_commit(sha, repo):
    """Fetch a commit that no branch holds, such as the build of an old release."""
    if git("cat-file", "-e", f"{sha}^{{commit}}", check=False).returncode == 0:
        return True
    res = git("fetch", "--quiet", owner(repo), f"{sha}:refs/builds/{sha}", check=False)
    return res.returncode == 0


def version_of(label):
    m = TAG_RE.match(label)
    return (int(m[1]), int(m[2]), int(m[3]), 0 if m[4] else 1) if m else None


def columns(all_ref, manifest):
    """The branches, the releases in the update manifest, and older tags.

    A NixOS release (version 3) is built from a commit of mrosseel/PiFinder.
    The manifest has that commit. The tags of the first version 3 releases are
    on a different commit (fixed by brickbots#708), so they are not used.
    """
    releases = {}
    for channel in ("stable", "beta"):
        for e in ((manifest or {}).get("channels") or {}).get(channel) or []:
            v = version_of(e.get("label", ""))
            sha, repo = e.get("source_sha"), e.get("source_repo") or "mrosseel/PiFinder"
            if v and sha and e["label"] not in releases and have_commit(sha, repo):
                releases[e["label"]] = (v, e["label"], sha, repo)
    from_manifest = {v[0] for v, *_ in releases.values()}

    tags = []
    for name, sha in all_ref.items():
        if name.startswith("refs/tags/brickbots/"):
            tag = name.rsplit("/", 1)[1]
            v = version_of(tag)
            if v and v[0] not in from_manifest:
                tags.append((v, tag, sha, "brickbots/PiFinder"))
    tags.sort(reverse=True)
    shown = sorted(releases.values(), reverse=True)
    majors = sorted({t[0][0] for t in tags}, reverse=True)
    if not shown and majors:
        shown = [t for t in tags if t[0][0] == majors[0]]
        majors = majors[1:]
    if majors:
        shown += [t for t in tags if t[0][0] == majors[0]][:OLDER_MAJOR_TAGS]

    cols = []
    for repo, branch in BRANCHES:
        sha = all_ref.get(branch_ref(repo, branch))
        if sha:
            cols.append({"id": f"{owner(repo)}/{branch}", "label": branch, "kind": "branch",
                         "repo": repo, "sha": sha, "date": commit_date(sha)})
    for version, label, sha, repo in shown:
        cols.append({"id": label, "label": label, "kind": "release", "line": f"v{version[0]}",
                     "repo": repo, "sha": sha, "date": commit_date(sha)})
    return cols


def placement(cols, merged):
    """For each merged PR, the columns that hold it."""
    sets = {c["id"]: (reachable(c["sha"]), subjects(c["sha"])) for c in cols}
    where = {}
    for k, pr in merged.items():
        title_line = f"{pr['title']} (#{pr['number']})"
        hits = []
        for c in cols:
            commits, subs = sets[c["id"]]
            if (pr.get("merge_sha") in commits or pr["head_sha"] in commits
                    or title_line in subs):
                hits.append(c["id"])
        where[k] = hits
    return where


# --- Docs previews -----------------------------------------------------------
#
# For each open brickbots PR with the testable label, the script builds the
# Sphinx docs of the head commit and links them at $PRS_DOCS_DIR/<number>.
# conf.py and the Sphinx extensions are code of the PR author. Sphinx runs only
# in the Nix build sandbox (pifinder-docs.nix): no network, no server files,
# user nixbld. The script never runs Sphinx itself.
#
# 1. A separate bare repo (docs.git) gets the commit with its trees (depth 1)
#    and the blobs under docs/. The PR-data mirror keeps commits only.
# 2. The script writes the docs/ files to a temporary directory. It skips
#    symbolic links and submodules.
# 3. nix-build copies that directory into the store and runs sphinx-build.
#    The out-link in docs-roots/ keeps the result from the garbage collector.
# 4. $PRS_DOCS_DIR/<number> is a symbolic link to the result in /nix/store.
#
# docs.json keeps, for each PR, the commit of the built docs and the commit of
# a failed build. The script builds again for a new head commit, and for a
# failed head commit after DOCS_RETRY_SECONDS. A failed build keeps the old
# docs. A failed fetch from GitHub counts as no try.


class DocsError(Exception):
    pass


def docs_git(*args, input=None, check=True):
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1", GIT_TERMINAL_PROMPT="0")
    res = subprocess.run(
        ["git", "--git-dir", str(DOCS_GIT), *args],
        input=input, capture_output=True, env=env, timeout=DOCS_TIMEOUT, check=False,
    )
    if check and res.returncode != 0:
        raise DocsError(f"git {args[0]}: {res.stderr.decode(errors='replace').strip()[-300:]}")
    return res


def dir_bytes(path):
    return sum(f.stat().st_size for f in path.rglob("*") if f.is_file() and not f.is_symlink())


def docs_repo():
    """Make docs.git, or make it again when it is too big."""
    if (DOCS_GIT / "HEAD").exists() and dir_bytes(DOCS_GIT) > DOCS_GIT_MAX:
        log(f"{DOCS_GIT} is above {DOCS_GIT_MAX >> 20} MB. Starting it again.")
        shutil.rmtree(DOCS_GIT)
    if not (DOCS_GIT / "HEAD").exists():
        DOCS_GIT.mkdir(parents=True, exist_ok=True)
        docs_git("init", "--quiet", "--bare")
        docs_git("config", "remote.origin.url", f"https://github.com/{DOCS_REPO}.git")
        docs_git("config", "remote.origin.promisor", "true")
        docs_git("config", "remote.origin.partialclonefilter", "blob:none")


def docs_export(sha, dest):
    """Write the docs/ tree of a commit to dest. Returns the number of bytes."""
    if docs_git("cat-file", "-e", f"{sha}^{{commit}}", check=False).returncode != 0:
        docs_git(*DOCS_FETCH, "--depth=1", "origin", sha)

    files = []
    out = docs_git("ls-tree", "-r", "-z", "--full-tree", sha, "--", "docs").stdout
    for rec in out.split(b"\0"):
        if not rec:
            continue
        meta, raw = rec.split(b"\t", 1)
        mode, kind, oid = meta.decode().split()
        # Regular files only: no symbolic links, no submodules.
        if kind != "blob" or mode not in ("100644", "100755"):
            continue
        path = PurePosixPath(os.fsdecode(raw))
        if path.is_absolute() or any(p in ("", ".", "..", ".git") for p in path.parts):
            raise DocsError(f"bad path in the tree: {path}")
        files.append((oid, path))
    if not files:
        raise DocsError("the commit has no docs/")

    oids = "".join(f"{oid}\n" for oid, _ in files).encode()
    missing = [line.split()[0] for line in
               docs_git("cat-file", "--batch-check", input=oids).stdout.splitlines()
               if line.endswith(b" missing")]
    if missing:
        log(f"Fetching {len(missing)} docs files of {sha[:8]}.")
        docs_git(*DOCS_FETCH, "origin", "--stdin", input=b"\n".join(missing) + b"\n")
    total = 0
    for line in docs_git("cat-file", "--batch-check", input=oids).stdout.splitlines():
        parts = line.split()
        if parts[-1] == b"missing":
            raise DocsError(f"GitHub did not send {parts[0].decode()}")
        total += int(parts[-1])
    if total > DOCS_MAX_BYTES:
        raise DocsError(f"docs/ has {total >> 20} MB, the limit is {DOCS_MAX_BYTES >> 20} MB")

    # Stream the files: the docs are bigger than the memory limit allows.
    env = dict(os.environ, GIT_NO_LAZY_FETCH="1")
    proc = subprocess.Popen(["git", "--git-dir", str(DOCS_GIT), "cat-file", "--batch"],
                            stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
    try:
        proc.stdin.write(oids)
        proc.stdin.close()
        for oid, path in files:
            header = proc.stdout.readline().split()
            if not header or header[0].decode() != oid:
                raise DocsError(f"git cat-file gave {header} for {oid}")
            left = int(header[2])
            target = dest.joinpath(*path.parts)
            target.parent.mkdir(parents=True, exist_ok=True)
            with open(target, "wb") as f:
                while left:
                    chunk = proc.stdout.read(min(left, 1 << 20))
                    if not chunk:
                        raise DocsError("git cat-file stopped early")
                    f.write(chunk)
                    left -= len(chunk)
            proc.stdout.read(1)
    finally:
        proc.kill()
        proc.wait()
    return total


def docs_build(number, src):
    """Build the docs in src with pifinder-docs.nix. Returns the store path."""
    DOCS_ROOTS.mkdir(parents=True, exist_ok=True)
    args = [arg for name, value in DOCS_INPUTS.items() for arg in ("--argstr", name, value)]
    cmd = [
        "nix-build", DOCS_NIX, "--argstr", "src", str(src), *args,
        # nix-build changes the link only when the build succeeds.
        "--out-link", str(DOCS_ROOTS / str(number)),
        "--max-jobs", "1", "--cores", "2",
        "--option", "sandbox", "true",
        "--option", "timeout", str(DOCS_TIMEOUT),
        "--max-silent-time", str(DOCS_SILENT),
        "--quiet",
    ]
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=DOCS_TIMEOUT + 60,
                             check=False)
    except subprocess.TimeoutExpired:
        raise DocsError(f"no result after {DOCS_TIMEOUT + 60} s") from None
    if res.returncode != 0:
        # The last lines of the build log ("> ..."), else the last lines of nix.
        lines = [line.strip() for line in res.stderr.splitlines() if line.strip()]
        build_log = [line[1:].strip() for line in lines if line.startswith(">")]
        raise DocsError(" | ".join(build_log[-4:] or lines[-4:])[-300:]
                        or f"nix-build exit {res.returncode}")
    out = res.stdout.strip().splitlines()[-1]
    if not (Path(out) / "index.html").is_file():
        raise DocsError("the build has no index.html")
    return out


def docs_link(number, store_path):
    """Point $PRS_DOCS_DIR/<number> at the store path, atomically."""
    DOCS_DIR.mkdir(parents=True, exist_ok=True)
    tmp = DOCS_DIR / f".{number}.new"
    tmp.unlink(missing_ok=True)
    tmp.symlink_to(store_path)
    os.replace(tmp, DOCS_DIR / str(number))


def docs_remove(number):
    for path in (DOCS_DIR / str(number), DOCS_ROOTS / str(number)):
        if path.is_symlink() or path.is_file():
            path.unlink()
        elif path.is_dir():
            shutil.rmtree(path)


def docs_scope(open_prs):
    """The PRs that get docs: open brickbots PRs with the testable label."""
    return {pr["number"]: pr for pr in open_prs.values()
            if pr["repo"] == DOCS_REPO and DOCS_LABEL in pr.get("labels", [])}


def docs_field(entry):
    """The docs entry of a PR in prs.json."""
    field = {}
    if entry.get("sha"):
        field.update(url=entry["url"], sha=entry["sha"], at=entry["at"])
    if entry.get("failed_sha"):
        field.update(failed_sha=entry["failed_sha"], failed_at=entry["failed_at"],
                     error=entry["error"])
    return field


def docs_load():
    try:
        return json.loads(DOCS_STATE.read_text())
    except (OSError, ValueError):
        return {}


def docs_update(scope, state):
    """Delete the docs of PRs out of scope and build the docs of new heads.

    Returns True when docs.json changed.
    """
    changed = False
    for n in list(state):
        if int(n) not in scope:
            log(f"Deleting the docs of PR {n}: it is closed or not testable.")
            docs_remove(n)
            del state[n]
            changed = True
    # Links that docs.json does not know, for example after a crash.
    for folder in (DOCS_DIR, DOCS_ROOTS):
        if not folder.is_dir():
            continue
        for path in folder.iterdir():
            if path.name in state:
                continue
            log(f"Deleting {path}: docs.json does not know it.")
            if path.is_dir() and not path.is_symlink():
                shutil.rmtree(path)
            else:
                path.unlink()
    if changed:
        write_json(DOCS_STATE, state)

    def needs_build(n, pr):
        entry = state.get(str(n), {})
        if pr["head_sha"] == entry.get("sha"):
            return False
        if pr["head_sha"] == entry.get("failed_sha"):
            failed = dt.datetime.fromisoformat(entry["failed_at"]).timestamp()
            return time.time() - failed > DOCS_RETRY_SECONDS
        return True

    todo = [pr for n, pr in sorted(scope.items(), key=lambda kv: kv[1]["updated_at"], reverse=True)
            if needs_build(n, pr)]
    if not todo:
        log(f"Docs: {len(scope)} PRs, none to build.")
        return changed
    log(f"Docs to build: {len(todo)}. This run builds at most {DOCS_MAX_BUILDS}.")
    try:
        docs_repo()
    except (DocsError, OSError, subprocess.TimeoutExpired) as err:
        log(f"Docs repo failed: {err}")
        return changed

    for pr in todo[:DOCS_MAX_BUILDS]:
        n, sha = pr["number"], pr["head_sha"]
        entry = state.setdefault(str(n), {})
        start = time.monotonic()
        with tempfile.TemporaryDirectory(dir=STATE, prefix="docs-src-") as tmp:
            try:
                size = docs_export(sha, Path(tmp))
            except (DocsError, OSError, subprocess.TimeoutExpired) as err:
                # Most often GitHub. The next run tries again.
                log(f"Docs of PR {n} ({sha[:8]}): fetch failed: {err}")
                if not entry:
                    del state[str(n)]
                continue
            try:
                store = docs_build(n, Path(tmp))
            except DocsError as err:
                log(f"Docs of PR {n} ({sha[:8]}): build failed: {err}")
                entry.update(failed_sha=sha, failed_at=now(), error=str(err)[-300:])
            else:
                docs_link(n, store)
                for k in ("failed_sha", "failed_at", "error"):
                    entry.pop(k, None)
                entry.update(sha=sha, at=now(), url=DOCS_URL.format(n), store=store)
                log(f"Docs of PR {n} ({sha[:8]}): built from {size >> 20} MB "
                    f"in {time.monotonic() - start:.0f} s: {store}")
        write_json(DOCS_STATE, state)
        changed = True
    return changed


def now():
    return dt.datetime.now(dt.UTC).isoformat(timespec="seconds")


# --- Output ------------------------------------------------------------------

# --- PRs that are already merged by another route --------------------------

# A shorter commit subject, such as "fix" or "wip", proves nothing.
MIN_SUBJECT = 12


def branch_messages(all_ref):
    """Each line of each commit message on the main branches.

    A squash merge puts the subjects of the PR commits in its message body,
    often as a "* subject" list.
    """
    out = {}
    for repo, branch in BRANCHES:
        ref = branch_ref(repo, branch)
        if ref not in all_ref:
            continue
        lines = set()
        for line in git("log", "--format=%B", ref).stdout.splitlines():
            line = line.strip().lstrip("*-").strip()
            if len(line) >= MIN_SUBJECT:
                lines.add(line)
        out[(repo, branch)] = lines
    return out


def merged_in(pr, base, head, all_ref, messages):
    """The main branches that already hold the work of an open PR.

    "commit": the branch holds the head commit. "messages": the branch has
    the subject of each commit of the PR, after a squash or a cherry-pick.
    The head branch of the PR itself does not count.
    """
    subjects = None
    if base in all_ref and head in all_ref:
        subjects = [
            s.strip() for s in git("log", "--no-merges", "--format=%s", f"{base}..{head}").stdout.splitlines()
            if len(s.strip()) >= MIN_SUBJECT
        ]
    found = []
    for (repo, branch), lines in messages.items():
        if (pr.get("head_repo"), pr["head_ref"]) == (repo, branch):
            continue
        name = f"{owner(repo)}:{branch}"
        if git("merge-base", "--is-ancestor", pr["head_sha"], branch_ref(repo, branch),
               check=False).returncode == 0:
            found.append({"branch": name, "how": "commit"})
        elif subjects and all(s in lines for s in subjects):
            found.append({"branch": name, "how": "messages", "commits": len(subjects)})
    return found


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp-")
    with os.fdopen(fd, "w") as f:
        json.dump(data, f, separators=(",", ":"))
    os.chmod(tmp, 0o644)
    os.replace(tmp, path)


def main():
    STATE.mkdir(parents=True, exist_ok=True)
    mirror_update()
    all_ref = refs()

    api = Api()
    prs = {}
    for repo in REPOS:
        for n, pr in load_pulls(api, repo).items():
            prs[key(repo, n)] = {"repo": repo, **pr}

    open_prs = {k: pr for k, pr in prs.items() if pr["state"] == "open"}
    messages = branch_messages(all_ref)
    for pr in open_prs.values():
        base = branch_ref(pr["repo"], pr["base"])
        head = pr_ref(pr["repo"], pr["number"])
        if base in all_ref and head in all_ref:
            pr["ahead"] = count(f"{base}..{head}")
            pr["behind"] = count(f"{head}..{base}")
            # Where the PR branched off its base branch.
            res = git("merge-base", base, head, check=False)
            fork = res.stdout.strip()
            if res.returncode == 0 and fork:
                pr["fork_sha"] = fork
                pr["fork_at"] = commit_date(fork)
        pr["merged_in"] = merged_in(pr, base, head, all_ref, messages)

    edges = dependencies(open_prs, all_ref)

    # The build of the newest commit of each brickbots PR, and the commit date.
    runs = load_runs(api)
    for pr in open_prs.values():
        if pr["repo"] != "brickbots/PiFinder":
            continue
        if pr["head_sha"] in runs:
            pr["ci"] = runs[pr["head_sha"]]
        res = git("log", "-1", "--format=%cI", pr["head_sha"], check=False)
        if res.returncode == 0:
            pr["head_at"] = res.stdout.strip()

    manifest = load_manifest()
    cols = columns(all_ref, manifest)
    oldest = min((c["date"] for c in cols if c["kind"] == "release"), default="")
    merged = {k: pr for k, pr in prs.items()
              if pr["state"] == "merged" and (pr["merged_at"] or "") >= oldest[:10]}
    where = placement(cols, merged)
    ids = [c["id"] for c in cols]
    # A PR that every column holds tells the reader nothing.
    rows = {k: hits for k, hits in where.items() if hits and len(hits) < len(ids)}

    # PR builds in the manifest whose PR is closed.
    built = set()
    for entries in ((manifest or {}).get("channels") or {}).values():
        for e in entries:
            if e.get("kind") == "pr" and e.get("number"):
                built.add(key("brickbots/PiFinder", e["number"]))

    keep = set(open_prs) | set(rows) | (built & set(prs))
    out_prs = {}
    for k in sorted(keep):
        pr = dict(prs[k])
        body = pr.pop("body", None)
        if pr["state"] == "open" and body:
            pr["body"] = body[:BODY_CHARS] + ("…" if len(body) > BODY_CHARS else "")
        out_prs[k] = pr

    scope = docs_scope(open_prs) if DOCS_NIX else {}
    docs = docs_load() if DOCS_NIX else {}

    def write_out():
        for n in scope:
            field = docs_field(docs.get(str(n), {}))
            if field:
                out_prs[key(DOCS_REPO, n)]["docs"] = field
            else:
                out_prs[key(DOCS_REPO, n)].pop("docs", None)
        write_json(OUT, {
            "schema": 1,
            "generated_at": now(),
            "api_requests": api.requests,
            "api_errors": api.errors,
            "prs": out_prs,
            "edges": edges,
            "columns": cols,
            "placement": rows,
        })

    # The PR data first: the docs builds can take minutes.
    write_out()
    log(f"Wrote {OUT}: {len(open_prs)} open PRs, {len(edges)} edges, "
        f"{len(rows)} release rows, {api.requests} API requests.")
    if DOCS_NIX and docs_update(scope, docs):
        write_out()
        log(f"Wrote {OUT} again with the docs state of {len(docs)} PRs.")


if __name__ == "__main__":
    main()

"""Pinned Git oracle and CLI acceptance for the saved module investigation."""

import json
import os
import subprocess
import sys
from pathlib import Path

EXE = Path(sys.argv[1]).resolve()
SCRATCH = Path(sys.argv[2]).resolve()
REPO = SCRATCH / "module-pinned"
GENERATOR = Path(__file__).resolve().parent / "fixtures" / "module-repo.sh"
ENV = {
    **os.environ, "HOME": str(SCRATCH / "home"),
    "XDG_CONFIG_HOME": str(SCRATCH / "home" / "config"),
    "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
    "LC_ALL": "C", "GIT_AUTHOR_NAME": "Fixture", "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "Fixture", "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
    "GIT_AUTHOR_DATE": "2024-01-07T00:00:00Z", "GIT_COMMITTER_DATE": "2024-01-07T00:00:00Z",
}
ENV.pop("GIT_HOTSPOTS_LIMIT", None)
ENV.pop("GIT_HOTSPOTS_EXCLUDE_PREFIX", None)
INITIAL = "b77d466292728acf75bb36f895cf3bd2bf4c17f9"
SHARED = "acfd3782bdc850e4e7d3faf85c98e6f0cfb14713"
MOVE = "7f693b5e4392d653e214d6ed0eb50cc736d58725"
LATER = "0f87f9dc57e13a4470da0eee5bc646f9c5dc3a57"
LITERAL = "a8d667e1006001930ab8b7033ac8f33713ccaeb9"
SWING = "fe5e9425995cad3566ed7fff9d93a29dae9bee33"


def command(*args, cwd=None):
    return subprocess.run(args, cwd=cwd, env=ENV, capture_output=True, check=True).stdout


def git(*args, repo=REPO):
    return command("git", "-C", repo, *args)


def invoke(*args, repo=REPO, status=0, error=None, exe=EXE):
    # Every CLI call starts a fresh process, outside the selected repository.
    proc = subprocess.run([exe, "--repo", repo, *args], cwd=SCRATCH, env=ENV, capture_output=True, check=False)
    assert proc.returncode == status, (args, proc.returncode, proc.stderr)
    if status:
        assert not proc.stdout and error.encode() in proc.stderr, (args, proc.stderr)
    else:
        assert not proc.stderr, proc.stderr
    return proc.stdout


def report(*args, repo=REPO):
    return json.loads(invoke(*args, "--format", "json", repo=repo))


def git_events(commit, repo=REPO):
    fields = iter(git("show", "--format=", "--numstat", "--find-renames=40%", "-z", commit, repo=repo).decode().split("\0"))
    for record in fields:
        if not record:
            break
        adds, dels, path = record.split("\t", 2)
        if path:
            yield path, int(adds), int(dels)
        else:
            yield next(fields), 0, int(dels)
            yield next(fields), int(adds), 0


def assert_counts(counts, hits):
    assert counts["commit_count"] == len(hits), (counts, hits)
    assert counts["additions"] == sum(a for a, _ in hits.values()), counts
    assert counts["deletions"] == sum(d for _, d in hits.values()), counts
    assert counts["binary_count"] == 0, counts
    assert counts["evidence"] == [
        {"commit": commit, "additions": a, "deletions": d, "binary_count": 0}
        for commit, (a, d) in list(hits.items())[:3]
    ], counts


def oracle(commits, repo=REPO):
    modules = {name: {} for name in ("Zeta", "Alpha", "Beta", "unmapped")}
    paths = {}
    for commit in commits:
        for path, a, d in git_events(commit, repo):
            group = {"a": "Zeta", "lib": "Zeta", "b": "Alpha", "c": "Beta"}.get(path.split("/")[0], "unmapped")
            ma, md = modules[group].get(commit, (0, 0))
            modules[group][commit] = ma + a, md + d
            pa, pd = paths.setdefault(path, {}).get(commit, (0, 0))
            paths[path][commit] = pa + a, pd + d
    return modules, paths


def drill(repo, *scope):
    # A client uses the documented schema, links, and structured history flags.
    listing = report("--modules", "--limit", "1", *scope, repo=repo)
    assert listing["schema_version"] == "1" and listing["mode"] == "modules"
    assert "dirty_worktree" not in listing["history"]
    if not listing["rows"]:
        return listing, None, None, None
    module = listing["rows"][0]["name"]
    detail = report("--module", module, "--limit", "1", *scope, repo=repo)
    assert detail["schema_version"] == "1" and detail["mode"] == "module" and detail["module"] == module
    assert detail["history"] == listing["history"] and detail["scope"] == listing["scope"]
    historical = detail["rows"][0]["name"]
    link = detail["rows"][0]["inspect_path"]
    inspected = report("--inspect", link, *scope, repo=repo) if link is not None else None
    if inspected is not None:
        assert inspected["schema_version"] == "2"
        assert inspected["analysis"]["history"]["dirty_worktree"] is None
    return listing, detail, historical, inspected


def check_human(out, args, repo=REPO):
    human = invoke(*args, repo=repo).decode()
    scope = out["scope"]
    hist = out["history"]
    assert f'Integration branch: {json.dumps(hist["integration_branch"])}; pin {hist["head"]}' in human
    assert f'Scope: {scope["selected_scope"]}; range {hist["range"] or "all reachable"}; {hist["commit_count"]} observed commits; no auto-fetch' in human
    for kind in ("include", "exclude"):
        assert f'{kind.title()} prefixes: {json.dumps(scope[kind + "_prefixes"])}' in human
    assert f'Showing {len(out["rows"])} of {out["total_rows"]} (limit {out["limit"]})' in human
    for idx, row in enumerate(out["rows"], 1):
        heading = f'{idx}. {json.dumps(row["name"])}'
        if row["directories"] is not None:
            heading += f' {json.dumps(row["directories"])}'
        link = row["inspect_path"]
        if out["mode"] == "module":
            assert f'Inspect path: {json.dumps(link) if link else "unavailable in the selected history/scope"}' in human
        assert_counts_rendered(human, heading, row["counts"])
    assert_counts_rendered(human, "Unmapped (not ranked)", out["unmapped"])
    for caveat in out["caveats"]:
        assert f"Caveat: {caveat}" in human
    return human


def assert_counts_rendered(human, heading, counts):
    text = f'{heading}: {counts["commit_count"]} commits, +{counts["additions"]}/-{counts["deletions"]}, {counts["binary_count"]} binary endpoints\n'
    for event in counts["evidence"]:
        text += f'   {event["commit"]} +{event["additions"]}/-{event["deletions"]} ({event["binary_count"]} binary endpoints)\n'
    assert text in human, text


command("sh", GENERATOR, REPO)
commits = git("rev-list", "HEAD").decode().splitlines()
assert commits == [SWING, LITERAL, LATER, MOVE, SHARED, INITIAL]
assert list(git_events(SHARED)) == [("a/story.txt", 1, 0), ("b/work.txt", 1, 0), ("c/peer.txt", 1, 0), ("lib/helper.txt", 1, 0)]
assert list(git_events(MOVE)) == [("a/story.txt", 0, 2), ("b/story.txt", 3, 0), ("c/peer.txt", 1, 0)]
assert list(git_events(LITERAL)) == [("a/literal => arrow.txt", 1, 0)]
# Isolate a root-only history without a shallow boundary or changing the oracle repo.
root_only = SCRATCH / "module-root-only"
command("git", "clone", "--quiet", "--no-hardlinks", REPO, root_only)
git("switch", "--quiet", "-c", "fixture-root", INITIAL, repo=root_only)
git("config", "--local", "git-hotspots.integrationBranch", "fixture-root", repo=root_only)
assert git("rev-list", "HEAD", repo=root_only).decode().splitlines() == [INITIAL]
root_bulk = report("--modules", repo=root_only)
root_detail = report("--module", "Zeta", repo=root_only)
root_modules, root_paths = oracle([INITIAL], root_only)
assert_counts(next(row for row in root_bulk["rows"] if row["name"] == "Zeta")["counts"], root_modules["Zeta"])
assert root_detail["history"] == root_bulk["history"]
assert {row["name"] for row in root_detail["rows"]} == {"a/story.txt", "lib/helper.txt"}
for row in root_detail["rows"]:
    assert_counts(row["counts"], root_paths[row["name"]])
    assert row["inspect_path"] == row["name"]
git("config", "log.showRoot", "false", repo=root_only)
assert report("--modules", repo=root_only) == root_bulk
for row in root_detail["rows"]:
    row["inspect_path"] = None
assert report("--module", "Zeta", repo=root_only) == root_detail
assert report(repo=root_only)["results"] == []
invoke("--inspect", "a/story.txt", repo=root_only, status=1, error="no matching Git-history evidence")

modules, paths = oracle(commits)
listing = report("--modules")
assert report("--modules", repo=REPO / "lib") == listing
assert invoke("--modules", "--format", "json") == invoke("--modules", "--format", "json")
assert listing["history"]["head"] == SWING and listing["history"]["commit_count"] == 6
assert listing["history"]["integration_branch"] == "main"
assert [(r["name"], r["counts"]["commit_count"]) for r in listing["rows"]] == [("Zeta", 5), ("Alpha", 4), ("Beta", 4)]
check_human(listing, ["--modules"])
assert_counts(listing["unmapped"], modules["unmapped"])
for row in listing["rows"]:
    name = row["name"]
    assert_counts(row["counts"], modules[name])
    detail = report("--module", name)
    check_human(detail, ["--module", name])
    prefix = tuple(d + "/" for d in row["directories"])
    assert {f["name"] for f in detail["rows"]} == {p for p in paths if p.startswith(prefix)}
    for file in detail["rows"]:
        assert_counts(file["counts"], paths[file["name"]])
    for key in ("additions", "deletions"):
        assert sum(f["counts"][key] for f in detail["rows"]) == row["counts"][key]
    assert_counts(detail["unmapped"], modules["unmapped"])
assert sum(r["counts"]["additions"] for r in listing["rows"]) + listing["unmapped"]["additions"] == 47
assert sum(r["counts"]["deletions"] for r in listing["rows"]) + listing["unmapped"]["deletions"] == 2

assert report("--modules", "--limit", "1", "--exclude-prefix", "lib/swing.txt")["rows"][0]["name"] == "Alpha"
limited, detail, historical, inspected = drill(REPO)
assert limited["limit"] == 1 and limited["total_rows"] == 3
assert detail["limit"] == 1 and detail["total_rows"] == 4 and historical == "a/story.txt"
assert detail["rows"][0]["inspect_path"] == "b/story.txt"
assert_counts(detail["rows"][0]["counts"], {MOVE: (0, 2), SHARED: (1, 0), INITIAL: (30, 0)})
assert_counts(report("--module", "Alpha")["rows"][0]["counts"], {LATER: (1, 0), MOVE: (3, 0)})
assert inspected["analysis"]["history"]["head"] == SWING
file = inspected["results"][0]
assert file["path"] == "b/story.txt" and "a/story.txt" in file["lineage"]["aliases"]
assert (file["change_count"], file["additions"], file["deletions"]) == (4, 35, 2)
assert report("--inspect", historical)["results"][0] == file
check_human(limited, ["--modules", "--limit", "1"])
assert "whole observed history" in check_human(detail, ["--module", "Zeta", "--limit", "1"])
assert "b/story.txt" in invoke("--inspect", "b/story.txt").decode()
literal = next(row for row in report("--module", "Zeta")["rows"] if row["name"] == "a/literal => arrow.txt")
assert literal["inspect_path"] == literal["name"]
assert report("--inspect", literal["inspect_path"])["results"][0]["path"] == literal["name"]
scoped_args = ("--since", INITIAL, "--scope", "all", "--include-prefix", "a/")
scoped = report("--module", "Zeta", *scoped_args)
assert scoped["history"]["range"] == INITIAL + ".." + SWING and scoped["history"]["commit_count"] == 5
assert scoped["rows"][0]["inspect_path"] is None  # Rename crosses active scope.
assert_counts(scoped["rows"][0]["counts"], {MOVE: (0, 2), SHARED: (1, 0)})
check_human(scoped, ["--module", "Zeta", *scoped_args])

settings = REPO / ".git-hotspots.json"
original = settings.read_bytes()
with_mapping = invoke("--format", "json")
file_report = json.loads(with_mapping)
assert file_report["schema_version"] == "2" and file_report["analysis"]["history"]["dirty_worktree"] is None
settings.unlink()
assert invoke("--format", "json") == with_mapping
assert report("--modules") == listing
settings.write_bytes(original)
if baseline := os.environ.get("MODULE_BASELINE_EXE"):
    # Compare the shared evidence contract on the root-only fixture, before
    # the literal-arrow case that the legacy text parser misclassified.
    git("config", "--unset", "log.showRoot", repo=root_only)
    previous = json.loads(invoke("--format", "json", repo=root_only, exe=Path(baseline).resolve()))
    current = report(repo=root_only)
    # Validate each version before comparing their common file evidence.
    if previous["schema_version"] == "1":
        assert previous["analysis"]["history"].pop("dirty_worktree") is False
        assert current["analysis"]["history"].pop("dirty_worktree") is None
        del previous["schema_version"], current["schema_version"]
    if "integration_branch" not in previous["analysis"]["history"]:
        del current["analysis"]["history"]["integration_branch"]
    assert previous == current

# Advance a separate integration ref for settings mutations, preserving the
# original oracle history for the later shallow and lineage checks.
variants = SCRATCH / "module-settings-variants"
command("git", "clone", "--quiet", "--no-hardlinks", REPO, variants)
settings = variants / settings.name


def commit_mapping():
    git("add", "--", settings.name, repo=variants)
    git("commit", "-qm", "change pinned mapping", repo=variants)


settings.unlink()
commit_mapping()
invoke("--modules", "--format", "json", repo=variants, status=1, error="commit modules to .config/git-hotspots.json")
settings.write_text('{"Renamed":["b","lib"],"Dormant":["no-history"]}')
commit_mapping()
assert report("--modules", repo=variants)["rows"][0]["name"] == "Renamed"
assert report("--modules", repo=variants)["rows"][0]["counts"]["commit_count"] == 5
assert report("--module", "Dormant", repo=variants)["total_rows"] == 0
assert report("--modules", "--since", "HEAD", repo=variants)["history"]["commit_count"] == 0
assert "No observed activity" in invoke("--module", "Dormant", repo=variants).decode()
invoke("--module", "Zeta", "--format", "json", repo=variants, status=1, error="module name not in")
for invalid in ('[]', '{"X":[]}', '{"X":["../a"]}', '{"X":["a"],"X":["b"]}'):
    settings.write_text(invalid)
    commit_mapping()
    invoke("--modules", "--format", "json", repo=variants, status=1, error="invalid .git-hotspots.json")
for overlap in ('{"X":["a"],"Y":["a/nested"]}', '{"X":["a","a/"]}'):
    settings.write_text(overlap)
    commit_mapping()
    invoke("--modules", "--format", "json", repo=variants, status=1, error="overlapping directories")
assert report(repo=variants)["results"]  # Bad legacy mapping only affects the module routes.
assert invoke("--format", "json") == with_mapping
settings.write_text("{}")
commit_mapping()
assert report("--modules", repo=variants)["total_rows"] == 0
invoke("--module", status=2, error="requires a saved module name")
invoke("--modules", "--inspect", "a/story.txt", status=2, error="use either --modules")
invoke("--modules", "--format", "markdown", status=2, error="use either --modules")

shallow = SCRATCH / "module-shallow"
command("git", "-c", "protocol.file.allow=always", "clone", "--quiet", "--depth=2", REPO.as_uri(), shallow)
short, short_detail, short_path, short_inspect = drill(shallow)
assert git("rev-parse", "--is-shallow-repository", repo=shallow) == b"true\n"
assert short["history"]["is_shallow"] and not short["history"]["auto_fetch"]
shallow_commits = git("rev-list", "HEAD", repo=shallow).decode().splitlines()
assert short["history"]["commit_count"] == len(shallow_commits) == 2
short_modules, short_paths = oracle(shallow_commits, shallow)
assert_counts(short["rows"][0]["counts"], short_modules["Zeta"])
assert short_detail["history"]["is_shallow"] and short_path == "a/literal => arrow.txt"
assert short_inspect["results"][0]["path"] == short_path
assert_counts(short_detail["rows"][0]["counts"], short_paths[short_path])
assert "earlier commits could not be observed" in check_human(short, ["--modules", "--limit", "1"], shallow)
assert "earlier commits could not be observed" in check_human(short_detail, ["--module", "Zeta", "--limit", "1"], shallow)
_, linked_detail, _, linked_file = drill(shallow, "--include-prefix", "lib/")
assert linked_detail["history"]["is_shallow"] and linked_file["analysis"]["history"]["is_shallow"]

# Reusing the old name must not offer a link to the old or the new occupant.
(REPO / "a" / "story.txt").write_text("new occupant\n")
git("add", "a/story.txt")
git("commit", "-qm", "reuse historical path")
for module, path in (("Zeta", "a/story.txt"), ("Alpha", "b/story.txt")):
    row = next(r for r in report("--module", module)["rows"] if r["name"] == path)
    assert row["inspect_path"] is None, row

# Adjacent commits without diff rows still count towards the history scope.
for title in ("first empty commit", "second empty commit"):
    git("commit", "--allow-empty", "-qm", title)
assert report("--modules")["history"]["commit_count"] == 9
assert report("--module", "Zeta")["history"]["commit_count"] == 9

# Binary endpoints are counted without inventing line deltas; tab paths use
# the existing inspect escape rather than an argument that the CLI rejects.
(REPO / "a" / "binary.dat").write_bytes(b"\0\xff")
(REPO / "a" / "tab\tfile.txt").write_text("tab path\n")
git("add", "a")
git("commit", "-qm", "binary and tabbed paths")
edge = report("--module", "Zeta")
binary = next(row for row in edge["rows"] if row["name"] == "a/binary.dat")
assert binary["counts"]["binary_count"] == 1
assert binary["counts"]["evidence"] == [{
    "commit": edge["history"]["head"], "additions": None, "deletions": None, "binary_count": 1,
}]
tabbed = next(row for row in edge["rows"] if row["name"] == "a/tab\tfile.txt")
assert tabbed["inspect_path"] == r"a/tab\tfile.txt"
assert report("--inspect", tabbed["inspect_path"])["results"][0]["path"] == tabbed["name"]

# Git recognises several configuration forms, including a valueless boolean.
def assert_partial(expected):
    assert report()["analysis"]["history"]["is_partial"] is expected
    assert report("--modules")["history"]["is_partial"] is expected


git("config", "remote.other.promisor", "off")
for value in ("YeS", "1", "ON", "-2", "no", "0", ""):
    git("config", "remote.fixture.promisor", value)
    assert_partial(value in ("YeS", "1", "ON", "-2"))
git("config", "--unset", "remote.fixture.promisor")
with (REPO / ".git" / "config").open("a") as config:
    config.write('[remote "fixture"]\n\tpromisor\n')
git("config", "--add", "remote.fixture.promisor", "false")
assert_partial(True)
git("config", "--add", "remote.other.promisor", "invalid")
for route in ((), ("--modules",)):
    invoke(*route, "--format", "json", status=1, error="error:")
git("config", "--unset-all", "remote.other.promisor")
git("config", "--unset-all", "remote.fixture.promisor")
for key, value in (("extensions.partialClone", "fixture"), ("remote.fixture.partialCloneFilter", "blob:none")):
    git("config", key, value)
    assert_partial(True)
    git("config", "--unset", key)
with (REPO / ".git" / "config").open("a") as config:
    config.write('[remote "fixture"]\n\tpartialclonefilter\n')
invoke("--modules", "--format", "json", status=1, error="error:")
git("config", "--unset", "remote.fixture.partialclonefilter")
# Git ignores slash-prefixed remote names, including the extension's remote.
git("config", "extensions.partialClone", "/ignored")
git("config", "remote./ignored.partialCloneFilter", "blob:none")
git("config", "remote./ignored.promisor", "true")
assert_partial(False)
git("config", "remote.group/fixture.promisor", "yes")
assert_partial(True)
git("config", "remote./ignored.promisor", "invalid")
invoke("--format", "json", status=1, error="error:")
for key in ("remote./ignored.promisor", "remote./ignored.partialCloneFilter",
            "remote.group/fixture.promisor", "extensions.partialClone"):
    git("config", "--unset", key)
# Git reads repository format extensions from the common config itself.
extension_file = SCRATCH / "included-extension"
git("config", "--file", str(extension_file), "extensions.partialClone", "fixture")
git("config", "include.path", str(extension_file))
assert_partial(False)
git("config", "--unset", "include.path")

# A promisor with missing local evidence must fail without launching a fetch.
# Its URL is a nonexistent local path, so even a regression cannot go remote.
git("config", "remote.fixture.promisor", "true")
git("config", "remote.fixture.url", str(SCRATCH / "nonexistent-promisor"))
assert report("--modules")["history"]["is_partial"]
blob = git("rev-parse", "HEAD:b/story.txt").decode().strip()
(REPO / ".git" / "objects" / blob[:2] / blob[2:]).unlink()
trace = SCRATCH / "module-git.trace"
ENV["GIT_TRACE"] = str(trace)
try:
    invoke("--modules", "--format", "json", status=1, error="missing objects were not fetched")
finally:
    del ENV["GIT_TRACE"]
assert "git fetch" not in trace.read_text()

print("module investigation: pinned Git, saved mapping, drill-down, scope, incomplete history and file equivalence passed")

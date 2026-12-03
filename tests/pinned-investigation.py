"""Black-box cross-worktree acceptance. Usage: python3 tests/pinned-investigation.py EXE.

--oracle-self-test exercises only the synthetic repository and native Git.
Blob IDs, counts and last-touch commits are checked against native Git.
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SOURCE = b"def alpha():\n    return 1\n\ndef beta():\n    return alpha()\n\nbeta()\n"
NEXT_SOURCE = SOURCE.replace(b"return 1", b"return 42")


class Fixture:
    def __init__(self, root, exe):
        self.root, self.exe = root, exe
        self.main, self.topic, self.detached = (root / x for x in ("main", "topic", "detached"))
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "XDG_"))}
        for key in ("GIT_HOTSPOTS_LIMIT", "GIT_HOTSPOTS_EXCLUDE_PREFIX"):
            self.env.pop(key, None)
        self.env.update(HOME=str(root / "home"), XDG_CONFIG_HOME=str(root / "home/config"),
                        GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, LC_ALL="C",
                        GIT_AUTHOR_NAME="Fixture", GIT_COMMITTER_NAME="Fixture",
                        GIT_AUTHOR_EMAIL="fixture@example.invalid", GIT_COMMITTER_EMAIL="fixture@example.invalid",
                        GIT_AUTHOR_DATE="2024-01-01T00:00:00Z", GIT_COMMITTER_DATE="2024-01-01T00:00:00Z")
        (root / "home/config/git-hotspots").mkdir(parents=True)
        (root / "home/config/git-hotspots/config.json").write_text('{"limit": 7}')

    def run(self, args, cwd=None, ok=True):
        p = subprocess.run([str(x) for x in args], cwd=cwd or self.root, env=self.env,
                           capture_output=True, timeout=30, check=False)
        if ok:
            assert p.returncode == 0, (args, p.returncode, p.stderr.decode(errors="replace"))
        return p

    def git(self, *args, repo=None):
        return self.run(["git", "-C", repo or self.main, *args]).stdout.decode().strip()

    def put(self, repo, name, content):
        path = repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content if isinstance(content, bytes) else content.encode())

    def commit(self, message, repo=None):
        self.git("add", "-A", repo=repo)
        self.git("commit", "-qm", message, repo=repo)
        return self.git("rev-parse", "HEAD", repo=repo)

    def create(self):
        self.main.mkdir()
        self.git("-c", "init.templateDir=", "init", "-q", "--object-format=sha1", "-b", "main")
        self.put(self.main, ".config/git-hotspots.json", '{"limit": 3, "modules": {"Core": ["src"]}}')
        self.put(self.main, ".git-hotspots.json", '{"Wrong": ["decoy"]}')
        self.put(self.main, ".gitattributes", "*.py text\n")
        self.put(self.main, "src/old.py", SOURCE)
        self.put(self.main, "src/delete.py", "integration file\n")
        first = self.commit("initial")
        self.git("mv", "src/old.py", "src/app.py")
        self.put(self.main, "src/other.py", "x = 1\n")
        pin = self.commit("rename and add")
        self.git("config", "--local", "git-hotspots.integrationBranch", "main")
        self.git("worktree", "add", "-q", "-b", "topic", self.topic, first)
        self.git("worktree", "add", "-q", "--detach", self.detached, first)
        (self.topic / "decoy").mkdir()
        self.git("mv", "src/old.py", "decoy/renamed.py", repo=self.topic)
        self.git("rm", "-q", "src/delete.py", repo=self.topic)
        self.put(self.topic, ".config/git-hotspots.json", '{"modules": {"Topic": ["decoy"]}}')
        self.put(self.topic, ".git-hotspots.json", '{"Wrong": ["decoy"]}')
        self.put(self.topic, ".gitattributes", "*.py binary\n")
        self.put(self.topic, "decoy/topic.py", "topic_only = True\n")
        self.commit("topic divergence", self.topic)
        self.put(self.topic, "src/app.py", "def decoy():\n    pass\n")
        self.git("add", "src/app.py", repo=self.topic)
        self.put(self.topic, "src/app.py", "unstaged = 'not pinned'\n")
        self.put(self.detached, ".config/git-hotspots.json", "{broken")
        (self.detached / "src/old.py").unlink()
        (self.detached / "src/old.py").symlink_to(self.root / "outside")
        self.put(self.root, "outside", "outside sentinel\n")
        return first, pin

    def cli(self, repo, *args):
        p = self.run([self.exe, "--repo", repo, *args])
        assert not p.stderr, p.stderr
        assert os.fsencode(self.root) not in p.stdout
        return p.stdout

    def report(self, repo, *args):
        report = json.loads(self.cli(repo, *args, "--format", "json"))
        if "--modules" in args or "--module" in args:
            assert report["schema_version"] == "1" and report["mode"] in {"modules", "module"}
            assert "dirty_worktree" not in report["history"]
        else:
            assert report["schema_version"] == "2" and report["analysis"]["history"]["dirty_worktree"] is None
        return report


def git_oracle(f, first, pin):
    assert f.git("rev-parse", "refs/heads/main") == pin
    assert f.git("rev-list", "main").splitlines() == [pin, first]
    assert f.run(["git", "-C", f.main, "show", f"{pin}:src/app.py"]).stdout == SOURCE
    assert int(f.git("cat-file", "-s", f"{pin}:src/app.py")) == len(SOURCE)
    assert f.git("diff-tree", "--no-commit-id", "--root", "-r", "--name-status", "-M40%", pin).splitlines() == [
        "R100\tsrc/old.py\tsrc/app.py", "A\tsrc/other.py"]
    assert f.git("rev-parse", "HEAD", repo=f.topic) != pin
    assert f.git("status", "--porcelain", repo=f.topic)
    assert f.git("show", f"{pin}:.config/git-hotspots.json").find('"Core"') >= 0
    return f.git("rev-parse", f"{pin}:src/app.py")


def check_provenance(report, pin, blob):
    evidence = report["symbols"]["provider"]
    identity = f"commit:{pin}:blob:{blob}:path:src/app.py"
    assert evidence["provenance"]["input"] == identity, evidence
    return identity


def capture(f, repo, pin, blob):
    listing = f.report(repo, "--modules", "--limit", "1")
    assert listing["history"]["head"] == pin and listing["history"]["integration_branch"] == "main"
    assert listing["limit"] == 1 and listing["rows"][0]["name"] == "Core"
    detail = f.report(repo, "--module", listing["rows"][0]["name"], "--limit", "1")
    assert detail["history"] == listing["history"] and detail["scope"] == listing["scope"]
    assert detail["limit"] == 1 and detail["total_rows"] >= 2
    row = detail["rows"][0]
    assert row["name"] == "src/old.py" and row["inspect_path"] == "src/app.py", row
    first = f.git("rev-list", "--max-parents=0", pin)
    stats = f.git("show", "--format=", "--numstat", first, "--", "src/old.py").split("\t")
    assert row["counts"]["commit_count"] == 2
    assert row["counts"]["additions"] == int(stats[0])
    assert row["counts"]["deletions"] == int(stats[1])
    assert [event["commit"] for event in row["counts"]["evidence"]] == [pin, first]
    path = row["inspect_path"]
    plain = f.report(repo, "--inspect", path)
    result = plain["results"][0]
    assert result["path"] == path and result["current_size"] == len(SOURCE)
    assert "src/old.py" in result["lineage"]["aliases"] and plain["inspect"]["rank"] > 0
    assert plain["analysis"]["scope"]["selected_scope"] == detail["scope"]["selected_scope"]
    assert all(plain["analysis"]["scope"][key] == values for key, values in detail["scope"].items())
    history = plain["analysis"]["history"]
    assert history["dirty_worktree"] is None
    assert all(history[key] == detail["history"][key] for key in ("integration_branch", "head", "range"))
    git_rows = f.git("log", "--follow", "--find-renames=40%", "--format=", "--numstat", pin, "--", path).splitlines()
    assert result["change_count"] == len(git_rows)
    assert (result["additions"], result["deletions"]) == tuple(sum(int(line.split("\t")[i]) for line in git_rows) for i in (0, 1))
    root_peers = len(f.git("diff-tree", "--root", "--no-commit-id", "-r", "--name-only", first).splitlines()) - 1
    pin_peers = len(f.git("diff-tree", "--no-commit-id", "-r", "--name-only", "-M40%", pin).splitlines()) - 1
    expected_score = {
        "frequency": 10 * len(git_rows),
        "churn": sum(int(token) for row in git_rows for token in row.split("\t")[:2]) / 25,
        "recency": 20,  # Last change is the pin's rename.
        "cochange": 2 * (root_peers + pin_peers),
    }
    assert result["score"] == {**expected_score, "total": round(sum(expected_score.values()), 3)}
    symbols = f.report(repo, "--inspect", path, "--symbols", "--symbol-limit", "2")
    assert symbols["symbols"]["human_display"]["active_limit"] == 2
    assert {"alpha", "beta"}.issubset({item["name"] for item in symbols["symbols"]["items"]})
    identity = check_provenance(symbols, pin, blob)
    related = f.report(repo, "--inspect", path, "--symbols", "--symbol-relationships")["symbol_relationships"]
    assert related["records"] and related["providers"]
    assert all(row["provider"]["input"] == identity for row in related["records"])
    assert all(row["provider"]["provenance"]["input"] == identity for row in related["providers"])
    definition = f.report(repo, "--inspect", path, "--definition-at", "5:13")
    obs = definition["definition_at"]
    assert (obs["commit_id"], obs["blob_id"]) == (pin, blob)
    assert obs["snapshot_sha256"] == hashlib.sha256(SOURCE).hexdigest()
    assert obs["syntax"]["status"] == "found"
    assert obs["syntax"]["occurrence"] == {"start": {"line": 5, "column": 12}, "end": {"line": 5, "column": 17}}
    assert obs["lsp"]["status"] == "not_requested"
    histories = [f.report(repo, "--inspect", path, "--symbols", flag)
                 for flag in ("--symbol-line-history", "--historical-symbols")]
    native_blame = f.git("blame", "--porcelain", pin, "--", path)
    assert set(re.findall(r"^([a-f0-9]{40}) \d+ \d+", native_blame, re.MULTILINE)) == {first}
    for item in histories[0]["symbols"]["items"]:
        line_history = item["current_line_history"]
        assert line_history["failure"] == "ok" and line_history["distinct_last_touch_commit_count"] == 1
        assert line_history["sample_commits"] == [first[:12]]
    assert histories[1]["historical_symbols"]["items"]
    commands = [("--modules", "--limit", "1"), ("--module", "Core", "--limit", "1"),
                ("--inspect", path), ("--inspect", path, "--symbols", "--symbol-limit", "2"),
                ("--inspect", path, "--definition-at", "5:13")]
    human = [f.cli(repo, *cmd, "--format", fmt) for cmd in commands for fmt in ("table", "markdown")
             if not (cmd[0] in ("--modules", "--module") and fmt == "markdown")]
    assert all(pin.encode() in output and b"main" in output for output in human)
    return listing, detail, plain, symbols, definition, histories, related, human


def negative_selectors(f, repo):
    for path in ("decoy/topic.py", "decoy/renamed.py"):
        p = f.run([f.exe, "--repo", repo, "--inspect", path, "--format", "json"], ok=False)
        assert p.returncode != 0 and not p.stdout, (path, p.stdout, p.stderr)
    p = f.run([f.exe, "--repo", repo, "--module", "Topic", "--format", "json"], ok=False)
    assert p.returncode != 0 and not p.stdout


def settings_and_modes(f):
    modern = ".config/git-hotspots.json"
    legacy = ".git-hotspots.json"

    def reject(repo, message, *args):
        report = f.run([f.exe, "--repo", repo, *args, "--format", "json"], ok=False)
        assert report.returncode == 1 and not report.stdout and message.encode() in report.stderr, report.stderr
        assert os.fsencode(f.root) not in report.stderr

    for path in (modern, legacy):
        (f.main / modern).unlink(missing_ok=True)
        (f.main / path).unlink(missing_ok=True)
        f.put(f.main, "mapping.json", '{"Decoy":["src"]}')
        (f.main / path).symlink_to(f.main / "mapping.json")
        f.commit("non-regular settings")
        # Neither the referent nor a valid regular caller decoy may be used.
        (f.main / path).unlink()
        f.put(f.main, path, '{"modules":{"Decoy":["src"]}}')
        reject(f.main, "not a regular file at the integration pin", "--modules")
        f.put(f.main, path, b" " * (1024 * 1024 + 1))
        f.commit("oversized settings")
        reject(f.topic, "1 MiB", "--modules")
        f.put(f.main, path, '{"modules":{"Pinned":["src"]}}' if path == modern else '{"Pinned":["src"]}')
        pin = f.commit("regular settings")
        assert f.report(f.topic, "--modules")["rows"][0]["name"] == "Pinned"
        oid = f.git("rev-parse", f"{pin}:{path}")
        stored = f.main / ".git/objects" / oid[:2] / oid[2:]
        held = stored.rename(f.root / "held-blob")
        reject(f.main, "cannot read pinned Git blob" if path == modern else "cannot read the pinned", "--modules")
        held.rename(stored)

    # Mode tests do not depend on the settings fixture's history.
    repo = f.root / "modes"
    repo.mkdir()
    f.git("init", "-q", "-b", "main", repo=repo)
    f.put(repo, "odd\tname.py", SOURCE)
    (repo / "odd\tname.py").chmod(0o700)
    f.put(repo, "later.py", SOURCE)
    first = f.commit("regular and executable", repo)
    f.put(repo, "target.py", b"answer = 'unrelated target'\n")
    (repo / "indirect.py").symlink_to("target.py")
    (repo / "later.py").unlink()
    f.put(repo, "later.py/child", "not a source file")
    f.commit("non-regular sources", repo)
    executable = f.report(repo, "--inspect", r"odd\tname.py", "--definition-at", "5:13", "--symbols", "--symbol-relationships")
    assert executable["results"][0]["current_size"] == len(SOURCE)
    assert executable["definition_at"]["blob_id"] == f.git("rev-parse", f"{first}:odd\tname.py", repo=repo)
    assert executable["definition_at"]["snapshot_sha256"] == hashlib.sha256(SOURCE).hexdigest()
    assert executable["symbols"]["provider"]["failure"] == "unsupported"
    assert not executable["symbol_relationships"]["records"]
    for path, kind in (("indirect.py", "symlink"), ("later.py", "directory")):
        report = f.report(repo, "--inspect", path, "--symbols", "--symbol-relationships", "--definition-at", "1:1")
        assert report["results"][0]["current_size"] is None
        assert any(f"{kind} at the integration pin" in c for c in report["results"][0]["caveats"])
        assert report["symbols"]["provider"]["failure"] == "unavailable" and not report["symbols"]["items"]
        assert report["definition_at"]["snapshot_sha256"] is None
        assert not report["symbol_relationships"]["records"]

    f.put(repo, "missing.py", b"def missing_from_objects(): pass\n")
    pin = f.commit("add regular source", repo)
    blob = f.git("rev-parse", f"{pin}:missing.py", repo=repo)
    stored = repo / ".git/objects" / blob[:2] / blob[2:]
    held = f.root / "held-source"
    stored.rename(held)
    reject(repo, "missing objects were not fetched", "--inspect", "missing.py")
    held.rename(stored)

    # Object loss after a successful historical scan must mark the optional
    # provider unavailable even with the committed size and a live decoy.
    real_git = shutil.which("git")
    assert real_git
    bin_dir = f.root / "bin"
    bin_dir.mkdir()
    wrapper = bin_dir / "git"
    wrapper.write_text(f"#!{sys.executable}\n" + f'''
import os, sys
args = sys.argv[1:]
if args[-3:] == ['cat-file', 'blob', {blob!r}] and os.path.exists({str(stored)!r}):
    os.rename({str(stored)!r}, {str(held)!r})
os.execv({real_git!r}, [{real_git!r}, *args])
''')
    wrapper.chmod(0o700)
    path_before = f.env["PATH"]
    f.env["PATH"] = f"{bin_dir}{os.pathsep}{path_before}"
    f.put(repo, "missing.py", SOURCE)
    try:
        report = f.report(repo, "--inspect", "missing.py", "--symbols", "--definition-at", "1:1")
        assert report["results"][0]["current_size"] == len(b"def missing_from_objects(): pass\n")
        assert report["symbols"]["provider"]["failure"] == "unavailable" and not report["symbols"]["items"]
        assert report["definition_at"]["blob_id"] == blob and report["definition_at"]["snapshot_sha256"] is None
        assert held.exists()
    finally:
        f.env["PATH"] = path_before
        if held.exists():
            held.rename(stored)

    f.put(repo, ".gitattributes", "target.py -diff\n")
    lower = f.commit("pin binary attribute", repo)
    f.put(repo, "target.py", "change binary file\n")
    pin = f.commit("change under binary policy", repo)
    assert f.report(repo, "--since", lower, "--inspect", "target.py")["results"][0]["additions"] == 0
    attributes = f.git("rev-parse", f"{pin}:.gitattributes", repo=repo)
    stored = repo / ".git/objects" / attributes[:2] / attributes[2:]
    stored.rename(held)
    reject(repo, "pinned .gitattributes blob is unavailable", "--since", lower, "--inspect", "target.py")
    held.rename(stored)

    # Never follow a symlinked parent to discover a modern settings file.
    f.put(repo, "other/git-hotspots.json", '{"modules":{"Decoy":["src"]}}')
    (repo / ".config").symlink_to("other", target_is_directory=True)
    pin = f.commit("symlinked settings parent", repo)
    reject(repo, "parent is not a directory at the integration pin", "--modules")
    tree = f.git("rev-parse", f"{pin}:other", repo=repo)
    (repo / ".git/objects" / tree[:2] / tree[2:]).unlink()
    reject(repo, "cannot read the pinned integration tree")

    sha256 = f.root / "sha256"
    sha256.mkdir()
    probe = f.run(["git", "-C", sha256, "init", "-q", "--object-format=sha256", "-b", "main"], ok=False)
    if probe.returncode == 0:
        f.put(sha256, "source.py", SOURCE)
        pin = f.commit("sha256 regular source", sha256)
        evidence = f.report(sha256, "--inspect", "source.py", "--symbols", "--definition-at", "5:13")
        blob = f.git("rev-parse", f"{pin}:source.py", repo=sha256)
        assert len(pin) == len(blob) == 64
        assert evidence["symbols"]["provider"]["provenance"]["input"] == f"commit:{pin}:blob:{blob}:path:source.py"
        assert evidence["definition_at"]["snapshot_sha256"] == hashlib.sha256(SOURCE).hexdigest()
    else:
        assert b"object format" in probe.stderr or b"unknown option" in probe.stderr, probe.stderr
        print("SHA-256 fixture skipped (Git does not support the object format)")


def byte_paths_and_python_lines(f):
    repo = f.root / "bytes-and-lines"
    repo.mkdir()
    f.git("init", "-q", "-b", "main", repo=repo)
    five_lines = b"def answer():\n    return 42\n\n# comment\nanswer()"
    old = os.fsdecode(b"old\xff.py")
    peer = os.fsdecode(b"peer\xfe.py")
    f.put(repo, old, five_lines + b"\n")
    f.put(repo, peer, five_lines)
    f.put(repo, "empty.py", b"")
    f.commit("add raw names and Python line endings", repo)
    f.git("mv", "--", old, "current.py", repo=repo)
    f.put(repo, peer, five_lines.replace(b"42", b"43"))
    pin = f.commit("rename raw path and edit peer", repo)
    current = f.report(repo, "--inspect", "current.py", "--symbols", "--symbol-line-history")
    assert current["results"][0]["lineage"]["aliases"] == [list(os.fsencode(old))]
    assert any(cc["path"] == list(os.fsencode(peer)) for cc in current["results"][0]["cochanges"])
    raw = f.report(repo, "--include-prefix", peer, "--inspect", peer, "--symbols", "--symbol-line-history", "--symbol-relationships", "--definition-at", "5:1")
    raw_bytes = list(os.fsencode(peer))
    oid = f.git("rev-parse", f"{pin}:{peer}", repo=repo)
    identity = list(f"commit:{pin}:blob:{oid}:path:".encode() + os.fsencode(peer))
    assert raw["inspect"]["matched_path"] == raw["inspect"]["requested_path"] == raw_bytes
    assert raw["analysis"]["scope"]["include_prefixes"] == [raw_bytes]
    assert raw["definition_at"]["path"] == raw_bytes
    assert raw["results"][0]["path"] == raw_bytes
    assert raw["symbols"]["provider"]["provenance"]["input"] == identity
    related = raw["symbol_relationships"]
    assert related["records"] and all(row["provider"]["input"] == identity for row in related["records"])
    for path, report in (("current.py", current), (peer, raw)):
        native = f.git("blame", "--line-porcelain", pin, "--", path, repo=repo)
        assert len(re.findall(r"^[a-f0-9]{40} \d+ \d+(?: \d+)?$", native, re.MULTILINE)) == 5
        module = next(item for item in report["symbols"]["items"] if item["kind"] == "module")
        assert module["range"] == {"type": "lines", "start": 1, "end": 5}
        history = module["current_line_history"]
        assert history["line_count"] == 5 and history["uncommitted_or_unblamable_line_count"] == 0
        assert history["freshness"] == "fresh" and history["confidence"] == "high"
        function = next(item for item in report["symbols"]["items"] if item["name"] == "answer")
        assert function["range"] == {"type": "lines", "start": 1, "end": 2}
    empty = f.report(repo, "--inspect", "empty.py", "--symbols")
    module, = empty["symbols"]["items"]
    assert module["range"] == {"type": "lines", "start": 1, "end": 1}


def main():
    if len(sys.argv) != 2 and not (len(sys.argv) == 3 and sys.argv[1] != "--oracle-self-test" and sys.argv[2] == "--require-pyright"):
        raise SystemExit("usage: python3 tests/pinned-investigation.py EXE [--require-pyright] | --oracle-self-test")
    require_pyright = len(sys.argv) == 3
    exe = None if sys.argv[1] == "--oracle-self-test" else Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="pinned-investigation-") as tmp:
        f = Fixture(Path(tmp), exe)
        first, pin = f.create()
        blob = git_oracle(f, first, pin)
        if exe is None:
            print("native Git oracle passed")
            return
        contexts = (f.main, f.topic, f.detached, f.detached / "src")
        trace = Path(tmp) / "trace"
        f.env["GIT_TRACE2_EVENT"] = str(trace)
        baseline = capture(f, contexts[0], pin, blob)
        for repo in contexts[1:]:
            assert capture(f, repo, pin, blob) == baseline, repo
            negative_selectors(f, repo)
        del f.env["GIT_TRACE2_EVENT"]
        if require_pyright:
            for repo in contexts:
                observation = f.report(repo, "--inspect", "src/app.py", "--definition-at", "5:13", "--local-lsp")["definition_at"]
                assert observation["lsp"]["status"] == "resolved", observation["lsp"]
                assert observation["lsp"]["ranges"] == [{"start": {"line": 1, "column": 5}, "end": {"line": 1, "column": 10}}]
                assert observation["comparison"] == "matches_candidates"
                assert observation["syntax"] == baseline[4]["definition_at"]["syntax"]
                assert (observation["commit_id"], observation["blob_id"]) == (pin, blob)
                assert observation["snapshot_sha256"] == hashlib.sha256(SOURCE).hexdigest()
            print("real isolated Pyright resolved the same pinned definition across callers")
        commands = {event.get("name") for event in map(json.loads, trace.read_text().splitlines())
                    if event.get("event") == "cmd_name"}
        assert {"ls-tree", "log", "blame"}.issubset(commands)
        assert not commands.intersection({"status", "ls-files", "check-attr", "hash-object", "diff-index", "fetch"}), commands
        trace.write_text("")
        f.env["GIT_TRACE2_EVENT"] = str(trace)
        f.report(f.topic, "--module", "Core")  # Includes file-resolver replay.
        f.report(f.topic, "--inspect", "src/app.py", "--symbols", "--definition-at", "5:13")
        del f.env["GIT_TRACE2_EVENT"]
        events = [event for event in map(json.loads, trace.read_text().splitlines()) if event.get("event") == "cmd_name"]
        assert sum(event.get("name") == "ls-tree" for event in events) == 2
        # Discovery with exactly one conventional integration branch.
        f.git("config", "--local", "--unset", "git-hotspots.integrationBranch")
        assert capture(f, f.topic, pin, blob) == baseline
        f.git("config", "--local", "git-hotspots.integrationBranch", "main")
        # No checkout of the integration branch: refs still select the same tree.
        f.git("checkout", "-q", "--detach", pin)
        assert capture(f, f.topic, pin, blob) == baseline
        # Advance the integration branch without a checked-out main worktree.
        f.git("checkout", "-q", "main")
        f.put(f.main, "src/app.py", NEXT_SOURCE)
        advanced = f.commit("advance integration")
        new_blob = f.git("rev-parse", f"{advanced}:src/app.py")
        assert advanced != pin and new_blob != blob
        observed = f.report(f.topic, "--inspect", "src/app.py", "--symbols", "--definition-at", "5:13")
        assert observed["analysis"]["history"]["head"] == advanced
        assert observed["results"][0]["current_size"] == len(NEXT_SOURCE)
        assert observed["definition_at"]["snapshot_sha256"] == hashlib.sha256(NEXT_SOURCE).hexdigest()
        check_provenance(observed, advanced, new_blob)
        settings_and_modes(f)
        byte_paths_and_python_lines(f)
        print("cross-worktree acceptance: pinned settings, types, objects, SHA-256, raw JSON paths and Python blame passed")


if __name__ == "__main__":
    main()

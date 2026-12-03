"""Black-box integration-branch acceptance in disposable, offline repositories.

Run: python3 -B tests/integration-branch.py /absolute/path/to/git-hotspots
"""

import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def environment(home):
    # Do not inherit Git's repository, config, identity, or product overrides.
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(("GIT_", "XDG_")) and k not in ("HOME", "EMAIL")}
    env.update({
        "HOME": str(home), "XDG_CONFIG_HOME": str(home / "config"),
        "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
        "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "init.defaultBranch",
        "GIT_CONFIG_VALUE_0": "main", "GIT_ALLOW_PROTOCOL": "",
        "GIT_TERMINAL_PROMPT": "0", "LC_ALL": "C",
        "GIT_AUTHOR_NAME": "Fixture", "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
        "GIT_COMMITTER_NAME": "Fixture", "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
        "GIT_AUTHOR_DATE": "2024-01-01T00:00:00Z",
        "GIT_COMMITTER_DATE": "2024-01-01T00:00:00Z",
    })
    return env


class Fixture:
    def __init__(self, scratch, exe):
        self.scratch = scratch
        self.exe = exe
        self.env = environment(scratch / "home")
        (scratch / "home").mkdir()
        self.temp = scratch / "metadata-tmp"
        self.temp.mkdir(mode=0o700)
        self.env["TMPDIR"] = str(self.temp)
        self.repo = scratch / "main"
        self.topic = scratch / "topic"
        self.detached = scratch / "detached"

    def run(self, args, cwd=None):
        return subprocess.run([str(a) for a in args], cwd=cwd or self.scratch,
                              env=self.env, capture_output=True, timeout=30, check=False)

    def git(self, *args, repo=None):
        p = self.run(["git", "-C", repo or self.repo, *args])
        assert p.returncode == 0, (args, p.stderr.decode(errors="replace"))
        return p.stdout.decode().strip()

    def write(self, repo, path, content):
        target = repo / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(content, encoding="utf-8")

    def commit(self, repo, message):
        self.git("add", "--all", repo=repo)
        self.git("commit", "--quiet", "-m", message, repo=repo)
        return self.git("rev-parse", "HEAD", repo=repo)

    def setup(self):
        self.repo.mkdir()
        self.git("init", "--quiet", "--initial-branch=main")
        self.write(self.repo, ".config/git-hotspots.json",
                   json.dumps({"modules": {"Core": ["src"], "Docs": ["docs"]}}))
        self.write(self.repo, ".gitattributes", "src/a.txt diff=probe\nsrc/pinned.zig diff=probe\n")
        self.write(self.repo, "src/a.txt", "base\n")
        self.write(self.repo, "src/root-only.txt", "only in the root diff\n")
        self.write(self.repo, "src/pinned.zig", "pub fn answer() u32 {\n    return 1;\n}\n")
        self.write(self.repo, "docs/b.txt", "base\n")
        self.root = self.commit(self.repo, "base")
        self.write(self.repo, "src/a.txt", "base\none\n")
        self.write(self.repo, "src/pinned.zig", "pub fn answer() u32 {\n    return 2;\n}\n")
        self.trunk = self.commit(self.repo, "main one")
        self.write(self.repo, "src/a.txt", "base\none\ntwo\n")
        self.write(self.repo, "docs/b.txt", "base\ntwo\n")
        self.main = self.commit(self.repo, "main two")
        self.git("branch", "topic", self.root)
        self.git("branch", "trunk", self.trunk)
        self.git("worktree", "add", "--quiet", self.topic, "topic")
        self.write(self.topic, "src/topic-only.txt", "topic\n")
        self.topic_head = self.commit(self.topic, "topic divergence")
        self.git("worktree", "add", "--quiet", "--detach", self.detached, self.root)
        # A dirty file and a staged change make accidental index/data mutation visible.
        self.write(self.topic, "src/dirty.txt", "keep dirty\n")
        self.git("add", "src/dirty.txt", repo=self.topic)
        self.write(self.topic, "src/dirty.txt", "keep unstaged too\n")
        assert self.git("rev-list", "--count", "main") == "3"
        assert self.git("rev-parse", "topic") == self.topic_head
        assert self.git("rev-parse", "trunk") == self.trunk

    def snapshot(self):
        # Include all worktree files, indexes, refs and config, not Git's volatile logs.
        values = []
        for repo in (self.repo, self.topic, self.detached):
            for path in sorted(repo.rglob("*")):
                if ".git" in path.relative_to(repo).parts:
                    continue
                if path.is_file():
                    values.append((str(path), hashlib.sha256(path.read_bytes()).hexdigest()))
            index = Path(self.git("rev-parse", "--path-format=absolute", "--git-path", "index", repo=repo))
            values.append((str(index), hashlib.sha256(index.read_bytes()).hexdigest()))
            head = Path(self.git("rev-parse", "--path-format=absolute", "--git-path", "HEAD", repo=repo))
            values.append((str(head), head.read_text()))
            config = head.parent / "config.worktree"
            if config.exists():
                values.append((str(config), config.read_text()))
        objects = self.repo / ".git/objects"
        for path in sorted(objects.rglob("*")):
            if path.is_file():
                values.append((str(path), hashlib.sha256(path.read_bytes()).hexdigest()))
        values.append(("refs", self.git("show-ref")))
        values.append(("worktrees", self.git("worktree", "list", "--porcelain")))
        values.append(("config", (self.repo / ".git/config").read_text()))
        return values

    def invoke(self, repo, *args, ok=True, cwd=None, diagnostic=None):
        before = self.snapshot()
        p = self.run([self.exe, "--repo", repo, *args], cwd=cwd)
        assert self.snapshot() == before, ("CLI changed worktrees, index, HEAD, refs or config", args)
        assert not list(self.temp.iterdir()), ("private metadata left after invocation", args)
        if ok:
            assert p.returncode == 0, (args, p.returncode, p.stderr.decode(errors="replace"))
        else:
            assert p.returncode != 0 and not p.stdout and p.stderr, (args, p.returncode, p.stdout, p.stderr)
            if diagnostic:
                assert diagnostic.encode() in p.stderr, (args, p.stderr)
        return p.stdout

    def report(self, repo, *args, cwd=None):
        return json.loads(self.invoke(repo, *args, "--format", "json", cwd=cwd))

    def projection(self, report, mode):
        if mode == "file":
            history = report["analysis"]["history"]
            rows = [(r["path"], r["change_count"], r["additions"], r["deletions"])
                    for r in report["results"]]
        else:
            history = report["history"]
            rows = [(r["name"], r["counts"]) for r in report["rows"]]
        return (history["integration_branch"], history["head"], history["commit_count"], rows)

    def check_views(self, branch, pin, repos):
        routes = [("file", ()), ("file", ("--inspect", "src/a.txt")),
                  ("modules", ("--modules",)), ("module", ("--module", "Core"))]
        for mode, args in routes:
            views = [self.projection(self.report(repo, *args, cwd=cwd), mode)
                     for repo, cwd in repos]
            assert all(view == views[0] for view in views), (mode, args, views)
            assert views[0][:2] == (branch, pin), (mode, views[0])
        for repo, cwd in repos:
            self.invoke(repo, "--inspect", "src/topic-only.txt", "--format", "json", ok=False, cwd=cwd)

    def tests(self):
        repos = [(self.repo, self.scratch), (self.topic, self.topic / "src"),
                 (self.detached, self.detached), (self.repo / "src", self.scratch)]
        self.check_views("main", self.main, repos)
        main_file = self.projection(self.report(self.repo), "file")
        assert main_file[2] == 3
        assert next(row[0] for row in main_file[3]) == "src/a.txt"
        assert any(row[0] == "docs/b.txt" for row in main_file[3])
        # Compare file counters with Git's own default history/numstat output.
        counts = {}
        for line in self.git("log", "--format=", "--numstat", "main", "--").splitlines():
            if not line:
                continue
            added, deleted, path = line.split("\t")
            count, adds, dels = counts.get(path, (0, 0, 0))
            counts[path] = (count + 1, adds + int(added), dels + int(deleted))
        assert {row[0]: row[1:] for row in main_file[3]} == counts, (main_file, counts)
        self.check_common_git_view(repos)
        # main is not checked out anywhere; HEAD cannot supply its history.
        self.git("switch", "--quiet", "--detach", self.root)
        self.check_views("main", self.main, repos)
        # Neither unstaged attributes nor their differing staged version are
        # allowed to turn committed text changes into binary evidence.
        self.write(self.topic, ".gitattributes", "src/a.txt -diff\n")
        self.git("add", ".gitattributes", repo=self.topic)
        self.write(self.topic, ".gitattributes", "docs/b.txt -diff\n")
        self.check_views("main", self.main, repos)
        self.check_ranges(repos)

        # A shared setting is authoritative in all linked worktrees.
        self.git("config", "--local", "git-hotspots.integrationBranch", "trunk")
        self.check_views("trunk", self.trunk, repos)
        self.git("config", "extensions.worktreeConfig", "true")
        self.git("config", "--worktree", "git-hotspots.integrationBranch", "topic", repo=self.topic)
        external_attrs = self.scratch / "topic-attributes"
        external_attrs.write_text("* -diff\n")
        self.git("config", "--worktree", "core.attributesFile", external_attrs, repo=self.topic)
        self.check_views("trunk", self.trunk, repos)
        self.git("config", "--local", "--unset", "git-hotspots.integrationBranch")
        self.check_views("main", self.main, repos)
        self.git("config", "--worktree", "--unset", "git-hotspots.integrationBranch", repo=self.topic)
        alternate = self.scratch / "alternate-config"
        alternate.write_text("[git-hotspots]\n\tintegrationBranch = topic\n")
        self.git("config", "--local", "includeIf.onbranch:topic.path", alternate)
        self.env["GIT_CONFIG"] = str(alternate)
        self.env["GIT_CONFIG_KEY_0"] = "git-hotspots.integrationBranch"
        self.env["GIT_CONFIG_VALUE_0"] = "topic"
        self.check_views("main", self.main, repos)
        del self.env["GIT_CONFIG"]
        self.env["GIT_CONFIG_KEY_0"] = "init.defaultBranch"
        self.env["GIT_CONFIG_VALUE_0"] = "main"
        self.git("config", "--local", "--unset", "includeIf.onbranch:topic.path")

        for value, problem in (("missing", "existing local branch"), ("bad..name", "literal local branch"),
                               ("HEAD", "literal local branch"), ("@{-1}", "literal local branch")):
            self.git("config", "--local", "git-hotspots.integrationBranch", value)
            for repo, cwd in repos:
                self.invoke(repo, "--format", "json", ok=False, cwd=cwd, diagnostic=problem)
                self.invoke(repo, "--modules", "--format", "json", ok=False, cwd=cwd, diagnostic=problem)
        self.git("config", "--local", "--add", "git-hotspots.integrationBranch", "trunk")
        self.invoke(self.topic, "--format", "json", ok=False, diagnostic="multiple values")
        self.git("config", "--local", "--unset-all", "git-hotspots.integrationBranch")
        self.git("branch", "master", self.main)
        self.invoke(self.repo, "--format", "json", ok=False, diagnostic="both local main and master")
        self.invoke(self.topic, "--modules", "--format", "json", ok=False)
        self.git("branch", "-D", "main")
        self.check_views("master", self.main, repos)
        self.git("branch", "-D", "master")
        # A remote-tracking ref is not a local branch and must not be fetched.
        self.git("update-ref", "refs/remotes/origin/main", self.main)
        self.invoke(self.repo, "--format", "json", ok=False)
        self.invoke(self.topic, "--modules", "--format", "json", ok=False)
        self.git("config", "--local", "git-hotspots.integrationBranch", "main")
        self.invoke(self.repo, "--format", "json", ok=False, diagnostic="existing local branch")
        self.git("symbolic-ref", "refs/heads/main", "refs/remotes/origin/main")
        self.invoke(self.repo, "--format", "json", ok=False, diagnostic="not a symbolic ref")
        self.git("symbolic-ref", "--delete", "refs/heads/main")
        self.git("branch", "main", self.main)
        self.git("config", "--local", "--unset", "git-hotspots.integrationBranch")

        # Advance the selected ref via a separate worktree, then invoke again.
        self.git("switch", "--quiet", "main")
        self.write(self.repo, "src/a.txt", "base\none\ntwo\nthree\n")
        advanced = self.commit(self.repo, "advance main")
        self.check_views("main", advanced, repos)
        assert self.projection(self.report(self.topic), "file")[2] == 4
        self.check_ref_moves(advanced)
        self.check_pinned_attributes()
        self.check_metadata_errors()
        self.check_nested_status()

    def check_nested_status(self):
        source = self.scratch / "submodule-source"
        source.mkdir()
        self.git("init", "--quiet", "--initial-branch=main", repo=source)
        self.write(source, ".gitattributes", "file.txt filter=probe\n")
        self.write(source, "file.txt", "one\n")
        self.commit(source, "initial submodule")
        self.env["GIT_ALLOW_PROTOCOL"] = "file"
        try:
            self.git("submodule", "add", "--quiet", source.as_uri(), "nested")
        finally:
            self.env["GIT_ALLOW_PROTOCOL"] = ""
        self.commit(self.repo, "record gitlink")
        nested = self.repo / "nested"
        marker = self.scratch / "nested-filter-ran"
        helper = self.scratch / "nested-clean-helper"
        helper.write_text(f'#!/bin/sh\n: > "{marker}"\nexec cat\n')
        helper.chmod(0o700)
        self.git("config", "--local", "filter.probe.clean", helper, repo=nested)
        self.write(nested, "file.txt", "two\n")
        assert self.git("status", "--porcelain") and marker.exists()
        marker.unlink()
        assert not self.report(self.repo)["analysis"]["history"]["dirty_worktree"]
        assert not marker.exists()
        self.git("config", "--local", "--unset", "filter.probe.clean", repo=nested)
        self.commit(nested, "new nested commit")
        assert self.report(self.repo)["analysis"]["history"]["dirty_worktree"]
        assert not marker.exists()

    def check_common_git_view(self, repos):
        routes = ((), ("--inspect", "src/a.txt"), ("--modules",), ("--module", "Core"),
                  ("--inspect", "src/pinned.zig", "--symbols", "--historical-symbols"),
                  ("--module", "Core", "--since", "HEAD~1"), ("--since", "HEAD~1"))

        def committed(repo, args, cwd=None):
            data = self.report(repo, *args, "--scope", "all", "--include-prefix", "src/", cwd=cwd)
            if "history" in data:
                return data["history"], data["scope"], data["rows"], data["unmapped"]
            analysis = data["analysis"]
            del analysis["history"]["dirty_worktree"]
            rows = [(row["path"], row["score"], row["evidence"]) for row in data["results"]]
            history = data.get("historical_symbols", {})
            # The historical provider also discloses intentionally live dirtiness.
            history.pop("caveats", None)
            return analysis["history"], analysis["scope"], rows, history

        expected = [committed(self.repo, args) for args in routes]
        assert any(row[0] == "src/root-only.txt" for row in expected[0][2])
        assert any(row["name"] == "src/root-only.txt" and row["inspect_path"]
                   for row in expected[3][2])
        assert expected[4][3]["items"]
        self.git("config", "--local", "extensions.worktreeConfig", "true")
        self.git("config", "--worktree", "log.showRoot", "false", repo=self.topic)
        assert "src/root-only.txt" not in self.git("log", "--numstat", self.main, "--", repo=self.topic)
        self.git("config", "--worktree", "diff.probe.binary", "true", repo=self.topic)
        direct = self.git(f"--attr-source={self.main}", "log", "--numstat", self.main, "--", "src/a.txt",
                          repo=self.topic)
        assert "-\t-\tsrc/a.txt" in direct

        # A live status check must not execute the caller's configured clean helper.
        marker = self.scratch / "filter-ran"
        helper = self.scratch / "clean-filter"
        helper.write_text(f'#!/bin/sh\n: > "{marker}"\nexec cat\n')
        helper.chmod(0o700)
        current = self.topic / "src/a.txt"
        original = current.read_text()
        self.write(self.topic, "src/a.txt", original.replace("base", "next"))
        self.write(self.topic, ".gitattributes", "src/a.txt diff=probe filter=status-probe\n")
        self.git("config", "--worktree", "filter.status-probe.clean", helper, repo=self.topic)
        self.git("status", "--porcelain", repo=self.topic)
        assert marker.is_file()  # Positive control: native status runs it.
        marker.unlink()
        assert committed(self.topic, ("--inspect", "src/a.txt")) == expected[1]
        assert not marker.exists()
        self.git("config", "--worktree", "--unset", "filter.status-probe.clean", repo=self.topic)
        current.write_text(original)
        self.git("restore", "--worktree", "--", ".gitattributes", repo=self.topic)

        # A common-dir-only Git invocation would still read the primary
        # worktree config and its current branch's conditional includes.
        self.git("config", "--worktree", "log.showRoot", "false", repo=self.repo)
        conditional = self.scratch / "only-while-checked-out"
        conditional.write_text('[diff "probe"]\n\tbinary = true\n')
        for branch in ("main", "topic"):
            self.git("config", "--local", f"includeIf.onbranch:{branch}.path", conditional)
        self.write(self.detached, "untracked.txt", "live only\n")
        assert self.report(self.detached)["analysis"]["history"]["dirty_worktree"]
        self.git("config", "--worktree", "status.showUntrackedFiles", "no", repo=self.detached)
        assert not self.report(self.detached)["analysis"]["history"]["dirty_worktree"]
        for repo, cwd in repos:
            assert [committed(repo, args, cwd) for args in routes] == expected

        shared = self.scratch / "shared-diff-policy"
        shared.write_text("[log]\n\tshowRoot = false\n")
        self.git("config", "--local", "include.path", shared)
        shared_expected = committed(self.repo, ())
        assert all(row[0] != "src/root-only.txt" for row in shared_expected[2])
        for repo, cwd in repos:
            assert committed(repo, (), cwd) == shared_expected
        self.git("config", "--local", "--unset", "include.path")
        order = self.repo / ".git/probe-order"
        order.write_text("src/root-only.txt\n")
        self.git("config", "--local", "diff.orderFile", order.name)
        for repo, cwd in repos:
            assert committed(repo, (), cwd) == expected[0]
        self.git("config", "--local", "--unset", "diff.orderFile")
        order.unlink()
        for branch in ("main", "topic"):
            self.git("config", "--local", "--unset", f"includeIf.onbranch:{branch}.path")
        self.git("config", "--worktree", "--unset", "log.showRoot", repo=self.repo)
        self.git("config", "--worktree", "--unset", "log.showRoot", repo=self.topic)
        self.git("config", "--worktree", "--unset", "diff.probe.binary", repo=self.topic)
        self.git("config", "--worktree", "--unset", "status.showUntrackedFiles", repo=self.detached)
        (self.detached / "untracked.txt").unlink()

    def check_metadata_errors(self):
        settings = self.detached / ".config/git-hotspots.json"
        original = settings.read_bytes()
        settings.write_text("not JSON\n")
        self.invoke(self.detached, "--format", "json", ok=False, diagnostic="invalid JSON")
        settings.write_bytes(original)
        for unsafe_parent in (self.detached, self.repo / ".git", self.temp / "nonexistent"):
            self.env["TMPDIR"] = str(unsafe_parent)
            try:
                self.invoke(self.detached, "--format", "json", ok=False, diagnostic="private Git metadata")
                for utility in ("--help", "--version", "--explain"):
                    result = self.run([self.exe, utility])
                    assert result.returncode == 0 and result.stdout and not result.stderr
            finally:
                self.env["TMPDIR"] = str(self.temp)

    def check_pinned_attributes(self):
        branch = "attributes/<tag>"
        self.git("switch", "--quiet", "-c", branch)
        self.write(self.repo, ".gitattributes", "src/a.txt -diff\n")
        pin = self.commit(self.repo, "pin binary attributes")
        self.git("config", "--local", "git-hotspots.integrationBranch", branch)
        # The detached checkout has no attributes file or index entry for it.
        data = self.report(self.detached, "--inspect", "src/a.txt")
        assert data["analysis"]["history"]["head"] == pin
        assert data["analysis"]["history"]["integration_branch"] == branch
        row, = data["results"]
        assert row["change_count"] == 4 and row["additions"] == 0 and row["deletions"] == 0
        assert any("binary" in caveat for caveat in row["caveats"])
        markdown = self.invoke(self.detached, "--format", "markdown").decode()
        assert r"- Integration branch: attributes/\<tag\>" in markdown
        assert f"- Head commit (pinned): {pin}" in markdown

    def check_ranges(self, repos):
        self.git("tag", "-am", "lower bound", "lower-bound", self.trunk)
        self.git("tag", "outside", self.topic_head)
        hex_name = next(f"{value:04x}" for value in range(0xABCD, 0xFFFF)
                        if not self.git("rev-parse", f"--disambiguate={value:04x}"))
        self.git("tag", hex_name, self.trunk)
        # Both the branch and its parent reach the integration pin. Neither
        # may be selected by naming the off-branch head.
        self.git("branch", "ancestor-topic", self.trunk)
        self.git("branch", "ambiguous-bound", self.root)
        self.git("tag", "ambiguous-bound", self.trunk)
        for repo, cwd in repos:
            for args in ((), ("--modules",), ("--module", "Core"), ("--inspect", "src/a.txt")):
                report = self.report(repo, *args, "--since", "HEAD~1", cwd=cwd)
                hist = report["history"] if "history" in report else report["analysis"]["history"]
                assert hist["head"] == self.main and hist["commit_count"] == 1
                assert hist["range"] == f"{self.trunk}..{self.main}"
                for equivalent in (self.trunk[:12], self.trunk, "lower-bound", "refs/tags/ambiguous-bound",
                                   hex_name, f"refs/tags/{hex_name}", "main~1..refs/heads/main", "@~1"):
                    assert self.report(repo, *args, "--since", equivalent, cwd=cwd) == report
                for invalid in ("ancestor-topic", "ancestor-topic~1", "refs/heads/ancestor-topic",
                                "ambiguous-bound", "HEAD~1..trunk", "HEAD~1..topic"):
                    self.invoke(repo, *args, "--since", invalid, ok=False, cwd=cwd,
                                diagnostic="--since must resolve")
            for invalid in ("outside", self.topic_head, "HEAD...main", "@{-1}"):
                self.invoke(repo, "--since", invalid, ok=False, cwd=cwd, diagnostic="--since must resolve")

    def check_ref_moves(self, advanced):
        # Use an unchecked-out branch and move it at a named Git operation,
        # not at a guessed scheduling delay. A fresh run must see the new tip.
        self.git("update-ref", "refs/heads/trunk", advanced)
        self.git("config", "--local", "git-hotspots.integrationBranch", "trunk")
        wrapper_dir = self.scratch / "wrapper"
        wrapper_dir.mkdir()
        wrapper = wrapper_dir / "git"
        wrapper.write_text('''#!/bin/sh
for arg do
    if [ "$arg" = "$MOVE_AT" ] && [ ! -e "$MOVE_MARKER" ]; then
        [ "$(stat -c %a -- "$GIT_DIR")" = 700 ] || exit 92
        [ "$(find "$TMPDIR" -mindepth 1 -maxdepth 1 -type d | wc -l)" -eq 1 ] || exit 94
        [ "$(find "$GIT_DIR" -mindepth 1 -maxdepth 1 | wc -l)" -eq 2 ] || exit 95
        for file in HEAD commondir; do
            [ "$(stat -c %a -- "$GIT_DIR/$file")" = 600 ] || exit 93
        done
        env -u GIT_DIR "$REAL_GIT" -C "$MOVE_REPO" update-ref refs/heads/trunk "$MOVE_TO" "$MOVE_FROM" || exit 91
        : > "$MOVE_MARKER"
        break
    fi
done
exec "$REAL_GIT" "$@"
''')
        wrapper.chmod(0o700)
        path = self.env["PATH"]
        marker = self.scratch / "moved"
        for operation, args in (("merge-base", ("--inspect", "src/a.txt")),
                                ("--format=%ct", ()), ("--raw", ("--module", "Core"))):
            options = (*args, "--since", "HEAD~1", "--format", "json")
            before = self.invoke(self.topic, *options)
            self.env.update(PATH=f"{wrapper_dir}:{path}", REAL_GIT=shutil.which("git", path=path),
                            MOVE_AT=operation, MOVE_MARKER=str(marker), MOVE_REPO=str(self.repo),
                            MOVE_FROM=advanced, MOVE_TO=self.trunk)
            try:
                result = self.run([self.exe, "--repo", self.topic, *options])
            finally:
                self.env["PATH"] = path
            assert marker.is_file() and self.git("rev-parse", "trunk") == self.trunk, result.stderr
            assert result.returncode == 0 and result.stdout == before, (operation, result.stderr)
            assert not list(self.temp.iterdir())
            later = self.report(self.topic, *args, "--since", "HEAD~1")
            hist = later["history"] if "history" in later else later["analysis"]["history"]
            assert hist["head"] == self.trunk and hist["range"] == f"{self.root}..{self.trunk}"
            self.git("update-ref", "refs/heads/trunk", advanced, self.trunk)
            marker.unlink()


def main():
    if len(sys.argv) != 2:
        raise SystemExit("usage: python3 -B tests/integration-branch.py EXE")
    exe = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="hotspots-integration-branch-") as tmp:
        fixture = Fixture(Path(tmp), exe)
        fixture.setup()
        # Help is independent of repository state and branch selection.
        help_result = fixture.run([exe, "--help"], cwd=fixture.scratch)
        assert help_result.returncode == 0 and help_result.stdout, help_result.stderr
        fixture.tests()
    print("integration branch acceptance passed")


if __name__ == "__main__":
    main()

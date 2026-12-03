"""Isolated executable checks for configuration precedence and failure ordering."""

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

exe = Path(sys.argv[1]).resolve()
generator = Path(__file__).resolve().parent / "fixtures" / "module-repo.sh"
with tempfile.TemporaryDirectory(prefix="git-hotspots-settings-") as tmp:
    root = Path(tmp)
    repo = root / "repo"
    home = root / "home"
    config_home = home / "config"
    user = config_home / "git-hotspots" / "config.json"
    project = repo / ".config" / "git-hotspots.json"
    env = dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(config_home),
               GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_NOSYSTEM="1")
    env.pop("GIT_HOTSPOTS_LIMIT", None)
    env.pop("GIT_HOTSPOTS_EXCLUDE_PREFIX", None)
    subprocess.run(["sh", str(generator), str(repo)], env=env, check=True)
    user.parent.mkdir(parents=True)
    project.parent.mkdir()

    def commit_settings():
        git = ["git", "-C", repo, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid"]
        subprocess.run([*git, "add", "--", ".config", ".git-hotspots.json"], env=env, check=True)
        subprocess.run([*git, "commit", "-qm", "pinned settings"], env=env, check=True)

    def run(*args, extra=None, status=0, contains=None):
        result = subprocess.run([exe, "--repo", repo / "a", *args], cwd=root,
                                env=dict(env, **(extra or {})), capture_output=True, check=False)
        assert result.returncode == status, (args, result.returncode, result.stderr)
        if status:
            assert not result.stdout and contains.encode() in result.stderr, result.stderr
            return None
        assert not result.stderr, result.stderr
        return json.loads(result.stdout)

    user.write_text('{"limit": 2, "exclude-prefix": ["a/"]}')
    project.write_text('{"limit": 3, "exclude-prefix": ["b/"], "modules": {"Core": ["a"]}, "$schema": "https://invalid.example/schema"}')
    commit_settings()
    trace = root / "git.trace"
    result = run("--format", "json", "--scope", "all", extra={"GIT_TRACE": str(trace)})
    trace_text = trace.read_text()
    assert trace_text.count("rev-parse --is-bare-repository") == 1
    # Discovery binds one root; later multi-field probes verify that binding.
    assert trace_text.count("rev-parse --show-toplevel\n") == 1
    assert trace_text.count("git for-each-ref ") == 1
    assert result["analysis"]["scope"]["exclude_prefixes"] == ["b/"]
    assert len(result["results"]) <= 3
    result = run("--format", "json", "--scope", "all", extra={
        "GIT_HOTSPOTS_LIMIT": "1", "GIT_HOTSPOTS_EXCLUDE_PREFIX": '[]'})
    assert result["analysis"]["scope"]["exclude_prefixes"] == [] and len(result["results"]) == 1
    result = run("--format", "json", "--scope", "all", "--limit", "2",
                 "--exclude-prefix", "a/", "--exclude-prefix", "c/", extra={
                     "GIT_HOTSPOTS_LIMIT": "1", "GIT_HOTSPOTS_EXCLUDE_PREFIX": '["b/"]'})
    assert result["analysis"]["scope"]["exclude_prefixes"] == ["a/", "c/"] and len(result["results"]) == 2
    result = run("--format", "json", "--scope", "project", extra={"GIT_HOTSPOTS_EXCLUDE_PREFIX": '[]'})
    assert "node_modules/" in result["analysis"]["scope"]["exclude_prefixes"] and "b/" not in result["analysis"]["scope"]["exclude_prefixes"]
    assert run("--modules", "--format", "json")["rows"][0]["name"] == "Core"
    inspect = run("--inspect", "a/story.txt", "--format", "json")
    assert inspect == run("--inspect", "a/story.txt", "--format", "json", extra={"GIT_HOTSPOTS_LIMIT": "1"})
    inspect_symbols = run("--inspect", "a/story.txt", "--symbols", "--format", "json")
    assert inspect_symbols == run("--inspect", "a/story.txt", "--symbols", "--format", "json", extra={"GIT_HOTSPOTS_LIMIT": "1"})
    project.write_text('{"limit": 999, "exclude-prefix": ["b/"], "modules": {"Core": ["a"]}}')
    assert inspect == run("--inspect", "a/story.txt", "--format", "json")
    assert inspect_symbols == run("--inspect", "a/story.txt", "--symbols", "--format", "json")
    run("--inspect", "a/story.txt", "--limit", "2", status=2, contains="--limit")
    run("--format", "json", "--limit", "2", extra={"GIT_HOTSPOTS_LIMIT": ""}, status=1, contains="GIT_HOTSPOTS_LIMIT")
    run("--format", "json", extra={"GIT_HOTSPOTS_EXCLUDE_PREFIX": ""}, status=1, contains="GIT_HOTSPOTS_EXCLUDE_PREFIX")
    user.write_text('{"limit": 0}')
    run("--format", "json", "--limit", "2", status=1, contains="limit")
    user.write_text('{"limit": 1, "limit": 2}')
    run("--format", "json", status=1, contains="duplicate")
    user.write_text('{"limit": 18446744073709551615}')
    run("--format", "json")
    user.write_text('{"limit": 18446744073709551616}')
    run("--format", "json", status=1, contains="limit")
    user.write_text('{"$schema": 7}')
    run("--format", "json", status=1, contains="$schema")
    user.write_text('{"modules": {}}')
    run("--format", "json", status=1, contains="modules")
    user.write_text(' ' * (1024 * 1024 + 1))
    run("--format", "json", status=1, contains="1 MiB")
    user.unlink()
    user.mkdir()
    run("--format", "json", status=1, contains="cannot read")
    user.rmdir()
    user.write_text('{}')
    fallback = home / ".config" / "git-hotspots" / "config.json"
    fallback.parent.mkdir(parents=True)
    fallback.write_text('{"limit": 1}')
    project.write_text('{}')
    commit_settings()
    result = run("--format", "json", extra={"XDG_CONFIG_HOME": "relative"})
    assert len(result["results"]) == 1
    project.write_text('{"modules":{"Bad":["a", "a/sub"]}}')
    commit_settings()
    run("--format", "json", status=1, contains="overlapping")
    (repo / ".git-hotspots.json").write_text('{broken')
    project.write_text('{"modules":{}}')
    commit_settings()
    assert run("--modules", "--format", "json")["rows"] == []
    run("--module", "Core", "--format", "json", status=1, contains="active mapping")
    project.write_text('{}')
    commit_settings()
    run("--modules", "--format", "json", status=1, contains=".git-hotspots.json")
    user.write_text('{}')
    definitions = json.loads((Path(__file__).resolve().parent.parent / "schemas/common.schema.json").read_text())["$defs"]
    cases = {
        "literal-prefix": [("src/", True), ("./src//x", True), (".", True), ("é/", True),
                           ("/absolute", False), ("../x", False), ("./C:/x", False),
                           ("./\\x", False), ("a/../b", False), ("x\n", False), ("x\x7f", False)],
        "module-name": [("Core", True), (".", True), ("名: x", True),
                        ("", False), ("-bad", False), ("bad\n", False), ("bad\x7f", False)],
        "module-directory": [("src", True), ("src/nested/", True), ("名 dir", True),
                             ("/absolute", False), ("../x", False), ("./x", False),
                             ("a//b", False), ("a/./b", False), ("a/../b", False),
                             ("a:b", False), ("a\\b", False), ("a\n", False)],
    }
    for kind, examples in cases.items():
        pattern = definitions[kind]["pattern"]
        for value, valid in examples:
            assert bool(re.search(pattern, value)) == valid, (kind, value)
            if kind == "literal-prefix":
                content = {"exclude-prefix": [value]}
                problem = "exclude-prefix"
            else:
                name = value if kind == "module-name" else "Core"
                directory = value if kind == "module-directory" else "src"
                content = {"modules": {name: [directory]}}
                problem = "modules"
            project.write_text(json.dumps(content))
            commit_settings()
            run("--format", "json", status=0 if valid else 1, contains=problem)

    project.write_text(json.dumps({"bad\x1b[31m\n\x7f": 1}))
    commit_settings()
    bad_key = subprocess.run([exe, "--repo", repo, "--format", "json"], env=env,
                             capture_output=True, check=False)
    assert bad_key.returncode == 1 and not bad_key.stdout
    assert b'bad\\x1b[31m\\x0a\\x7f' in bad_key.stderr
    assert b'\x1b' not in bad_key.stderr and b'\x7f' not in bad_key.stderr
    assert bad_key.stderr.count(b'\n') == 1

    project.write_text(json.dumps({"exclude-prefix": [f"unused-{i}/" for i in range(4000)]}))
    commit_settings()
    assert len(run("--scope", "all", "--format", "json")["analysis"]["scope"]["exclude_prefixes"]) == 4000
    bare = root / "bare"
    subprocess.run(["git", "init", "--bare", "-q", str(bare)], env=env, check=True)
    bare_result = subprocess.run([exe, "--repo", bare], env=env, capture_output=True, check=False)
    assert bare_result.returncode == 1 and not bare_result.stdout and b"bare repositories" in bare_result.stderr
    project.write_text('{broken')
    result = subprocess.run([exe, "--help"], env=env, capture_output=True, check=False)
    assert result.returncode == 0 and result.stdout and not result.stderr
    print("settings integration: precedence, root, modules, inspect and failure checks passed")

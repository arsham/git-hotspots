"""Check raw Git paths against the pinned tree: python3 -B tests/pinned-paths.py EXE.

Uses disposable SHA-1 and SHA-256 repositories and native Git rename/blob
oracles. No network, caller repository or cache is used.
"""

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

OLD = "lib/previous\tname.py"
NEW = "lib/active\tname.py"
LITERAL = "src/literal => target.py"
TARGET = "target.py"
CONTROL = 'src/"quote\\part\ncarriage\r\x1b.py"'
SOURCE = b"def pinned_function():\n    return 42\n"
LITERAL_ROOT = b"def literal_function():\n    return True\n"
LITERAL_CURRENT = LITERAL_ROOT + b"other = 1\n"
TARGET_SOURCE = b"target = 'separate file'\n"


def inspect_argument(path: str) -> str:
    return path.replace("\t", r"\t")


def verify(exe: Path, scratch: Path, object_format: str) -> None:
    repo = scratch / object_format
    repo.mkdir()
    env = {
        "PATH": os.environ["PATH"], "HOME": str(scratch), "XDG_CONFIG_HOME": str(scratch / "config"),
        "LC_ALL": "C", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
        "GIT_AUTHOR_NAME": "Fixture", "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
        "GIT_COMMITTER_NAME": "Fixture", "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
        "GIT_AUTHOR_DATE": "2024-01-01T00:00:00Z", "GIT_COMMITTER_DATE": "2024-01-01T00:00:00Z",
        "GIT_ALLOW_PROTOCOL": "", "GIT_OPTIONAL_LOCKS": "0",
    }

    def run(*args: str) -> bytes:
        result = subprocess.run(args, cwd=repo, env=env, capture_output=True, check=False, timeout=20)
        assert result.returncode == 0 and not result.stderr, (args, result.returncode, result.stderr)
        return result.stdout

    def git(*args: str) -> bytes:
        return run("git", *args)

    def report(*args: str) -> dict:
        return json.loads(run(str(exe), "--repo", ".", "--format", "json", *args))

    def put(path: str, data: bytes) -> None:
        entry = repo / path
        entry.parent.mkdir(parents=True, exist_ok=True)
        entry.write_bytes(data)

    git("-c", "init.templateDir=", "init", "-q", "-b", "main", f"--object-format={object_format}")
    put(".config/git-hotspots.json", b'{"modules":{"Lib":["lib"],"Src":["src"]}}\n')
    put(OLD, SOURCE)
    put(LITERAL, LITERAL_ROOT)
    put(TARGET, TARGET_SOURCE)
    put(CONTROL, b"pass\n")
    git("add", "-A")
    git("commit", "-qm", "root")
    root = git("rev-parse", "HEAD").decode().strip()
    git("mv", OLD, NEW)
    put(LITERAL, LITERAL_CURRENT)
    git("add", "-A")
    env.update(GIT_AUTHOR_DATE="2024-01-02T00:00:00Z", GIT_COMMITTER_DATE="2024-01-02T00:00:00Z")
    git("commit", "-qm", "rename and edit literal")
    pin = git("rev-parse", "HEAD").decode().strip()
    assert git("diff-tree", "--no-commit-id", "-r", "--name-status", "-z", "-M40%", pin) == (
        b"R100\0" + OLD.encode() + b"\0" + NEW.encode() + b"\0M\0" + LITERAL.encode() + b"\0"
    )
    blob = git("rev-parse", f"{pin}:{NEW}").decode().strip()
    size = int(git("cat-file", "-s", blob))
    assert size == len(SOURCE) and git("cat-file", "blob", blob) == SOURCE
    literal_blob = git("rev-parse", f"{pin}:{LITERAL}").decode().strip()
    assert git("cat-file", "blob", literal_blob) == LITERAL_CURRENT

    # A divergent checkout has the old path, never the renamed blob. A dirty
    # new-path decoy must not be used for size or source extraction either.
    git("switch", "-qc", "topic", root)
    put(NEW, b"def wrong_checkout():\n    pass\n# Untracked decoy\n")
    put(LITERAL, b"def wrong_checkout():\n    pass\n")

    listing = report("--limit", "20")
    assert listing["analysis"]["history"]["head"] == pin
    by_path = {row["path"]: (rank, row) for rank, row in enumerate(listing["results"], 1)}
    assert len(listing["results"]) == 5
    assert set(by_path) == {".config/git-hotspots.json", NEW, LITERAL, TARGET, CONTROL}
    rank, row = by_path[NEW]
    assert (row["change_count"], row["additions"], row["deletions"], row["current_size"]) == (2, 2, 0, size)
    assert row["lineage"]["aliases"] == [OLD] and not row["lineage"]["partial"]
    assert row["recency"]["last_changed_commit"] == pin[:12]
    assert by_path[CONTROL][1]["current_size"] == len(b"pass\n")
    assert CONTROL in {peer["path"] for peer in row["cochanges"]}
    for path, count, content in ((LITERAL, 2, LITERAL_CURRENT), (TARGET, 1, TARGET_SOURCE)):
        _, file = by_path[path]
        assert (file["change_count"], file["additions"], file["deletions"]) == (count, content.count(b"\n"), 0)
        assert file["current_size"] == len(content) and file["lineage"]["aliases"] == []

    inspect = report("--inspect", inspect_argument(OLD))
    assert inspect["inspect"] == {"requested_path": OLD, "matched_path": NEW, "rank": rank}
    assert inspect["results"] == [row]
    # Symbol providers have a narrower path contract than file inspection.
    # Test source on the literal arrow name, not the control-bearing alias.
    symbols = report("--inspect", LITERAL, "--symbols")["symbols"]
    assert "literal_function" in {item["name"] for item in symbols["items"]}
    assert "wrong_checkout" not in {item["name"] for item in symbols["items"]}
    assert symbols["provider"]["provenance"]["input"] == f"commit:{pin}:blob:{literal_blob}:path:{LITERAL}"

    lib = report("--module", "Lib")
    src = report("--module", "Src")
    assert lib["history"]["head"] == src["history"]["head"] == pin
    links = {file["name"]: file["inspect_path"] for file in lib["rows"] + src["rows"]}
    assert links[OLD] == inspect_argument(NEW) and links[NEW] == links[OLD]
    assert links[LITERAL] == LITERAL and links[CONTROL] is None
    for expected, argument in ((NEW, links[OLD]), (LITERAL, links[LITERAL])):
        linked = report("--inspect", argument)
        expected_rank, expected_row = by_path[expected]
        assert linked["inspect"]["rank"] == expected_rank and linked["results"] == [expected_row]

    print(f"{object_format}: {OLD!r} -> {NEW!r}; rank={rank}, size={size}, changes=2, aliases={[OLD]!r}; "
          f"separate ranks: {LITERAL!r}={by_path[LITERAL][0]}, {TARGET!r}={by_path[TARGET][0]}; "
          f"JSON paths round-trip: {CONTROL!r}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: python3 -B tests/pinned-paths.py EXE")
    os.umask(0o077)
    executable = Path(sys.argv[1]).resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="pinned-paths-") as temporary:
        for format_name in ("sha1", "sha256"):
            verify(executable, Path(temporary), format_name)

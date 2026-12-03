"""Exercise the CLI and a fake peer at the adapter's actual stdio boundary."""

import contextlib
import ctypes
import hashlib
import importlib.util
import json
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
URI = "file:///work/input.py"
SECRET = "SYNTHETIC_PRIVATE_PROBE"
PROTOCOL_TEXT = 'def café():\r\n    return 1\r\n"🔧"; café()\r\n' + 'zz\n' * 20
SOURCE = f'''def choose():
    return "{SECRET}"
def outer():
    def choose():
        return 2
    return choose()
choose()
factory = lambda: 0
factory()

def café():
    return 3
"🔧"; café()
obj.choose()
missing()
'''.encode().replace(b"\n", b"\r\n")


def point(line, character):
    return {"line": line, "character": character}


def location(start, end, uri=URI):
    return {"uri": uri, "range": {"start": point(*start), "end": point(*end)}}


def range_at(start_line, start_column, end_column):
    return {"start": {"line": start_line, "column": start_column}, "end": {"line": start_line, "column": end_column}}


def fake(mode, pid_file):
    Path(pid_file).write_text(str(os.getpid()))
    stdin, stdout = sys.stdin.buffer, sys.stdout.buffer

    def read():
        size = int(stdin.readline().split(b":")[1])
        assert stdin.readline() == b"\r\n"
        body = json.loads(stdin.read(size))
        assert body["jsonrpc"] == "2.0"
        return body

    def send(**message):
        data = json.dumps({"jsonrpc": "2.0", **message}).encode()
        stdout.write(f"Content-Length: {len(data)}\r\n\r\n".encode() + data)
        stdout.flush()

    init = read()
    assert init["method"] == "initialize" and init["id"] == 1
    assert init["params"]["rootUri"] is None and init["params"]["workspaceFolders"] is None
    assert init["params"]["capabilities"]["general"]["positionEncodings"] == ["utf-16"]
    send(id=1, result={"capabilities": {}})
    assert read()["method"] == "initialized"
    doc = read()["params"]["textDocument"]
    assert doc == {"uri": URI, "languageId": "python", "version": 1, "text": PROTOCOL_TEXT}
    request = read()
    assert request["id"] == 2 and request["method"] == "textDocument/definition"
    assert request["params"] == {"textDocument": {"uri": URI}, "position": point(2, 9)}

    if mode == "crash":
        os._exit(31)
    if mode == "timeout":
        time.sleep(30)
    if mode == "malformed":
        stdout.write(b"Content-Length: 2\r\n\r\n{x")
        stdout.flush()
    elif mode == "oversize":
        stdout.write(b"Content-Length: 65537\r\n\r\n")
        stdout.flush()
    elif mode == "flood":
        for _ in range(10):
            send(method="textDocument/publishDiagnostics", params={"message": "x" * 32000})
    else:
        declared = location((0, 4), (0, 8))["range"]
        inside = location((2, 6), (2, 10))
        outside = location((0, 0), (0, 1), f"file:///private/{SECRET}.py")
        replies = {
            "null": None,
            "empty": [],
            "foreign": outside,
            "link": [{"targetUri": URI, "targetRange": declared, "targetSelectionRange": declared}],
            "multiple": [inside, {"uri": URI, "range": declared}, outside, inside],
            "too_many": [location((line, 0), (line, 1)) for line in range(3, 22)],
            "surrogate": location((2, 2), (2, 6)),
            "bad_line": location((99, 0), (99, 1)),
        }
        # Diagnostics must never be forwarded to the caller.
        send(method="textDocument/publishDiagnostics", params={"message": SECRET})
        send(id=2, result=replies[mode])
    # A normal response need not be followed by server exit. The adapter owns it.
    time.sleep(30)


def load_adapter():
    spec = importlib.util.spec_from_file_location("pyright_definition", ROOT / "src/pyright_definition.py")
    adapter = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(adapter)
    return adapter


def protocol_tests(tmp):
    adapter = load_adapter()
    expected = {
        "null": "no_result", "empty": "no_result", "foreign": "outside_document", "link": "resolved",
        "multiple": "multiple", "too_many": "multiple", "timeout": TimeoutError, "crash": adapter.ProtocolError,
        "malformed": ValueError, "oversize": adapter.ProtocolError, "flood": adapter.ProtocolError,
        "surrogate": ValueError, "bad_line": adapter.ProtocolError,
    }
    for mode, outcome in expected.items():
        pid_file = tmp / mode
        deadline = time.monotonic() + (0.5 if mode == "timeout" else 3)
        try:
            got = adapter.query([sys.executable, "-I", "-S", "-B", str(Path(__file__).resolve()), "--fake", mode, str(pid_file)],
                                PROTOCOL_TEXT, 3, 13, deadline)
        except (adapter.ProtocolError, OSError, ValueError) as exc:
            assert isinstance(outcome, type) and isinstance(exc, outcome), (mode, type(exc))
        else:
            assert got["status"] == outcome and SECRET not in json.dumps(got), mode
            if mode == "link":
                assert got["ranges"] == [range_at(1, 5, 10)]
            if mode == "multiple":
                assert got["discarded_foreign"] and got["ranges"] == [range_at(1, 5, 10), range_at(3, 9, 14)]
            if mode == "too_many":
                assert got["truncated"] and len(got["ranges"]) == 16
        pid = int(pid_file.read_text())
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            pass
        else:
            raise AssertionError(f"fake peer not reaped: {mode}")


@contextlib.contextmanager
def test_adopter():
    # Reap test orphans ourselves when we deliberately kill the CLI parent.
    prctl = ctypes.CDLL(None).prctl
    previous = ctypes.c_int()
    assert prctl(37, ctypes.byref(previous), 0, 0, 0) == 0
    assert prctl(36, 1, 0, 0, 0) == 0
    try:
        yield
    finally:
        assert prctl(36, previous, 0, 0, 0) == 0


def lifecycle_tests(tmp, command, repo, env):
    # In a test-only mount namespace, substitute a controlled interpreter at the
    # CLI's fixed executable path. No product configuration selects a fake.
    python = Path("/usr/bin/python3").resolve()
    runtime = tmp / "proof-python"
    shutil.copyfile(python, runtime)
    runtime.chmod(0o755)
    shutil.copyfile(ROOT / "src/pyright_definition.py", tmp / "lifecycle-adapter.py")
    fixture = tmp / "lifecycle-interpreter"
    fixture.write_text(f"#!{runtime}\n" + (ROOT / "tests/fixtures/python_definition_lifecycle.py").read_text())
    fixture.chmod(0o755)
    launched = ["/usr/bin/bwrap", "--unshare-user", "--unshare-net", "--unshare-ipc",
                "--ro-bind", "/", "/", "--dev", "/dev", "--bind", str(tmp), str(tmp),
                "--ro-bind", str(fixture), str(python), "--", *command, "src/query.py",
                "--format", "json", "--definition-at", "6:15", "--local-lsp"]
    ready = tmp / "lifecycle-ready"
    with test_adopter():
        for mode, expected in [("timeout", "timed_out"), ("overflow", "failed"), ("parent-exit", None)]:
            ready.unlink(missing_ok=True)
            go = tmp / "lifecycle-go"
            go.unlink(missing_ok=True)
            (tmp / "lifecycle-mode").write_text(mode)
            with subprocess.Popen(launched, cwd=repo, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
                owned = {}
                try:
                    stop = time.monotonic() + 4
                    while not ready.exists() and time.monotonic() < stop and process.poll() is None:
                        time.sleep(0.01)
                    assert ready.exists(), ("lifecycle fixture did not start", mode)
                    cli, adapter, worker = json.loads(ready.read_text())
                    assert os.getpgid(adapter) == os.getpgid(worker) == adapter
                    for pid in (cli, adapter, worker):
                        owned[pid] = os.pidfd_open(pid)
                    go.touch()
                    if expected is None:
                        # Signal only the actual CLI, not its group or mount wrapper.
                        signal.pidfd_send_signal(owned[cli], signal.SIGKILL)
                    out, err = process.communicate(timeout=9)
                    if expected is not None:
                        assert process.returncode == 0 and not err, ("supervisor failed", mode)
                        observed = json.loads(out)["definition_at"]
                        assert observed["lsp"]["status"] == expected and observed["syntax"]["status"] == "found"
                        assert all(not Path(f"/proc/{pid}").exists() for pid in (adapter, worker)), ("not reaped", mode)
                    else:
                        assert process.returncode != 0
                        for pid in (adapter, worker):
                            poll = select.poll()
                            poll.register(owned[pid], select.POLLIN)
                            assert poll.poll(2000), ("survived its parent", pid)
                            _, status = os.waitpid(pid, 0)
                            assert os.WIFSIGNALED(status) and os.WTERMSIG(status) == signal.SIGKILL
                finally:
                    for fd in owned.values():
                        with contextlib.suppress(ProcessLookupError):
                            signal.pidfd_send_signal(fd, signal.SIGKILL)
                        os.close(fd)
                    if process.poll() is None:
                        process.kill()
                    process.wait()
                    for pid in owned.keys() - {process.pid}:
                        with contextlib.suppress(ChildProcessError):
                            os.waitpid(pid, 0)
    print("definition: CLI hard-killed and reaped TERM-ignoring workers; parent death stopped discovery")


def sandbox_lifetime_test(adapter, argv):
    # Exercise Bubblewrap's actual PID namespace with a benign server stand-in
    # that starts a worker. The worker signals readiness through the test pipe.
    worker = 'process.stdout.write("ready\\n"); setTimeout(() => {}, 25000);'
    server = ('const {spawn} = require("node:child_process");'
              f'spawn("/usr/bin/node", ["-e", {json.dumps(worker)}], {{stdio:["ignore","inherit","ignore"]}});'
              'setTimeout(() => {}, 25000);')
    owned = {}
    with test_adopter():
        try:
            with adapter.running([*argv[:-2], "-e", server]) as launcher:
                poll = select.poll()
                poll.register(launcher.stdout, select.POLLIN)
                assert poll.poll(3000) and launcher.stdout.readline() == b"ready\n"
                # Only inspect descendants of this specific launcher, while
                # the controlled payload is still running.
                pending = [launcher.pid]
                while pending:
                    pid = pending.pop()
                    owned[os.pidfd_open(pid)] = pid
                    pids = Path(f"/proc/{pid}/task/{pid}/children").read_text().split()
                    pending.extend(map(int, pids))
                assert len(owned) >= 3
            poll = select.poll()
            for fd in owned:
                poll.register(fd, select.POLLIN)
            stop = time.monotonic() + 3
            while owned and (remaining := stop - time.monotonic()) > 0:
                for fd, _ in poll.poll(max(1, int(remaining * 1000))):
                    pid = owned.pop(fd)
                    poll.unregister(fd)
                    os.close(fd)
                    with contextlib.suppress(ChildProcessError):
                        os.waitpid(pid, 0)
            assert not owned, "launcher exit left live sandbox processes"
        finally:
            for fd, pid in owned.items():
                with contextlib.suppress(ProcessLookupError):
                    signal.pidfd_send_signal(fd, signal.SIGKILL)
                os.close(fd)
                with contextlib.suppress(ChildProcessError):
                    os.waitpid(pid, 0)
    print("definition: killing the Bubblewrap launcher terminated its server and worker")


def cli_tests(exe, tmp, require_pyright):
    repo = tmp / "repo"
    repo.mkdir()
    home = tmp / "home"
    home.mkdir()
    metadata_tmp = tmp / "metadata"
    metadata_tmp.mkdir(mode=0o700)
    marker = tmp / "poisoned.js"
    marker.write_text(f'throw new Error("{SECRET}");')
    env = {**os.environ, "HOME": str(home), "XDG_CONFIG_HOME": str(home / "config"), "TMPDIR": str(metadata_tmp),
           "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "Fixture",
           "GIT_AUTHOR_EMAIL": "fixture@example.invalid", "GIT_COMMITTER_NAME": "Fixture",
           "GIT_COMMITTER_EMAIL": "fixture@example.invalid", "NODE_OPTIONS": f"--require={marker}"}
    for key in ("GIT_HOTSPOTS_LIMIT", "GIT_HOTSPOTS_EXCLUDE_PREFIX"):
        env.pop(key, None)

    def git(*args):
        return subprocess.run(["git", *args], cwd=repo, env=env, check=True, capture_output=True, timeout=15).stdout

    git("init", "-q", "-b", "main")
    source_dir = repo / "src"
    source_dir.mkdir()
    (source_dir / "draft.py").write_bytes(SOURCE)
    (repo / "<em>&\tname\x9b.py").write_bytes(SOURCE)
    (repo / "note.txt").write_text("not Python\n")
    git("add", ".")
    git("commit", "-qm", "fixture start")
    git("mv", "src/draft.py", "src/query.py")
    git("commit", "-qm", "rename fixture")
    target = source_dir / "query.py"
    pin = git("rev-parse", "HEAD").decode().strip()
    blob = git("rev-parse", f"{pin}:src/query.py").decode().strip()
    decoy = SOURCE + b"# uncommitted snapshot\r\n"
    target.write_bytes(decoy)
    digest = hashlib.sha256(SOURCE).hexdigest()
    command = [exe, "--repo", str(repo), "--inspect"]

    def inspect(*args, path="src/draft.py", fmt="json", prefix=()):
        p = subprocess.run([*prefix, *command, path, "--format", fmt, *args], cwd=repo, env=env,
                           check=False, capture_output=True, timeout=15)
        assert p.returncode == 0, (p.returncode, p.stderr.decode(errors="replace"))
        assert not p.stderr and SECRET.encode() not in p.stdout and os.fsencode(tmp) not in p.stdout
        assert b"file:///" not in p.stdout and b"fixture@example.invalid" not in p.stdout
        return json.loads(p.stdout) if fmt == "json" else p.stdout.decode()

    for args, hint in [
        (["--definition-at", "1:1"], "--inspect PATH"),
        (["--local-lsp"], "--definition-at LINE:COLUMN"),
        (["--inspect", "src/query.py", "--definition-at"], "positive decimal"),
        (["--inspect", "src/query.py", "--definition-at", "0:1"], "positive decimal"),
        (["--inspect", "src/query.py", "--definition-at", "1:2:3"], "positive decimal"),
        (["--inspect", "src/query.py", "--definition-at", "1:4294967296"], "positive decimal"),
        (["--definition-at", "1:1", "--explain"], "--explain cannot be combined"),
        (["--version", "--local-lsp"], "--version cannot be combined"),
    ]:
        p = subprocess.run([exe, *args], env=env, check=False, capture_output=True, timeout=15)
        assert p.returncode == 2 and not p.stdout and hint.encode() in p.stderr

    pinned = inspect("--definition-at", "6:15")
    if hasattr(os, "geteuid") and os.geteuid() != 0:
        target.chmod(0)
        try:
            assert inspect("--definition-at", "6:15") == pinned
        finally:
            target.chmod(0o644)
    else:
        print("definition: mode-000 test skipped (requires an unprivileged POSIX user)")

    for fmt in ("table", "markdown"):
        rendered = inspect("--definition-at", "6:15", path="<em>&\\tname\x9b.py", fmt=fmt)
        section = rendered.split("Definition at position\n", 1)[1]
        path_line = next(line for line in section.splitlines() if line.startswith("- Path: "))
        assert path_line == r"- Path: \x3cem\x3e\x26\x09name\x9b.py"

    baseline = inspect("--symbols")
    assert "definition_at" not in baseline and baseline["analysis"]["history"]["dirty_worktree"] is None
    assert baseline["inspect"]["matched_path"] == "src/query.py"
    assert "Definition at position" not in inspect(fmt="table")
    assert "Definition at position" not in inspect(fmt="markdown")
    augmented = inspect("--symbols", "--definition-at", "6:15")
    evidence = augmented.pop("definition_at")
    # Symbol evidence also preserves the existing contract. Its separately
    # requested names are unaffected, but definition evidence has only ranges.
    assert augmented == baseline
    assert evidence["path"] == "src/query.py" and evidence["snapshot_sha256"] == digest
    assert (evidence["commit_id"], evidence["blob_id"]) == (pin, blob)
    assert baseline["results"][0]["current_size"] == len(SOURCE)
    assert evidence["position"] == {"line": 6, "column": 15}
    assert evidence["syntax"] == {"source": "tree-sitter-python", "status": "found", "occurrence": range_at(6, 12, 18),
                                  "candidates": [range_at(1, 5, 11), range_at(4, 9, 15)], "truncated": False}
    assert evidence["lsp"]["status"] == "not_requested" and evidence["comparison"] == "not_compared"
    for fmt in ("table", "markdown"):
        text = inspect("--definition-at", "6:15", fmt=fmt)
        assert all(item in text for item in ("Definition at position", digest, "src/query.py", "6:15", "6:12-6:18",
                                             "1:5-1:11", "4:9-4:15", "not_requested", "not resolved bindings",
                                             "current integration-tree snapshot", pin, blob))
    assert inspect("--definition-at", "13:13")["definition_at"]["syntax"]["occurrence"] == range_at(13, 9, 14)
    assert inspect("--definition-at", "15:1")["definition_at"]["syntax"]["candidates"] == []
    for pos, status in [("14:5", "no_call"), ("6:18", "no_call"), ("990:1", "invalid_position"), ("6:99", "invalid_position")]:
        observed = inspect("--definition-at", pos, "--local-lsp")["definition_at"]
        assert observed["syntax"]["status"] == status and observed["lsp"]["status"] == "not_run", observed
    unsupported = inspect("--definition-at", "1:1", path="note.txt")["definition_at"]
    assert unsupported["syntax"]["status"] == "unsupported" and unsupported["snapshot_sha256"] is None

    target.unlink()
    assert inspect("--definition-at", "6:15") == pinned
    os.mkfifo(target)
    assert inspect("--definition-at", "6:15") == pinned
    target.unlink()
    outside = tmp / "outside"
    outside.mkdir()
    (outside / target.name).write_bytes(b"def decoy(): pass\ndecoy()\n")
    target.symlink_to(outside / target.name)
    assert inspect("--definition-at", "6:15") == pinned
    target.unlink()
    source_dir.rmdir()
    source_dir.symlink_to(outside)
    assert inspect("--definition-at", "6:15") == pinned
    source_dir.unlink()
    source_dir.mkdir()
    target.write_bytes(SOURCE)

    git("switch", "-qc", "variants")
    git("config", "--local", "git-hotspots.integrationBranch", "variants")

    def commit_variant():
        git("add", "-A", "--", "src")
        git("commit", "-qm", "pinned source variant")

    for content, pos, status in [
        (b"def choose(:\n", "1:5", "invalid_source"),
        (b"pick()\x00\n", "1:1", "invalid_source"),
        (b"def pick(): pass\nreturn pick()\n", "2:8", "found"),
        (b"# coding: latin-1\ndef pick(): pass\npick()\n", "3:1", "found"),
        (b"x" * (128 * 1024 + 1), "1:1", "unavailable"),
    ]:
        target.write_bytes(content)
        commit_variant()
        target.write_bytes(decoy)
        assert inspect("--definition-at", pos)["definition_at"]["syntax"]["status"] == status
    target.write_bytes(b"def f(): pass\n" * 17 + b"f()\n")
    commit_variant()
    capped = inspect("--definition-at", "18:1")["definition_at"]["syntax"]
    assert capped["truncated"] and len(capped["candidates"]) == 16 and capped["candidates"][-1] == range_at(16, 5, 6)
    target.unlink()
    target.symlink_to(outside / target.name)
    commit_variant()
    observed = inspect("--definition-at", "2:1")
    assert observed["definition_at"]["syntax"]["status"] == "unavailable"
    assert observed["definition_at"]["blob_id"] is None and observed["results"][0]["current_size"] is None
    assert any("symlink at the integration pin" in c for c in observed["results"][0]["caveats"])
    target.unlink()
    commit_variant()
    target.write_bytes(decoy)
    observed = inspect("--definition-at", "6:15")
    assert observed["definition_at"]["syntax"]["status"] == "unavailable"
    assert "path is absent at the integration pin" in observed["results"][0]["caveats"]
    target.unlink()
    git("switch", "-q", "main")
    git("config", "--local", "--unset", "git-hotspots.integrationBranch")
    target.write_bytes(decoy)

    if not require_pyright:
        return

    for pos, expected in [("6:15", range_at(4, 9, 15)), ("7:1", range_at(1, 5, 11)), ("13:13", range_at(11, 5, 10)),
                          ("9:1", range_at(8, 1, 8))]:
        result = inspect("--symbols", "--definition-at", pos, "--local-lsp")
        observed = result.pop("definition_at")
        assert baseline == result and observed["snapshot_sha256"] == digest
        assert observed["lsp"]["status"] == "resolved", (pos, observed["lsp"]["status"])
        assert observed["lsp"]["ranges"] == [expected], (pos, observed)
        assert observed["comparison"] == ("disagreement" if pos == "9:1" else "matches_candidates")
        if pos in ("6:15", "7:1"):
            assert observed["syntax"]["candidates"] == evidence["syntax"]["candidates"]
        if pos == "9:1":
            assert observed["syntax"]["candidates"] == []
    for fmt in ("table", "markdown"):
        text = inspect("--definition-at", "6:15", "--local-lsp", fmt=fmt)
        assert "resolved" in text and "Same-document ranges (1): 4:9-4:15" in text and "matches_candidates" in text
    absent = inspect("--definition-at", "15:1", "--local-lsp")["definition_at"]
    assert absent["lsp"]["status"] == "no_result" and absent["lsp"]["ranges"] == []
    assert absent["snapshot_sha256"] == digest and absent["comparison"] == "not_compared"
    print("definition: real isolated Pyright resolved inner and outer shadowing, Unicode, and an assignment disagreement; no result for an unbound call")

    # Probe the same mount builder with a synthetic payload instead of a server.
    # This does not add any alternate command to the product executable.
    adapter = load_adapter()
    argv = adapter.sandbox((repo,), time.monotonic() + 4)
    selected = adapter.package_mounts((repo,), time.monotonic() + 4)
    installed = Path(selected[1]).parent
    for overlap in (installed, installed / "dist"):
        # Exercise path selection only; do not mount or run any rejected package.
        try:
            alternative = adapter.package_mounts((repo, overlap), time.monotonic() + 4)
        except adapter.Unavailable:
            pass
        else:
            assert not adapter.overlaps(Path(alternative[1]).parent, (overlap,))
    node = Path("/usr/bin/node").resolve(strict=True)
    try:
        adapter.runtime_file(Path("/usr/bin/node"), (repo, node.parent), (Path("/usr/bin"),))
    except adapter.Unavailable:
        pass
    else:
        raise AssertionError("runtime selection admitted an overlapping protected root")
    hidden = [str(target), str(marker), "/work/input.py", "/etc/passwd", "/run", "/proc/self"]
    probe = f'''const fs = require("node:fs");
        if ({json.dumps(hidden)}.some(p => fs.existsSync(p))) process.exit(1);
        const {{HOME, PATH, PWD, TMPDIR, ...other}} = process.env;
        if (HOME !== "/home" || PATH !== "/no-path" || PWD !== "/work" || TMPDIR !== "/tmp" ||
            Object.keys(other).length || fs.readdirSync(HOME).length) process.exit(2);'''
    checked = subprocess.run([*argv[:-2], "-e", probe], env=env, check=False, capture_output=True, timeout=10)
    assert checked.returncode == 0, ("mount probe failed", checked.returncode)
    print("definition: mount probe found no checkout, host configuration, IPC directories, or on-disk document")

    # Mask the adapter executable in a test-only mount namespace. This exercises
    # missing prerequisites without hooks or overrides in the product. No LSP
    # can start here, and the test has only synthetic input.
    python = str(Path("/usr/bin/python3").resolve())
    unavailable = inspect("--symbols", "--definition-at", "6:15", "--local-lsp", prefix=(
        "/usr/bin/bwrap", "--unshare-all", "--die-with-parent", "--ro-bind", "/", "/",
        "--dev", "/dev", "--proc", "/proc", "--bind", str(metadata_tmp), str(metadata_tmp),
        "--ro-bind", str(marker), python, "--",
    ))
    observed = unavailable.pop("definition_at")
    assert baseline == unavailable and observed["syntax"] == evidence["syntax"]
    assert observed["lsp"]["status"] == "unavailable" and observed["comparison"] == "not_compared"
    print("definition: missing adapter in a test-only mount namespace preserved syntax and Git evidence")
    lifecycle_tests(tmp, command, repo, env)
    sandbox_lifetime_test(adapter, argv)

    if tracer := shutil.which("strace"):
        trace = tmp / "exec-trace"
        inspect("--definition-at", "6:15", prefix=(tracer, "-f", "-e", "trace=execve", "-o", str(trace)))
        paths = re.findall(r'execve\("([^\"]+)"', trace.read_text())
        assert exe in paths and any(Path(path).name == "git" for path in paths)
        assert all(Path(path).name in ("git-hotspots", "git") for path in paths)
        print("definition: exec trace did not start any adapter or language server in syntax-only mode")
    else:
        print("definition: optional syntax-only exec trace skipped (strace not installed)")


if __name__ == "__main__":
    if sys.argv[1] == "--fake":
        fake(*sys.argv[2:])
    else:
        assert len(sys.argv) == 2 or sys.argv[2:] == ["--require-pyright"], "usage: python3 tests/python-definition.py EXE [--require-pyright]"
        assert len(sys.argv) == 2 or sys.platform == "linux", "real proof requires Linux"
        if sys.platform not in ("linux", "darwin", "freebsd"):
            print("definition: POSIX CLI proof skipped on this platform")
            sys.exit(0)
        sys.dont_write_bytecode = True
        with tempfile.TemporaryDirectory(prefix="git-hotspots-definition-") as scratch:
            tmp = Path(scratch)
            if sys.platform == "linux":
                protocol_tests(tmp)
            cli_tests(str(Path(sys.argv[1]).resolve()), tmp, len(sys.argv) == 3)
        print("definition: CLI and synthetic protocol assertions passed")

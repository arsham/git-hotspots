"""Exercise real Git batching, recheck and serial recovery on a disposable history."""
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

WRAPPER = """#!/usr/bin/python3
import os
import subprocess
import sys
import time
from pathlib import Path

args = sys.argv[1:]
real = os.environ['FIXTURE_GIT']
mode = os.environ.get('FIXTURE_MODE', '')
local = '--no-lazy-fetch' in args
if local and mode in ('old', 'old-race'):
    sys.stderr.write('unknown option: --no-lazy-fetch\\n')
    sys.exit(129)
if 'fetch' in args:
    name = 'fetch'
elif '--no-walk=unsorted' in args:
    name = 'batch'
elif '--no-patch' in args and 'log' in args:
    name = 'walk'
elif '--numstat' in args:
    name = 'serial'
elif 'for-each-ref' in args and 'refs/replace' in args and mode == 'slow-probe':
    name = 'graph-probe'
elif any(command in args for command in ('status', 'ls-files', 'check-attr', 'hash-object', 'diff-index')):
    name = 'live-probe'
else:
    name = 'other'
with open(os.environ['FIXTURE_TRACE'], 'a', encoding='ascii') as trace:
    trace.write(f'{name} {local}\\n')
repo = os.environ['FIXTURE_REPO']

def change_fixture(*args):
    # Fault injection mutates the disposable fixture, not the candidate's view.
    env = {k: v for k, v in os.environ.items() if k != 'GIT_DIR'}
    subprocess.run([real, '-C', repo, *args], env=env, check=True)


def configure_promisor():
    change_fixture('config', 'remote.origin.url', os.environ['FIXTURE_REMOTE'])
    change_fixture('config', 'remote.origin.promisor', 'true')

if mode == 'slow-probe':
    if name == 'graph-probe':
        Path(os.environ['FIXTURE_PID']).write_text(f'{os.getpid()} {time.monotonic()}')
        time.sleep(30)
    if name == 'serial':
        with open(os.environ['FIXTURE_PID'], 'a', encoding='ascii') as marker:
            marker.write(f' {time.monotonic()}')
if name == 'serial' and mode == 'old-race':
    configure_promisor()
    # Model an older Git which does not understand the no-lazy-fetch env var.
    os.environ['GIT_NO_LAZY_FETCH'] = '0'
if name == 'batch':
    first = args.index('--no-walk=unsorted') + 1
    assert args[-1] == '--'
    last = len(args[first:-1]) < 256
    if last and mode in ('retarget', 'retarget-fail'):
        link = Path(os.environ['FIXTURE_LINK'])
        link.unlink()
        link.symlink_to(os.environ['FIXTURE_OTHER'], target_is_directory=True)
    if last and mode == 'replace-context':
        target = Path(repo)
        target.rename(target.with_name('saved-repo'))
        target.symlink_to(os.environ['FIXTURE_OTHER'], target_is_directory=True)
    if last and mode == 'promisor-retry':
        configure_promisor()
    if last and mode in ('fail', 'retarget-fail'):
        sys.stdout.write('1\\t0\\tbad.txt\\n')
        sys.stderr.write('private test marker\\n')
        sys.exit(2)
    if last and mode == 'cap':
        sys.stdout.buffer.write(b'x' * (512 * 1024 + 1))
        sys.exit(0)
    if mode == 'total' or (last and mode == 'malformed'):
        result = subprocess.run([real, *args], check=True, capture_output=True)
        last_commit = b'\\0' + args[-2].encode() + b'\\t'
        tail = result.stdout.rsplit(last_commit, 1)[1].partition(b'\\0')[2]
        separator = b'' if tail else b'\\n'
        if mode == 'total':
            # Valid numstat rows pass framing and stay below the per-child cap.
            frame = b'0\\t0\\tpadding.txt\\0'
            padding = frame * (490_000 // len(frame))
            assert len(result.stdout) + len(separator) + len(padding) < 512 * 1024
        else:
            padding = b'not a numstat row\\0'
        sys.stdout.buffer.write(result.stdout + separator + padding)
        sys.exit(0)
    if mode == 'timeout':
        with open(os.environ['FIXTURE_PID'], 'a', encoding='ascii') as marker:
            marker.write(f'{os.getpid()}\\n')
        os.close(1)
        os.close(2)
        time.sleep(30)
        sys.exit(0)
    if last and mode in ('move', 'move-fail'):
        chosen = os.environ.get('FIXTURE_SELECTED', 'refs/heads/main')
        change_fixture('update-ref', chosen, chosen + '~1')
        if mode == 'move-fail':
            sys.exit(2)
if native_trace := os.environ.get('FIXTURE_NATIVE_TRACE'):
    os.environ['GIT_TRACE2_EVENT'] = native_trace
os.execv(real, [real, *args])
"""


def make_history(git, repo):
    data = io.BytesIO()

    def commit(mark, stamp, ref=b"main", parents=b"", changes=b""):
        data.write(b"commit refs/heads/" + ref + b"\nmark :%d\n" % mark)
        data.write(b"committer Fixture <fixture@example.invalid> %d +0000\n" % stamp)
        data.write(b"data 1\nx\n" + parents + changes + b"\n")

    text = b"first\nsecond\nthird\nfourth\nfifth\nsixth\n"
    original = b'M 100644 inline "old name.txt"\ndata %d\n' % len(text) + text + b"\n"
    edited = text + b"later\n"
    rename = b'R "old name.txt" "new name.txt"\nM 100644 inline "new name.txt"\n'
    rename += b"data %d\n" % len(edited) + edited + b"\n"
    unusual = b'M 100644 inline "weird\\tfile.txt"\ndata 2\nx\n\n'
    unusual += b'M 100644 inline "weird\\nfile.txt"\ndata 2\ny\n\n'
    attrs = b"weird* -diff\n"
    policy = b"M 100644 inline .gitattributes\ndata %d\n" % len(attrs) + attrs + b"\n"
    commit(1, 100, changes=original + policy)
    commit(2, 300, parents=b"from :1\n", changes=rename)
    commit(3, 310, ref=b"side", parents=b"from :1\n", changes=unusual)
    commit(4, 300, ref=b"side", parents=b"from :3\n")  # skew, tied with its sibling
    commit(5, 400, parents=b"from :2\nmerge :4\n", changes=unusual)
    for mark in range(6, 2306):
        commit(mark, 1000 + mark, parents=b"from :%d\n" % (mark - 1))
    git(repo, "fast-import", "--quiet", data=data.getvalue())


def worker_support():
    if sys.platform != "linux" or len(os.sched_getaffinity(0)) < 2:
        return False
    try:
        os.close(os.pidfd_open(os.getpid()))
    except (AttributeError, OSError):
        return False
    for line in Path("/proc/self/cgroup").read_text().splitlines():
        if not line.startswith("0::/"):
            return False
        group = Path("/sys/fs/cgroup") / line[4:]
        for part in (group, *group.parents):
            if not part.is_relative_to("/sys/fs/cgroup"):
                break
            quota = part / "cpu.max"
            if quota.exists():
                limit, period = quota.read_text().split()
                if limit != "max" and int(limit) < 2 * int(period):
                    return False
    return True


def main():
    if not worker_support():
        print("inspect batches: skipped (requires Linux pidfds and at least two CPUs)")
        return
    exe = Path(sys.argv[1]).resolve()
    real = shutil.which("git")
    assert real and os.path.isabs(real)
    with tempfile.TemporaryDirectory(prefix="inspect-batches-") as tmp:
        scratch = Path(tmp)
        repo = scratch / "repo"
        trace = scratch / "trace"
        pid = scratch / "pid"
        env = {
            "PATH": f"{scratch}:/usr/bin:/bin", "HOME": tmp, "XDG_CONFIG_HOME": str(scratch / "xdg"),
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_OPTIONAL_LOCKS": "0", "GIT_ALLOW_PROTOCOL": "file", "LC_ALL": "C",
            "FIXTURE_GIT": real, "FIXTURE_TRACE": str(trace), "FIXTURE_PID": str(pid),
        }
        wrapper = scratch / "git"
        wrapper.write_text(WRAPPER)
        wrapper.chmod(0o700)

        def git(target, *args, data=None, extra=None):
            return subprocess.run([real, "-C", str(target), *args], env=dict(env, **(extra or {})),
                                  input=data, check=True, capture_output=True).stdout

        attrs = subprocess.run([real, "--no-lazy-fetch", "--attr-source=HEAD", "--version"],
                               env=env, capture_output=True, check=False)
        if attrs.returncode:
            print("inspect batches: skipped (Git lacks --no-lazy-fetch or --attr-source)")
            return

        repo.mkdir()
        git(repo, "-c", "init.templateDir=", "init", "-q", "-b", "main")
        git(repo, "config", "core.hooksPath", "/dev/null")
        make_history(git, repo)
        git(repo, "reset", "--hard", "HEAD")
        head = git(repo, "rev-parse", "HEAD").decode().strip()

        def run(*args, mode="", serial=False, target=repo, success=True, format_="json", extra=None, cwd=None):
            trace.write_text("")
            bound_repo = (Path(cwd or os.getcwd()) / target).resolve()
            settings = dict(env, FIXTURE_MODE=mode, FIXTURE_REPO=str(bound_repo), **(extra or {}))
            if serial:
                settings["GIT_LITERAL_PATHSPECS"] = "1"
            result = subprocess.run([str(exe), "--repo", str(target), "--format", format_, *args],
                                    env=settings, cwd=cwd, capture_output=True, check=False, timeout=20)
            assert (result.returncode == 0) == success, result.stderr
            assert b"private test marker" not in result.stderr
            if not success:
                assert not result.stdout
            logs = [tuple(line.split()) for line in trace.read_text().splitlines()
                    if not line.startswith("other ")]
            assert all(name != "live-probe" for name, _ in logs), logs
            if mode == "old-race":
                logs = [row for row in logs if row[0] != "fetch"]  # Native trace verifies rejection.
            else:
                assert all(name != "fetch" for name, _ in logs)
            return result.stdout, logs

        inspect = ("--inspect", "new name.txt")
        serial_logs = [("serial", "True")]
        expected, logs = run(*inspect, serial=True)
        assert logs == serial_logs and b'"new name.txt"' in expected and b'"old name.txt"' in expected
        actual, logs = run(*inspect)
        assert actual == expected
        assert logs == [("walk", "True"), *[("batch", "True")] * 10], logs
        for format_ in ("table", "markdown"):
            assert run(*inspect, format_=format_)[0] == run(*inspect, serial=True, format_=format_)[0]
        unusual = ("--inspect", r"weird\tfile.txt")
        unusual_output, _ = run(*unusual)
        assert unusual_output == run(*unusual, serial=True)[0]
        assert rb"weird\nfile.txt" in unusual_output  # cochange with the tab path
        row, = json.loads(unusual_output)["results"]
        assert row["additions"] == row["deletions"] == 0  # pinned binary attribute
        assert run("--limit", "10")[1] == serial_logs
        # Even on an otherwise eligible history, a definition request is a
        # provider inspection, not an ordinary uncached file inspection.
        assert run(*inspect, "--definition-at", "1:1")[1] == serial_logs
        bounds = ("--since", "HEAD~2302")
        assert run(*inspect, *bounds)[1] == serial_logs
        assert run(*inspect, mode="old") == (expected, [("serial", "False")])

        def collide(target, *refs):
            exclude = target / ".git/info/exclude"
            exclude.parent.mkdir(exist_ok=True)
            with exclude.open("a") as rules:
                for ref in refs:
                    oid = git(target, "rev-parse", ref).decode().strip()
                    rules.write(f"/{oid}\n")
                    (target / oid).write_text("ignored file, not a revision")

        collide(repo, "HEAD", "HEAD~2302")
        assert run(*inspect) == (expected, [("walk", "True"), *[("batch", "True")] * 10])
        assert run(*inspect, serial=True) == (expected, serial_logs)

        markers = ("FIXTURE_LINK", "FIXTURE_OTHER")
        link, other = scratch / "repo-link", scratch / "other-repo"
        git(scratch, "clone", "--no-local", repo.as_uri(), str(other))
        git(other, "update-ref", "HEAD", "HEAD~1")
        (other / ".config").mkdir(exist_ok=True)
        (other / ".config/git-hotspots.json").write_text('{"exclude_prefixes":["new name.txt"]}')
        for mode in ("retarget", "retarget-fail"):
            link.symlink_to(repo, target_is_directory=True)
            current, logs = run(*inspect, mode=mode, target=link, extra=dict(zip(markers, map(str, (link, other)))))
            assert link.resolve() == other and current == expected
            assert logs.count(("batch", "True")) == 10
            assert ([row for row in logs if row[0] == "serial"] == serial_logs) == mode.endswith("fail")
            link.unlink()
        _, logs = run(*inspect, mode="replace-context", success=False, extra={"FIXTURE_OTHER": str(other)})
        assert repo.resolve() == other and logs.count(("batch", "True")) == 10
        repo.unlink()
        repo.with_name("saved-repo").rename(repo)

        for mode in ("fail", "cap", "malformed", "total"):
            actual, logs = run(*inspect, mode=mode)
            assert actual == expected and logs.count(("batch", "True")) >= 9 and logs[-1:] == serial_logs, (mode, logs)
        if "--deadline" in sys.argv:
            pid.write_text("")
            actual, logs = run(*inspect, mode="timeout")
            assert actual == expected and logs[-1:] == serial_logs
            processes = pid.read_text().splitlines()
            assert 2 <= len(processes) <= 4
            assert all(not Path(f"/proc/{process}").exists() for process in processes)

        actual, logs = run(*inspect, mode="slow-probe")
        assert actual == expected and logs == [("graph-probe", "True"), *serial_logs]
        process, started, retried = pid.read_text().split()
        assert float(retried) - float(started) < 5  # a 30 s probe, not a sub-ms benchmark
        assert not Path(f"/proc/{process}").exists()
        external_attrs = Path(env["XDG_CONFIG_HOME"]) / "git/attributes"
        external_attrs.parent.mkdir(parents=True)
        external_attrs.write_text("* -diff\n")
        assert run(*inspect) == (expected, [("walk", "True"), *[("batch", "True")] * 10])
        external_attrs.unlink()

        actual, logs = run(*inspect, mode="move")
        assert logs.count(("batch", "True")) == 10
        assert actual == expected and run(*inspect, serial=True)[0] != expected
        git(repo, "update-ref", "HEAD", head)

        # A small dirty topic and a large unchecked-out integration ref prove
        # that batch admission and the walk use the pin, not caller state.
        git(repo, "branch", "trunk", head)
        git(repo, "switch", "-c", "short-topic", "HEAD~2300")
        git(repo, "config", "--local", "git-hotspots.integrationBranch", "trunk")
        git(repo, "config", "--local", "extensions.worktreeConfig", "true")
        git(repo, "config", "--worktree", "log.showRoot", "false")
        decoy = repo / "new name.txt"
        decoy.write_text("staged bytes\n")
        git(repo, "add", "--", decoy.name)
        decoy.write_text("unstaged bytes\n")
        live_attrs = repo / ".gitattributes"
        live_attrs.write_text("*.txt -diff\n")
        fake_index = scratch / "invalid-index"
        fake_index.write_text("not a Git index\n")
        topic_expected, logs = run(*inspect, serial=True)
        assert logs == serial_logs
        topic_data = json.loads(topic_expected)
        assert topic_data["analysis"]["history"]["head"] == head
        assert topic_data["results"] == json.loads(expected)["results"]
        topic_batched = (topic_expected, [("walk", "True"), *[("batch", "True")] * 10])
        assert run(*inspect) == topic_batched
        assert run(*inspect, extra={"GIT_INDEX_FILE": str(fake_index)}) == topic_batched
        assert fake_index.read_text() == "not a Git index\n"
        actual, logs = run(*inspect, mode="move-fail", extra={"FIXTURE_SELECTED": "refs/heads/trunk"})
        assert logs.count(("batch", "True")) == 10 and logs[-1:] == serial_logs
        assert actual == topic_expected and run(*inspect, serial=True)[0] != topic_expected
        git(repo, "config", "--worktree", "--unset", "log.showRoot")
        git(repo, "config", "--local", "--unset", "extensions.worktreeConfig")
        git(repo, "config", "--local", "--unset", "git-hotspots.integrationBranch")
        git(repo, "restore", "--staged", "--worktree", "--", decoy.name)
        git(repo, "restore", "--worktree", "--", live_attrs.name)
        git(repo, "switch", "main")

        git(repo, "config", "diff.algorithm", "histogram")
        assert run(*inspect) == (run(*inspect, serial=True)[0], serial_logs)
        git(repo, "config", "--unset", "diff.algorithm")
        pack_info = repo / ".git/objects/info/alternates"
        pack_info.touch()
        assert run(*inspect)[1] == serial_logs
        pack_info.unlink()
        grafts = repo / ".git/info/grafts"
        grafts.parent.mkdir(exist_ok=True)
        grafts.touch()
        assert run(*inspect)[1] == serial_logs
        grafts.unlink()
        git(repo, "replace", "side", "side~1")
        assert run(*inspect) == (run(*inspect, serial=True)[0], serial_logs)
        git(repo, "replace", "-d", "side")
        attrs = repo / ".git/info/attributes"
        attrs.parent.mkdir(exist_ok=True)
        attrs.write_text("* -diff\n")
        assert run(*inspect) == (run(*inspect, serial=True)[0], serial_logs)
        attrs.unlink()
        attrs = repo / ".gitattributes"
        attrs.write_text("* -diff\n")
        assert run(*inspect) == (expected, [("walk", "True"), *[("batch", "True")] * 10])
        git(repo, "restore", "--worktree", "--", attrs.name)
        git(repo, "branch", "edge", "HEAD~2300")
        small = scratch / "small"
        git(scratch, "clone", "--single-branch", "--branch=edge", repo.as_uri(), str(small))
        git(small, "config", "--local", "git-hotspots.integrationBranch", "edge")
        small_out, logs = run(*inspect, target=small)
        assert logs == [("walk", "True"), *serial_logs]
        collide(small, "HEAD", "HEAD~2")
        assert run(*inspect, target=small) == (small_out, logs)
        assert run(*inspect, target="", cwd=small) == (small_out, logs)

        linked = scratch / "linked\n\n"
        git(small, "worktree", "add", "--detach", str(linked), "HEAD")
        assert git(linked, "rev-parse", "--show-toplevel") == os.fsencode(linked) + b"\n"
        assert run(*inspect, target=linked) == (small_out, logs)

        separate = scratch / "separate"
        git(scratch, "clone", "--no-local", small.as_uri(), str(separate))
        git(separate, "config", "--local", "git-hotspots.integrationBranch", "edge")
        gitdir = scratch / "separate metadata\n\n"
        (separate / ".git").rename(gitdir)
        # A repository-owned gitfile, not environment redirects, binds the
        # named worktree to separate metadata. /. preserves trailing newlines.
        (separate / ".git").write_text(f"gitdir: {gitdir}/.\n")
        for option in ("--absolute-git-dir", "--git-common-dir"):
            assert git(separate, "rev-parse", option) == os.fsencode(gitdir) + b"\n"
        assert run(*inspect, target=separate) == (small_out, logs)

        shallow = scratch / "shallow"
        git(scratch, "clone", "--no-checkout", "--depth=3", "--branch=edge", repo.as_uri(), str(shallow))
        git(shallow, "checkout", "--quiet")
        git(shallow, "config", "--local", "git-hotspots.integrationBranch", "edge")
        shallow_out, logs = run(*inspect, target=shallow)
        assert logs == serial_logs and b'"is_shallow": true' in shallow_out

        # Missing non-HEAD blob: a real batch failure must be reproduced by
        # fresh serial Git, never turned into an incomplete successful report.
        original = git(repo, "rev-parse", "HEAD~2302:old name.txt").decode().strip()
        index = next((repo / ".git/objects/pack").glob("*.idx"))
        pack = index.with_suffix(".pack")
        packed = pack.read_bytes()
        pack.unlink()
        index.unlink()
        git(repo, "unpack-objects", data=packed)
        (repo / ".git/objects" / original[:2] / original[2:]).unlink()
        _, logs = run(*inspect, success=False)
        assert ("batch", "True") in logs and logs[-1:] == serial_logs
        # A real local upload-pack can supply the missing object. Confirm it
        # does in an isolated positive control before checking no-fetch routes.
        remote = scratch / "promisor"
        git(scratch, "clone", "--bare", "--no-local", other.as_uri(), str(remote))
        git(remote, "config", "uploadpack.allowAnySHA1InWant", "true")
        native = scratch / "native-git-trace"
        traced = {"FIXTURE_NATIVE_TRACE": str(native), "FIXTURE_REMOTE": remote.as_uri()}

        def has_event(argument):
            return any(event.get("event") == "child_start" and argument in event.get("argv", ())
                       for event in map(json.loads, native.read_text().splitlines()))

        def has_blob(target):
            return subprocess.run([real, "--no-lazy-fetch", "-C", str(target), "cat-file", "-e", original],
                                  env=env, capture_output=True, check=False).returncode == 0

        def promisor(target):
            git(target, "config", "remote.origin.url", remote.as_uri())
            git(target, "config", "remote.origin.promisor", "true")

        control = scratch / "positive-control"
        shutil.copytree(repo, control)
        promisor(control)
        assert not has_blob(control)
        git(control, "cat-file", "blob", original, extra={"GIT_TRACE2_EVENT": str(native)})
        assert has_event("fetch") and has_blob(control)

        for mode in ("", "promisor-retry", "old-race"):
            native.write_text("")
            if not mode:
                promisor(repo)
            _, logs = run(*inspect, mode=mode, success=False, extra=traced)
            if mode == "promisor-retry":
                assert logs.count(("batch", "True")) == 10 and logs[-1:] == serial_logs
            else:
                assert logs == ([("serial", "False")] if mode else serial_logs)
            assert has_event("fetch") == (mode == "old-race") and not has_blob(repo)
            git(repo, "config", "--unset", "remote.origin.promisor")
            git(repo, "config", "--unset", "remote.origin.url")
    print("inspect batches: exact outputs, graph and fallbacks passed")


if __name__ == "__main__":
    main()

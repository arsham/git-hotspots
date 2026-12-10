"""Compare uncached runs on trusted, clean disposable inputs; not a sandbox."""
import argparse
import hashlib
import json
import os
import re
import statistics
import subprocess
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


def git(repo, env, *args):
    return subprocess.run(
        ["git", "-C", str(repo), *args], env=env, check=True,
        capture_output=True,
    ).stdout


def config_values(repo, env, *args):
    result = subprocess.run(["git", "-C", str(repo), "config", "--null", *args],
                            env=env, capture_output=True, check=False)
    if result.returncode == 1 and not result.stdout and not result.stderr:
        return []
    result.check_returncode()
    return result.stdout.split(b"\0")[:-1]


def check_input(repo, pin, env):
    if git(repo, env, "rev-parse", "HEAD").strip().decode() != pin:
        raise ValueError("input HEAD changed or does not match its pin")
    if git(repo, env, "rev-parse", "--is-shallow-repository").strip() != b"false":
        raise ValueError("input must have complete history")
    records = config_values(repo, env, "--get-regexp", r"^(extensions\.partialclone|remote\..*\.(promisor|partialclonefilter))$")
    keys = [record.partition(b"\n")[0] for record in records]
    if any(key.endswith(b".promisor") for key in keys):
        values = config_values(repo, env, "--type=bool", "--get-regexp", r"^remote\..*\.promisor$")
        if any(not entry.startswith(b"remote./") and entry.endswith(b"\ntrue") for entry in values):
            raise ValueError("input must not be a partial clone")
    for record in records:
        key, separator, _ = record.partition(b"\n")
        if key.endswith(b".partialclonefilter") and not key.startswith(b"remote./"):
            if not separator:
                raise ValueError("invalid partial clone filter")
            raise ValueError("input must not be a partial clone")
    if b"extensions.partialclone" in keys:
        local = config_values(repo, env, "--local", "--no-includes", "--get", "extensions.partialclone")
        if local and not local[0].startswith(b"/"):
            raise ValueError("input must not be a partial clone")
    if config_values(repo, env, "--name-only", "--get-regexp", r"^filter\..*\.(clean|process)$"):
        raise ValueError("input must not configure clean or process filters")
    index = git(repo, env, "ls-files", "--stage", "-z")
    tree = git(repo, env, "ls-tree", "-r", "-z", pin)
    if any(entry.startswith(b"160000 ") for entry in (index + tree).split(b"\0")):
        raise ValueError("input must not contain submodules")
    if git(repo, env, "status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=all"):
        raise ValueError("input worktree or index is not clean")
    if git(repo, env, "ls-tree", pin, "--", ".config/git-hotspots.json"):
        raise ValueError("input has pinned project settings")


def summary(values):
    ordered = sorted(values)
    return {"median": statistics.median(ordered), "min": ordered[0], "max": ordered[-1]}


def run_workload(exe, repo, pin, env, args, repeats):
    samples = []
    digest = None
    first_output = None
    for index in range(repeats + 1):
        check_input(repo, pin, env)
        start = time.monotonic()
        process = subprocess.Popen(
            [str(exe), "--repo", str(repo), "--scope", "project", "--format", "json",
             "--progress", *args], env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
        with ThreadPoolExecutor(max_workers=2) as pool:
            stdout = pool.submit(process.stdout.read)
            stderr = pool.submit(process.stderr.read)
            _, status, usage = os.wait4(process.pid, 0)
            output, progress = stdout.result(), stderr.result()
        process.returncode = os.waitstatus_to_exitcode(status)
        elapsed = (time.monotonic() - start) * 1000
        if process.returncode:
            raise ValueError("benchmark command failed; no raw output retained")
        check_input(repo, pin, env)
        report = json.loads(output)
        history = report["analysis"]["history"]
        if history["head"] != pin or not history["integration_branch"]:
            raise ValueError("reported integration commit does not match the input pin")
        current = hashlib.sha256(output).digest()
        if digest is not None and current != digest:
            raise ValueError("report evidence changed between samples")
        digest = current
        if index == 0:
            first_output = report
        phases = {name.decode(): int(value) for name, value in re.findall(
            rb"^progress: phase ([a-z-]+) ([0-9]+)ms$", progress, re.MULTILINE)}
        done = re.search(rb"^progress: done in ([0-9]+)ms$", progress, re.MULTILINE)
        if set(phases) != {"repository-check", "git-read-parse", "score-results"} or not done:
            raise ValueError("missing expected progress timings")
        samples.append({"wall_ms": round(elapsed, 1), "rss_kib": usage.ru_maxrss,
                        "done_ms": int(done.group(1)), **phases,
                        "outside_phases_ms": round(elapsed - sum(phases.values()), 1)})
    keys = samples[0].keys()
    return first_output, digest.hex(), {"first": samples[0], "subsequent": {
        key: summary([sample[key] for sample in samples[1:]]) for key in keys}}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, required=True)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--pin", required=True, help="full commit ID of the selected integration branch, not a --since bound")
    parser.add_argument("--samples", type=int, default=7, help="subsequent new-process samples")
    oracle = parser.add_mutually_exclusive_group()
    oracle.add_argument("--write-oracle", type=Path, help="create a private comparison oracle")
    oracle.add_argument("--check-oracle", type=Path, help="compare against a private oracle")
    args = parser.parse_args()
    if args.samples < 7 or not re.fullmatch(r"[0-9a-f]{40,64}", args.pin):
        parser.error("supply a full pin and at least seven subsequent samples")
    exe, repo = args.exe.resolve(), args.repo.resolve()
    with tempfile.TemporaryDirectory(prefix="history-baseline-") as tmp:
        env = {"PATH": "/usr/bin:/bin", "HOME": tmp, "XDG_CONFIG_HOME": tmp,
               "LC_ALL": "C", "GIT_OPTIONAL_LOCKS": "0", "GIT_CONFIG_NOSYSTEM": "1",
               "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_NO_LAZY_FETCH": "1",
               "GIT_ALLOW_PROTOCOL": "file", "GIT_NO_REPLACE_OBJECTS": "1",
               "GIT_CONFIG_COUNT": "3", "GIT_CONFIG_KEY_0": "core.hooksPath",
               "GIT_CONFIG_VALUE_0": "/dev/null", "GIT_CONFIG_KEY_1": "gc.auto",
               "GIT_CONFIG_VALUE_1": "0", "GIT_CONFIG_KEY_2": "core.fsmonitor",
               "GIT_CONFIG_VALUE_2": "false"}
        check_input(repo, args.pin, env)
        count = int(git(repo, env, "rev-list", "--count", args.pin, "--"))
        report, report_digest, report_stats = run_workload(exe, repo, args.pin, env, ["--limit", "10"], args.samples)
        if not report["results"]:
            raise ValueError("report has no inspectable result")
        path = report["results"][0]["path"]
        raw_path = path.encode("utf-8") if isinstance(path, str) else bytes(path)
        inspect_args = ["--inspect", raw_path.replace(b"\t", rb"\t")]
        inspect, inspect_digest, inspect_stats = run_workload(exe, repo, args.pin, env, inspect_args, args.samples)
        if not inspect["results"]:
            raise ValueError("inspection has no result")
        if inspect["results"][0]["path"] != path:
            raise ValueError("inspection did not return the ranked path")
        check_input(repo, args.pin, env)
        evidence = {"pin": args.pin, "report": report_digest, "inspect": inspect_digest}
        if args.check_oracle and json.loads(args.check_oracle.read_text()) != evidence:
            raise ValueError("comparison evidence changed")
        if args.write_oracle:
            fd = os.open(args.write_oracle, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(fd, "w") as output:
                json.dump(evidence, output)
        print(json.dumps({"commits": count, "report_returned_files": len(report["results"]),
                          "report_limit": 10, "subsequent_samples": args.samples,
                          "report": report_stats, "inspect": inspect_stats}, indent=2))


if __name__ == "__main__":
    try:
        main()
    except ValueError as exc:
        raise SystemExit(f"baseline failed: {exc}") from None
    except (OSError, subprocess.CalledProcessError, KeyError) as exc:
        raise SystemExit(f"baseline failed: {type(exc).__name__}: input or evidence check failed") from None

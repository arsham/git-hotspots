"""Exercise the baseline harness against pinned local fixtures."""
import json
import os
import subprocess
import sys
import tempfile
from functools import partial
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIN = "fe5e9425995cad3566ed7fff9d93a29dae9bee33"


def main():
    exe = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="history-baseline-test-") as tmp:
        scratch = Path(tmp)
        env = {"PATH": os.environ["PATH"], "HOME": tmp, "LC_ALL": "C",
               "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}
        fixture_run = partial(subprocess.run, env=env)
        repo = scratch / "repo"
        fixture_run(["sh", str(ROOT / "tests/fixtures/module-repo.sh"), str(repo)], check=True)
        oracle = scratch / "oracle.json"
        command = [sys.executable, str(ROOT / "tools/history-baseline.py"), "--exe", str(exe)]

        def run(*extra, success=True, target=repo, pin=PIN):
            result = fixture_run([*command, "--repo", str(target), "--pin", pin, *extra],
                                 capture_output=True, check=False)
            assert (result.returncode == 0) == success, result.stderr.decode()
            return result

        config = ["git", "-C", str(repo), "config", "--local"]
        callback = scratch / "fsmonitor"
        marker = scratch / "fsmonitor-called"
        callback.write_text(f"#!/bin/sh\nprintf called > '{marker}'\n")
        callback.chmod(0o700)
        fixture_run([*config, "core.hooksPath", str(scratch)], check=True)
        fixture_run([*config, "core.fsmonitor", str(callback)], check=True)
        fixture_run(["git", "-C", str(repo), "status", "--porcelain"], check=True, capture_output=True)
        assert marker.exists(), "fsmonitor callback control did not run"
        marker.unlink()
        fixture_run([*config, "remote.origin.promisor", "false"], check=True)
        fixture_run([*config, "remote.backup.promisor", "yes"], check=True)
        fixture_run([*config, "--add", "remote.backup.promisor", "off"], check=True)
        assert b"partial clone" in run(success=False).stderr
        fixture_run([*config, "--replace-all", "remote.backup.promisor", "off"], check=True)
        included = scratch / "filter.config"
        included.write_text('[remote "backup"]\npartialCloneFilter = blob:none\n')
        fixture_run([*config, "include.path", str(included)], check=True)
        assert b"partial clone" in run(success=False).stderr
        included.write_text('[extensions]\npartialClone = origin\n')
        fixture_run([*config, "extensions.partialClone", "origin"], check=True)
        assert b"partial clone" in run(success=False).stderr
        fixture_run([*config, "--unset", "extensions.partialClone"], check=True)
        fixture_run([*config, "extensions.partialClone", ""], check=True)
        assert b"partial clone" in run(success=False).stderr
        fixture_run([*config, "--unset", "extensions.partialClone"], check=True)
        config_path = repo / ".git/config"
        original_config = config_path.read_text()
        config_path.write_text(original_config + "\n[extensions]\npartialClone\n")
        assert b"input or evidence check failed" in run(success=False).stderr
        config_path.write_text(original_config)
        included.write_text('[remote "/ignored"]\npromisor = true\npartialCloneFilter = blob:none\n'
                            '[extensions]\npartialClone = origin\n')
        fixture_run([*config, "extensions.partialClone", "/ignored"], check=True)
        result = json.loads(run().stdout)
        assert result["commits"] == 6
        assert not marker.exists(), "configured fsmonitor callback ran"
        fixture_run([*config, "remote./ignored.promisor", "invalid"], check=True)
        assert b"input or evidence check failed" in run(success=False).stderr
        fixture_run([*config, "--unset", "remote./ignored.promisor"], check=True)
        fixture_run([*config, "remote.valid/name.promisor", "yes"], check=True)
        assert b"partial clone" in run(success=False).stderr
        fixture_run([*config, "--unset", "remote.valid/name.promisor"], check=True)
        fixture_run([*config, "remote.valid/name.partialCloneFilter", "blob:none"], check=True)
        assert b"partial clone" in run(success=False).stderr
        fixture_run([*config, "--unset", "remote.valid/name.partialCloneFilter"], check=True)
        included.write_text('[remote "valid"]\npartialCloneFilter\n')
        assert b"invalid partial clone filter" in run(success=False).stderr
        fixture_run([*config, "--unset", "extensions.partialClone"], check=True)
        included.write_text('[extensions]\npartialClone = origin\n')

        filter_marker = scratch / "filter-called"
        filter_script = scratch / "clean-filter"
        filter_script.write_text(f"#!/bin/sh\nprintf called > '{filter_marker}'\ncat\n")
        filter_script.chmod(0o700)
        (repo / ".git/info").mkdir(exist_ok=True)
        (repo / ".git/info/attributes").write_text("b/work.txt filter=Odd.Name\n")
        fixture_run([*config, "filter.Odd.Name.clean", str(filter_script)], check=True)
        work_file = repo / "b/work.txt"
        original_work = work_file.read_bytes()
        work_file.write_bytes(b"X" + original_work[1:])
        fixture_run(["git", "-C", str(repo), "-c", "core.fsmonitor=false", "status", "--porcelain"],
                    check=True, capture_output=True)
        assert filter_marker.exists(), "clean filter control did not run"
        filter_marker.unlink()
        assert b"clean or process filters" in run(success=False).stderr
        assert not filter_marker.exists(), "baseline invoked configured clean filter"
        fixture_run([*config, "--unset", "filter.Odd.Name.clean"], check=True)
        included.write_text(f'[filter "Odd.Name"]\nprocess = {filter_script}\n')
        assert b"clean or process filters" in run(success=False).stderr
        assert not filter_marker.exists(), "baseline invoked configured process filter"
        work_file.write_bytes(original_work)
        included.write_text('[extensions]\npartialClone = origin\n')

        result = json.loads(run("--write-oracle", str(oracle)).stdout)
        assert result["commits"] == 6 and result["subsequent_samples"] == 7
        assert oracle.stat().st_mode & 0o777 == 0o600
        run("--check-oracle", str(oracle))
        evidence = json.loads(oracle.read_text())
        evidence["inspect"] = "not-the-original-digest"
        oracle.write_text(json.dumps(evidence))
        assert b"comparison evidence changed" in run("--check-oracle", str(oracle), success=False).stderr
        (repo / "untracked").write_text("changed")
        assert b"not clean" in run(success=False).stderr
        (repo / "untracked").unlink()
        fixture_run(["git", "-C", str(repo), "branch", "other", "HEAD~1"], check=True)
        fixture_run([*config, "git-hotspots.integrationBranch", "other"], check=True)
        assert b"reported integration commit does not match" in run(success=False).stderr
        fixture_run([*config, "--unset", "git-hotspots.integrationBranch"], check=True)
        fixture_run(["git", "-C", str(repo), "checkout", "--quiet", "HEAD~1"], check=True)
        assert b"HEAD changed" in run(success=False).stderr

        byte_repo = scratch / "byte-paths"
        byte_repo.mkdir()

        def byte_git(*args):
            return fixture_run(["git", "-C", str(byte_repo), *args], check=True, capture_output=True).stdout

        byte_git("-c", "init.templateDir=", "init", "-q", "-b", "main")
        (byte_repo / os.fsdecode(b"name-\xff\tfile.txt")).write_text("content\n")
        byte_git("add", "-A")
        byte_git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "raw path")
        pin = byte_git("rev-parse", "HEAD").strip().decode()
        result = json.loads(run(target=byte_repo, pin=pin).stdout)
        assert result["report_returned_files"] == 1 and result["commits"] == 1
        byte_git("update-index", "--add", "--cacheinfo", f"160000,{pin},nested")
        assert b"submodules" in run(target=byte_repo, pin=pin, success=False).stderr
        byte_git("-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", "commit", "-qm", "gitlink")
        pin = byte_git("rev-parse", "HEAD").strip().decode()
        byte_git("update-index", "--force-remove", "nested")
        assert b"submodules" in run(target=byte_repo, pin=pin, success=False).stderr
    print("history baseline fixture checks passed")


if __name__ == "__main__":
    main()

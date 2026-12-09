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
    print("history baseline fixture checks passed")


if __name__ == "__main__":
    main()

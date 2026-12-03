"""Exercise the baseline harness against the public six-commit fixture."""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PIN = "ab77efede092bfd831420cd431a8c66627cc1285"


def main():
    exe = Path(sys.argv[1]).resolve()
    with tempfile.TemporaryDirectory(prefix="history-baseline-test-") as tmp:
        scratch = Path(tmp)
        repo = scratch / "repo"
        subprocess.run(["sh", str(ROOT / "tests/fixtures/module-repo.sh"), str(repo)], check=True)
        # The generator writes an untracked module mapping; this is a file report.
        (repo / ".git-hotspots.json").unlink()
        oracle = scratch / "oracle.json"
        command = [sys.executable, str(ROOT / "tools/history-baseline.py"), "--exe", str(exe),
                   "--repo", str(repo), "--pin", PIN]

        def run(*extra, success=True):
            result = subprocess.run([*command, *extra], capture_output=True, check=False)
            assert (result.returncode == 0) == success, result.stderr.decode()
            return result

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
        subprocess.run(["git", "-C", str(repo), "branch", "other", "HEAD~1"], check=True)
        config = ["git", "-C", str(repo), "config", "--local"]
        subprocess.run([*config, "git-hotspots.integrationBranch", "other"], check=True)
        assert b"reported integration commit does not match" in run(success=False).stderr
        subprocess.run([*config, "--unset", "git-hotspots.integrationBranch"], check=True)
        subprocess.run(["git", "-C", str(repo), "checkout", "--quiet", "HEAD~1"], check=True)
        assert b"HEAD changed" in run(success=False).stderr
    print("history baseline fixture checks passed")


if __name__ == "__main__":
    main()

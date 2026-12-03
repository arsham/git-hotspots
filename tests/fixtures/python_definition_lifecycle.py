"""Test-only interpreter fixture, bound over Python inside a mount namespace."""

import importlib.util
import json
import os
import signal
import sys
import time
from pathlib import Path

scratch = Path(sys.argv[5]).parent
mode = (scratch / "lifecycle-mode").read_text()


def record(pid: int) -> None:
    temporary = scratch / "lifecycle.tmp"
    temporary.write_text(json.dumps([os.getppid(), os.getpid(), pid]))
    temporary.rename(scratch / "lifecycle-ready")


if mode in ("timeout", "overflow"):
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    worker = os.fork()
    if worker == 0:
        time.sleep(25)
        os._exit(0)
    record(worker)
    if mode == "overflow":
        stop = time.monotonic() + 10
        while not (scratch / "lifecycle-go").exists() and time.monotonic() < stop:
            time.sleep(0.01)
        os.write(1, b"x" * 8192)
    time.sleep(25)
else:
    assert mode == "parent-exit"
    # Use the exact embedded adapter from argv. Replace the discovery operation
    # only in this fixture, passing a benign sleeping child into running().
    source = scratch / "lifecycle-adapter.py"
    assert source.read_text() == sys.argv[4]
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("definition_lifecycle_fixture", source)
    adapter = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(adapter)

    def discovery(_root, _deadline):
        argv = [str(scratch / "proof-python"), "-I", "-S", "-c", "import time; time.sleep(25)"]
        with adapter.running(argv) as child:
            record(child.pid)
            child.wait()
        raise AssertionError("expected parent exit during discovery")

    adapter.sandbox = discovery
    # The actual -c invocation strips -I -S -c and the source string.
    sys.argv = sys.argv[4:]
    adapter.main()

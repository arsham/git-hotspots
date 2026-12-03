"""Embedded one-shot adapter. Only main() selects the product backend."""

import contextlib
import ctypes
import json
import os
import re
import select
import signal
import stat
import subprocess
import sys
import time
from collections.abc import Iterator
from pathlib import Path
from typing import Any

URI = "file:///work/input.py"
MAX_SOURCE = 128 * 1024
MAX_MESSAGE = 64 * 1024
MAX_TRAFFIC = 256 * 1024
MAX_RANGES = 16


class Unavailable(Exception):
    pass


class ProtocolError(Exception):
    pass


_prctl = ctypes.CDLL(None).prctl


def die_with_parent(parent: int) -> None:
    # PR_SET_PDEATHSIG is cleared by fork. Arm it in each generation, and
    # check the original parent after setting it to close the startup race.
    if _prctl(1, signal.SIGKILL, 0, 0, 0) != 0 or os.getppid() != parent:
        os._exit(1)


@contextlib.contextmanager
def running(argv: list[str]) -> Iterator[subprocess.Popen]:
    parent = os.getpid()
    # This adapter is single-threaded. Arm parent death before the exec of
    # either the trusted ELF discovery tool or the Bubblewrap launcher. Keep
    # the launcher in the CLI's private group; Bubblewrap owns its inner PID
    # namespace and is responsible for its descendants.
    child = subprocess.Popen(
        argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        cwd="/", env={}, close_fds=True, preexec_fn=lambda: die_with_parent(parent),
    )
    try:
        yield child
    finally:
        child.kill()
        child.wait()
        child.stdin.close()
        child.stdout.close()


class Pipes:
    def __init__(self, child: subprocess.Popen, deadline: float) -> None:
        self.reader = child.stdout.fileno()
        self.writer = child.stdin.fileno()
        os.set_blocking(self.reader, False)
        os.set_blocking(self.writer, False)
        self.deadline = deadline
        self.incoming = bytearray()
        self.received = 0

    def ready(self, read: bool) -> None:
        remaining = self.deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError
        # A private poll object handles large descriptor numbers as well.
        poll = select.poll()
        poll.register(self.reader if read else self.writer, select.POLLIN if read else select.POLLOUT)
        if not poll.poll(max(1, int(remaining * 1000))):
            raise TimeoutError

    def read(self) -> bytes:
        while True:
            self.ready(read=True)
            try:
                data = os.read(self.reader, 8192)
            except BlockingIOError:
                continue
            self.received += len(data)
            if self.received > MAX_TRAFFIC:
                raise ProtocolError
            return data

    def send(self, message: dict[str, Any]) -> None:
        body = json.dumps({"jsonrpc": "2.0", **message}, separators=(",", ":")).encode("ascii")
        data = memoryview(f"Content-Length: {len(body)}\r\n\r\n".encode("ascii") + body)
        while data:
            self.ready(read=False)
            try:
                data = data[os.write(self.writer, data):]
            except BlockingIOError:
                continue

    def receive(self) -> dict[str, Any]:
        def fill() -> None:
            chunk = self.read()
            if not chunk:
                raise ProtocolError
            self.incoming.extend(chunk)

        while (end := self.incoming.find(b"\r\n\r\n")) < 0:
            if len(self.incoming) > 4096:
                raise ProtocolError
            fill()
        if end > 4096:
            raise ProtocolError
        lengths = []
        for header in self.incoming[:end].split(b"\r\n"):
            key, sep, value = header.partition(b":")
            if not key or not sep:
                raise ProtocolError
            if key.lower() == b"content-length":
                lengths.append(value.strip())
        if len(lengths) != 1 or not re.fullmatch(rb"[0-9]{1,6}", lengths[0]):
            raise ProtocolError
        size = int(lengths[0])
        if size == 0 or size > MAX_MESSAGE:
            raise ProtocolError
        start = end + 4
        while len(self.incoming) < start + size:
            fill()
        message = json.loads(self.incoming[start:start + size].decode("utf-8"))
        del self.incoming[:start + size]
        if not isinstance(message, dict) or message.get("jsonrpc") != "2.0":
            raise ProtocolError
        return message

    def reply(self, request_id: int) -> Any:
        while True:
            message = self.receive()
            if "method" in message:
                # No server-initiated requests are part of this client. Drop
                # notifications (including diagnostics); fail closed on requests.
                if "id" in message or not isinstance(message["method"], str):
                    raise ProtocolError
                continue
            if (type(message.get("id")) is not int or message["id"] != request_id
                    or "error" in message or "result" not in message):
                raise ProtocolError
            return message["result"]


def point(lines: list[str], value: Any) -> tuple[int, int]:
    if not isinstance(value, dict):
        raise ProtocolError
    line, units = value.get("line"), value.get("character")
    if type(line) is not int or type(units) is not int or not 0 <= line < len(lines):
        raise ProtocolError
    encoded = lines[line].encode("utf-16-le")
    if not 0 <= units <= len(encoded) // 2:
        raise ProtocolError
    # Strict decode rejects coordinates pointing into a surrogate pair.
    prefix = encoded[:units * 2].decode("utf-16-le")
    return line + 1, len(prefix.encode("utf-8")) + 1


def coordinates(lines: list[str], value: Any) -> tuple[tuple[int, int], tuple[int, int]]:
    if not isinstance(value, dict):
        raise ProtocolError
    start, end = point(lines, value.get("start")), point(lines, value.get("end"))
    if start >= end:
        raise ProtocolError
    return start, end


def targets(lines: list[str], result: Any) -> dict[str, Any]:
    if result is None:
        result = []
    elif isinstance(result, dict):
        result = [result]
    if not isinstance(result, list) or len(result) > 256:
        raise ProtocolError
    accepted = set()
    foreign = False
    for location in result:
        if not isinstance(location, dict):
            raise ProtocolError
        link = "targetUri" in location
        uri = location.get("targetUri" if link else "uri")
        if not isinstance(uri, str) or not uri:
            raise ProtocolError
        if uri != URI:
            foreign = True
            continue
        if link:
            full_start, full_end = coordinates(lines, location.get("targetRange"))
            start, end = coordinates(lines, location.get("targetSelectionRange"))
            if not full_start <= start < end <= full_end:
                raise ProtocolError
        else:
            start, end = coordinates(lines, location.get("range"))
        accepted.add((start, end))
    status = "outside_document" if foreign else "no_result"
    if accepted:
        status = "resolved" if len(accepted) == 1 else "multiple"
    return {
        "status": status,
        "discarded_foreign": foreign,
        "truncated": len(accepted) > MAX_RANGES,
        "ranges": [
            {"start": {"line": start[0], "column": start[1]}, "end": {"line": end[0], "column": end[1]}}
            for start, end in sorted(accepted)[:MAX_RANGES]
        ],
    }


def query(argv: list[str], text: str, line: int, column: int, deadline: float) -> dict[str, Any]:
    lines = [value.removesuffix("\r") for value in text.split("\n")]
    # A byte column can select any byte in a name. Map continuation bytes to
    # the containing code point; the LSP position itself must be a boundary.
    prefix = lines[line - 1].encode("utf-8")[:column - 1].decode("utf-8", "ignore")
    position = {"line": line - 1, "character": len(prefix.encode("utf-16-le")) // 2}
    with running(argv) as child:
        pipes = Pipes(child, deadline)
        pipes.send({"id": 1, "method": "initialize", "params": {
            "processId": None, "rootUri": None, "workspaceFolders": None,
            "capabilities": {"general": {"positionEncodings": ["utf-16"]}},
        }})
        initialized = pipes.reply(1)
        caps = initialized.get("capabilities") if isinstance(initialized, dict) else None
        if not isinstance(caps, dict) or caps.get("positionEncoding", "utf-16") != "utf-16":
            raise ProtocolError
        pipes.send({"method": "initialized", "params": {}})
        pipes.send({"method": "textDocument/didOpen", "params": {"textDocument": {
            "uri": URI, "languageId": "python", "version": 1, "text": text,
        }}})
        pipes.send({"id": 2, "method": "textDocument/definition", "params": {
            "textDocument": {"uri": URI}, "position": position,
        }})
        return targets(lines, pipes.reply(2))


LIB_ROOTS = tuple(Path(p) for p in ("/lib", "/lib64", "/usr/lib", "/usr/lib64"))


def overlaps(path: Path, protected: tuple[Path, ...]) -> bool:
    return any(path.is_relative_to(root) or root.is_relative_to(path) for root in protected)


def runtime_file(path: Path, protected: tuple[Path, ...], allowed: tuple[Path, ...]) -> Path:
    resolved = path.resolve(strict=True)
    attrs = resolved.stat()
    if (not any(resolved.is_relative_to(parent) for parent in allowed)
            or overlaps(path, protected) or overlaps(resolved, protected) or not stat.S_ISREG(attrs.st_mode)
            or attrs.st_uid != 0 or attrs.st_mode & 0o022):
        raise Unavailable
    return resolved


def runtime_mounts(protected: tuple[Path, ...], deadline: float) -> list[str]:
    if any(overlaps(lib.resolve(), protected) for lib in LIB_ROOTS):
        raise Unavailable
    interpreter = {"x86_64": "/lib64/ld-linux-x86-64.so.2", "aarch64": "/lib/ld-linux-aarch64.so.1"}.get(os.uname().machine)
    if interpreter is None:
        raise Unavailable
    node = Path("/usr/bin/node")
    loader = Path(interpreter)
    mounts = {
        node: runtime_file(node, protected, (Path("/usr/bin"),)),
        loader: runtime_file(loader, protected, LIB_ROOTS),
    }
    # Enumerate the trusted Node binary's ELF dependencies without running JS,
    # a shell, or mounting all of /usr/lib. The loader sees no source or env.
    with running([str(mounts[loader]), "--list", str(mounts[node])]) as child:
        pipes = Pipes(child, deadline)
        listing = bytearray()
        while chunk := pipes.read():
            listing.extend(chunk)
            if len(listing) > 16384:
                raise Unavailable
    for entry in listing.decode("ascii").splitlines():
        name = entry.strip().split(" => ")[-1].split(" (0x")[0]
        if name.startswith("linux-vdso.so."):
            continue
        library = Path(name)
        if (".." in library.parts or not any(library.is_relative_to(parent) for parent in LIB_ROOTS)):
            raise Unavailable
        mounts[library] = runtime_file(library, protected, LIB_ROOTS)
    if len(mounts) < 3:
        raise Unavailable
    return [arg for dest, source in mounts.items() for arg in ("--ro-bind", str(source), str(dest))]


def package_mounts(protected: tuple[Path, ...], deadline: float) -> list[str]:
    paths = [Path(p) for p in ("/usr/lib/node_modules/pyright", "/usr/local/lib/node_modules/pyright")]
    # Discover the fixed Mason layout for local accounts, not an env-selected
    # HOME/PATH or an NSS lookup that could make a host network request.
    with open("/etc/passwd", "rb") as passwd:
        for entry in passwd.read(65536).split(b"\n"):
            fields = entry.split(b":")
            if len(fields) == 7 and fields[2] == str(os.getuid()).encode("ascii"):
                home = Path(os.fsdecode(fields[5]))
                if home.is_absolute():
                    paths.append(home / ".cache/nvim/mason/packages/pyright/node_modules/pyright")
                break
    for package in paths:
        if not package.is_dir():
            continue
        if package.resolve(strict=True) != package or overlaps(package, protected):
            continue
        entrypoint = package / "langserver.index.js"
        dist = package / "dist"
        if not stat.S_ISREG(entrypoint.lstat().st_mode) or not stat.S_ISDIR(dist.lstat().st_mode):
            continue
        # Mount only installed code/data. Reject symlinks, special files (in
        # particular pathname sockets) and device crossings in this input.
        dirs = [dist]
        device = dist.stat().st_dev
        count = 0
        while dirs:
            with os.scandir(dirs.pop()) as entries:
                for item in entries:
                    count += 1
                    if time.monotonic() >= deadline:
                        raise TimeoutError
                    if count > 20000:
                        raise Unavailable
                    attrs = item.stat(follow_symlinks=False)
                    if attrs.st_dev != device:
                        raise Unavailable
                    if stat.S_ISDIR(attrs.st_mode):
                        dirs.append(item.path)
                    elif not stat.S_ISREG(attrs.st_mode):
                        raise Unavailable
        return ["--ro-bind", str(entrypoint), "/pyright/langserver.index.js",
                "--ro-bind", str(dist), "/pyright/dist"]
    raise Unavailable


def sandbox(protected: tuple[Path, ...], deadline: float) -> list[str]:
    bwrap = runtime_file(Path("/usr/bin/bwrap"), protected, (Path("/usr/bin"),))
    package = package_mounts(protected, deadline)
    runtime = runtime_mounts(protected, deadline)
    return [str(bwrap), "--unshare-all", "--unshare-user", "--disable-userns", "--cap-drop", "ALL",
            "--die-with-parent", "--new-session", "--clearenv", "--setenv", "HOME", "/home",
            "--setenv", "TMPDIR", "/tmp", "--setenv", "PATH", "/no-path", "--dir", "/work",
            "--dir", "/home", "--dir", "/tmp", "--dev", "/dev", "--chdir", "/work",
            *runtime, *package, "--", "/usr/bin/node", "/pyright/langserver.index.js", "--stdio"]


def main() -> None:
    die_with_parent(int(sys.argv[4]))
    deadline = time.monotonic() + 4
    try:
        protected = tuple(Path(path).resolve(strict=True) for path in (sys.argv[1], *sys.argv[5:]))
        argv = sandbox(protected, deadline)
    except TimeoutError:
        result = {"status": "timed_out"}
    except (Unavailable, ProtocolError, OSError, UnicodeError, RuntimeError):
        result = {"status": "unavailable"}
    else:
        try:
            source = sys.stdin.buffer.read(MAX_SOURCE + 1)
            if len(source) > MAX_SOURCE:
                raise ProtocolError
            result = query(argv, source.decode("utf-8"), int(sys.argv[2]), int(sys.argv[3]), deadline)
        except TimeoutError:
            result = {"status": "timed_out"}
        except (ProtocolError, OSError, ValueError, RecursionError):
            result = {"status": "failed"}
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()

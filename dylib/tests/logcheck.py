"""Exercise the generated Wine wrapper without Wine, Steam, a prefix or a GUI."""

import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
import tempfile

MIB = 1024 * 1024
LIMIT = 50 * MIB


def require(ok, message):
    if not ok:
        raise SystemExit(f"logcheck: {message}")


def fake_wine():
    level = os.environ.get("MVK_CONFIG_LOG_LEVEL")
    if level == "3":
        # One line, much larger than the cap. Only adjacent identical lines
        # should be dropped. The final bytes have no terminating newline.
        block = b"A" * MIB
        for _ in range(160):
            sys.stdout.buffer.write(block)
        sys.stdout.buffer.write(b"\nSTART\n" + b"same\n" * 500 + b"different\nsame\n")
    sys.stdout.buffer.write(f"level={level}\nfinal-marker".encode())
    sys.stdout.buffer.flush()
    if level == "3" and os.fork() == 0:
        # Keep a real writer open until after the launcher's exit. A socket
        # handshake avoids guessing how fast a particular host writes 160 MiB.
        with socket.socket(fileno=0) as helper:
            helper.settimeout(45)
            if stat.S_ISFIFO(os.fstat(1).st_mode):
                helper.sendall(b"H")
                if helper.recv(1) == b"Q":
                    helper.sendall(b"K")
        os._exit(0)
    sys.exit(37)


def check(source, root):
    start = 'cat > "$loader_macos/launcher" <<LAUNCHER\n'
    text = source.read_text()
    require(text.count(start) == 1, "expected one launcher generator")
    body, end, _ = text.split(start)[1].partition("\nLAUNCHER\n")
    require(body and end, "incomplete launcher generator")
    wine = root / "fixture-wine"
    wine.write_text('#!/bin/sh\nexec "$CHECK_PYTHON" "$CHECK_SCRIPT" --wine\n')
    wine.chmod(0o700)
    env = dict(HOME=str(root), TMPDIR=str(root), PATH="/usr/bin:/bin",
               WINELOADER=str(wine), loader_root=str(root), loader_macos=str(root),
               CHECK_PYTHON=sys.executable, CHECK_SCRIPT=str(Path(__file__).resolve()))
    subprocess.run(["/bin/sh"], input=(start + body + end).encode(), cwd=root,
                   env=env, check=True)
    cmd = ["/bin/sh", str(root / "launcher")]
    log = root / "notproton-wine.log"
    backup = root / (log.name + ".old")
    result = subprocess.run(cmd, env=env, cwd=root, timeout=15)
    require(result.returncode == 37 and log.read_bytes() == b"level=1\nfinal-marker",
            "default log level, partial line or exit status lost")
    env["MVK_CONFIG_LOG_LEVEL"] = "3"
    parent, child = socket.socketpair()
    with parent, child:
        parent.settimeout(5)
        result = subprocess.run(cmd, env=env, cwd=root, stdin=child, timeout=30)
        child.close()
        require(result.returncode == 37, f"lost exit status: {result.returncode}")
        require(parent.recv(1) == b"H", "helper did not inherit a live log pipe")
        parent.sendall(b"Q")
        require(parent.recv(1) == b"K", "launcher waited for the inherited writer")
    require(not list(root.glob(".wine-log-pipe.*")), "FIFO left behind")
    require(set(root.glob(log.name + "*")) == {log, backup}, "expected one backup")
    for path in (log, backup):
        size = path.stat().st_size
        print(f"{path.name}: {size} bytes")
        require(0 < size <= LIMIT, f"{path.name} outside 50 MiB cap")
    require(backup.stat().st_size >= 49 * MIB, "premature rotation")
    with backup.open("rb") as stream:
        for data in iter(lambda: stream.read(MIB), b""):
            require(data.count(b"A") == len(data), "unexpected backup contents")
    data = log.read_bytes()
    suffix = b"\nSTART\nsame\ndifferent\nsame\nlevel=3\nfinal-marker"
    require(10 * MIB <= len(data) <= 11 * MIB and data.endswith(suffix)
            and data.count(b"A", 0, -len(suffix)) == len(data) - len(suffix),
            "rotation, adjacent-only dedup, override or final marker failed")
    print("PASS 160 MiB long line, one bounded backup, adjacent dedup, levels, "
          "inherited writer, final marker and exit 37")


if __name__ == "__main__":
    if sys.argv[1:] == ["--wine"]:
        fake_wine()
    require(len(sys.argv) == 2, "expected generated or packaged launcher")
    with tempfile.TemporaryDirectory(prefix="isotope-log-") as scratch:
        check(Path(sys.argv[1]), Path(scratch))

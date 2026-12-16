import argparse
import hashlib
from pathlib import Path
import struct
import subprocess
import uuid
import zlib

from continuity import run
from harness import WORK, emit, wait_for, window
from presentation import windows


def chunk(kind, payload):
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))


def main(output):
    output.mkdir()
    journal = output / "journal"
    journal.mkdir(mode=0o700)
    path = output / f"Universal Preview {uuid.uuid4().hex[:8]}.png"
    path.write_bytes(b"\x89PNG\r\n\x1a\n" +
                     chunk(b"IHDR", struct.pack(">2I5B", 96, 96, 8, 2, 0, 0, 0)) +
                     chunk(b"IDAT", zlib.compress((b"\0" + b"\x20\x80\xf0" * 96) * 96)) +
                     chunk(b"IEND", b""))
    subprocess.run(["open", "-a", "Preview", path], check=True, timeout=10)
    target = wait_for(lambda: window("Preview", path.stem), 15)
    assert target, path
    bounds = windows("Preview")[target["windowID"]]["kCGWindowBounds"]
    emit("preview-setup", target=target, brokerSHA256=hashlib.sha256((WORK / "control").read_bytes()).hexdigest())
    for mode, offset in (("type", 24), ("mark", 36)):
        run(output, journal, "preview-move", mode, target, "moveWindow",
            {"x": bounds["X"] + offset, "y": bounds["Y"] + offset})
        run(output, journal, "preview-drag", mode, target, "drag", {})


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output.resolve())

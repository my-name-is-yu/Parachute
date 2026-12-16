import argparse
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import secrets
import threading
import time


class Bridge(ThreadingHTTPServer):
    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.token = secrets.token_hex(32)
        self.lock = threading.Lock()
        self.commands = deque()
        self.frame = b""
        self.sequence = 0
        self.target = None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, status, body=b"", content_type="application/json", **headers):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        for key, value in headers.items():
            self.send_header(key.replace("_", "-"), str(value))
        self.end_headers()
        self.wfile.write(body)

    def authorized(self):
        if secrets.compare_digest(self.headers.get("Authorization", ""), "Bearer " + self.server.token):
            return True
        self.reply(403)
        return False

    def do_GET(self):
        if not self.authorized():
            return
        with self.server.lock:
            if self.path == "/target":
                return self.reply(200, json.dumps(self.server.target).encode())
            if self.path == "/next":
                body = self.server.commands.popleft() if self.server.commands else b""
                return self.reply(200 if body else 204, body)
            if self.path.startswith("/frame?after="):
                frame, sequence = self.server.frame, self.server.sequence
                if self.path == f"/frame?after={sequence}":
                    frame = b""
            else:
                return self.reply(404)
        self.reply(200 if frame else 204, frame, "image/png", X_Frame=sequence)

    def do_POST(self):
        if not self.authorized():
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= (4_000_000 if self.path == "/frame" else 64_000):
                return self.reply(413)
            body = self.rfile.read(length)
            if self.path == "/frame" and body.startswith(b"\x89PNG\r\n\x1a\n"):
                with self.server.lock:
                    self.server.frame = body
                    self.server.sequence += 1
            elif self.path == "/intent" and isinstance(json.loads(body), dict):
                with self.server.lock:
                    if len(self.server.commands) >= 64:
                        return self.reply(503)
                    self.server.commands.append(body)
            elif self.path == "/target":
                bounds = json.loads(body)
                if not isinstance(bounds, list) or len(bounds) != 4 or not all(isinstance(x, (float, int)) for x in bounds):
                    return self.reply(400)
                with self.server.lock:
                    if self.server.target is not None and self.server.target != bounds:
                        return self.reply(409)
                    self.server.target = bounds
            elif self.path == "/stage":
                row = json.loads(body)
                if not isinstance(row, dict):
                    return self.reply(400)
                row["t"] = time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)
                print(json.dumps(row), flush=True)
            else:
                return self.reply(404)
        except (ValueError, UnicodeError):
            return self.reply(400)
        self.reply(204)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("pairing_file", type=Path)
    args = parser.parse_args()
    with Bridge() as bridge:
        url = f"http://127.0.0.1:{bridge.server_port}/"
        descriptor = os.open(args.pairing_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, "w") as pairing:
            json.dump({"url": url, "token": bridge.token}, pairing)
        bridge.serve_forever()


if __name__ == "__main__":
    main()

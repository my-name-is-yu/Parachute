import argparse
from base64 import b64encode
from hashlib import sha1
from http.cookies import SimpleCookie
from http.server import ThreadingHTTPServer
import json
from secrets import token_urlsafe
from threading import Event
import time
from urllib.parse import parse_qs, urlsplit

from lab import Handler, add_preflight_arguments, serve_commands, validate_preflight_arguments


PAGE = """<!doctype html><meta charset=utf-8><title>Parachute Auth Fixture</title>
<style>
body {height: 1800px; background: magenta}
form, #entry {position: fixed; left: 12px}
form {top: 30px}
#entry {top: 72px}
</style>
<form><button>Save synthetic entry</button></form>
<input id="entry">
<script>
const index = INDEX;
const csrf = CSRF_VALUE;
const boot = crypto.randomUUID();
let connection, ticks = 0, saves = 0;
const entry = document.querySelector("#entry");
entry.value = "draft-" + index;
history.pushState({stage:"editing", index}, "", "#editing");
scrollTo(0, 165 + index * 41);
const socket = new WebSocket("ws://" + location.host + "/auth/live?tab=" + index);
socket.onmessage = e => {
  const value = JSON.parse(e.data);
  connection = value.connection;
  ticks = value.tick;
};
document.querySelector("form").onsubmit = async e => {
  e.preventDefault();
  const response = await fetch("/auth/save", {
    method:"POST", headers:{"X-Fixture-CSRF":csrf}, body:entry.value
  });
  saves = response.ok ? saves + 1 : -1;
};
setInterval(async () => {
  const response = await fetch("/auth/status", {cache:"no-store"});
  await fetch("/page-result", {method:"POST", body:JSON.stringify({
    kind:"auth-readback", index, boot, connection, ticks, saves, state:history.state, y:scrollY,
    draft:entry.value, session:response.ok, httpOnly:!document.cookie.includes("fixture_session=")
  })});
}, 350);
</script>
"""


class AuthHandler(Handler):
    def reply(self, body, mime="text/plain", cookie=None):
        data = body.encode()
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        if cookie:
            self.send_header("Set-Cookie", cookie)
        self.end_headers()
        self.wfile.write(data)

    def session(self):
        cookies = SimpleCookie()
        cookies.load(self.headers.get("Cookie", ""))
        token = cookies.get("fixture_session")
        return self.server.sessions.get(token.value) if token else None

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/auth/login":
            token = token_urlsafe(24)
            self.server.sessions[token] = token_urlsafe(24)
            self.send_response(303)
            self.send_header("Set-Cookie", f"fixture_session={token}; HttpOnly; SameSite=Strict; Path=/auth")
            self.send_header("Location", "/auth/page?tab=0")
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
        elif url.path in ("/auth/page", "/auth/status", "/auth/live"):
            if not (csrf := self.session()):
                self.send_error(401)
            elif url.path == "/auth/status":
                self.reply("authenticated")
            elif url.path == "/auth/live":
                self.live()
            else:
                tabs = parse_qs(url.query).get("tab", [])
                if len(tabs) != 1 or tabs[0] not in ("0", "1", "2"):
                    self.send_error(400)
                    return
                self.reply(PAGE.replace("INDEX", tabs[0]).replace("CSRF_VALUE", json.dumps(csrf)), "text/html")
        else:
            super().do_GET()

    def do_POST(self):
        if self.path != "/auth/save":
            return super().do_POST()
        if not (csrf := self.session()):
            self.send_error(401)
        elif self.headers.get("X-Fixture-CSRF") != csrf:
            self.send_error(403)
        elif not 0 < (length := int(self.headers.get("Content-Length", "0"))) < 1024:
            self.send_error(400)
        else:
            draft = self.rfile.read(length).decode()
            self.server.record(self.path, {"kind":"auth-save", "draft":draft})
            self.reply("saved")

    def live(self):
        key = self.headers.get("Sec-WebSocket-Key")
        if (not key or self.headers.get("Upgrade", "").lower() != "websocket" or
                self.headers.get("Origin") != "http://" + self.headers.get("Host", "")):
            self.send_error(400)
            return
        accept = b64encode(sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response_only(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        connection = token_urlsafe(12)
        for tick in range(600):
            if self.server.ended.wait(.2):
                break
            payload = json.dumps({"connection":connection, "tick":tick}).encode()
            try:
                self.connection.sendall(bytes((0x81, len(payload))) + payload)
            except OSError:
                break


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("port", nargs="?", default=49317, type=int)
    add_preflight_arguments(parser)
    args = parser.parse_args()
    validate_preflight_arguments(parser, args)
    with ThreadingHTTPServer(("127.0.0.1", args.port), AuthHandler) as server:
        server.sessions = {}
        server.ended = Event()
        url = f"http://127.0.0.1:{server.server_port}/auth/login"
        server.record = lambda path, row: print(json.dumps({
            **({"ns": time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)} if args.preflight else {}),
            "path":path, **row}), flush=True)
        try:
            if args.preflight:
                serve_commands(server, args, url)
            else:
                print(url, flush=True)
                server.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            server.ended.set()

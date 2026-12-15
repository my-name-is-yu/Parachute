import argparse
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import sqlite3
import subprocess as sp
import threading
import time

from apps import CHROME, cmd


PAGE = """<!doctype html><title>Parachute profile test</title><script>
(async () => {
  const role = location.pathname.slice(1);
  const draft = () => localStorage.getItem('draft');
  const db = await new Promise((ok, fail) => {
    const req = indexedDB.open('parachute-test', 1);
    req.onupgradeneeded = () => req.result.createObjectStore('docs');
    req.onsuccess = () => ok(req.result);
    req.onerror = fail;
  });
  const idb = (write) => new Promise((ok, fail) => {
    const tx = db.transaction('docs', write ? 'readwrite' : 'readonly');
    const store = tx.objectStore('docs');
    const req = write ? store.put(write, 'draft') : store.get('draft');
    tx.oncomplete = () => ok(req.result);
    tx.onerror = fail;
  });
  if (role === 'seed') {
    localStorage.setItem('draft', 'A draft');
    await idb('A IndexedDB');
  }
  const result = {localA: draft() === 'A draft', idbA: await idb() === 'A IndexedDB'};
  if (role === 'worker') {
    result.serverWrite = (await fetch('/doc', {method:'POST'})).ok;
    localStorage.setItem('draft', 'B draft');
    await idb('B IndexedDB');
    result.localB = draft() === 'B draft';
    result.idbB = await idb() === 'B IndexedDB';
  }
  do {
    const doc = await (await fetch('/doc', {cache:'no-store'})).json();
    result.authenticated = doc.authenticated;
    result.serverEdited = doc.edited;
    if (role !== 'human' || result.serverEdited) break;
    await new Promise(ok => setTimeout(ok, 100));
  } while (true);
  await fetch('/result/'+role, {method:'POST', body:JSON.stringify(result)});
})();
</script>""".encode()
COOKIE = "parachute_test=synthetic"


@contextmanager
def site():
    results = {}
    edited = threading.Event()

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def reply(self, payload, content_type, seed=False):
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(payload)))
            if seed:
                self.send_header("Set-Cookie", COOKIE + "; Max-Age=3600; Path=/; HttpOnly; SameSite=Strict")
            self.end_headers()
            self.wfile.write(payload)

        def authenticated(self):
            return COOKIE in self.headers.get("Cookie", "").split("; ")

        def do_GET(self):
            if self.path == "/doc":
                self.reply(json.dumps({"authenticated": self.authenticated(),
                                       "edited": edited.is_set()}).encode(), "application/json")
            elif self.path in ("/seed", "/human", "/worker"):
                self.reply(PAGE, "text/html", seed=self.path == "/seed")
            else:
                self.send_error(404)

        def do_POST(self):
            if self.path == "/doc":
                if not self.authenticated():
                    self.send_error(403)
                    return
                edited.set()
            elif self.path in ("/result/seed", "/result/human", "/result/worker"):
                size = int(self.headers.get("Content-Length", "0"))
                if not 0 < size < 1024:
                    self.send_error(400)
                    return
                results[self.path.split("/")[-1]] = json.loads(self.rfile.read(size))
            else:
                self.send_error(404)
                return
            self.send_response(204)
            self.end_headers()

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}", results
        finally:
            server.shutdown()
            thread.join()


def launch(profile, url):
    return [CHROME, f"--user-data-dir={profile}", "--no-first-run",
            "--no-default-browser-check", "--disable-background-networking", url]


@contextmanager
def chrome(profile, url, log):
    with log.open("w") as f, sp.Popen(launch(profile, url), stdout=f, stderr=f) as proc:
        try:
            yield proc
        finally:
            if proc.poll() is None:
                try:
                    cmd("windows", "quit-probe", proc.pid).check_returncode()
                    proc.wait(timeout=8)
                finally:
                    if proc.poll() is None:
                        proc.terminate()
                        proc.wait(timeout=8)


def wait_result(results, *roles):
    for _ in range(150):
        if all(role in results for role in roles):
            return
        time.sleep(.1)
    raise RuntimeError(f"expected {roles}, got {results}")


def count(profile, database, query, params):
    path = profile / "Default" / database
    with sqlite3.connect(f"{path.as_uri()}?mode=ro", uri=True) as db:
        return db.execute(query, params).fetchone()[0]


def trial(out):
    original, worker = (out / "A").resolve(), (out / "B").resolve()
    with site() as (url, results):
        with chrome(original, url + "/seed", out / "seed.log"):
            wait_result(results, "seed")
        encrypted = count(original, "Cookies",
            "SELECT count(*) FROM cookies WHERE name=? AND value='' AND length(encrypted_value)>0",
            ("parachute_test",))
        sp.run(["cp", "-cR", original, worker], check=True)
        with chrome(original, url + "/human", out / "human.log") as a:
            with chrome(worker, url + "/worker", out / "worker.log") as b:
                wait_result(results, "worker", "human")
                distinct = a.pid != b.pid and a.poll() is None and b.poll() is None
        visits = [count(p, "History", "SELECT count(*) FROM urls WHERE url=?", (url + "/worker",))
                  for p in (original, worker)]
        return {"encryptedCookie": encrypted == 1, "distinct": distinct,
                "states": results, "workerVisitInA": bool(visits[0]), "workerVisitInB": bool(visits[1])}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("out", type=Path)
    parser.add_argument("--isolated-synthetic-vm", action="store_true", required=True)
    args = parser.parse_args()
    args.out.mkdir()
    for i in range(1, 4):
        out = args.out / str(i)
        out.mkdir()
        try:
            result = trial(out)
        except (OSError, RuntimeError, sp.SubprocessError, sqlite3.Error) as e:
            result = {"error": str(e)}
        (out / "result.json").write_text(json.dumps(result) + "\n")
        print(i, result, flush=True)


if __name__ == "__main__":
    main()

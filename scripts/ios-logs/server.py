#!/usr/bin/env python3
"""Takes the logs Rise for iPhone sends with Send Logs, on a server of your own.

A PUT to /logs with the token and a zip keeps the zip and unpacks it beside it, in a folder named
for when it came and which build sent it. It only ever takes logs: nothing here can be read back
over HTTP, so the token in the app can't be used to see them. `scripts/ios-logs.py` fetches them over ssh.
Setting it up is in docs/iOSLogs.md; RISE_LOGS_TOKEN comes from the service's environment file.
"""
import datetime
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import shutil
import tempfile
import threading
import zipfile

FOLDER = Path(os.environ.get("RISE_LOGS_FOLDER", "/srv/rise-logs"))
TOKEN = os.environ["RISE_LOGS_TOKEN"]
PORT = int(os.environ.get("RISE_LOGS_PORT", "8640"))
LARGEST = 64 * 1024 * 1024
LARGEST_UNPACKED = 512 * 1024 * 1024
KEPT = 40
receiving = threading.Lock()


def unpack(package: Path, folder: Path):
    """The zip's files, each kept inside `folder` whatever its name says, and no more than is sensible."""
    with zipfile.ZipFile(package) as archive:
        files = [entry for entry in archive.infolist() if not entry.is_dir()]
        if len(files) > 500 or sum(entry.file_size for entry in files) > LARGEST_UNPACKED:
            raise ValueError("too much in it")
        for entry in files:
            # The app zips one folder: what's in it goes straight into this one.
            parts = [part for part in entry.filename.split("/") if part not in ("", ".", "..")]
            parts = parts[1:] if len(parts) > 1 else parts
            target = folder.joinpath(*parts)
            target.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(entry) as source, open(target, "wb") as copy:
                shutil.copyfileobj(source, copy)


def prune():
    for old in sorted(FOLDER.glob("*.zip"))[:-KEPT]:
        old.unlink(missing_ok=True)
        shutil.rmtree(old.with_suffix(""), ignore_errors=True)


class Handler(BaseHTTPRequestHandler):
    server_version = "RiseLogs"
    sys_version = ""
    timeout = 120

    def answer(self, status, **body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def do_GET(self):
        self.answer(200, ok=True) if self.path == "/health" else self.answer(404, error="Nothing here.")

    def do_PUT(self):
        given = self.headers.get("Authorization", "").removeprefix("Bearer ")
        if self.path != "/logs":
            return self.answer(404, error="Nothing here.")
        if not hmac.compare_digest(given.encode(), TOKEN.encode()):
            return self.answer(401, error="That token isn't right.")
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.answer(411, error="How long it is has to be said.")
        if not 0 < length <= LARGEST:
            return self.answer(413, error="The logs are too big.")
        with receiving:
            self.receive(length)

    def receive(self, length):
        FOLDER.mkdir(parents=True, exist_ok=True)
        build = re.sub(r"[^0-9A-Za-z.-]", "", self.headers.get("X-Rise-Build", ""))[:32] or "unknown"
        name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d-%H%M%S") + "-b" + build
        with tempfile.NamedTemporaryFile(dir=FOLDER, prefix=".arriving-", delete=False) as part:
            left = length
            while left and (data := self.rfile.read(min(left, 1 << 20))):
                part.write(data)
                left -= len(data)
        package = Path(part.name)
        try:
            if left:
                return self.answer(400, error="It stopped arriving partway.")
            folder = FOLDER / name
            try:
                unpack(package, folder)
            except (zipfile.BadZipFile, ValueError, OSError) as error:
                shutil.rmtree(folder, ignore_errors=True)
                return self.answer(400, error=f"It couldn't be unpacked: {error}")
            package.chmod(0o640)
            package.rename(FOLDER / f"{name}.zip")
            prune()
            print(f"{name}: {length} bytes", flush=True)
            self.answer(200, name=name)
        finally:
            package.unlink(missing_ok=True)

    def log_message(self, format, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()

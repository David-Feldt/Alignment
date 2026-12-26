#!/usr/bin/env python3
"""Holds the newest message from Alignment on the iPhone and from Alignment Hub on
the Mac, so they can sync without being awake together. See SERVER.md.

    alignment-mailbox.py [--data ~/alignment-mailbox] [--port 43188]

Messages arrive encrypted with keys this machine never has. It listens only on
this machine; `tailscale serve` is what lets your own devices reach it.
"""
import argparse
import os
import re
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MAX_BYTES = 32 * 1024 * 1024
# One per pairing key. A few, so resetting the key works, but not without end.
MAX_MAILBOXES = 8
# The first part comes from the pairing key, so only paired devices know it.
ROUTE = re.compile(r"/([0-9a-f]{64})/(phone|mac)")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 30
    data: Path

    def do_GET(self):
        path = self.message()
        if path is None:
            return self.reply(404)
        try:
            self.reply(200, path.read_bytes())
        except FileNotFoundError:
            self.reply(404)

    def do_PUT(self):
        # Closed on refusal, since the body hasn't been read.
        self.close_connection = True
        path = self.message()
        if path is None:
            return self.reply(404)
        length = self.headers.get("Content-Length", "")
        if not re.fullmatch(r"[0-9]{1,12}", length):
            return self.reply(411)
        if int(length) > MAX_BYTES:
            return self.reply(413)
        if not path.parent.exists() and sum(1 for _ in self.data.iterdir()) >= MAX_MAILBOXES:
            return self.reply(507)
        body = self.rfile.read(int(length))
        if len(body) != int(length):
            return
        path.parent.mkdir(mode=0o700, exist_ok=True)
        # Replaced in one step, so a reader never gets half a message.
        handle, temporary = tempfile.mkstemp(dir=path.parent)
        try:
            with os.fdopen(handle, "wb") as file:
                file.write(body)
            os.replace(temporary, path)
        except BaseException:
            os.unlink(temporary)
            raise
        self.close_connection = False
        self.reply(204)

    def message(self):
        match = ROUTE.fullmatch(self.path)
        return self.data / match[1] / match[2] if match else None

    def reply(self, status, body=b""):
        self.send_response(status)
        if status != 204:
            self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if self.close_connection:
            self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass  # Paths are secret.


def main():
    parser = argparse.ArgumentParser(description="Mailbox for Alignment")
    parser.add_argument("--data", type=Path, default=Path.home() / "alignment-mailbox")
    parser.add_argument("--port", type=int, default=43188)
    options = parser.parse_args()
    options.data.mkdir(mode=0o700, parents=True, exist_ok=True)
    Handler.data = options.data
    server = ThreadingHTTPServer(("127.0.0.1", options.port), Handler)
    server.daemon_threads = True
    print(f"Listening on 127.0.0.1:{server.server_port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()

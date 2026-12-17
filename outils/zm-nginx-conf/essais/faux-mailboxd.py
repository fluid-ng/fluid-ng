#!/usr/bin/env python3
"""A fake mailboxd for the proxy test: answers 404 to everything, with its own marker in the body, and logs each
request it receives (method, path, whether a cookie of the console came with it).

Usage: faux-mailboxd.py <port> <log file>
"""
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, LOG = int(sys.argv[1]), sys.argv[2]
BODY = b"faux-mailboxd 404\n"


class Handler(BaseHTTPRequestHandler):
    def answer(self):
        cookie = "cookie-console" if "ngadmin_" in self.headers.get("Cookie", "") else "sans-cookie-console"
        with open(LOG, "a", encoding="utf-8") as f:
            f.write("%s %s %s\n" % (self.command, self.path, cookie))
        self.send_response(404)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(BODY)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(BODY)

    do_GET = do_POST = do_HEAD = do_OPTIONS = answer

    def log_message(self, *args):
        pass


ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()

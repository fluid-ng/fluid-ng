#!/usr/bin/env python3
"""Fake backends for the nginx 1.30 bench: a mailboxd and the route lookup handler of nginx.

Usage: faux-backend.py <mailboxd port> <lookup port> <imap port> <pop3 port> <memcache port> <log file>
                       <document server port> <webmail unix socket>

mailboxd answers 200 to every HTTP request, keeps HTTP/1.1 connections open, and logs one line per request:
"web <method> <path> <request version> <client port> <Connection header or ->". The client port tells whether
nginx reused a connection.
The lookup handler answers as NginxLookupExtension does: Auth-Status OK and the route of the fake mailboxd for
HTTP, of the fake IMAP or POP3 server for those protocols. It logs
"lookup <Auth-Method> <Auth-User> <Auth-Protocol>".
The IMAP server takes any LOGIN or AUTHENTICATE PLAIN, logs "imap <command>" (never the password), and answers
CAPABILITY, ID, NOOP, SELECT and LOGOUT.
The POP3 server takes any USER and PASS or AUTH PLAIN, logs "pop3 <command>" (never the password), and answers
XOIP, CAPA, STAT and QUIT.
The Document Server answers GET /healthcheck with "true", turns an "Upgrade: websocket" request into a 101 and
echoes what follows, and logs "ds <method> <path> <Upgrade or -> <X-Forwarded-Prefix or ->".
The webmail listens on a Unix socket, reads the whole body and logs
"front <method> <path> <body length> <X-Forwarded-Proto or ->".
memcache speaks the text commands nginx sends (get, add, incr, decr, delete), keeps expiry, and logs
"memcache <command> <key>": the route cache and the login counters of the mail throttle live there.
"""
import os
import re
import socketserver
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

WEB, LOOKUP, IMAP, POP3, MEMCACHE, LOG = (int(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3]), int(sys.argv[4]),
                                           int(sys.argv[5]), sys.argv[6])
DS, FRONT = int(sys.argv[7]), sys.argv[8]
LOCK = threading.Lock()


def log(line):
    with LOCK, open(LOG, "a", encoding="utf-8") as f:
        f.write(line + "\n")


class Mailboxd(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self):
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            self.rfile.read(n)
        log("web %s %s %s %d %s" % (self.command, self.path, self.request_version, self.client_address[1],
                                    self.headers.get("Connection", "-")))
        body = b"faux-mailboxd 200\n"
        self.send_response(200)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    do_GET = do_POST = do_HEAD = answer

    def log_message(self, *args):
        pass


class Lookup(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"

    def do_GET(self):
        proto = self.headers.get("Auth-Protocol", "-")
        log("lookup %s %s %s" % (self.headers.get("Auth-Method", "-"), self.headers.get("Auth-User", "-"), proto))
        port = IMAP if proto.startswith("imap") else POP3 if proto.startswith("pop3") else WEB
        self.send_response(200)
        self.send_header("Auth-Status", "OK")
        self.send_header("Auth-Server", "127.0.0.1")
        self.send_header("Auth-Port", str(port))
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *args):
        pass


class Imap(socketserver.StreamRequestHandler):
    def send(self, line):
        self.wfile.write(line.encode() + b"\r\n")

    def command(self):
        """One command, its literals ({n} with a continuation, {n+} without) read in; the literals' bytes are
        replaced by "*" so that nothing of a password reaches the log."""
        out = b""
        while True:
            raw = self.rfile.readline()
            if not raw:
                return None
            line = raw.rstrip(b"\r\n")
            m = re.search(rb"\{(\d+)(\+?)\}$", line)
            if not m:
                return (out + line).decode(errors="replace")
            if not m.group(2):
                self.send("+ go ahead")
            self.rfile.read(int(m.group(1)))
            out += line[:m.start()] + b"*"

    def handle(self):
        try:
            self.session()
        except (BrokenPipeError, ConnectionResetError):
            pass  # the client may leave right after LOGOUT

    def session(self):
        self.send("* OK faux-imap ready")
        while True:
            raw = self.command()
            if raw is None:
                return
            parts = raw.split(" ", 2)
            tag = parts[0]
            cmd = parts[1].upper() if len(parts) > 1 else ""
            log("imap %s" % cmd)
            if cmd == "CAPABILITY":
                self.send("* CAPABILITY IMAP4rev1 ID LITERAL+ AUTH=PLAIN")
                self.send("%s OK CAPABILITY completed" % tag)
            elif cmd == "ID":
                self.send('* ID ("name" "faux-imap")')
                self.send("%s OK ID completed" % tag)
            elif cmd == "LOGIN":
                self.send("%s OK [CAPABILITY IMAP4rev1 ID] LOGIN completed" % tag)
            elif cmd == "AUTHENTICATE":
                if len(parts) < 3 or " " not in parts[2]:
                    self.send("+ ")
                    self.rfile.readline()
                self.send("%s OK AUTHENTICATE completed" % tag)
            elif cmd == "SELECT":
                self.send("* 0 EXISTS")
                self.send("%s OK [READ-WRITE] SELECT completed" % tag)
            elif cmd == "LOGOUT":
                self.send("* BYE faux-imap")
                self.send("%s OK LOGOUT completed" % tag)
                return
            else:
                self.send("%s OK %s completed" % (tag, cmd or "NOOP"))


class Pop3(socketserver.StreamRequestHandler):
    def send(self, line):
        self.wfile.write(line.encode() + b"\r\n")

    def handle(self):
        try:
            self.session()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def session(self):
        self.send("+OK faux-pop3 ready")
        while True:
            raw = self.rfile.readline()
            if not raw:
                return
            words = raw.decode(errors="replace").split()
            cmd = words[0].upper() if words else ""
            log("pop3 %s" % cmd)
            if cmd == "CAPA":
                for line in ("+OK", "USER", "SASL PLAIN", "."):
                    self.send(line)
            elif cmd == "AUTH":
                if len(words) < 3:
                    self.send("+ ")
                    self.rfile.readline()
                self.send("+OK logged in")
            elif cmd == "STAT":
                self.send("+OK 0 0")
            elif cmd == "QUIT":
                self.send("+OK faux-pop3 bye")
                return
            else:
                self.send("+OK")


class DocumentServer(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        upgrade = self.headers.get("Upgrade", "-")
        log("ds GET %s %s %s" % (self.path, upgrade, self.headers.get("X-Forwarded-Prefix", "-")))
        if upgrade.lower() == "websocket":
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.end_headers()
            self.wfile.flush()
            data = self.connection.recv(64)
            self.connection.sendall(data)
            self.close_connection = True
            return
        body = b"true"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


class Front(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def address_string(self):
        return "unix"

    def answer(self):
        n = 0
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            while True:
                size = int(self.rfile.readline().split(b";")[0], 16)
                if size == 0:
                    self.rfile.readline()
                    break
                n += len(self.rfile.read(size))
                self.rfile.readline()
        else:
            left = int(self.headers.get("Content-Length") or 0)
            while left:
                chunk = self.rfile.read(min(left, 65536))
                if not chunk:
                    break
                n += len(chunk)
                left -= len(chunk)
        log("front %s %s %d %s" % (self.command, self.path, n, self.headers.get("X-Forwarded-Proto", "-")))
        body = b"faux-front 200\n"
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = answer

    def log_message(self, *args):
        pass


class ThreadingUnixHTTP(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True

    def get_request(self):
        conn, _ = super().get_request()
        return conn, ("unix", 0)


STORE = {}


class Memcache(socketserver.StreamRequestHandler):
    def reply(self, line):
        self.wfile.write(line.encode() + b"\r\n")

    def handle(self):
        while True:
            raw = self.rfile.readline()
            if not raw:
                return
            words = raw.decode(errors="replace").split()
            if not words:
                continue
            cmd, key = words[0], (words[1] if len(words) > 1 else "")
            log("memcache %s %s" % (cmd, key))
            now = time.time()
            with LOCK:
                for k in [k for k, (_, exp) in STORE.items() if exp and exp <= now]:
                    del STORE[k]
                item = STORE.get(key)
                if cmd == "get":
                    out = ["VALUE %s 0 %d" % (key, len(item[0])), item[0]] if item else []
                    out.append("END")
                elif cmd == "add":
                    data = self.rfile.read(int(words[4]) + 2)[:-2].decode(errors="replace")
                    ttl = int(words[3])
                    if item:
                        out = ["NOT_STORED"]
                    else:
                        STORE[key] = (data, now + ttl if ttl > 0 else 0)
                        out = ["STORED"]
                elif cmd in ("incr", "decr"):
                    if not item:
                        out = ["NOT_FOUND"]
                    else:
                        v = int(item[0]) + (1 if cmd == "incr" else -1) * int(words[2])
                        v = max(v, 0)
                        STORE[key] = (str(v), item[1])
                        out = [str(v)]
                elif cmd == "delete":
                    out = ["DELETED" if STORE.pop(key, None) else "NOT_FOUND"]
                else:
                    out = ["ERROR"]
            for line in out:
                self.reply(line)


class ThreadingTCP(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True


for target in (lambda: ThreadingHTTPServer(("127.0.0.1", LOOKUP), Lookup).serve_forever(),
               lambda: ThreadingTCP(("127.0.0.1", IMAP), Imap).serve_forever(),
               lambda: ThreadingTCP(("127.0.0.1", POP3), Pop3).serve_forever(),
               lambda: ThreadingHTTPServer(("127.0.0.1", DS), DocumentServer).serve_forever(),
               lambda: ThreadingTCP(("127.0.0.1", MEMCACHE), Memcache).serve_forever()):
    threading.Thread(target=target, daemon=True).start()
if os.path.exists(FRONT):
    os.unlink(FRONT)
front = ThreadingUnixHTTP(FRONT, Front)
os.chmod(FRONT, 0o666)
threading.Thread(target=front.serve_forever, daemon=True).start()
ThreadingHTTPServer(("127.0.0.1", WEB), Mailboxd).serve_forever()

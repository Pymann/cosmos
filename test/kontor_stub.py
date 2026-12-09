#!/usr/bin/env python3
"""Ersatz fuer kontor, nur fuer die Abnahme deploy/server/test_install.sh
(doc/spec/112 §112.7, §112.10).

Das echte kontor ist ein privates Repository und im CI-Job von cosmos nicht
ladbar.  Nachgebildet ist genau der Teil, den die Server-Einrichtung benutzt
(kontor README, „API", „Run certificates"; kontor doc/spec/run_certs.md):

  HTTPS mit freiwilligem Client-Zertifikat (RC-09)
  POST   /api/v1/run-certs          Bearer-Token noetig; signiert den CSR fuer
                                    {scope, ttl_s} mit einer eigenen Lauf-CA
                                    (openssl), URI kontor:run-cert?scope=<scope>
  DELETE /api/v1/run-certs/<serial> Bearer-Token noetig; sperrt
  PUT    /generic/<pfad>            NUR mit einem Lauf-Zertifikat, dessen Bereich
                                    den Pfad deckt (RC-06) - ein Token reicht
                                    hier nicht: die Abnahme soll zeigen, dass
                                    die Schritte ohne Token hochladen
  GET    /generic/<pfad>            anonym (auth.anonymous: reader)
  GET    /api/v1/health

Jeder PUT steht als eine Zeile „PUT <pfad> <sha256> <serial>" in
<daten>/puts.log, jede Ausstellung als „ISSUE <serial> <scope> <ttl>", jede
Sperre als „REVOKE <serial>".

  kontor_stub.py <port> <daten-verzeichnis> <token-datei> <server.crt> <server.key>
"""
import hashlib
import http.server
import json
import os
import ssl
import subprocess
import sys
import tempfile
import threading
import time

PORT = int(sys.argv[1])
DATA = os.path.abspath(sys.argv[2])
TOKEN = open(sys.argv[3]).read().strip()
SERVER_CRT, SERVER_KEY = sys.argv[4], sys.argv[5]
os.makedirs(os.path.join(DATA, "generic"), exist_ok=True)
RUNCA = os.path.join(DATA, "run-ca")
os.makedirs(RUNCA, exist_ok=True)
CA_CRT, CA_KEY = os.path.join(RUNCA, "ca.crt"), os.path.join(RUNCA, "ca.key")
if not os.path.exists(CA_CRT):
    subprocess.run(["openssl", "req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:P-256",
                    "-nodes", "-days", "2", "-subj", "/CN=kontor-run-ca-stub", "-keyout", CA_KEY,
                    "-out", CA_CRT, "-addext", "basicConstraints=critical,CA:TRUE,pathlen:0",
                    "-addext", "keyUsage=critical,keyCertSign,cRLSign"], check=True, capture_output=True)
ISSUED = {}  # serial (lower hex) -> {"scope", "until", "revoked"}
LOCK = threading.Lock()


def log(line):
    with open(os.path.join(DATA, "puts.log"), "a") as f:
        f.write(line + "\n")


def target(path):
    for prefix in ("/api/v1/generic/", "/generic/"):
        if path.startswith(prefix):
            rel = path[len(prefix):]
            break
    else:
        return None, None
    parts = [p for p in rel.split("/") if p]
    if not parts or any(p in (".", "..") for p in parts):
        return None, None
    return os.path.join(DATA, "generic", *parts), "generic/" + "/".join(parts)


def covers(scope, resource):
    return resource == scope or resource.startswith(scope + "/")


def sign(csr_pem, scope, ttl):
    with tempfile.TemporaryDirectory() as tmp:
        csr, ext, crt = (os.path.join(tmp, n) for n in ("req.csr", "ext", "out.crt"))
        open(csr, "w").write(csr_pem)
        if subprocess.run(["openssl", "req", "-in", csr, "-verify", "-noout"], capture_output=True).returncode:
            return None, "csr signature does not verify"
        open(ext, "w").write("basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\n"
                             "extendedKeyUsage=clientAuth\nsubjectAltName=URI:kontor:run-cert?scope=%s\n" % scope)
        serial = os.urandom(16).hex()
        serial = "%x" % (int(serial, 16) >> 1)
        days_end = time.strftime("%Y%m%d%H%M%SZ", time.gmtime(time.time() + ttl))
        days_start = time.strftime("%Y%m%d%H%M%SZ", time.gmtime(time.time() - 60))
        r = subprocess.run(["openssl", "x509", "-req", "-in", csr, "-CA", CA_CRT, "-CAkey", CA_KEY,
                            "-set_serial", "0x" + serial, "-not_before", days_start, "-not_after", days_end,
                            "-subj", "/CN=run-cert", "-extfile", ext, "-out", crt], capture_output=True)
        if r.returncode:
            # openssl < 3.4 kennt -not_before/-not_after bei x509 nicht: dann Tage
            r = subprocess.run(["openssl", "x509", "-req", "-in", csr, "-CA", CA_CRT, "-CAkey", CA_KEY,
                                "-set_serial", "0x" + serial, "-days", "1",
                                "-extfile", ext, "-out", crt], capture_output=True)
        if r.returncode:
            return None, r.stderr.decode(errors="replace")
        return (serial, open(crt).read()), ""


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def reply(self, code, body=b"", ctype="application/json", digest=""):
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        if digest:  # wie kontor: send_blob setzt x-checksum-sha256
            self.send_header("x-checksum-sha256", digest)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def body(self):
        n = int(self.headers.get("Content-Length", "0"))
        return self.rfile.read(n)

    def bearer_ok(self):
        return self.headers.get("Authorization", "") == "Bearer " + TOKEN

    def cert_scope(self):
        """Der Bereich des Lauf-Zertifikats, "" ohne, None wenn ungueltig."""
        peer = self.connection.getpeercert()
        if not peer:
            return ""
        serial = peer.get("serialNumber", "").lower().lstrip("0")
        uris = [v for k, v in peer.get("subjectAltName", ()) if k == "URI"]
        with LOCK:
            rec = ISSUED.get(serial)
        if not rec or rec["revoked"] or rec["until"] < time.time():
            return None
        if uris != ["kontor:run-cert?scope=" + rec["scope"]]:
            return None
        self.serial = serial
        return rec["scope"]

    def do_GET(self):
        if self.path == "/api/v1/health":
            return self.reply(200, b'{"status":"ok"}')
        dest, _ = target(self.path)
        if dest is None or not os.path.isfile(dest):
            return self.reply(404, b'{"error":"not found","code":"not_found"}')
        with open(dest, "rb") as f:
            data = f.read()
        self.reply(200, data, "application/octet-stream", hashlib.sha256(data).hexdigest())

    do_HEAD = do_GET

    def do_POST(self):
        raw = self.body()
        if self.path != "/api/v1/run-certs":
            return self.reply(404, b'{"error":"not found"}')
        if not self.bearer_ok():
            return self.reply(401, b'{"error":"unauthorized"}')
        req = json.loads(raw or b"{}")
        scope, ttl = req.get("scope", ""), int(req.get("ttl_s", 600))
        if not scope.startswith("generic/cosmos/") or ".." in scope or not (1 <= ttl <= 3600):
            return self.reply(403, b'{"error":"scope or ttl not allowed"}')
        made, why = sign(req.get("csr", ""), scope, ttl)
        if not made:
            return self.reply(400, json.dumps({"error": why}).encode())
        serial, cert = made
        with LOCK:
            ISSUED[serial.lstrip("0")] = {"scope": scope, "until": time.time() + ttl, "revoked": False}
        log("ISSUE %s %s %d" % (serial, scope, ttl))
        self.reply(201, json.dumps({"serial": serial, "not_after": int(time.time() + ttl), "scope": scope,
                                    "cert": cert, "ca": open(CA_CRT).read()}).encode())

    def do_DELETE(self):
        self.body()
        prefix = "/api/v1/run-certs/"
        if not self.path.startswith(prefix):
            return self.reply(404, b'{"error":"not found"}')
        if not self.bearer_ok():
            return self.reply(401, b'{"error":"unauthorized"}')
        serial = self.path[len(prefix):].lower().lstrip("0")
        with LOCK:
            rec = ISSUED.get(serial)
            if rec:
                rec["revoked"] = True
        if not rec:
            return self.reply(404, b'{"error":"no such run certificate"}')
        log("REVOKE %s" % serial)
        self.reply(204)

    def do_PUT(self):
        data = self.body()
        scope = self.cert_scope()
        if scope is None:
            return self.reply(401, b'{"error":"run certificate revoked, ended or unknown"}')
        if scope == "":
            # Kein Lauf-Zertifikat: wer hier hochlaedt, hat einen pauschalen
            # Zugang - genau den, der weg ist (F112-26).
            return self.reply(401, b'{"error":"unauthorized - uploads need a run certificate"}')
        dest, resource = target(self.path)
        if dest is None:
            return self.reply(400, b'{"error":"bad path","code":"bad_request"}')
        if not covers(scope, resource):
            return self.reply(403, b'{"error":"outside the certificate scope"}')
        digest = hashlib.sha256(data).hexdigest()
        want = self.headers.get("X-Checksum-Sha256", "")
        if want and want != digest:
            return self.reply(400, b'{"error":"checksum mismatch","code":"bad_request"}')
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest + ".part", "wb") as f:
            f.write(data)
        os.replace(dest + ".part", dest)
        log("PUT %s %s %s" % (self.path, digest, self.serial))
        self.reply(201, ('{"sha256":"%s","size":%d}' % (digest, len(data))).encode())

    def log_message(self, fmt, *args):
        sys.stderr.write("[kontor-stub] " + (fmt % args) + "\n")


ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(SERVER_CRT, SERVER_KEY)
ctx.load_verify_locations(CA_CRT)
ctx.verify_mode = ssl.CERT_OPTIONAL


class Server(http.server.ThreadingHTTPServer):
    def get_request(self):
        sock, addr = self.socket.accept()
        return ctx.wrap_socket(sock, server_side=True), addr

    def handle_error(self, request, client_address):
        sys.stderr.write("[kontor-stub] connection from %s failed: %s\n" % (client_address, sys.exc_info()[1]))


Server(("127.0.0.1", PORT), Handler).serve_forever()

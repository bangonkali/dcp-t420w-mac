"""Exercise the packaged scan-button protocol on loopback; no scanner or sheet needed."""

import argparse
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import signal
import socket
import ssl
import subprocess
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parent
OID = "1.3.6.1.4.1.2435.2.3.9.2.11.1.1.0"


def check(base, ocr):
    tool = base / "dcp-scan-button"
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
                    "-framework", "Foundation", "-framework", "Vision", "-lcurl", ROOT / "listener.m", "-o", tool], check=True)
    helper = base / "dcp-scan"
    helper.write_text('#!/bin/sh\ncase "$1/$2/$3" in\n'
                      '127.0.0.1/300x300/color) printf "local capture fixture" > "$4";;\n'
                      '127.0.0.1/400x400/gray) cp "$(dirname "$0")/fixture.tiff" "$4";;\n'
                      '*) exit 1;;\nesac\n')
    helper.chmod(0o755)
    key, cert = base / "key.pem", base / "cert.pem"
    config = base / "certificate.cnf"
    config.write_text("[req]\ndistinguished_name=dn\nx509_extensions=tls\nprompt=no\n"
                      "[dn]\nCN=localhost\n[tls]\nsubjectAltName=DNS:localhost,IP:127.0.0.1\n"
                      "basicConstraints=critical,CA:TRUE\n")
    subprocess.run(["/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
                    "-config", config, "-keyout", key, "-out", cert], check=True, capture_output=True)
    registrations = []
    registered = threading.Event()

    class Registrar(BaseHTTPRequestHandler):
        def do_POST(self):
            if self.path != "/phoenix/mib":
                self.send_error(404)
                return
            registrations.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
            reply = json.dumps({"response": [{"key": OID, "status": 0}]}).encode()
            self.send_response(200)
            self.send_header("Content-Length", str(len(reply)))
            self.end_headers()
            self.wfile.write(reply)
            registered.set()

        def log_message(self, *_):
            pass

    with HTTPServer(("127.0.0.1", 0), Registrar) as server, socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sender:
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        @contextmanager
        def listener(function, number, options=()):
            args = [tool, f"localhost:{server.server_port}", "Test-Mac", base, "--ca", cert, *options]
            registrations.clear()
            registered.clear()
            process = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            failed = False
            try:
                if not registered.wait(4):
                    if process.poll() is not None:
                        raise RuntimeError(process.communicate()[1])
                    raise RuntimeError("listener did not register")
                expected = ('TYPE=BR;BUTTON=SCAN;DURATION=360;CC=1;HOST=127.0.0.1:54925;'
                            f'USER="Test-Mac";FUNC={function};APPNUM={number};')
                assert registrations == [{"request": [{"key": OID, "string_value": expected}]}]
                yield
            except BaseException:
                failed = True
                raise
            finally:
                process.send_signal(signal.SIGTERM)
                _, errors = process.communicate(timeout=14)
                if failed:
                    print(errors)
                assert process.returncode == 0, errors

        target = ("127.0.0.1", 54925)

        def event(user, sequence, function="FILE"):
            fields = f'TYPE=BR;BUTTON=SCAN;USER="{user}";FUNC={function};REGID=3;SEQ={sequence};'.encode()
            return bytes([2, 0, len(fields), 0x30]) + fields + b'\x00'

        with listener("FILE", 5):
            sender.settimeout(0.25)
            sender.sendto(event("Another-Mac", 1), target)
            try:
                sender.recv(1500)
            except socket.timeout:
                pass
            else:
                raise AssertionError("acknowledged an event for a different destination")
            sender.settimeout(2)
            for seq, count in [(1, 1), (1, 1), (2, 2)]:
                packet = event("Test-Mac", seq)
                sender.sendto(packet, target)
                assert sender.recv(1500) == packet
                time.sleep(.65)  # allow helper exit to be observed
                scans = list(base.glob("Brother-*.tiff"))
                assert len(scans) == count, scans
                assert all(f.read_bytes() == b"local capture fixture" for f in scans)
                assert all(f.stat().st_mode & 0o077 == 0 for f in scans)
        for name, number in [("IMAGE", 1), ("EMAIL", 2)]:
            with listener(name, number, ["--function", name.lower()]):
                sender.settimeout(.25)
                sender.sendto(event("Test-Mac", 1, "FILE"), target)
                try:
                    sender.recv(1500)
                except socket.timeout:
                    pass
                else:
                    raise AssertionError("acknowledged an event for a different function")
        with listener("OCR", 3, ["--function", "ocr", "--resolution", "400x400", "--mode", "gray"]):
            if not ocr:
                server.shutdown()
                return
            # Make the page opaque, as a physical paper scan would be. Rendering
            # straight to TIFF leaves the white PDF background transparent.
            for fmt, source, dest in [("jpeg", ROOT.parent / "print/testpage-a4.pdf", base / "paper.jpg"),
                                      ("tiff", base / "paper.jpg", base / "fixture.tiff")]:
                subprocess.run(["/usr/bin/sips", "-s", "format", fmt, source, "--out", dest],
                               check=True, capture_output=True)
            sender.settimeout(2)
            packet = event("Test-Mac", 1, "OCR")
            sender.sendto(packet, target)
            assert sender.recv(1500) == packet
            # On a first request, Vision may need to compile its recognition model.
            deadline = time.monotonic() + 180
            while time.monotonic() < deadline:
                output = next(iter(base.glob("Brother-*.txt")), None)
                if output:
                    assert "brother" in output.read_text().lower(), output.read_text()
                    assert output.stat().st_mode & 0o077 == 0
                    break
                time.sleep(.1)
            else:
                raise AssertionError("no OCR text file received")
        server.shutdown()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ocr", action="store_true", help="also exercise Apple Vision on the local Mac")
    options = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="dcp-panel-") as temp:
        check(Path(temp), options.ocr)
    print("Passed registration for four button functions, destination matching, acknowledgements, "
          "duplicate suppression and local file capture.")
    if options.ocr:
        print("Apple Vision produced editable text from the synthetic test page.")

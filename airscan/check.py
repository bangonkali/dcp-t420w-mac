#!/usr/bin/python3
# SPDX-License-Identifier: MIT
"""Exercise the loopback eSCL service with synthetic TIFFs and a simulated flatbed."""
import argparse
from http.client import HTTPConnection
import json
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from urllib.parse import urlsplit
import uuid
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parent
SCAN = "http://schemas.hp.com/imaging/escl/2011/05/03"
PWG = "http://www.pwg.org/schemas/2010/12/sm"
JOBS = "/eSCL/ScanJobs"


def fixture():
    host, dpi, mode, dest, x, y, width, height = sys.argv[1:]
    folder = Path(sys.argv[0]).parent
    (folder / "capture.json").write_text(json.dumps([host, dpi, mode, x, y, width, height]))
    while (folder / "hold").exists():
        time.sleep(.05)
    if (folder / "fail").exists():
        return 1
    # A test pattern in an uncompressed, single-strip TIFF.
    w, h = int(width), int(height)
    assert 0 < w <= 2000 and 0 < h <= 2000  # tests only request a small crop
    sample_bits, samples = {'gray': (8, 1), 'color': (8, 3), 'bw': (1, 1)}[mode]
    ifd_end = 8 + 2 + 9 * 12 + 4
    extra = struct.pack('<3H', 8, 8, 8) if samples == 3 else b''
    strip_size = ((w * samples * sample_bits + 7) // 8) * h
    entries = [(256, 4, 1, w), (257, 4, 1, h), (258, 3, samples, ifd_end if extra else sample_bits),
               (259, 3, 1, 1), (262, 3, 1, 2 if samples == 3 else 1), (273, 4, 1, ifd_end + len(extra)),
               (277, 3, 1, samples), (278, 4, 1, h), (279, 4, 1, strip_size)]
    header = b'II*\x00' + struct.pack('<IH', 8, len(entries))
    for entry in entries:
        header += struct.pack('<HHII', *entry)
    pattern = bytes(range(256))
    Path(dest).write_bytes(header + b'\0' * 4 + extra + (pattern * (strip_size // 256 + 1))[:strip_size])
    return 0


def ticket(fmt='image/tiff', mode='Grayscale8', xdpi=1200, ydpi=2400, width=24):
    return f'''<s:ScanSettings xmlns:s="{SCAN}" xmlns:p="{PWG}">
      <p:Version>2.0</p:Version><p:ScanRegions><p:ScanRegion>
      <p:XOffset>3</p:XOffset><p:YOffset>5</p:YOffset><p:Width>{width}</p:Width><p:Height>12</p:Height>
      </p:ScanRegion></p:ScanRegions><p:InputSource>Platen</p:InputSource>
      <s:XResolution>{xdpi}</s:XResolution><s:YResolution>{ydpi}</s:YResolution>
      <s:ColorMode>{mode}</s:ColorMode><p:DocumentFormat>{fmt}</p:DocumentFormat></s:ScanSettings>'''.encode()


def check(base, image_capture):
    binary = base / "dcp-airscan"
    shutil.copy2(ROOT / 'build/dcp-airscan', binary)
    helper = base / 'dcp-scan'
    shutil.copy2(__file__, helper)
    helper.chmod(0o755)
    name = 'scanner-qa-' + uuid.uuid4().hex[:8] + '.invalid'
    svc = subprocess.Popen([binary, name], stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        greeting = svc.stdout.readline().strip()
        if not greeting:
            raise RuntimeError(svc.communicate(timeout=2)[1])
        port = urlsplit(greeting.split()[1]).port

        def request(method, path, status, body=None, headers=None):
            conn = HTTPConnection('localhost', port, timeout=60)
            try:
                conn.request(method, path, body, headers or {})
                reply = conn.getresponse()
                data = reply.read()
                assert reply.status == status, (method, path, reply.status, status, data[:100])
                return data, reply.headers
            finally:
                conn.close()

        def post(xml, status=201, content='text/xml'):
            _, headers = request('POST', JOBS, status, xml, {'Content-Type': content})
            return urlsplit(headers.get('Location', '')).path

        def status():
            return ET.fromstring(request('GET', '/eSCL/ScannerStatus', 200)[0]).findtext(f'{{{PWG}}}State')

        caps = ET.fromstring(request('GET', '/eSCL/ScannerCapabilities', 200)[0])
        assert caps.findtext(f'{{{SCAN}}}UUID')
        resolutions = {(int(r.findtext(f'{{{SCAN}}}XResolution')), int(r.findtext(f'{{{SCAN}}}YResolution')))
                       for r in caps.iter(f'{{{SCAN}}}DiscreteResolution')}
        expected_resolutions = {(d, d) for d in (100, 150, 200, 300, 400, 600, 1200)} | {(600, 1200), (1200, 2400)}
        assert expected_resolutions <= resolutions, expected_resolutions - resolutions
        assert status() == 'Idle'
        request('GET', '/eSCL/ScannerCapabilities', 200, headers={'Host': f'localhost.:{port}'})
        request('GET', '/eSCL/ScannerStatus', 403, headers={'Host': 'different.invalid'})
        post(ticket(), 415, 'application/x-www-form-urlencoded')
        post(b'X' * 65537, 413)
        post(b'<bad>', 400)
        post(ticket(xdpi=900, ydpi=900), 400)
        post(ticket(width=4000), 400)
        post(ticket(mode='Unimplemented'), 400)
        post(ticket(fmt='image/gif'), 400)

        hold = base / 'hold'
        hold.touch()
        job = post(ticket())
        assert job.startswith(JOBS + '/')
        assert status() == 'Processing'
        post(ticket(), 503)
        request('DELETE', job, 200)
        hold.unlink()
        for _ in range(50):
            if status() == 'Idle':
                break
            time.sleep(.05)
        else:
            raise AssertionError('cancel did not clear the active job')
        request('GET', job + '/NextDocument', 404)

        for fmt, sig in [('image/tiff', b'II*'), ('image/jpeg', b'\xff\xd8'),
                         ('image/png', b'\x89PNG'), ('application/pdf', b'%PDF-')]:
            print(f'Acquiring synthetic {fmt}', flush=True)
            job = post(ticket(fmt=fmt))
            body, headers = request('GET', job + '/NextDocument', 200)
            assert headers.get_content_type() == fmt and body.startswith(sig), (fmt, body[:8])
            assert json.loads((base/'capture.json').read_text()) == [name, '1200x2400', 'gray', '12', '40', '96', '96']
            if fmt != 'application/pdf':
                output = base / ('output.' + fmt.split('/')[-1])
                output.write_bytes(body)
                dimensions = subprocess.check_output(['/usr/bin/sips','-g','pixelWidth','-g','pixelHeight',output], text=True)
                assert re.findall(r'pixel(?:Width|Height): (\d+)', dimensions) == ['96','96'], dimensions
            request('GET', job + '/NextDocument', 404)
        for xdpi, ydpi, mode, helper_mode in [(150, 150, 'BlackAndWhite1', 'bw'), (400, 400, 'RGB24', 'color'),
                                              (600, 1200, 'Grayscale8', 'gray')]:
            job = post(ticket(xdpi=xdpi, ydpi=ydpi, mode=mode))
            body, _ = request('GET', job + '/NextDocument', 200)
            assert body.startswith(b'II*')
            x0 = 3 * xdpi // 300
            y0 = 5 * ydpi // 300
            width = (27 * xdpi + 299) // 300 - x0
            height = (17 * ydpi + 299) // 300 - y0
            assert json.loads((base / 'capture.json').read_text()) == [
                name, f'{xdpi}x{ydpi}', helper_mode, *map(str, (x0, y0, width, height))]
        (base/'fail').touch()
        job = post(ticket())
        request('GET', job + '/NextDocument', 503)
        assert status() == 'Idle'
        (base/'fail').unlink()
        if image_capture:
            expected = caps.findtext(f'{{{SCAN}}}UUID')
            probe = base / 'ica-fixture'
            subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-Wall', '-Wextra', '-Werror',
                            '-framework', 'Foundation', '-framework', 'ImageCaptureCore',
                            ROOT.parent / 'checks/ica-fixture.m', '-o', probe], check=True)
            (base / 'capture.json').unlink()
            subprocess.run([probe, expected], check=True, timeout=135)
            capture = json.loads((base / 'capture.json').read_text())
            assert capture == [name, '300x300', 'gray', '30', '30', '99', '99'], capture
    finally:
        svc.terminate()
        _, errors = svc.communicate(timeout=8)
        if errors:
            print(errors, file=sys.stderr, end="")


if __name__ == '__main__':
    if Path(sys.argv[0]).name == 'dcp-scan':
        sys.exit(fixture())
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image-capture', action='store_true', help="also scan a simulated crop through Apple's Image Capture")
    with tempfile.TemporaryDirectory(prefix='dcp-airscan-qa-') as directory:
        check(Path(directory), parser.parse_args().image_capture)
    print('Passed eSCL controls, crop and optical geometry, four document formats, cancellation, busy and failure recovery.')

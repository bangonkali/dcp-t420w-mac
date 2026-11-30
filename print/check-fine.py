"""Render native jobs and check the DCP-T420W Fine language and decoded JPEG."""

import os
import re
import struct
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parent
FILTER = ROOT / "build/rastertobrother-fine"
PPD = ROOT / "DCP-T420W-Fine.ppd"
LANGUAGE = b"\x1b|\x02\x00\xf0"
UEL = b"\x1b%-12345X"
EOJ = b"\x1b@" + UEL + b"@PJL EOJ\n" + UEL
PAPERS = {
    "Letter": (0, 5100, 6600, "LETTER"),
    "A4": (1, 4961, 7016, "A4"),
    "A6": (11, 2480, 3496, "A6"),
    "4x6": (20, 2400, 3600, None),
    "3.5x5": (24, 2100, 3000, None),
    "5x7": (25, 3000, 4200, None),
    "A5": (7, 3496, 4961, "A5"),
    "B5": (4, 4299, 6071, "JISB5"),
    "Legal": (2, 5100, 8400, "LEGAL"),
    "215x345mm": (47, 5079, 8150, "INDIALEGAL"),
    "Oficio": (48, 5100, 8040, "MEXICANLEGAL"),
}
BORDERLESS = {"A4", "Letter", "A6", "4x6", "3.5x5", "5x7"}
MEDIA = {
    "Stationery": ("REGULAR", 0, 2),
    "StationeryInkjet": ("THICK2", 1, 3),
    "PhotographicGlossy": ("GLOSSY", 6, 3),
}


def render(ppd, document, options, copies=1, mime="printer/offline"):
    command = ["/usr/sbin/cupsfilter", "-p", ppd, "-e", "-m", mime, "-n", str(copies)]
    for option in options:
        command.extend(["-o", option])
    result = subprocess.run(command + [document], capture_output=True)
    assert result.returncode == 0, result.stderr.decode(errors="replace")
    return result.stdout


def decode(data, paper, stock, borderless, gray, copies):
    code, width, height, paper_keyword = PAPERS[paper]
    pjl_stock, media_code, engine_y = MEDIA[stock]
    inset = -120 if borderless else 142
    width -= inset
    height -= inset
    pjl, binary = data.split(b"@PJL ENTER LANGUAGE=BRJPC\n", 1)
    assert pjl.startswith(UEL + b"@PJL\n@PJL JOB\n")
    settings = dict(re.findall(rb"@PJL SET ([A-Z]+)=(\w+)\n", pjl))
    assert settings[b"RENDERMODE"] == (b"GRAYSCALE" if gray else b"COLOR")
    assert settings[b"COLORADAPT"] == (b"OFF" if gray else b"ON")
    assert settings[b"MEDIATYPE"].decode() == pjl_stock
    assert settings.get(b"PAPER") == (paper_keyword.encode() if paper_keyword else None)
    assert settings[b"COPIES"] == b"1" and settings[b"BRIMAGEROTATION"] == b"ROTATED"
    cursor = 4096 + len(LANGUAGE) + 2
    assert binary[:cursor] == bytes(4096) + LANGUAGE + b"\x1b@"
    pages = []
    for _ in range(copies):
        header = binary[cursor:cursor + 46]
        assert header.startswith(LANGUAGE + b"R" + bytes((3, engine_y)) + b"q\x02\x02p")
        assert struct.unpack_from("<HH", header, 12) == (width, height)
        assert header[16:27] == bytes((73, 240 if gray else 241, 68, 240, 78, 5, media_code, 84, 3, 115, code))
        assert header[27:] == b"S" + struct.pack("<4h", *([-60 if borderless else 70] * 4)) + b"h\0y\0Y\0\0X\0\0"
        cursor += len(header)
        chunks = []
        while True:
            tag, length, flag = struct.unpack_from("<BHB", binary, cursor)
            cursor += 4
            assert tag == ord("G")
            if not length:
                assert flag == 255
                break
            assert flag == 0 and length <= 4096
            chunks.append(binary[cursor:cursor + length])
            cursor += length
        assert len(chunks) >= 2 and all(len(part) == 4096 for part in chunks[:-1])
        jpeg = b"".join(chunks)
        assert jpeg.startswith(b"\xff\xd8") and jpeg.endswith(b"\xff\xd9")
        # Baseline sequential JPEG with self-consistent raster and channel counts.
        sof = jpeg.index(b"\xff\xc0")
        assert struct.unpack_from(">BHHB", jpeg, sof + 4) == (8, height, width, 1 if gray else 3)
        pages.append(jpeg)
    assert binary[cursor:] == EOJ
    return pages


def make_pattern(path):
    # PDF coordinates start at bottom left. In the source, the top left is red
    # and the bottom right is blue. This catches both rotation and white bleed.
    contents = b"1 0 0 rg 0 0 252 360 re f\n0 0 1 rg 126 0 126 180 re f\n"
    objects = [b"<< /Type /Catalog /Pages 2 0 R >>", b"<< /Type /Pages /Count 1 /Kids [3 0 R] >>",
               b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 252 360] /Contents 4 0 R >>",
               b"<< /Length %d >>\nstream\n" % len(contents) + contents + b"endstream"]
    pdf = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for index, obj in enumerate(objects, 1):
        offsets.append(len(pdf))
        pdf.extend(b"%d 0 obj\n" % index + obj + b"\nendobj\n")
    xref = len(pdf)
    pdf.extend(b"xref\n0 5\n0000000000 65535 f \n")
    for offset in offsets[1:]:
        pdf.extend(b"%010d 00000 n \n" % offset)
    pdf.extend(b"trailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % xref)
    path.write_bytes(pdf)


def check_rotation_and_bleed(stage, jpeg):
    image, bmp = stage / "check.jpg", stage / "check.bmp"
    image.write_bytes(jpeg)
    subprocess.run(["/usr/bin/sips", "-Z", "100", "-s", "format", "bmp", image, "--out", bmp],
                   stdout=subprocess.DEVNULL, check=True)
    data = bmp.read_bytes()
    offset, = struct.unpack_from("<I", data, 10)
    width, height, _, bits = struct.unpack_from("<iiHH", data, 18)
    assert bits in (24, 32) and height != 0
    stride = (width * bits + 31) // 32 * 4

    def rgb(x, y):
        row = y if height < 0 else height - y - 1
        pos = offset + row * stride + x * (bits // 8)
        return data[pos:pos + 3][::-1]

    top_left = rgb(0, 0)
    bottom_right = rgb(width - 1, abs(height) - 1)
    assert top_left[2] > 180 and top_left[0] < 100, top_left
    assert bottom_right[0] > 180 and bottom_right[2] < 100, bottom_right


def check():
    with tempfile.TemporaryDirectory(prefix="dcp-fine-", dir="/private/tmp") as directory:
        stage = Path(directory)
        link = stage / FILTER.name
        link.symlink_to(FILTER)
        ppd = stage / PPD.name
        ppd.write_text(PPD.read_text().replace("/Library/Printers/DCP-T420W-Open/" + FILTER.name, str(link)))
        subprocess.run(["/usr/bin/cupstestppd", "-q", "-I", "filters", ppd], check=True)
        pattern = stage / "pattern.pdf"
        make_pattern(pattern)
        for i, paper in enumerate(PAPERS):
            for borderless in ((False, True) if paper in BORDERLESS else (False,)):
                stock = list(MEDIA)[(i + int(borderless)) % 3]
                gray = not borderless
                options = ["PageSize=" + paper + (".Borderless" if borderless else ""),
                           "MediaType=" + stock, "ColorModel=" + ("Gray" if gray else "RGB")]
                copies = 2 if paper == "3.5x5" and borderless else 1
                data = render(ppd, pattern, options, copies)
                pages = decode(data, paper, stock, borderless, gray, copies)
                if copies == 2:
                    assert pages[0] == pages[1]
                    check_rotation_and_bleed(stage, pages[0])

        options = ["PageSize=3.5x5.Borderless", "ColorModel=Gray"]
        raster = render(ppd, pattern, options, mime="application/vnd.cups-raster")
        cmd = [FILTER, "1", "offline", "check", "1", " ".join(options)]
        env = dict(os.environ, PPD=str(ppd))
        for stream, expected in ((raster, 0), (raster[:-100], 1), (raster + b"bad", 1)):
            r = subprocess.run(cmd, input=stream, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, env=env)
            assert r.returncode == expected, (expected, r.stderr)
    print("Passed native PDF → BRJPC, 11 bordered and 6 borderless sizes, 3 Fine media modes, "
          "color, grayscale, copies, decoded JPEG rotation/bleed and incomplete input.")


if __name__ == "__main__":
    check()

"""Exercise the command-line scanner against a loopback Brother flatbed."""
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor

BIN = Path(__file__).resolve().parent / "build/dcp-scan"


def read_message(connection):
    data = bytearray()
    while not data.endswith(b"\x80"):
        part = connection.recv(1024)
        if not part:
            raise EOFError("scan client closed before the terminator")
        data.extend(part)
    return bytes(data)


def instrument(listener, jpeg, mode):
    connection, _ = listener.accept()
    with connection:
        connection.settimeout(3)
        connection.sendall(b"+OK 200\r\n")
        assert read_message(connection).startswith(b"\x1bI\nD=SIN\nM=CGRAY\nR=1200,2400\n")
        dimensions = b"1200,2400,2,213,10105,295,27874,\0"
        connection.sendall(b"\0" + struct.pack("<H", len(dimensions)) + dimensions)
        if mode in ("info", "outside"):
            return
        rectangle = b"A=10080,48,10105,64\n" if mode == "edge" else b"A=16,48,48,64\n"
        assert rectangle in read_message(connection)
        header = b"\x07\x00\x01\x00\x84\x10\x00\x00\x00"
        connection.sendall(b"\x64" + header + struct.pack("<H", len(jpeg)))
        if mode == "truncated":
            connection.sendall(jpeg[:-4])
            return
        connection.sendall(jpeg + b"\x82" + header + b"\x80")


def stored_bits_per_sample(path):
    # ImageIO expands bilevel TIFFs to 8-bit gray when decoding. Inspect the
    # baseline TIFF BitsPerSample field to verify what was written on disk.
    with path.open("rb") as stream:
        order = {"II": "<", "MM": ">"}[stream.read(2).decode()]
        magic, offset = struct.unpack(order + "HI", stream.read(6))
        assert magic == 42
        stream.seek(offset)
        count, = struct.unpack(order + "H", stream.read(2))
        for _ in range(count):
            tag, kind, length, field = struct.unpack(order + "HHI4s", stream.read(12))
            if tag == 258:
                assert kind == 3 and length in (1, 3)
                if length > 2:
                    stream.seek(struct.unpack(order + "I", field)[0])
                    field = stream.read(length * 2)
                return struct.unpack(order + "H" * length, field[:length * 2])
        raise AssertionError("TIFF BitsPerSample field missing")


def image_properties(path):
    keys = ("pixelWidth", "pixelHeight", "bitsPerSample", "samplesPerPixel", "dpiWidth", "dpiHeight")
    args = [item for key in keys for item in ("-g", key)]
    lines = subprocess.check_output(["/usr/bin/sips", *args, path], text=True).splitlines()
    return dict(line.strip().split(": ", 1) for line in lines[1:])


def check():
    with tempfile.TemporaryDirectory() as tmp, socket.socket() as listener, ThreadPoolExecutor(max_workers=1) as pool:
        directory = Path(tmp)
        ppm = directory / "sample.ppm"
        ppm.write_bytes(b"P6\n32 16\n255\n" + bytes([64, 160, 220]) * 512)
        jpg = directory / "sample.jpg"
        subprocess.run(["/usr/bin/sips", "-s", "format", "jpeg", ppm, "--out", jpg], check=True, stdout=subprocess.DEVNULL)
        jpeg = jpg.read_bytes()
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        listener.bind(("127.0.0.1", 54921))
        listener.listen()
        listener.settimeout(4)
        for case in ("info", "color", "gray", "bw", "crop", "edge", "truncated", "outside"):
            out = directory / f"{case}.tiff"
            args = [BIN, "127.0.0.1", "1200x2400"]
            if case == "info":
                args.append("info")
            else:
                mode = case if case in ("color", "gray", "bw") else "color"
                left, width = {"edge": ("10089", "16"), "crop": ("20", "19")}.get(case, ("16", "32"))
                args.extend([mode, out, left, "48", width, "16" if case != "outside" else "29000"])
            task = pool.submit(instrument, listener, jpeg, case)
            proc = subprocess.run(args, capture_output=True, text=True, timeout=10)
            task.result()
            if case in ("outside", "truncated"):
                assert proc.returncode != 0 and not out.exists(), proc.stderr
                continue
            assert proc.returncode == 0, proc.stderr
            if case == "info":
                assert proc.stdout.strip() == "10105 27874"
                continue
            props = image_properties(out)
            assert (props["pixelWidth"], props["pixelHeight"]) == (width, "16"), props
            assert float(props["dpiWidth"]) == 1200 and float(props["dpiHeight"]) == 2400, props
            assert stored_bits_per_sample(out) == {"bw": (1,), "gray": (8,), "color": (8, 8, 8)}[mode]
            assert int(props["samplesPerPixel"]) == (3 if mode == "color" else 1), props
            refused = subprocess.run(args, capture_output=True, text=True, timeout=3)
            assert refused.returncode != 0 and "exists" in refused.stderr
    print("Passed optical TIFF geometry, density, three output modes, existing file and stream error checks.")


if __name__ == "__main__":
    check()

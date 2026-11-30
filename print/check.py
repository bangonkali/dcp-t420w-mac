"""Check the real macOS filter chain offline, using the model's IPP media keywords."""

import os
from pathlib import Path
import struct
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parent
FILTER = ROOT / "build/rastertobrother"
INSTALLED_FILTER = "/Library/Printers/DCP-T420W-Open/rastertobrother"
PPD = ROOT / "DCP-T420W-Open.ppd"
SIZES = {
    "A4": "iso_a4_210x297mm",
    "Letter": "na_letter_8.5x11in",
    "Legal": "na_legal_8.5x14in",
    "Executive": "na_executive_7.25x10.5in",
    "B5": "jis_b5_182x257mm",
    "B6": "jis_b6_128x182mm",
    "A5": "iso_a5_148x210mm",
    "A6": "iso_a6_105x148mm",
    "FanFoldGermanLegal": "na_foolscap_8.5x13in",
    "Oficio": "na_oficio_8.5x13.4in",
    "215x345mm": "om_india-legal_215x345mm",
    "4x6": "na_index-4x6_4x6in",
    "3.5x5": "oe_photo-l_3.5x5in",
    "5x7": "na_5x7_5x7in",
    "5x8": "na_index-5x8_5x8in",
    "Env10": "na_number-10_4.125x9.5in",
    "EnvDL": "iso_dl_110x220mm",
    "EnvC5": "iso_c5_162x229mm",
    "EnvMonarch": "na_monarch_3.875x7.5in",
    "Custom.100x180mm": "custom_100x180mm_100x180mm",
}


def render(ppd, *options):
    args = ["/usr/sbin/cupsfilter", "-p", ppd, "-e", "-m", "printer/offline"]
    for option in options:
        args.extend(["-o", option])
    result = subprocess.run(args + [ROOT / "testpage-a4.pdf"], capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.decode(errors="replace"))
    data = result.stdout
    assert data[:14] == b"RaS2PwgRaster\0"
    header = data[4:1800]
    return (
        header[1732:1796].split(b"\0")[0].decode(),
        header[128:192].split(b"\0")[0].decode(),
        struct.unpack_from(">II", header, 276),
        struct.unpack_from(">II", header, 372),
        struct.unpack_from(">I", header, 400)[0],
        data,
    )


def check():
    with tempfile.TemporaryDirectory(prefix="dcp-t420w-", dir="/private/tmp") as directory:
        # CUPS reads absolute filter paths from the PPD. Use a temporary path
        # so this test can run before installation, from any checkout location.
        stage = Path(directory)
        local_filter = stage / "rastertobrother"
        local_filter.symlink_to(FILTER)
        contents = PPD.read_text()
        assert contents.count(INSTALLED_FILTER) == 2
        assert "*DefaultPageSize: A4\n" in contents
        assert '*ImageableArea A4: "8.503937 8.503937' in contents
        assert '*ImageableArea A4.Borderless: "0 0 ' in contents
        ppd = stage / PPD.name
        ppd.write_text(contents.replace(INSTALLED_FILTER, str(local_filter)))
        # The staged executable belongs to the user. cupstestppd enforces
        # root ownership on installed filters, so check that during install.
        subprocess.run(["/usr/bin/cupstestppd", "-q", "-I", "filters", ppd], check=True)
        chain = subprocess.check_output([
            "/usr/sbin/cupsfilter", "--list-filters", "-p", ppd, "-e",
            "-m", "printer/offline", ROOT / "testpage-a4.pdf",
        ], text=True).splitlines()
        assert chain == ["cgpdftoraster", str(local_filter)], chain

        for size, keyword in SIZES.items():
            fields = render(ppd, f"PageSize={size}", "cupsPrintQuality=Draft", "ColorModel=Gray")
            assert fields[:3] == (keyword, "stationery", (300, 300)), (size, fields[:3])
            assert fields[4] == 18, size

        default = render(ppd)
        assert default[:3] == ("iso_a4_210x297mm", "stationery", (600, 600))
        # A4 at 600 dpi is 4960.63 by 7015.75 pixels. Apple's renderers
        # can round each dimension down or to the nearest whole pixel.
        width, height = default[3]
        assert width in (4960, 4961) and height in (7015, 7016), default[3]
        assert default[4] == 19
        listed = ("A4", "Letter", "A6", "4x6", "3.5x5", "5x7", "5x8")
        trials = ("A5", "Executive")
        for size in trials:
            assert f"*PageSize {size}.Borderless/{size} (Borderless Trial):" in contents
        for size in listed + trials:
            assert f'*ImageableArea {size}.Borderless: "0 0 ' in contents, size
            fields = render(ppd, f"PageSize={size}.Borderless", "MediaType=Stationery", "cupsPrintQuality=Draft")
            assert fields[:3] == (SIZES[size], "stationery", (300, 300)), size
        photo = render(ppd, "PageSize=4x6.Borderless", "APPrinterPreset=PhotoBP71")
        assert photo[:5] == ("na_index-4x6_4x6in", "com.brother-bp71", (600, 600), (2400, 3600), 19)

        # Re-read every compressed pixel of the color job using libcups. A
        # second pass must also detect an incomplete final raster row.
        args = [FILTER, "1", "offline", "check", "1", ""]
        env = dict(os.environ, PPD=str(ppd), CONTENT_TYPE="image/pwg-raster")
        for payload, expected in ((default[5], 0), (default[5][:-2], 1)):
            result = subprocess.run(args, env=env, input=payload, capture_output=True)
            assert result.returncode == expected, result.stderr.decode(errors="replace")
    print("Passed macOS PDF → PWG Raster, 19 named sizes, custom size, color, grayscale, "
          "7 device-listed and 2 trial borderless sizes on plain paper, and borderless BP71.")


if __name__ == "__main__":
    check()

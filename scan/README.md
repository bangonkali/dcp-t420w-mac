# Scanning with the DCP-T420W

Run the normal installer with the Mac and printer on the same network. It registers **Brother DCP-T420W (Open Scanner)** for the signed-in user. In **Image Capture**, select that scanner under **Shared**, click **Show Details**, and choose a resolution, region, mode, output format and destination. In **Preview**, use **File → Import from Scanner**. The project runs a local AirScan service that acquires real pixels through the printer's Brother network scanner port. [Apple's Image Capture guide](https://support.apple.com/guide/image-capture/image-capture-imgcp1003/mac)

The printer also advertises **Brother DCP-T420W** under its own name. Its built-in eSCL 2.63 service offers 100, 200, 300 and 600 dpi to Image Capture. A direct eSCL test on this unit returned the same 1680 × 2195 color JPEG for a half-inch region requested at 300, 600, 1200 and 1200 × 2400 dpi. The Open Scanner uses a separate transport for control of the physical acquisition.

## Flatbed and output

| Feature | Verified on the network scanner |
| --- | --- |
| Resolution | The device accepted square 100, 150, 200, 300, 400, 600 and 1200 dpi, plus 600 × 1200 and 1200 × 2400 dpi. It substituted 100 dpi for a 75 dpi request. |
| Maximum acquisition | A 0.2 × 0.2 inch region scanned at 1200 × 2400 produced a native 240 × 480 pixel image with both densities recorded in the TIFF. The system scan dialog may offer only square choices. The native command below accepts independent horizontal and vertical densities. |
| Scan region | The native protocol reported 2526 × 3484 pixels at 300 dpi and 10105 × 27874 at 1200 × 2400. This matches Brother's 213.9 × 295 mm usable region to within pixel rounding. The helper trims the scanner's JPEG block padding at the requested region edges. |
| Color modes | The scanner sends color JPEG records. The helper preserves RGB and provides grayscale conversion and a black-and-white threshold. Physical samples verified 24-bit RGB, 8-bit gray at 300 dpi and a stored 1-bit TIFF at 400 dpi. |
| Hardware vs. software resolution | Brother specifies 30-bit input and 24-bit color output, 10-bit input and 8-bit grayscale output. Its 19200 × 19200 figure is software interpolation in a scanner utility. Preview can resample an acquired image. TWAIN and WIA are listed for Windows. |

The dimension checks verify output samples and pixel density. Resolving power and color accuracy require an optical target. [Brother's scanner specifications](https://support.brother.com/g/b/spec.aspx?c=as_ot&lang=en&prod=dcpt420w_all)

## Capture from Terminal

The installed helper queries the usable pixel dimensions at the requested sample density, or saves a new TIFF. Replace `printer.local` with the printer's Bonjour hostname or IP address.

```sh
scanner=/Library/Printers/DCP-T420W-Open/dcp-scan
"$scanner" printer.local 1200x2400 info
"$scanner" printer.local 1200x2400 color "$HOME/Pictures/detail.tiff" 0 0 1200 2400
```

The example captures a one-inch square. The last four numbers are horizontal and vertical offsets, width and height in **pixels at the requested resolution**. Omit them to capture the full bed. Available modes are `color`, `gray` and `bw`. Use a fresh output filename. A full-bed maximum-resolution image contains roughly 282 million pixels; choose a smaller area for a small original. The scanner can report busy during physical printing or while the carriage returns.

## Maintenance and troubleshooting

- Run `make -C scan check` for the simulator tests. They check native query and capture framing, partial streams, normal and block-aligned crops, color depth, separate X/Y density and output-file handling. The test uses a loopback TCP listener and a generated image.
- Check the scanner's reported dimensions with `dcp-scan HOST 300x300 info`. Discovery relies on Bonjour. If the printer's hostname fails, try its current IP address. The helper connects to TCP port 54921.
- To check macOS discovery from a source checkout, run the commands below. Use `--open` to look specifically for the project scanner. The optional `--details` argument opens and closes the device without starting acquisition. Quit apps that already hold the scanner open.

```sh
mkdir -p build
xcrun clang -fobjc-arc -Wall -Wextra -Werror -framework Foundation \
  -framework ImageCaptureCore scan/check-scanner.m -o build/check-scanner
./build/check-scanner --open --details
```

The native client was implemented against the documented Brother `I` capability query and `X` scan transaction, then measured on this DCP-T420W. The per-job image is streamed through a private temporary spool. [Published Brother scan protocol](https://github.com/grk/brother-escl#brother-scan-protocol-notes-port-54921) · [Network record format](https://github.com/aurimasniekis/go-brother-scan-to-network-server/blob/main/internal/brscan/brscan.go)

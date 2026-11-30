# Scanning with the DCP-T420W

On the printer's Wi-Fi network, open **Image Capture**, choose **Brother DCP-T420W** under **Shared**, and click **Show Details**. Place your original face down, choose the output format, scan area and destination, then click **Scan**. In **Preview**, use **File → Import from Scanner → Brother DCP-T420W**. Opening the scanner can start an overview. [Image Capture guide](https://support.apple.com/guide/image-capture/image-capture-imgcp1003/mac) · [Preview guide](https://support.apple.com/guide/preview/prvw28034/mac)

## What the scanner offers

Apple’s AirScan driver on macOS 27.2.1 (Apple silicon) opened and closed a native session with the flatbed. It offered **100, 200, 300 and 600 dpi**. The eSCL 2.63 capability response advertised one flatbed region, 1-bit black-and-white, 8-bit grayscale, 24-bit RGB, JPEG and PDF. Brother lists a maximum optical resolution of 1200 × 2400 dpi. [Brother specifications](https://support.brother.com/g/b/spec.aspx?c=as_ot&lang=en&prod=dcpt420w_all)

Effective scan resolution on this unit still needs a physical test. Another DCP-T420W owner measured a fixed-size color JPEG for several eSCL settings. To test your unit, scan the same marked region at 100 and 300 dpi and inspect both files at full size. A native 300 dpi scan should have about three times as many pixels on each axis and resolve finer detail. [Upstream scanner measurements](https://github.com/hwisu/DCP-T420W/blob/48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e/PITFALLS.md#part-2--scanning)

## Troubleshooting discovery

Wake the printer, check the Wi-Fi connection, and run `dns-sd -B _uscan._tcp local.` in Terminal. Press Control-C to stop browsing. If the Brother service is missing, check the network connection and local network permissions. If it appears, quit and reopen Image Capture.

From a source checkout with Xcode Command Line Tools installed, a maintainer can also run the following discovery check using the same ImageCaptureCore API as native clients.

```sh
mkdir -p build
xcrun clang -fobjc-arc -Wall -Wextra -Werror \
  -framework Foundation -framework ImageCaptureCore \
  scan/check-scanner.m -o build/check-scanner
./build/check-scanner
```

Close any open scanner session and run `./build/check-scanner --details` to open the flatbed, list supported resolutions and release it. Both modes finish before an overview or image acquisition.

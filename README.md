# Brother DCP-T420W for macOS

Print with **⌘P** from Mac apps and scan over Wi-Fi with **Image Capture** or **Preview**. The MIT-licensed driver supports seven borderless paper sizes and native flatbed capture up to 1200 × 2400 dpi. [Manufacturer feature audit and test results](docs/features.md)

## Install or upgrade

1. Turn on the DCP-T420W and connect it and your Mac to the same network.
2. Download and unzip the installer. [Download v0.0.2 for Apple silicon and Intel](https://github.com/bangonkali/dcp-t420w-mac/releases/download/v0.0.2/DCP-T420W-macOS-v0.0.2.zip) · [All releases and checksums](https://github.com/bangonkali/dcp-t420w-mac/releases)
3. Double-click **Install.command**. Allow local network access if prompted and enter your Mac administrator password in Terminal when asked. The installer discovers the printer, updates the **Brother DCP-T420W (Open)** queue and adds **Brother DCP-T420W (Open Scanner)** for the signed-in user.
4. For a first print, load A4 plain paper, open the included **Test Page A4.pdf**, press **⌘P**, choose **Brother DCP-T420W (Open)**, and print one copy. Any document that has a Print command can use this queue directly.

The ZIP includes the prebuilt drivers. If discovery finds multiple devices, select yours from the list. You can also enter an IP address at the prompt or pass it directly from the extracted folder. Replace the example with your printer's address. A Bonjour hostname or full IPP URI also works.

```sh
./Install.command 192.168.1.50
```

If macOS blocks the unnotarized launcher, confirm the ZIP came from this repository. To verify the download, place its `.zip.sha256` beside it and run `shasum -a 256 -c DCP-T420W-macOS-v0.0.2.zip.sha256`. After attempting to open the launcher, use **System Settings → Privacy & Security → Open Anyway** if you trust it. [Apple’s instructions](https://support.apple.com/en-us/102445)

## Print options

For **borderless printing**, choose **Brother DCP-T420W (Open)** and a **Paper Size** ending in **(Borderless)**. The seven sizes are A4, US Letter, A6, 3.5 × 5, 4 × 6, 5 × 7 and 5 × 8 inches. Choose the loaded paper type. If the image and sheet have different proportions, check your app's crop or **Scale to Fill** preview. A plain A4 selection keeps a 3 mm margin. **A5 (Borderless Trial)** and **Executive (Borderless Trial)** are also available for a paper test. Brother’s product listing includes both, and their zero-margin tickets passed verification.

The standard queue offers 19 named media sizes, custom paper, plain/recycled, coated inkjet, glossy and BP71 paper, color or grayscale, and three quality settings. For the single-sheet manual slot, insert one sheet and select **Auto** under Paper Source. [Paper sizes and verification](docs/features.md)

For an additional **Fine** queue, double-click **Enable Fine Printing.command** after installation. Setup checks the printer's mode table before adding **Brother DCP-T420W (Fine)**. It sends Brother-format jobs for 11 bordered sizes and six borderless sizes, with the firmware's Fine setting for plain or photo media. Physical output and Brother’s advertised maximum print resolution still need verification. Use the standard queue for the widest paper selection. [Print transport and measurements](docs/protocol.md)

## Scan

Place the original face down. In **Image Capture → Shared**, select **Brother DCP-T420W (Open Scanner)**, click **Show Details**, choose a region and resolution, then click **Scan**. In **Preview**, use **File → Import from Scanner**. Image Capture on the test Mac offered 100 through 1200 dpi and acquired a 1200 dpi crop over Wi-Fi.

For the scanner's full asymmetric **1200 × 2400 dpi**, use the included command. This example saves a one-inch square. Omit the last four values for the whole flatbed. [Scanner controls, modes and diagnostics](scan/README.md)

```sh
/Library/Printers/DCP-T420W-Open/dcp-scan printer.local 1200x2400 color "$HOME/Pictures/detail.tiff" 0 0 1200 2400
```

A separate optional receiver supports scan-button destinations for File, Preview, a Mail draft or editable OCR text. [Receiver setup and verification](panel/README.md)

## Source install and removal

With Xcode Command Line Tools installed, run the following in Terminal.

```sh
git clone https://github.com/bangonkali/dcp-t420w-mac.git
cd dcp-t420w-mac
./setup install
```

Use `./setup check` to discover the printer and validate a ticket without using paper. All install and check commands accept a printer IP, hostname or IPP URI. Use `./setup install-fine` to add the Fine queue.

To remove the scanner login service, run `./Driver/setup disable-scanner` from the extracted release folder or `./setup disable-scanner` from a checkout. In **System Settings → Printers & Scanners**, remove the **(Open)** and **(Fine)** queues you installed. An administrator can then delete `/Library/Printers/DCP-T420W-Open` and the two corresponding `DCP-T420W-*.ppd` files in `/Library/Printers/PPDs/Contents/Resources`.

The project incorporates hwisu’s MIT-licensed raster filter, printer description and test sheet. [MIT license](LICENSE) · [Attribution](print/SOURCES.md) · [Maintainer guide](AGENTS.md)

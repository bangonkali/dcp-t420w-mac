# Brother DCP-T420W for macOS

Print directly from any Mac app with **⌘P**, including borderless photos. Scan over Wi-Fi in **Image Capture** or **Preview**. The open-source driver supplies the print options, and macOS supplies the scanner driver.

## Install on your Mac

1. Turn on the DCP-T420W and connect it and your Mac to the same network.
2. Download the prebuilt installer. [Download the v0.0.1 ZIP](https://github.com/bangonkali/dcp-t420w-mac/releases/download/v0.0.1/DCP-T420W-macOS-v0.0.1.zip) · [All releases](https://github.com/bangonkali/dcp-t420w-mac/releases)
3. Unzip the download in Finder, open the extracted folder, and double-click **Install.command**. Follow the prompts in Terminal. Allow local network access if macOS asks, and enter your Mac administrator password when prompted. Terminal hides the characters as you type.
4. When the installer reports that the queue is ready, open a document, press **⌘P**, and choose **Brother DCP-T420W (Open)**. For a first test, load A4 plain paper and print one copy.

The ZIP includes a prebuilt filter for Apple silicon and Intel, so the installer runs without Xcode, Homebrew or Git. The driver has been verified on Apple silicon with macOS 27.2.1. The installer finds the printer through Bonjour and adds a queue named `DCP_T420W_Open`. You can use the scanner independently of this queue.

**If macOS blocks the launcher**, confirm the ZIP came from this repository’s release page. The launcher is unnotarized. You can check the download by putting the release’s `.zip.sha256` file beside the ZIP and running `shasum -a 256 -c DCP-T420W-macOS-v0.0.1.zip.sha256`. After trying to open **Install.command**, choose **System Settings → Privacy & Security → Open Anyway** for that item if you trust it. [Apple’s instructions](https://support.apple.com/en-us/102445)

**If discovery finds several printers**, enter the number beside yours. **If it finds none**, wake the printer, check its network connection and enter its IPP address when prompted. You can also run the following from Terminal in the extracted folder. Replace `printer.local` with your printer’s Bonjour hostname or current IP address.

```sh
./Install.command ipp://printer.local:631/ipp/print
```

## Borderless printing

1. Load paper that matches the intended print size.
2. Press **⌘P**, select **Brother DCP-T420W (Open)**, and open **Paper Size**. Choose the entry ending in **(Borderless)**, such as **A4 (Borderless)** or **4x6in Photo (Borderless)**.
3. Choose the paper type you loaded. For a photo with a different shape from the sheet, select your app’s **Fill** or **Scale to Fill** option and check the crop in the preview. White margins already present in the document will appear on the print.

Borderless is available on **A4, US Letter, A6, 3.5 × 5, 4 × 6, 5 × 7 and 5 × 8 inch** sheets. The driver offers plain, inkjet, glossy and Brother BP71 paper. The default A4 entry keeps a 3 mm margin. The physical printer accepted zero-margin job tickets for all seven sizes, and the filter tests cover each option. Physical edge coverage still needs a test print. [Brother’s model specifications](https://support.brother.com/g/b/spec.aspx?c=as_ot&lang=en&prod=dcpt420w_all)

For other jobs the driver offers color or grayscale, three quality levels, 17 named sizes and custom paper from 88.9–215.9 mm wide and 127–355.6 mm long.

## Scan

Place the original face down on the glass. In **Image Capture**, select **Brother DCP-T420W** under **Shared**, click **Show Details**, choose the resolution and destination, then click **Scan**. In **Preview**, use **File → Import from Scanner → Brother DCP-T420W**. The flatbed reported 100, 200, 300 and 600 dpi over Wi-Fi. [Scanner controls and troubleshooting](scan/README.md)

## Install from source

With Xcode Command Line Tools installed, run these commands in Terminal.

```sh
git clone https://github.com/bangonkali/dcp-t420w-mac.git
cd dcp-t420w-mac
./setup install
```

Use `./setup check` to discover the printer and validate a job ticket without printing. To select an address yourself, pass the full IPP URI to either command. The `./setup install-system` option configures the queue with macOS’s generic IPP Everywhere driver.

## Remove the driver

Open **System Settings → Printers & Scanners**, select **Brother DCP-T420W (Open)**, and click **Remove Printer**. To remove the installed files too, an administrator can delete the project’s `/Library/Printers/DCP-T420W-Open` directory and `/Library/Printers/PPDs/Contents/Resources/DCP-T420W-Open.ppd`.

## Project

The project carries the MIT license and incorporates hwisu’s MIT-licensed raster filter, printer description and test sheet. [License](LICENSE) · [Upstream attribution](print/SOURCES.md) · [Maintainer guide](AGENTS.md) · [Device protocol and verification](docs/protocol.md)

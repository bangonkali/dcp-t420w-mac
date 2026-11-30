# Receive Wi-Fi scan-button events

Run `dcp-scan-button` as your ordinary Mac user while you want the physical scan buttons to send scans to this Mac. The program registers the chosen PC name and scan function for six minutes and renews the registration while it runs. Each capture produces a uniquely named, owner-readable TIFF in the folder you specify.

After installing the driver, open Terminal. Substitute your printer hostname or IP address and an existing writable destination.

```sh
/Library/Printers/DCP-T420W-Open/dcp-scan-button printer.local MyMac "$HOME/Pictures"
```

Use `--function` to choose the function registered on the printer.

| Function | What happens on the Mac |
| --- | --- |
| `file` (default) | Saves the TIFF. |
| `image` | Opens the saved TIFF in Preview. |
| `email` | Opens an unaddressed Apple Mail compose window with the TIFF attached. You review the draft and choose whether to send it. macOS may ask for permission to control Mail. |
| `ocr` | Uses Apple Vision to recognize text locally. Writes an editable UTF-8 `.txt` beside the TIFF. Language availability follows the macOS version. |

The default scan uses color at 300 × 300 dpi. Choose `--mode color|gray|bw` and `--resolution XDPIxYDPI` to override those settings. Use square resolutions of 100, 150, 200, 300, 400, 600 or 1200 dpi, or `600x1200` and `1200x2400`. For example, to save editable text from a grayscale scan, run the following command.

```sh
/Library/Printers/DCP-T420W-Open/dcp-scan-button printer.local MyMac "$HOME/Documents" --function ocr --mode gray --resolution 400x400
```

The PC name accepts 1–15 ASCII letters, digits, hyphens or underscores. This listener uses IPv4 and needs inbound UDP port 54925 on the interface leading to the printer. Close another scan-button receiver using that port. Approve local network access if macOS asks.

The printer’s HTTPS registration service must be trusted. For a private certificate authority, pass `--ca /path/to/trusted-printer-ca.pem`. For a self-signed printer, you can pin the public key obtained from the printer owner’s verified certificate export. Calculate that pin locally and pass the printed value with `--pin`.

```sh
openssl x509 -in printer.pem -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl base64 -A
```

Prefix the result with `sha256//`. When the registration service requires authentication, add `--user YOUR-REGISTRATION-ACCOUNT` and enter its password at the hidden terminal prompt. The program uses HTTP Digest with that account. Contact the device administrator if you do not have an authorized registration account or a trusted device certificate.

Once the terminal reports registration, open the Brother machine’s **Scan → Scan to PC** settings and choose the matching scan type and PC name. Place the original on the glass and press **Mono Start** and **Color Start** together. Press Control-C on the Mac to stop the listener. Its temporary registration then expires on the printer. [Brother scan-button instructions](https://support.brother.com/g/s/id/htmldoc/mfc/cv_dcp220/chne/html/GUID-9C937D80-09F8-4167-B293-986943707C5D_52.html) · [Brother OCR instructions](https://support.brother.com/g/b/sp/faqend.aspx?c=in&faqid=faq00100292_515&lang=en&prod=dcpt420w_all) · [Brother email instructions](https://support.brother.com/g/s/id/htmldoc/mfc/cv_dcp220/chne/html/GUID-559DD2A0-D17E-4C15-9F8E-2E3009F50AEB_55.html)

## Verification

Run `/usr/bin/python3 panel/check.py` on a Mac with the Command Line Tools installed. The loopback fixture verifies HTTPS registration for each function, exact PC-name and function matching, UDP acknowledgements, suppression of repeated events and local TIFF capture dispatch. Add `--ocr` to run Apple Vision on the test page and verify the editable text. The listener accepts events from the selected printer’s IPv4 address. Completing an end-to-end physical button test requires printer registration access, selecting the destination on the unit and pressing its buttons.

The temporary registration fields and UDP protocol are based on Aurimas Niekis’s published Brother scan-key interoperability research. [Protocol reference](https://github.com/aurimasniekis/go-brother-scan-to-network-server/tree/42cc52a55df50ecc3623e7b7b938ddc669553515)

# DCP-T420W protocol and verification

## Print path

A Mac application submits its document to the local CUPS queue. Apple's `cgpdftoraster` renders the PDF, and `rastertobrother` emits `image/pwg-raster` for the IPP backend. The model-specific filter supplies PWG media keywords and accounts for the sheet dimensions and imageable area. Preserve those mappings when updating the PPD. [PWG Raster specification](https://ftp.pwg.org/pub/pwg/candidates/cs-ippraster10-20120420-5102.4.pdf) · [IPP model and operations](https://www.rfc-editor.org/rfc/rfc8011)

A physical DCP-T420W returned these attributes to IPP `Get-Printer-Attributes` on 2026-11-30.

| Attribute | Device response |
| --- | --- |
| `printer-make-and-model` | `Brother DCP-T420W` |
| `ipp-versions-supported` | 1.0, 1.1, 2.0 |
| `document-format-supported` | `application/octet-stream`, `image/pwg-raster`, `application/vnd.brother-hbp` |
| `pwg-raster-document-type-supported` | `srgb_8`, `sgray_8` |
| `pwg-raster-document-resolution-supported` | 300 and 600 dpi |
| `printer-resolution-supported` | 600 dpi |
| `media-source-supported` | `auto`, `main` |

**Raster resolution and job resolution are separate.** Draft uses 300 dpi raster. Standard and high use 600 dpi raster and different IPP `print-quality` values. Color uses three 8-bit sRGB samples per pixel and grayscale uses one 8-bit sample.

**Borderless is a paper-size choice.** Each supported `.Borderless` PPD entry pairs a full-sheet imageable area with the same PWG media keyword as the conventional size. The IPP `media-col-database` lists the permitted margin combinations. Ordinary cut sheets typically have 3 mm margins. Envelopes have 12 mm top and bottom margins. A4, US Letter, A6 and four photo/card sizes report a zero-margin combination. The printer explicitly includes plain paper among the A4 and Letter zero-margin combinations. [Brother specifications](https://support.brother.com/g/b/spec.aspx?c=as_ot&lang=en&prod=dcpt420w_all) · [Upstream firmware measurements](https://github.com/hwisu/DCP-T420W/blob/48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e/PITFALLS.md)

## Verification scope

- On an Apple silicon Mac running macOS 27.2.1, AppKit listed the installed printer. The physical DCP-T420W accepted a strict IPP `Validate-Job` request for an A4 color ticket and seven tickets specifying all four margins as zero, one per supported borderless size. [Borderless IPP checks](../checks/borderless.test)
- The system spooler delivered A4 color at 600 dpi, A4 grayscale draft at 300 dpi and 4 × 6 in BP71 color at 600 dpi to a temporary loopback receiver using the installed driver. All three captured streams decoded successfully.
- The offline test renders all 17 named sizes, one custom size, all seven borderless sizes and a BP71 photo preset. Physical edge coverage and print quality still need paper tests.
- Apple's Image Capture framework discovered and opened the flatbed through the printer’s separate eSCL 2.63 service. Effective scan resolution and image quality still need image acquisition tests. [Scanner checks](../scan/README.md)

## Vendor transport and USB

Brother iPrint&Scan 15.3.0 contains separate network LPR and USB clients. REA inspection of `BRAppDevKitPrint.dll` identified the transport selection at `ADKCorePrintService.CreatePrintClient`. The LPR implementation in `ADKCore.dll` uses port 515 and queue `binary_P1`. Ghidra inspection of the arm64 `libBRIOKit.dylib` found `+[BRUSBPrintService printInterface:]` at `0x4274`, with USB printer class 7 and bulk endpoints. These are static observations for future work on USB. The current driver operates over Wi-Fi using the standard IPP service.

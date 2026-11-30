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

## Optional Fine queue

The native print client in Brother iPrint&Scan 15.3.0 negotiates a model-specific media and quality table. A read-only SNMP query on the test unit returned the profile recognized by `print/check-fine`. Its Fine entries select 1200 × 600 for plain/recycled stock and 1200 × 1200 for coated/glossy stock. The profile defines a separate 600 dpi source raster. The open filter rotates and JPEG-encodes this raster, frames it as BRJPC, and submits the job to the LPD `binary_P1` queue. The queue offers 11 bordered sizes. Six also offer borderless printing. The optional queue checks the exact device profile at setup.

Brother Philippines lists up to 1200 × 3600 dpi for Mac printing. None of the verified IPP or BRJPC mode entries select that value. Marking resolution on paper and a raster's sample density measure different things. Establishing the former requires physical output and a suitable target. [Manufacturer specification comparison](features.md)

## Verification scope

- On an Apple silicon Mac running macOS 27.2.1, AppKit listed the installed printer. The physical DCP-T420W accepted a strict IPP `Validate-Job` request for an A4 color ticket and seven tickets specifying all four margins as zero, one per supported borderless size. [Borderless IPP checks](../checks/borderless.test)
- The system spooler delivered A4 color at 600 dpi, A4 grayscale draft at 300 dpi and 4 × 6 in BP71 color at 600 dpi to a temporary loopback receiver using the installed driver. All three captured streams decoded successfully.
- The offline test renders all 19 named sizes, one custom size, the seven firmware-listed borderless sizes, two additional borderless trial sizes and a BP71 photo preset. Physical edge coverage and print quality still need paper tests.
- Apple’s ImageCaptureCore opened the project scanner using the system AirScan module. A 0.25-inch square selected at 1200 dpi returned 300 × 300 pixels over Wi-Fi. A separate acquisition through the same local service returned a 120 × 96 TIFF with independent 1200 × 2400 dpi metadata. The physical printer’s original eSCL service presents a different set of controls. [Scanner checks](../scan/README.md)

## Vendor transport and USB

Brother iPrint&Scan 15.3.0 contains separate network LPR and USB clients. REA inspection of `BRAppDevKitPrint.dll` identified the transport selection at `ADKCorePrintService.CreatePrintClient`. The LPR implementation in `ADKCore.dll` uses port 515 and queue `binary_P1`. Ghidra inspection of the arm64 `libBRIOKit.dylib` found `+[BRUSBPrintService printInterface:]` at `0x4274`, with USB printer class 7 and bulk endpoints. These are static observations for future work on USB. The released project was tested over infrastructure Wi-Fi. USB and a direct wireless connection were outside this audit.

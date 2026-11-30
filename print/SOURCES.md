# Print driver provenance

The PWG Raster filter, its printer description and the A4 test sheet come from hwisu’s DCP-T420W project at upstream **v1.5.1**, commit `48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e`. Its MIT notice is distributed with the source and installed alongside the filter. [Upstream source](https://github.com/hwisu/DCP-T420W/tree/48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e) · [Upstream license](LICENSE.hwisu)

| Local file | Upstream file | Local changes |
| --- | --- | --- |
| `rastertobrother.c` | `filter/rastertobrother.c` | Its input framing code is shared with the Fine filter in `raster-input.h` |
| `DCP-T420W-Open.ppd` | `ppd/Brother-DCP-T420W.ppd` | Both filter entries point to `/Library/Printers/DCP-T420W-Open`. Plain paper is available for borderless sizes. A5 and Executive have separate borderless trial choices. JIS B5 and B6 use the device's custom-size range. The Auto Select and Plain Paper labels identify manual feeding and recycled stock. |
| `DCP-T420W-Fine.ppd` | `ppd/Brother-DCP-T420W.ppd` | The Fine queue reuses the paper geometry and color choices for eleven measured paper selectors, including six with a borderless choice. |
| `testpage-a4.pdf` | `test/testpage-a4.pdf` | Original upstream test sheet |

## Fine printing protocol

The optional Fine queue uses an independently implemented MIT encoder. Brother iPrint&Scan 15.3.0 supplied the reference for interoperability. Inspection of `ADKCore.dll` identified `OID_PrintIPrintInfo`, `BRJPCInfo.Parse`, `BrPDLJpegParametersConstraint`, `BrJpegCommand` and `BrPDLJpegBuilder.MakeCommandJpegFile`. The encoder uses macOS ImageIO and CUPS. Brother binaries and extracted data files are unnecessary to build, install or run it.

The DCP-T420W tested in November 2026 returned a quality table and flags over read-only SNMP. The setup check requires that exact profile. The device expects 180-degree host rotation, 600 dpi source JPEGs for this queue, and length-prefixed payloads of up to 4096 bytes. The page header independently selects Fine engine mode 1200 × 600 on plain stock or 1200 × 1200 on coated inkjet and glossy stock. These labels come from the matched quality table and reference encoder. A physical print is needed to evaluate ink placement and photo quality. [Capability check](check-fine) · [Manufacturer specifications](https://www.brother.com.ph/en/printers/all-printers/dcp-t420w)

For all eleven Fine paper selectors, job and page headers and trailers were compared with the reference encoder in memory using the measured device profile. The only normalized job field was the timestamp. The tests render through Apple's PDF filter, verify each framed JPEG's dimensions and color components and sample an asymmetric borderless image after decoding. A separate loopback capture verified that Apple's LPR backend delivered the framed job byte-for-byte to queue `binary_P1`. [Offline tests](check-fine.py)

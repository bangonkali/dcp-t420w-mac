# Print driver provenance

The raster filter, printer description and A4 test sheet come from hwisu’s DCP-T420W project at upstream **v1.5.1**, commit `48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e`. Its MIT notice is distributed with the source and installed alongside the filter. [Upstream source](https://github.com/hwisu/DCP-T420W/tree/48c48fdf9fff080e3b66dc5810bd1c5fffba2c0e) · [Upstream license](LICENSE.hwisu)

| Local file | Upstream file | Local changes |
| --- | --- | --- |
| `rastertobrother.c` | `filter/rastertobrother.c` | Original upstream filter |
| `DCP-T420W-Open.ppd` | `ppd/Brother-DCP-T420W.ppd` | Both filter entries point to `/Library/Printers/DCP-T420W-Open`. The header records the upstream version. Plain paper is available for borderless sizes, consistent with the printer’s IPP media capabilities. |
| `testpage-a4.pdf` | `test/testpage-a4.pdf` | Original upstream test sheet |

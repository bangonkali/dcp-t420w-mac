# Maintaining DCP-T420W for macOS

## Driver and hardware

- `print/DCP-T420W-Open.ppd` defines the print-dialog options and points CUPS to the installed filter. Update the PPD and `print/check.py` together when changing a size, margin or media mapping.
- `print/rastertobrother.c` converts CUPS raster to PWG Raster. The printer accepts 300 and 600 dpi raster but advertises only 600 dpi for the IPP job resolution. Preserve the upstream MIT notice and record local source changes. [Protocol measurements](docs/protocol.md) · [Provenance](print/SOURCES.md)
- `setup` discovers and validates the physical printer and configures the local queue. The filter path, printer description and installer package must agree. Scanning uses the system AirScan driver. [Scanner diagnostics](scan/README.md)

## Verify a change

Run the offline tests from the checkout on macOS with the Command Line Tools installed.

```sh
make -C print check
```

The test renders a PDF through Apple's CUPS filters and decodes the PWG output. It covers paper size and media keywords, all seven borderless choices, color, grayscale, draft resolution, a photo preset and truncated raster input.

With a DCP-T420W on the network, run `./setup check` to validate the device and job ticket without using paper. For an installed queue, `lpoptions -p DCP_T420W_Open -l` lists the options that CUPS exposes. The borderless IPP test accepts a printer URI and a sheet width and height in hundredths of a millimetre. Use it to check the device accepts four zero margins for a size. [Borderless test and example command](checks/borderless.test) A physical print is needed to verify ink coverage, color and margins.

## Release

Build the same downloadable ZIP locally with `./scripts/build-release v0.0.1`, substituting the intended version. On release, create an annotated tag of the form `vMAJOR.MINOR.PATCH` on the release commit and push that tag to GitHub. The tag workflow builds the precompiled driver, generates the ZIP and checksum, and publishes them on the GitHub Release. The public version comes from the tag. The macOS package receipt adds a leading `2.` so it upgrades the early development receipt `1.5.1.1`. For example, release `v0.0.1` uses receipt version `2.0.0.1`. Update the versioned download link in the README when preparing a new release.

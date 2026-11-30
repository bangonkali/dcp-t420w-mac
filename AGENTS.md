# Maintaining DCP-T420W for macOS

## Source layout

- `print/` contains the standard IPP/PWG and optional Brother Fine print filters, their PPDs and regression tests. Keep the media definitions, filter mappings and tests in sync. The two queues negotiate different capabilities. Preserve the upstream MIT notice. [Transport details](docs/protocol.md) · [Provenance](print/SOURCES.md)
- `scan/` implements Brother network acquisition on port 54921. `airscan/` publishes that helper to macOS using local-only Bonjour and eSCL. `panel/` implements opt-in push scanning. Consult the hardware measurements before changing resolution pairs, pixel conversions, region or button handling. [Feature audit](docs/features.md) · [Scanner guide](scan/README.md) · [Panel receiver](panel/README.md)
- `setup` discovers and verifies the printer and configures queues. `airscan/service` manages the per-user LaunchAgent. Keep installed paths in these scripts, the PPDs, package and release launchers consistent.

## Verify a change

Run on a Mac with Xcode Command Line Tools installed. These tests use generated images and local receivers.

```sh
make -C print check
make -C scan check
make -C airscan
/usr/bin/python3 airscan/check.py
/usr/bin/python3 panel/check.py
```

To exercise Apple's ImageCaptureCore, run `/usr/bin/python3 airscan/check.py --image-capture` while signed in to a local Mac session. The test selects its own simulated scanner by UUID. To inspect a physical printer without sending a page, use `./setup check PRINTER-IP` and `./print/check-fine PRINTER-IP`. For an installed queue, use `lpoptions -p DCP_T420W_Open -l`. Use the IPP borderless check for firmware ticket validation. Verify ink coverage with a printed sheet and use a calibrated optical target for resolving-power measurements. [Borderless check](checks/borderless.test)

## Release

Update the README download and checksum examples. Build the archive with `./scripts/build-release vMAJOR.MINOR.PATCH`. The package receipt prefixes the tag version with `2.` to upgrade the early development receipt. Push the release commit to main and wait for the macOS workflow. Create and push an annotated version tag on the tested commit. The tag workflow publishes universal binaries in the installer ZIP and a SHA-256 checksum. Download both from the release and verify the published checksum.

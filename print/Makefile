# SPDX-License-Identifier: MIT
FILTER := build/rastertobrother
FINE := build/rastertobrother-fine
PPD := DCP-T420W-Open.ppd
DRIVER_DIR := /Library/Printers/DCP-T420W-Open
PPD_DIR := /Library/Printers/PPDs/Contents/Resources

all: $(FILTER) $(FINE)

$(FILTER): rastertobrother.c raster-input.h Makefile
	mkdir -p build
	xcrun --sdk macosx clang -std=c11 -O2 -Wall -Wextra -D_DARWIN_C_SOURCE \
		-arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
		rastertobrother.c -lcups -o $(FILTER)
	/usr/bin/codesign --force --sign - --timestamp=none $(FILTER)

$(FINE): rastertobrother-fine.c raster-input.h Makefile
	mkdir -p build
	xcrun --sdk macosx clang -std=c11 -O2 -Wall -Wextra -Wno-deprecated-declarations -D_DARWIN_C_SOURCE \
		-arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
		$< -lcups -framework CoreGraphics -framework ImageIO -framework CoreFoundation -o $@
	/usr/bin/codesign --force --sign - --timestamp=none $@

check: $(FILTER) $(FINE)
	/usr/bin/python3 check.py
	/usr/bin/python3 check-fine.py

# Build as the current user first. The top-level installer requests administrator
# privileges only for placing files and creating the macOS print queue.
install-files: $(FILTER) $(FINE)
	/usr/bin/install -d -m 0755 "$(DESTDIR)$(DRIVER_DIR)" "$(DESTDIR)$(PPD_DIR)"
	/usr/bin/install -m 0755 $(FILTER) $(FINE) "$(DESTDIR)$(DRIVER_DIR)"
	/usr/bin/install -m 0644 LICENSE.hwisu "$(DESTDIR)$(DRIVER_DIR)/LICENSE.hwisu"
	/usr/bin/install -m 0644 $(PPD) DCP-T420W-Fine.ppd "$(DESTDIR)$(PPD_DIR)"

.PHONY: all check install-files
.DELETE_ON_ERROR:

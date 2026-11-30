# SPDX-License-Identifier: MIT
build/dcp-scan: native-scan.m Makefile
	mkdir -p build
	xcrun --sdk macosx clang -fobjc-arc -O2 -Wall -Wextra -Werror \
		-arch arm64 -arch x86_64 -mmacosx-version-min=11.0 \
		-framework Foundation -framework ImageIO -framework CoreGraphics $< -o $@
	/usr/bin/codesign --force --sign - --timestamp=none $@

check: build/dcp-scan
	/usr/bin/python3 check-native.py

.PHONY: check

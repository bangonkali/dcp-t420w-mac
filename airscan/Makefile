# SPDX-License-Identifier: MIT
all: build/dcp-airscan

build/dcp-airscan: main.m Scanner.m Scanner.h capabilities.xml Makefile
	mkdir -p build
	/usr/bin/xxd -i < capabilities.xml > build/capabilities.inc
	xcrun clang -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -arch arm64 -arch x86_64 \
		-mmacosx-version-min=11.0 main.m Scanner.m -framework Foundation -framework CoreGraphics \
		-framework ImageIO -lcups -o $@
	/usr/bin/codesign --force --sign - --timestamp=none $@

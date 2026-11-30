# SPDX-License-Identifier: MIT
build/dcp-scan-button: listener.m Makefile
	mkdir -p build
	xcrun clang -fobjc-arc -O2 -Wall -Wextra -arch arm64 -arch x86_64 \
		-mmacosx-version-min=11.0 -framework Foundation -framework Vision -lcurl $< -o $@
	/usr/bin/codesign --force --sign - --timestamp=none $@

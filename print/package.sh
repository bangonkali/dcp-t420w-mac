#!/bin/sh
# SPDX-License-Identifier: MIT
# Build a script-free installer for the three driver files.
set -eu
case $# in
    1|2) ;;
    *) echo 'Usage: sh print/package.sh output.pkg [vMAJOR.MINOR.PATCH]' >&2; exit 2 ;;
esac
case "$1" in
    /*) package=$1 ;;
    *) package=$PWD/$1 ;;
esac
cd -P "$(dirname "$0")"
tag=${2:-$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo v0.0.0)}
case "$tag" in *[!v0-9.]*|'') echo 'Invalid release tag.' >&2; exit 2 ;; esac
number='(0|[1-9][0-9]*)'
printf '%s\n' "$tag" | /usr/bin/grep -Eq "^v${number}\\.${number}\\.${number}$" ||
    { echo 'Expected a release tag such as v0.0.1.' >&2; exit 2; }
stage=$(/usr/bin/mktemp -d /private/tmp/dcp-t420w-payload.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
trap 'exit 1' HUP INT TERM
/usr/bin/make DESTDIR="$stage" install-files
binary=$stage/Library/Printers/DCP-T420W-Open/rastertobrother
for architecture in arm64 x86_64; do
    /usr/bin/lipo "$binary" -verify_arch "$architecture"
done
/usr/bin/codesign --verify --strict --all-architectures "$binary"
# The first development installer used receipt 1.5.1.1. A packaging epoch
# keeps the public releases ordered above it under the existing identifier.
/usr/bin/pkgbuild --root "$stage/Library/Printers" \
    --install-location /Library/Printers --ownership recommended \
    --identifier org.dcp-t420w-open.driver --version "2.${tag#v}" "$package"

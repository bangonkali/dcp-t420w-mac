#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
cd -P "$(dirname "$0")/Driver"
case "${1-}" in
    --help|-h)
        echo 'Double-click Install.command to add the Brother DCP-T420W over Wi-Fi.'
        echo 'Usage: ./Install.command [ipp://printer.local:631/ipp/print]'
        exit 0 ;;
esac
exec /bin/sh setup install "$@"

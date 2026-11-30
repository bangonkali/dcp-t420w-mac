#!/bin/sh
# SPDX-License-Identifier: MIT
set -eu
cd -P "$(dirname "$0")/Driver"
exec /bin/sh setup install-fine "$@"

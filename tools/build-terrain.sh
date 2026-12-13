#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
library=${CASC_LIBRARY:-"$HOME/retail-to-wrath/.deps/libcasc.a"}
test -f "$library" || { echo "Set CASC_LIBRARY to the path to libcasc.a" >&2; exit 1; }
mkdir -p .dub/terrain
make -s -C thirdparty -j4
ln -sfn "$(realpath "$library")" .dub/terrain/libcasc.a
dub build --config=terrain --build=release --quiet

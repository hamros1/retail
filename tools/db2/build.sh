#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p bin .dub/db2
library=${CASC_LIBRARY:-"$HOME/retail-to-wrath/.deps/libcasc.a"}
test -f "$library" || { echo 'Set CASC_LIBRARY to the path to libcasc.a' >&2; exit 1; }
if [[ ${1:-} == --test ]]; then
    dmd -unittest -od.dub/db2 -of.dub/db2/tests tools/db2/*.d "$library" -L-lstdc++ -L-lz
    exec .dub/db2/tests
fi
dmd -O -od.dub/db2 -ofbin/item-catalog tools/db2/*.d "$library" -L-lstdc++ -L-lz

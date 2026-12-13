#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .dub/terrain
make -s -C thirdparty -j4
library=${CASC_LIBRARY:-"$HOME/retail-to-wrath/.deps/libcasc.a"}
dmd -I=source -i=retail -version=LocalTerrain -od.dub/terrain -of.dub/terrain/check-camp \
    tools/harness/terrain_check.d tools/db2/{casc,binaryio}.d "$library" thirdparty/build/libdmnav.a -L-lstdc++ -L-lz
exec .dub/terrain/check-camp "${1:-$HOME/Games/WoW-12.1.5.70961}"

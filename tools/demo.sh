#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dub build --config=worldserver --build=release --quiet
dub build --config=bnetserver --build=release --quiet
exec python3 tools/harness/demo.py "$@"

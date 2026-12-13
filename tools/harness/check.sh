#!/bin/sh
set -eu
unset RETAIL_FIELD_DEMO
cd "$(dirname "$0")/../.."
dub test --config=unittest
dub build --config=worldserver --build=release
dub build --config=bnetserver --build=release
dub build --config=fixture
timeout 30 python3 -m unittest discover -s tools/harness -v

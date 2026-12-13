#!/bin/sh
set -eu
unset RETAIL_FIELD_DEMO RETAIL_DB_SOCKET RETAIL_DB_PASSWORD_FILE RETAIL_DB_LIBRARY
cd "$(dirname "$0")/../.."
dub test --config=unittest
dub build --config=worldserver --build=release
dub build --config=bnetserver --build=release
dub build --config=fixture
timeout 30 python3 -m unittest discover -s tools/harness -v

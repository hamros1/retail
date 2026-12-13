#!/bin/bash
# Test the local realm selection window in a private, loopback-only Wine environment.
set -euo pipefail
cd "$(dirname "$0")/.."
interactive=0
burralis=0
export RETAIL_EMPTY=0
while [[ ${1:-} == --* ]]; do
    case "$1" in
        --burralis) burralis=1; interactive=1 ;;
        --empty) export RETAIL_EMPTY=1 ;;
        --interactive) interactive=1 ;;
        *) echo 'Usage: tools/probe.sh [--burralis] [--interactive] [--empty] [game-root]' >&2; exit 2 ;;
    esac
    shift
done
if ((interactive)); then
    test -n "${DISPLAY:-}" || { echo 'Interactive login needs an X display' >&2; exit 1; }
    for cmd in Xephyr xauth mcookie; do
        command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 1; }
    done
fi
game=${1:-"$HOME/Games/WoW-12.1.5.70961"}
runner=${RETAIL_WINE_ROOT:-"$HOME/.local/share/lutris/runners/wine/dw-proton-x86_64/files"}
python3 tools/check_client.py "$game"
test -x "$runner/bin/wine" || { echo 'Missing Lutris Wine runner' >&2; exit 1; }
test -c /dev/fuse || { echo 'The isolated probe needs /dev/fuse' >&2; exit 1; }
mkdir -p .dub/probe-deps
deps=$PWD/.dub/probe-deps
export PYTHONPATH="$deps/usr/lib/python3/dist-packages"
export PATH="$deps/usr/bin:$PATH"
for cmd in Xvfb xdotool bwrap unshare openssl; do
    command -v "$cmd" >/dev/null || { echo "Missing $cmd" >&2; exit 1; }
done
python3 -c 'import fusepy'
library=${CASC_LIBRARY:-"$HOME/retail-to-wrath/.deps/libcasc.a"}
if [[ ${RETAIL_TERRAIN:-auto} == 1 || ( ${RETAIL_TERRAIN:-auto} == auto && -f $library ) ]]; then
    CASC_LIBRARY="$library" tools/build-terrain.sh
else
    dub build --config=worldserver --build=release --quiet
fi
dub build --config=bnetserver --build=release --quiet
work=$(mktemp -d "$PWD/.dub/retail-probe.XXXXXXXX")
# The child owns its mounts. They disappear before this private directory is removed.
cleanup_probe() {
    if [[ -n ${nested_pid:-} ]]; then
        kill "$nested_pid" 2>/dev/null || true
        wait "$nested_pid" || true
    fi
    python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$work"
}
trap cleanup_probe EXIT
mkdir -m 700 "$work"/{archives,home,run,pfx,trust}
mkdir -p "$work/World"/{Data/data,_retail_/WTF}
if ((burralis)); then
    exe='Burralis Game Launcher.exe'
    src="$PWD/.dub/burralis/$exe"
    test -f "$src" || { echo "Missing $src" >&2; exit 1; }
    cp "$src" "$work/World/_retail_/$exe"
    digest=b5359a972f760905f572aafc4066d945f6382cec2a521d555dd58d2861ef7c1c
    printf '%s  %s\n' "$digest" "$work/World/_retail_/$exe" | sha256sum --check --status ||
        { echo 'Unexpected Burralis launcher checksum' >&2; exit 1; }
    echo 'Verified Burralis 1.6.1.224 SHA-256'
fi
cp -a "$game/.build.info" "$work/World/"
cp -a "$game/Data/"{config,ecache,indices,wow} "$work/World/Data/"
cp -a "$game/Data/data/"{*.idx,shmem} "$work/World/Data/data/"
cp -a "$game/_retail_/"{Wow.exe,*.dll,icudt*.dat,.flavor.info,BlizzardError.exe,D3D12,UTILS} "$work/World/_retail_/"
printf '127.0.0.1 localhost realm.test\n' > "$work/hosts"
cat > "$work/World/_retail_/WTF/Config.wtf" <<'EOF'
SET portal "realm.test"
SET disableAutoRealmSelect "1"
SET gxWindow "1"
SET gxMaximize "0"
SET gxApi "D3D11"
SET Sound_EnableAllSound "0"
SET maxFPS "30"
SET maxFPSBk "10"
SET textLocale "enUS"
SET audioLocale "enUS"
EOF
limit=120
nested=
if ((interactive)); then
    # Only the nested display and its fresh cookie enter the Wine namespace.
    touch "$work/home/.Xauthority" "$work/display"
    printf 'add :75 . %s\n' "$(mcookie)" | xauth -f "$work/home/.Xauthority" source -
    Xephyr -displayfd 3 -screen 1280x720 -nolisten tcp -noreset -no-host-grab \
        -title 'Retail sandbox | Local test only | Do not enter account details' \
        -auth "$work/home/.Xauthority" 3>"$work/display" >"$work/xephyr.log" 2>&1 &
    nested_pid=$!
    for _ in {1..100}; do
        if read -r nested <"$work/display" && [[ $nested =~ ^[0-9]+$ ]]; then break; fi
        kill -0 "$nested_pid" 2>/dev/null || break
        sleep 0.05
    done
    [[ $nested =~ ^[0-9]+$ && -S /tmp/.X11-unix/X$nested ]] || {
        cat "$work/xephyr.log" >&2
        exit 1
    }
    limit=720
fi
timeout "$limit" unshare -Urmpf --kill-child bash tools/probe/isolate.sh "$work" "$runner" "$game" "$deps" "$nested"
output=bin/realm-selection-70961
if ((RETAIL_EMPTY)); then output+=-empty; fi
cp "$work/realm-selection.png" "$output.png"
echo "Saved $output.png"

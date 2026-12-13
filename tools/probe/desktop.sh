#!/bin/bash
set -euo pipefail
test "$DISPLAY" = :75
test "$(ip -o link |wc -l)" = 1
test -d /sys/class/net/lo
if [[ ${RETAIL_INTERACTIVE:-0} == 1 ]]; then
    test -S /tmp/.X11-unix/X75
    xdotool getdisplaygeometry | grep -Fxq '1280 720'
else
    Xvfb :75 -screen 0 1280x720x24 -nolisten tcp -noreset >xvfb.log 2>&1 &
    sleep .4
    kill -0 $!
fi
wine wineboot -u >boot.log 2>&1
wineserver -w
if [[ -f "World/_retail_/Burralis Game Launcher.exe" ]]; then
    wine winecfg -v win10 >>boot.log 2>&1
    wine cmd /c ver
fi
for lib in dxgi d3d11; do
    cp --remove-destination "/home/wine/lib/wine/dxvk/x86_64-windows/$lib.dll" "pfx/drive_c/windows/system32/$lib.dll"
done
trap 'cat server.log >&2' EXIT
python3 -u /home/tools/probe/launch.py 2>server.log
# Require the authenticated protocol exchange as well as a visible realm row.
for event in "Verified sandbox SRP proof" "Local account authenticated" \
             "Issued local realm list ticket for 12.1.5.70961 Win/x64/WoW" "Sent Sandbox realm list"; do
    grep -Fxq "$event" server.log || { echo "Missing milestone $event" >&2; exit 1; }
done
if test "$RETAIL_TRY_JOIN" = 1; then
    grep -Fxq "Issued local realm join ticket" server.log
    # Sizes exclude the opcode and frame header. Our opaque ticket adds 32 bytes.
    grep -Fxq "World handshake SMSG_AUTH_CHALLENGE 0x4C0000 body=65 CMSG_AUTH_SESSION 0x440001 body=113 ticket=32" server.log || {
        echo 'World handshake layout differs from the 70961 reference' >&2
        exit 1
    }
fi

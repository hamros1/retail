#!/bin/bash
set -euo pipefail
work=$1 runner=$2 game=$3 deps=$4
python3 tools/probe/archives.py "$game/Data/data" "$work/archives" &
fuse=$!
trap 'umount "$work/archives" || kill "$fuse"; wait "$fuse"' EXIT
for i in {1..40}; do
    if test -f "$work/archives/data.000"; then break; fi
    sleep 0.1
done
test -f "$work/archives/data.000"
archives=()
for file in "$work"/archives/data.???; do
    archives+=(--bind "$file" "/home/work/World/Data/data/${file##*/}")
done
display=()
if [[ -n ${5:-} ]]; then
    [[ $5 =~ ^[0-9]+$ && -S /tmp/.X11-unix/X$5 ]]
    display=(--ro-bind "/tmp/.X11-unix/X$5" /tmp/.X11-unix/X75 --setenv RETAIL_INTERACTIVE 1)
fi
profile=()
if [[ -n ${RETAIL_BUILD_PROFILE:-} ]]; then
    [[ -f $RETAIL_BUILD_PROFILE && ( ${RETAIL_TRY_JOIN:-0} == 1 || -n ${5:-} ) ]] || {
        echo 'A build profile requires a regular file and --interactive or RETAIL_TRY_JOIN=1' >&2
        exit 1
    }
    profile=(--ro-bind "$RETAIL_BUILD_PROFILE" /home/build.json)
fi
database=()
if [[ -n ${RETAIL_DB_SOCKET:-} ]]; then
    test -S "$RETAIL_DB_SOCKET"
    test -f "$RETAIL_DB_PASSWORD_FILE"
    database=(--ro-bind "$RETAIL_DB_SOCKET" /run/retail.sock
        --ro-bind "$RETAIL_DB_PASSWORD_FILE" /run/retail.password
        --setenv RETAIL_DB_SOCKET /run/retail.sock
        --setenv RETAIL_DB_PASSWORD_FILE /run/retail.password)
    if [[ -n ${RETAIL_DB_LIBRARY:-} ]]; then
        database+=(--ro-bind "$RETAIL_DB_LIBRARY" /run/libmariadb.so.3
            --setenv RETAIL_DB_LIBRARY /run/libmariadb.so.3)
    fi
fi
bwrap --die-with-parent --unshare-net --unshare-pid --unshare-ipc --unshare-uts \
    --ro-bind / / --dev-bind /dev /dev --tmpfs /dev/shm --proc /proc --tmpfs /tmp --tmpfs /run --tmpfs /home \
    --bind "$work/trust" /etc/ssl/certs --ro-bind "$work/hosts" /etc/hosts \
    --ro-bind "$runner" /home/wine --ro-bind "$deps" /home/deps --bind "$work" /home/work \
    "${profile[@]}" "${archives[@]}" --ro-bind "$PWD/tools" /home/tools --ro-bind "$PWD/bin" /home/bin \
    --chdir /home/work --clearenv "${database[@]}" "${display[@]}" --setenv DISPLAY :75 --setenv LANG C.UTF-8 \
    --setenv PATH /home/deps/usr/bin:/home/wine/bin:/usr/bin:/usr/sbin:/bin \
    --setenv LD_LIBRARY_PATH /home/deps/usr/lib/x86_64-linux-gnu \
    --setenv HOME /home/work/home --setenv USER sandbox --setenv XDG_RUNTIME_DIR /home/work/run \
    --setenv WINEPREFIX /home/work/pfx --setenv WINEDEBUG -all \
    --setenv WINEDLLOVERRIDES 'mscoree,mshtml=;dxgi,d3d11=n,b' --setenv RETAIL_EMPTY "$RETAIL_EMPTY" --setenv RETAIL_TRACE 1 --setenv RETAIL_TRY_JOIN "${RETAIL_TRY_JOIN:-0}" \
    --setenv RETAIL_TERRAIN_ROOT /home/work/World --setenv RETAIL_FIELD_DEMO "${RETAIL_FIELD_DEMO:-0}" \
    --setenv PYTHONDONTWRITEBYTECODE 1 --setenv PYTHONPATH /home/tools/harness \
    bash /home/tools/probe/desktop.sh

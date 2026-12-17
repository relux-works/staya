#!/bin/sh
# Isolated Swift Testing and public-network acceptance run. No graphical tests.
set -eu
case "$#-${1:-}" in
    0-) example=0 ;;
    1---example) example=1 ;;
    *) echo "Usage: sh tools/check-identity.sh [--example]" >&2; exit 2 ;;
esac
umask 077
cd "$(dirname "$0")/.."
repo=$(pwd -P)
test -x .temp/network-env/bin/python3 || { echo 'Run sh network/setup.sh first.' >&2; exit 1; }
mkdir -p .temp
root=$(mktemp -d "$repo/.temp/identity.verify.XXXXXX")
root=$(cd "$root" && pwd -P)
mkdir -p "$root/work" "$root/home" "$root/cache" "$root/tmp" "$root/config"
echo "Evidence: $root"
# Copy only the source trees consumed by this run. Never copy a wallet or node.
cp -R network fixtures "$root/work/"
mkdir -p "$root/work/tools"
cp tools/check-opening.py "$root/work/tools/"
mkdir -p "$root/work/clients/apple" "$root/work/.temp"
cp -R clients/apple/Sources clients/apple/Tests clients/apple/Package.swift clients/apple/prepare.sh "$root/work/clients/apple/"
cp -R .temp/authority "$root/work/.temp/"
if [ -d clients/apple/.vendor ]; then
    mkdir -p "$root/work/clients/apple/.vendor"
    for f in clients/apple/.vendor/*.tar.gz; do
        if [ -f "$f" ]; then cp "$f" "$root/work/clients/apple/.vendor/"; fi
    done
fi
export HOME="$root/home" USERPROFILE="$root/home" TMPDIR="$root/tmp" TMP="$root/tmp" TEMP="$root/tmp"
export XDG_CONFIG_HOME="$root/config" XDG_CACHE_HOME="$root/cache" CFFIXED_USER_HOME="$root/home"
export XDG_STATE_HOME="$root/home/state" XDG_DATA_HOME="$root/home/data"
export GOCACHE="$root/cache/go" GOMODCACHE="$root/cache/mod" GOPATH="$root/home/go"
export CLANG_MODULE_CACHE_PATH="$root/cache/clang" SWIFTPM_MODULECACHE_OVERRIDE="$root/cache/modules"
unset GOTELEMETRYDIR PYTHONPATH PYTHONHOME PYTHONUSERBASE PYTHONSTARTUP SEALLINK_ROOT
unset PYTHONPYCACHEPREFIX VIRTUAL_ENV NODE_PATH NODE_OPTIONS SWIFTPM_CUSTOM_BIN_DIR
export STAYA_LAB_BASE=35760 STAYA_LAB_DIR="$root/state"
export STAYA_LAB_PYTHON="$repo/.temp/network-env/bin/python3"
export NAMECOIN_BIN="${NAMECOIN_BIN:-$repo/.temp/nc28/bin}"
lab() { "$STAYA_LAB_PYTHON" -I -B "$root/work/network/lab.py" "$@"; }
cd "$root/work/clients/apple"
sh prepare.sh
trap 'lab down' EXIT
lab up
if [ "$example" = 1 ]; then
    if ! swift test --scratch-path "$root/swift" --jobs 4 --no-parallel \
        -Xswiftc -DSTAYA_FIELD_EXAMPLE --filter publicFieldExample >"$root/swift.log" 2>&1; then
        tail -30 "$root/swift.log"
        exit 1
    fi
    grep 'Offline public record' "$root/swift.log"
    test -s "$root/StayaSample.json"
    echo "Sample: $root/StayaSample.json"
    exit 0
fi
export STAYA_FAMILY=1 STAYA_RECOVERY=1 STAYA_WALLET=1 STAYA_NETWORK=1 STAYA_SIGHTING=1 STAYA_WEBCRYPTO=1 STAYA_DIRECT=1
export STAYA_POSTING=1
export STAYA_CONTINUITY=1
export STAYA_MEMBERS=1
if ! swift test --scratch-path "$root/swift" --jobs 4 --no-parallel >"$root/swift.log" 2>&1; then
    tail -35 "$root/swift.log"
    exit 1
fi
grep -E 'Test .* (passed|skipped)|Test run with' "$root/swift.log"
if grep -q 'Test .* skipped' "$root/swift.log"; then
    echo "An integration test was skipped." >&2
    exit 1
fi
lab down
lab up
lab status
lab check

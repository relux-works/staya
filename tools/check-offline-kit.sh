#!/bin/bash
# Developer exercise for a locally built archive. Only a disposable HOME is used.
set -euo pipefail
umask 077
[ "$#" -eq 1 ] || { echo "Pass one locally built Staya Offline ZIP." >&2;exit 2; }
input="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")"
test -f "$input"
cd "$(dirname "$0")/.."
repo=$(pwd -P)
mkdir -p .temp
fixture=$(mktemp -d "$repo/.temp/offline-verify.XXXXXX")
fixture=$(cd "$fixture" && pwd -P)
echo "Offline evidence $fixture"
mkdir -p "$fixture"/{work,cache,config,tmp} "$fixture/Temporary Home"
export HOME="$fixture/Temporary Home" USERPROFILE="$fixture/Temporary Home" CFFIXED_USER_HOME="$fixture/Temporary Home"
export TMPDIR="$fixture/tmp" TMP="$fixture/tmp" TEMP="$fixture/tmp"
export XDG_CONFIG_HOME="$fixture/config" XDG_CACHE_HOME="$fixture/cache" XDG_DATA_HOME="$HOME/data" XDG_STATE_HOME="$HOME/state"
export GOCACHE="$fixture/cache/go" GOMODCACHE="$fixture/cache/gomod" GOPATH="$HOME/go"
export SWIFTPM_MODULECACHE_OVERRIDE="$fixture/cache/swift" CLANG_MODULE_CACHE_PATH="$fixture/cache/clang"
unset GOTELEMETRYDIR NODE_PATH NODE_OPTIONS VIRTUAL_ENV PYTHONHOME PYTHONPATH PYTHONPYCACHEPREFIX
unset STAYA_LAB_DIR NAMECOIN_BIN SEALLINK_ROOT STAYA_RECOVERY STAYA_DIRECT STAYA_CONTINUITY
export STAYA_LAB_BASE=36760 PIP_NO_INDEX=1 PIP_DISABLE_PIP_VERSION_CHECK=1
cd "$fixture/work"
python3.13 -I -B - <<'PY'
# Fail before starting the lab if a personal offline kit is already running.
import socket
sockets=[]
for n in (0,1,2,3,10,11,12,13):
    s=socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR,1)
    s.bind(("127.0.0.1",36760+n))
    sockets.append(s)
PY
ditto -x -k "$input" "Extracted kit"
kit="$PWD/Extracted kit/Staya Offline Lab"
cd "$kit"
./Verify\ kit.command
# A modified input must be detected before any runtime or personal state is created.
cp Resources/fixtures/streams.json "$fixture/streams.json"
printf '\n' >>Resources/fixtures/streams.json
if ./Start\ Staya.command --services-only >"$fixture/control.log" 2>&1;then
    ./Stop\ Staya.command
    echo "Unexpected acceptance of changed bytes." >&2
    exit 1
fi
grep -F "Package integrity check failed for Resources/fixtures/streams.json" "$fixture/control.log"
cp "$fixture/streams.json" Resources/fixtures/streams.json
support="$HOME/Library/Application Support/works.relux.staya.lab.offline"
test ! -e "$support/regtest"
test "$(plutil -extract CFBundleIdentifier raw 'Staya Offline.app/Contents/Info.plist')" = "works.relux.staya.lab.offline"
trap 'cd "$kit" && ./Stop\ Staya.command' EXIT
./Start\ Staya.command --services-only >"$fixture/start.log" 2>&1 || { tail -22 "$fixture/start.log";exit 1; }
./Status\ Staya.command
runtime="$support/runtime/$(cat Resources/TREE)"
test -f "$runtime/.installed"
test -f "$support/regtest/pids.json"
test ! -e "$HOME/Library/Application Support/works.relux.staya.lab/wallets"
# Separate SwiftPM client, compiled from the same release inputs using cached
# C sources. Exercise the extracted network exclusively over loopback.
mkdir -p "$fixture/work/apple/.vendor"
cp -R "$repo/clients/apple/Sources" "$repo/clients/apple/Tests" "$repo/clients/apple/Package.swift" "$repo/clients/apple/prepare.sh" "$fixture/work/apple/"
for archive in secp256k1-0.6.0.tar.gz mldsa-native-2.1.0.tar.gz;do
    cp "${STAYA_C_SOURCES:-$repo/clients/apple/.vendor}/$archive" "$fixture/work/apple/.vendor/"
done
cd "$fixture/work/apple"
sh prepare.sh
export STAYA_WALLET=1 STAYA_NETWORK=1 STAYA_POSTING=1 STAYA_MEMBERS=1
if ! swift test --scratch-path "$fixture/swift" --jobs 4 --no-parallel \
    --filter 'isolatedPackagePaths|registerHousehold|localRoundTrip|holderSignedPosts|bilateralMembership' >"$fixture/swift.log" 2>&1;then
    tail -25 "$fixture/swift.log";exit 1
fi
for testname in isolatedPackagePaths registerHousehold localRoundTrip holderSignedPosts bilateralMembership;do
    grep -F "Test $testname() passed" "$fixture/swift.log"
done
cd "$kit"
./Archive\ public\ posts.command > "$fixture/archives.log"
grep -F '"code":"COMPLETE"' "$fixture/archives.log" |wc -l |grep -E '^[[:space:]]*4$'
./Stop\ Staya.command
./Start\ Staya.command --services-only
./Status\ Staya.command
export STAYA_LAB_DIR="$support/regtest"
cd "$runtime"
sh network/staya pause ge
sh network/staya rebuild ge --via am
sh network/staya resume ge
cd "$kit"
./Stop\ Staya.command
trap - EXIT
test ! -e "$support/regtest/pids.json"
./Verify\ kit.command
echo "Offline verification complete."

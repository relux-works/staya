#!/bin/sh
# Developer-only bootstrap. Keep all dependencies and local state out of the Git tree.
set -eu
umask 077
cd "$(dirname "$0")/.."
mkdir -p .temp
if [ -n "${STAYA_OFFLINE_WHEELS:-}" ]; then
    test -d "$STAYA_OFFLINE_WHEELS" && test -n "${STAYA_PROOF_INPUT:-}" && test -d "$STAYA_PROOF_INPUT" || {
        echo "Missing offline dependencies." >&2; exit 1;
    }
    export PIP_CONFIG_FILE=/dev/null
fi
python3.13 -I -m venv .temp/network-env
source_root=$(.temp/network-env/bin/python3 -I -B network/proof_source.py --install)
set --
if [ -n "${STAYA_OFFLINE_WHEELS:-}" ]; then
    set -- --no-index --find-links "$STAYA_OFFLINE_WHEELS"
fi
.temp/network-env/bin/python3 -I -m pip --disable-pip-version-check install \
    --require-hashes --only-binary=:all: "$@" -r network/requirements.txt -r "$source_root/tools/requirements-ci.txt"

if [ -n "${NAMECOIN_BIN:-}" ]; then
    test -x "$NAMECOIN_BIN/namecoind" && test -x "$NAMECOIN_BIN/namecoin-cli"
    "$NAMECOIN_BIN/namecoind" -version | grep 'version v28.0.0'
    exit 0
fi
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)
        platform=arm64-apple-darwin
        expected=73fc7596a344d50dd0cea6d6d6eaa097de5926c74a93b3964ae9d5614e3e47a0 ;;
    Linux-x86_64)
        platform=x86_64-linux-gnu
        expected=6f12031926f0999b8507e073648cc2b4488d452531301a2244a562a92f2f7860 ;;
    *) echo "Supported lab hosts are Apple Silicon and Linux x86_64." >&2; exit 2 ;;
esac
name="namecoin-28.0-$platform.tar.gz"
if [ ! -e ".temp/$name" ]; then
    if [ -n "${STAYA_OFFLINE_WHEELS:-}" ]; then
        echo "Missing offline Namecoin archive." >&2
        exit 1
    fi
    curl -fLsS --retry 2 "https://www.namecoin.org/files/namecoin-core/namecoin-core-28.0/$name" -o ".temp/$name.part"
    mv ".temp/$name.part" ".temp/$name"
fi
echo "$expected  .temp/$name" | shasum -a 256 -c -
mkdir -p .temp/nc28
tar -xzf ".temp/$name" -C .temp/nc28 --strip-components=1 namecoin-28.0/bin/namecoind namecoin-28.0/bin/namecoin-cli
if [ "$platform" = arm64-apple-darwin ]; then
    for exe in .temp/nc28/bin/namecoind .temp/nc28/bin/namecoin-cli; do
        codesign -s - --force "$exe"
        codesign --verify --strict "$exe"
    done
fi
.temp/nc28/bin/namecoind -version | grep 'version v28.0.0'

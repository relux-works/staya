#!/bin/sh
# The optional native library stays outside the standard operator install.
set -eu
cd "$(dirname "$0")/.."
test -x .temp/network-env/bin/python3 || { echo 'Run sh network/setup.sh first.' >&2; exit 1; }
set --
if [ -n "${STAYA_OFFLINE_WHEELS:-}" ]; then
    set -- --no-index --find-links "$STAYA_OFFLINE_WHEELS"
fi
.temp/network-env/bin/python3 -I -m pip --disable-pip-version-check install \
    --require-hashes --only-binary=:all: "$@" -r network/requirements-swarm.txt
.temp/network-env/bin/python3 -I -c 'import libtorrent as lt; print(lt.__version__)'

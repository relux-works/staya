#!/bin/sh
# Only source code pinned by digest enters the local C build.
set -eu
cd "$(dirname "$0")"
mkdir -p .vendor
tarball=.vendor/secp256k1-0.6.0.tar.gz
if [ ! -e "$tarball" ]; then
    curl --fail --location --retry 2 --output "$tarball.part" https://codeload.github.com/bitcoin-core/secp256k1/tar.gz/refs/tags/v0.6.0
    mv "$tarball.part" "$tarball"
fi
echo "785bb98e7d6705c51c8dfa8ac3af6aa2ccfa3774714d51c0b9e28fac1146e9f1  $tarball" | shasum -a 256 -c -
tar -xzf "$tarball" -C .vendor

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
ml=.vendor/mldsa-native-2.1.0.tar.gz
if [ ! -e "$ml" ]; then
    curl --fail --location --retry 2 --output "$ml.part" https://codeload.github.com/pq-code-package/mldsa-native/tar.gz/refs/tags/v2.1.0
    mv "$ml.part" "$ml"
fi
echo "6983c47f9df878dc327d09bf512ccbf092b8077f8dcde8c7c4c43935f5220a5f  $ml" | shasum -a 256 -c -
tar -xzf "$ml" -C .vendor mldsa-native-2.1.0/mldsa mldsa-native-2.1.0/LICENSE

#!/bin/bash
# Prepare a clean source-tree export for an Apple Silicon host with Python 3.13.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
repo=$(pwd -P)
test "$(uname -sm)" = "Darwin arm64" || { echo 'Build on an Apple Silicon Mac.' >&2; exit 1; }
case "${1:-}" in
    "") test -z "$(git status --porcelain)" || { echo 'Build from a clean checkout.' >&2; exit 1; }
        tree=$(git rev-parse 'HEAD^{tree}') ;;
    --staged) tree=$(git write-tree) ;;
    *) echo 'Usage: bash tools/build-offline-kit.sh [--staged]' >&2; exit 2 ;;
esac
archive=namecoin-28.0-arm64-apple-darwin.tar.gz
test -f "$repo/.temp/$archive" || { echo 'Run sh network/setup.sh first.' >&2; exit 1; }
mkdir -p .temp build
scratch=$(mktemp -d "$repo/.temp/kit-build.XXXXXX")
scratch=$(cd "$scratch" && pwd -P)
echo "Build workspace $scratch"
mkdir -p "$scratch"/{home,work,tmp,cache,config,data}
export HOME="$scratch/home" USERPROFILE="$scratch/home" CFFIXED_USER_HOME="$scratch/home"
export TMPDIR="$scratch/tmp" TMP="$scratch/tmp" TEMP="$scratch/tmp"
export XDG_CONFIG_HOME="$scratch/config" XDG_CACHE_HOME="$scratch/cache" XDG_DATA_HOME="$scratch/data" XDG_STATE_HOME="$scratch/data"
export GOCACHE="$scratch/cache/go" GOMODCACHE="$scratch/cache/gomod" GOPATH="$scratch/home/go"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch/cache/swift" CLANG_MODULE_CACHE_PATH="$scratch/cache/clang"
export PIP_CONFIG_FILE=/dev/null PIP_CACHE_DIR="$scratch/cache/pip"
unset GOTELEMETRYDIR NODE_PATH NODE_OPTIONS VIRTUAL_ENV PYTHONHOME PYTHONPATH PYTHONSTARTUP PYTHONPYCACHEPREFIX PYTHONUSERBASE
unset PIP_TARGET PIP_PREFIX PIP_USER PIP_INDEX_URL PIP_EXTRA_INDEX_URL PIP_FIND_LINKS PIP_TRUSTED_HOST
unset STAYA_LAB_DIR STAYA_LAB_BASE NAMECOIN_BIN SEALLINK_ROOT
git archive "$tree" network fixtures clients/apple tools/offline docs README.md | tar -xf - -C "$scratch/work"
cd "$scratch/work"
kit="$scratch/Staya Offline Lab"
inputs="$kit/Resources"
mkdir -p "$inputs/wheels" "$kit/Guides" clients/apple/.vendor
printf '%s\n' "$tree" >"$inputs/TREE"
for file in secp256k1-0.6.0.tar.gz mldsa-native-2.1.0.tar.gz; do
    source="${STAYA_C_SOURCES:-$repo/clients/apple/.vendor}/$file"
    if [ -f "$source" ]; then cp "$source" clients/apple/.vendor/; fi
done
(cd clients/apple && sh build-mac.sh)
app="$kit/Staya Offline.app"
ditto build/StayaLab.app "$app"
plutil -replace CFBundleIdentifier -string works.relux.staya.lab.offline "$app/Contents/Info.plist"
plutil -replace CFBundleName -string 'Staya Offline' "$app/Contents/Info.plist"
plutil -replace CFBundleDisplayName -string 'Staya Offline' "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if LC_ALL=C grep -a -q '/Users/' "$app/Contents/MacOS/Staya"; then
    echo 'Unexpected user path in release binary.' >&2
    exit 1
fi
cp "$repo/.temp/$archive" "$inputs/"
echo "73fc7596a344d50dd0cea6d6d6eaa097de5926c74a93b3964ae9d5614e3e47a0  $inputs/$archive" | shasum -a 256 -c -
license="$inputs/Namecoin-COPYING.txt"
if [ -n "${STAYA_NC_COPYING:-}" ]; then
    cp "$STAYA_NC_COPYING" "$license"
else
    curl --fail -LsS --retry 2 https://raw.githubusercontent.com/namecoin/namecoin-core/nc28.0/COPYING -o "$license"
fi
echo "779d9beab4eef2340bb1e86e91f8f55dea9b0985a2d03fbcbb52bd713e091e1b  $license" | shasum -a 256 -c -
python3.13 -I -m venv .temp/packaging
py=.temp/packaging/bin/python3
pin=$("$py" -I -c 'import json;print(json.load(open("network/authority.lock.json"))["revision"])')
if [ -d "$repo/.temp/authority/$pin" ]; then export STAYA_PROOF_INPUT="$repo/.temp/authority/$pin"; fi
authority=$("$py" -I -B network/proof_source.py --install)
cp -R "$authority" "$inputs/authority"
if [ -n "${STAYA_LOCAL_WHEELS:-}" ]; then
    set -- --no-index --find-links "$STAYA_LOCAL_WHEELS"
else
    set --
fi
"$py" -I -m pip --disable-pip-version-check download --dest "$inputs/wheels" --require-hashes \
    --only-binary=:all: "$@" -r network/requirements.txt -r "$authority/tools/requirements-ci.txt"
# Pin the optional provider for its target Mac. The base installation still
# runs on macOS 14 and never imports libtorrent unless explicitly requested.
"$py" -I -m pip --disable-pip-version-check download --dest "$inputs/wheels" --require-hashes \
    --platform macosx_15_0_arm64 --python-version 3.13 --abi cp313 --implementation cp \
    --no-deps --only-binary=:all: "$@" -r network/requirements-swarm.txt
include_notice() {
    local path="$inputs/$1"
    if [ -n "${STAYA_SWARM_NOTICES:-}" ]; then
        cp "$STAYA_SWARM_NOTICES/$1" "$path"
    else
        curl --proto '=https' --fail -LsS --retry 2 "$2" -o "$path"
    fi
    echo "$3  $path" | shasum -a 256 -c -
}
include_notice libtorrent-2.0.15-LICENSE.txt https://raw.githubusercontent.com/arvidn/libtorrent/v2.0.15/LICENSE \
    34c359bb2297512ec3de21952ac668f1d981514fd63361ffdcca85294127ef6b
include_notice Boost-LICENSE_1_0.txt https://www.boost.org/LICENSE_1_0.txt \
    c9bff75738922193e67fa726fa225535870d2aa1059f91452c411736284ad566
include_notice OpenSSL-3.6.4-LICENSE.txt https://raw.githubusercontent.com/openssl/openssl/openssl-3.6.4/LICENSE.txt \
    7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a
cp -R network fixtures "$inputs/"
cp tools/offline/manage.py "$inputs/"
cp tools/offline/README.md "$kit/README.md"
cp docs/{identity-lab,archive-lab,publishing,circles,regtest,regtest-reader,distribution}.md "$kit/Guides/"
cp clients/apple/README.md "$kit/Guides/apple.md"
for pair in "Start Staya:start" "Status Staya:status" "Stop Staya:stop" "Archive public posts:archive" "Test WebSeed and BitTorrent:swarm" "Verify kit:verify"; do
    dest="$kit/${pair%:*}.command"
    cat > "$dest" <<'PRELUDE'
#!/bin/sh
set -eu
export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
command -v python3.13 >/dev/null || { echo 'Python 3.13 for Apple Silicon is required.' >&2; exit 1; }
dir=$(cd "$(dirname "$0")" && pwd -P)
PRELUDE
    printf 'exec python3.13 -I -B "$dir/Resources/manage.py" %s "$@"\n' "${pair#*:}" >> "$dest"
    chmod 700 "$dest"
    /bin/sh -n "$dest"
done
cd "$kit"
python3.13 -I -B - <<'PY'
from pathlib import Path
import hashlib
import re
for guide in Path("Guides").glob("*.md"):
    content = guide.read_text()
    content = content.replace("](../tools/offline/README.md)","](../README.md)")
    content = content.replace("](../clients/apple/README.md)","](apple.md)").replace("](../../docs/","](")
    content = content.replace("](../network/","](../Resources/network/").replace("](../fixtures/","](../Resources/fixtures/")
    guide.write_text(content)
    for link in re.findall(r'\]\(([^)]+)\)',content):
        if not link.startswith(("http://","https://","#")) and not (guide.parent / link.split("#")[0]).is_file():
            raise SystemExit(f"Missing local reference in {guide}: {link}")
forbidden={".temp",".git","__pycache__","wallets","regtest","node",".env",".DS_Store"}
extensions={".staya",".sqlite",".log",".pyc",".key",".pem",".cookie",".wallet",".dat"}
files=[]
for path in sorted(Path.cwd().rglob("*")):
    name=path.relative_to(Path.cwd())
    if path.is_symlink() or forbidden.intersection(name.parts) or name.suffix in extensions:
        raise SystemExit(f"Disallowed kit entry {name}")
    if path.is_file():
        files.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {name}\n")
Path("SHA256SUMS").write_text("".join(files))
PY
./Verify\ kit.command
out="$repo/build/Staya-Offline-$tree.zip"
ditto -c -k --norsrc --keepParent "$kit" "$out"
unzip -tq "$out"
(cd "$repo/build" && shasum -a 256 "$(basename "$out")") | tee "$out.sha256"
echo "Ready at $out"

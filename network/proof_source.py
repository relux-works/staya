"""Fetch only the reviewed public reference files, with per-file SHA-256 checks."""

import argparse
import concurrent.futures
import hashlib
import json
import os
from pathlib import Path
import tempfile
import time
from urllib.request import urlopen

ROOT = Path(__file__).resolve().parent
LOCK = json.loads((ROOT / "authority.lock.json").read_bytes())
REVISION = LOCK["revision"]
SOURCE = ROOT.parent / ".temp" / "authority" / REVISION


def digest(blob):
    return hashlib.sha256(blob).hexdigest()


def prepare():
    local = os.environ.get("STAYA_PROOF_INPUT")

    def install(item):
        relative, expected = item
        dst = SOURCE / relative
        if dst.is_file() and digest(dst.read_bytes()) == expected:
            return
        if local:
            data = (Path(local) / relative).read_bytes()
        else:
            url = f"https://raw.githubusercontent.com/{LOCK['repository']}/{REVISION}/{relative}"
            for attempt in range(3):
                try:
                    with urlopen(url, timeout=30) as res:
                        data = res.read(8 * 1024 * 1024)
                    break
                except OSError:
                    if attempt == 2:
                        raise
                    time.sleep(1 + attempt)
        if digest(data) != expected:
            raise ValueError("SealLink file digest mismatch: " + relative)
        dst.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(dir=dst.parent, delete=False) as f:
            f.write(data)
        os.replace(f.name, dst)

    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as jobs:
        list(jobs.map(install, LOCK["files"].items()))


def verify():
    for name, expected in LOCK["files"].items():
        if digest((SOURCE / name).read_bytes()) != expected:
            raise RuntimeError("Unexpected SealLink reference input: " + name)
    return SOURCE


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--install", action="store_true")
    args = parser.parse_args()
    if args.install:
        prepare()
    print(verify())

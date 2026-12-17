"""Manage the relocatable Apple Silicon kit. This file ships at Resources/manage.py."""

import fcntl
import hashlib
import os
import platform
from pathlib import Path
import shutil
import subprocess
import sys

BUNDLE = Path(__file__).resolve().parent.parent
INPUTS = BUNDLE / "Resources"
BASE = Path.home().resolve() / "Library" / "Application Support" / "works.relux.staya.lab.offline"
NC = "namecoin-28.0-arm64-apple-darwin.tar.gz"
APP = BUNDLE / "Staya Offline.app"


def verify():
    """Check the packaged bytes before selecting or installing a runtime."""
    records = {}
    for line in (BUNDLE / "SHA256SUMS").read_text().splitlines():
        expected, relative = line.split("  ", 1)
        path = BUNDLE / relative
        if path.resolve() != path or not path.is_relative_to(BUNDLE) or relative in records:
            raise ValueError("Unexpected package path")
        if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            raise ValueError("Package integrity check failed for " + relative)
        records[relative] = expected
    actual = set()
    for path in BUNDLE.rglob("*"):
        if path.is_symlink():
            raise ValueError("Unexpected link in package")
        if path.is_file() and path.name not in (".DS_Store", "SHA256SUMS"):
            actual.add(path.relative_to(BUNDLE).as_posix())
    if not records or set(records) != actual:
        raise ValueError("Unexpected or unlisted package files")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(APP)], check=True)
    revision = (INPUTS / "TREE").read_text().strip()
    if len(revision) != 40 or any(ch not in "0123456789abcdef" for ch in revision):
        raise ValueError("Invalid release identifier")
    print(f"Verified {len(records)} packaged files for {revision}.", flush=True)
    return revision, records


def isolated_environment():
    host = BASE / "host"
    for item in ("home", "tmp", "cache", "config", "data"):
        (host / item).mkdir(mode=0o700, parents=True, exist_ok=True)
    return {
        "PATH": str(Path(sys.executable).parent) + ":/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin",
        "HOME": str(host / "home"),
        "USERPROFILE": str(host / "home"),
        "TMPDIR": str(host / "tmp"),
        "TMP": str(host / "tmp"),
        "TEMP": str(host / "tmp"),
        "XDG_CACHE_HOME": str(host / "cache"),
        "XDG_CONFIG_HOME": str(host / "config"),
        "XDG_DATA_HOME": str(host / "data"),
        "XDG_STATE_HOME": str(host / "data"),
        "PIP_CONFIG_FILE": "/dev/null",
        "PIP_NO_INDEX": "1",
        "PIP_DISABLE_PIP_VERSION_CHECK": "1",
        "STAYA_OFFLINE_WHEELS": str(INPUTS / "wheels"),
        "STAYA_PROOF_INPUT": str(INPUTS / "authority"),
        "STAYA_LAB_DIR": str(BASE / "regtest"),
        "STAYA_LAB_BASE": "36760",
        "LC_ALL": "en_US.UTF-8",
    }


def prepare(runtime, records, env):
    marker = runtime / ".installed"
    if not marker.exists():
        temp = runtime / ".temp"
        temp.mkdir(mode=0o700, parents=True, exist_ok=True)
        for relative in records:
            if relative.startswith(("Resources/network/", "Resources/fixtures/")):
                dst = runtime / relative.removeprefix("Resources/")
                dst.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                shutil.copyfile(BUNDLE / relative, dst)
        shutil.copyfile(INPUTS / NC, temp / NC)
        subprocess.run(["/bin/sh", "network/setup.sh"], cwd=runtime, env=env, check=True)
        (temp / NC).unlink()
        marker.write_text("1\n")
    # A repeat launch never replaces an edited or incomplete installed file.
    for relative, expected in records.items():
        if relative.startswith(("Resources/network/", "Resources/fixtures/")):
            file = runtime / relative.removeprefix("Resources/")
            if (
                not file.is_file()
                or file.is_symlink()
                or hashlib.sha256(file.read_bytes()).hexdigest() != expected
            ):
                raise ValueError(
                    "Installed code differs from this kit. Keep the wallet and chain directories intact."
                )
    subprocess.run(
        [".temp/network-env/bin/python3", "-I", "-B", "network/proof_source.py"],
        cwd=runtime,
        env=env,
        check=True,
    )


def main():
    if sys.version_info[:2] != (3, 13) or platform.system() != "Darwin" or platform.machine() != "arm64":
        raise SystemExit("Use an Apple Silicon Mac with native Python 3.13.")
    os.umask(0o077)
    action = sys.argv[1:]
    if action not in (
        ["start"],
        ["start", "--services-only"],
        ["status"],
        ["stop"],
        ["archive"],
        ["swarm"],
        ["verify"],
    ):
        raise SystemExit("Choose start, status, stop, archive, swarm or verify.")
    if action == ["swarm"] and int(platform.mac_ver()[0].split(".")[0]) < 15:
        raise SystemExit("The optional BitTorrent wheel requires macOS 15 or later.")
    revision, records = verify()
    if action == ["verify"]:
        return
    BASE.mkdir(mode=0o700, parents=True, exist_ok=True)
    runtime = BASE / "runtime" / revision
    env = isolated_environment()
    with (BASE / ".install.lock").open("a") as held:
        fcntl.flock(held, fcntl.LOCK_EX)
        active = BASE / "active"
        running = (BASE / "regtest" / "pids.json").exists()
        if running and (not active.is_file() or active.read_text().strip() != revision):
            raise SystemExit(
                "Another version owns the offline lab. Stop it with its original launcher first."
            )
        if action[0] != "start" and not (runtime / ".installed").exists():
            raise SystemExit("Start this kit once before using the service controls.")
        prepare(runtime, records, env)

        def lab(*args):
            subprocess.run(["/bin/sh", "network/staya", *args], cwd=runtime, env=env, check=True)

        if action[0] == "start":
            active.write_text(revision + "\n")
            lab("up")
            if action == ["start"]:
                subprocess.run(["/usr/bin/open", str(APP)], check=True)
        elif action == ["stop"]:
            lab("down")
        elif action == ["swarm"]:
            lab("status")
            subprocess.run(["/bin/sh", "network/setup-swarm.sh"], cwd=runtime, env=env, check=True)
            for publisher, reader in (("ge", "am"), ("am", "ge")):
                lab("swarm", publisher, "--via", reader)
        elif action == ["archive"]:
            for publisher, reader in (("ge", "am"), ("am", "ge")):
                lab("anchor", publisher)
                lab("replicate", publisher)
                lab("rebuild", publisher, "--via", reader)
        else:
            lab("status")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        raise SystemExit(str(err)) from None

"""Lifecycle of a six-process, loopback-only Staya lab."""

import argparse
import asyncio
import fcntl
import json
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
import time
from urllib.parse import urlencode, urlsplit
from http.client import HTTPConnection

sys.path.insert(0, str(Path(__file__).resolve().parent))
from chain import BIN, STATE, bootstrap, daemon, observe, wait_for
from protocol import BASE, HOST, SITES, assignment, endpoint, scope

ROOT = Path(__file__).resolve().parent


def get(site, path, expected=200):
    c = HTTPConnection(HOST, urlsplit(endpoint(site, "http")).port, timeout=10)
    try:
        c.request("GET", "/staya/v1/" + path)
        result = c.getresponse()
        if result.status != expected or result.getheader("X-Staya-Lab") != "synthetic":
            raise RuntimeError(f"{site} {path.split('?')[0]} returned {result.status}, expected {expected}")
        return json.loads(result.read())
    finally:
        c.close()


def page(site, expected=200, **params):
    a = assignment(site)
    query = {"revision": a["revision"], "policy_sha256": a["policy_sha256"], "audience": "public"}
    query.update(params)
    return get(site, "streams/" + scope(site) + "?" + urlencode(query), expected)


def active():
    with (STATE / "supervisor.lock").open("a") as guard:
        try:
            fcntl.flock(guard, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return True
    return False


def ready():
    if not active():
        return False
    return [(site, get(site, "lab")["observation"]["height"], len(page(site)["items"])) for site in SITES]


def stop_child(process):
    if process.poll() is None:
        process.terminate()
    process.wait(timeout=30)


def run():
    lock = (STATE / "supervisor.lock").open("a")
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    children = {}
    stopping = False

    def shutdown(*_):
        nonlocal stopping
        stopping = True

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    pid_file = STATE / "pids.json"

    def record():
        pid_file.write_text(
            json.dumps({"supervisor": os.getpid(), **{k: v.pid for k, v in children.items()}})
        )

    def start(site, role):
        tag = site + "-" + role
        cmd = (
            daemon(site)
            if role == "node"
            else [sys.executable, "-I", "-B", str(ROOT / "lab.py"), "worker", site, role]
        )
        with (STATE / (tag + ".log")).open("ab") as log:
            children[tag] = subprocess.Popen(cmd, stdout=log, stderr=log, stdin=subprocess.DEVNULL)
        record()

    try:
        for site in SITES:
            (STATE / (site + ".paused")).unlink(missing_ok=True)
        (STATE / "stop").unlink(missing_ok=True)
        for base in (BASE, BASE + 10):
            for port in range(base, base + 4):
                with socket.socket() as sock:
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    sock.bind((HOST, port))
        if not all((BIN / f).is_file() for f in ("namecoind", "namecoin-cli")):
            raise RuntimeError("Set NAMECOIN_BIN to the directory containing both nc28.0 binaries")
        for site in SITES:
            start(site, "node")
        bootstrap()
        while not stopping and not (STATE / "stop").exists():
            for tag, proc in list(children.items()):
                if proc.poll() is not None:
                    print(tag, "exited, pausing this site. Inspect", STATE / (tag + ".log"), flush=True)
                    (STATE / (tag.split("-")[0] + ".paused")).touch()
                    del children[tag]
                    record()
            for site in SITES:
                paused = (STATE / (site + ".paused")).exists()
                for role in ("relay", "http"):
                    tag = site + "-" + role
                    if paused and tag in children:
                        stop_child(children.pop(tag))
                        record()
                    elif not paused and tag not in children:
                        start(site, role)
            time.sleep(0.2)
    finally:
        for proc in reversed(list(children.values())):
            stop_child(proc)
        pid_file.unlink(missing_ok=True)
        lock.close()


def up():
    if not active():
        with (STATE / "supervisor.log").open("ab") as log:
            proc = subprocess.Popen(
                [sys.executable, "-I", "-B", str(ROOT / "lab.py"), "run"],
                stdout=log,
                stderr=log,
                stdin=subprocess.DEVNULL,
                start_new_session=True,
            )
        print("Supervisor", proc.pid, flush=True)
        wait_for(lambda: active() or proc.poll() is not None, 8)
        if not active():
            raise RuntimeError("Startup failed. See " + str(STATE / "supervisor.log"))
    for k in SITES:
        (STATE / (k + ".paused")).unlink(missing_ok=True)

    def started():
        if not active():
            raise SystemExit("Stopped during startup. See " + str(STATE / "supervisor.log"))
        return ready()

    print("Ready", wait_for(started, 150), flush=True)


def down():
    if active():
        (STATE / "stop").touch()
        wait_for(lambda: not active(), 90)
    print("Lab stopped")


def pause(site):
    if not active():
        raise RuntimeError("Lab not running")
    (STATE / (site + ".paused")).touch()
    wait_for(lambda: site + "-http" not in json.loads((STATE / "pids.json").read_text()))
    print(site, "HTTP and relay paused")


def resume(site):
    if not active():
        raise RuntimeError("Lab not running")
    if not rpc_ready(site):
        raise RuntimeError("Node offline. Restart this lab with down followed by up.")
    (STATE / (site + ".paused")).unlink(missing_ok=True)
    wait_for(lambda: page(site))
    print(site, "resumed")


def rpc_ready(site):
    try:
        return observe(site)[0]["height"] > 0
    except (OSError, RuntimeError, ValueError, subprocess.TimeoutExpired):
        return False


def main():
    os.umask(0o077)
    STATE.mkdir(parents=True, exist_ok=True, mode=0o700)
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument(
        "action",
        choices=[
            "run",
            "up",
            "down",
            "status",
            "pause",
            "resume",
            "worker",
            "check",
            "anchor",
            "replicate",
            "rebuild",
        ],
    )
    p.add_argument("site", choices=list(SITES), nargs="?")
    p.add_argument("role", choices=["relay", "http"], nargs="?")
    p.add_argument("--via", choices=list(SITES))
    opts = p.parse_args()
    if opts.action in ("pause", "resume", "worker", "replicate", "rebuild") and not opts.site:
        p.error("site required")
    if opts.via and opts.action != "rebuild":
        p.error("--via applies to rebuild only")
    if opts.action == "worker":
        if opts.role == "relay":
            import relay

            asyncio.run(relay.run(opts.site))
        elif opts.role == "http":
            import operator_api

            operator_api.run(opts.site)
        else:
            p.error("role required")
    elif opts.action in ("up", "run", "down"):
        {"up": up, "run": run, "down": down}[opts.action]()
    elif opts.action in ("pause", "resume"):
        {"pause": pause, "resume": resume}[opts.action](opts.site)
    elif opts.action == "status":
        if not active():
            raise SystemExit("Lab stopped")
        for site in SITES:
            if (STATE / (site + ".paused")).exists():
                print(site, "paused")
            else:
                print(
                    site,
                    endpoint(site, "http"),
                    endpoint(site, "ws"),
                    get(site, "lab")["observation"],
                    len(page(site)["items"]),
                    "first-page notes",
                )
    elif opts.action == "check":
        from exercise import check

        check()
    elif opts.action == "anchor":
        from archive import anchor

        anchor(opts.site or "ge")
    elif opts.action in ("replicate", "rebuild"):
        from recovery import run as archive_command

        archive_command(opts.action, opts.site, opts.via)


if __name__ == "__main__":
    main()

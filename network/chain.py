"""Namecoin regtest only. Never use the user's wallet directory or RPC settings."""

import json
import os
import subprocess
import time
from pathlib import Path

from protocol import BASE, GENESIS, HOST, encode, index, name, pin

ROOT = Path(__file__).resolve().parent
STATE = Path(os.environ.get("STAYA_LAB_DIR", ROOT.parent / ".temp" / "regtest")).resolve()
BIN = Path(os.environ.get("NAMECOIN_BIN", ROOT.parent / ".temp" / "nc28" / "bin")).resolve()


def directory(site):
    return STATE / site / "node"


def rpc_port(site):
    return BASE + index(site) * 10 + 2


def p2p_port(site):
    return rpc_port(site) + 1


def daemon(site):
    path = directory(site)
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    return [
        str(BIN / "namecoind"),
        "-regtest",
        f"-datadir={path}",
        "-server=1",
        f"-rpcbind={HOST}",
        f"-rpcallowip={HOST}",
        f"-rpcport={rpc_port(site)}",
        f"-port={p2p_port(site)}",
        f"-bind={HOST}:{p2p_port(site)}",
        "-listen=1",
        "-listenonion=0",
        "-onion=0",
        "-onlynet=ipv4",
        "-connect=0",
        "-dnsseed=0",
        "-fixedseeds=0",
        "-discover=0",
        "-txindex=1",
        "-namehistory=1",
        "-acceptnonstdtxn=0",
        "-printtoconsole=0",
        "-par=2",
        "-fallbackfee=0.01",
        *([] if site == "ge" else ["-disablewallet=1"]),
    ]


def rpc(site, method, *args):
    cmd = [
        str(BIN / "namecoin-cli"),
        "-regtest",
        f"-datadir={directory(site)}",
        f"-rpcconnect={HOST}",
        f"-rpcport={rpc_port(site)}",
        method,
        *map(str, args),
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, timeout=12)
    if proc.returncode:
        raise RuntimeError(f"{site} {method}: {proc.stderr.strip()[:240]}")
    value = proc.stdout.strip()
    if value.startswith(("{", "[")):
        return json.loads(value)
    return value


def wait_for(check, timeout=45):
    until = time.monotonic() + timeout
    last = "condition not reached"
    while time.monotonic() < until:
        try:
            value = check()
            if value:
                return value
        except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as exc:
            last = str(exc)
        time.sleep(0.2)
    raise RuntimeError("timeout: " + last)


def mine(count):
    if rpc("ge", "getblockhash", 0) != GENESIS:
        raise RuntimeError("regtest genesis required")
    block = rpc("ge", "generatetoaddress", count, rpc("ge", "getnewaddress"))[-1]
    wait_for(lambda: rpc("am", "getbestblockhash") == block)
    return block


def observe(site):
    tip = rpc(site, "getblockchaininfo")
    if tip["chain"] != "regtest" or rpc(site, "getblockhash", 0) != GENESIS:
        raise RuntimeError("wrong chain")
    names = {}
    for k in (site, "writer"):
        x = rpc(site, "name_show", name(k))
        if x.get("expired") or x["value"] != encode(pin(k)).decode():
            raise RuntimeError("missing or mismatched lab binding")
        names[k] = {f: x[f] for f in ("name", "txid", "vout", "height", "expires_in")}
    if rpc(site, "getbestblockhash") != tip["bestblockhash"]:
        raise RuntimeError("view changed")
    now = int(time.time())
    return {
        "height": tip["blocks"],
        "block_hash": tip["bestblockhash"],
        "observed_at": now,
        "valid_until": now + 30,
        "assurance": "fixture",
    }, names


def bootstrap():
    for site in ("ge", "am"):
        wait_for(lambda: rpc(site, "getblockhash", 0) == GENESIS)
    if not rpc("ge", "getpeerinfo"):
        rpc("ge", "addnode", f"{HOST}:{p2p_port('am')}", "onetry")
    wait_for(lambda: rpc("ge", "getpeerinfo") and rpc("am", "getpeerinfo"))
    wait_for(lambda: rpc("ge", "getbestblockhash") == rpc("am", "getbestblockhash"))
    if "lab" not in rpc("ge", "listwallets"):
        if any(x["name"] == "lab" for x in rpc("ge", "listwalletdir")["wallets"]):
            rpc("ge", "loadwallet", "lab")
        else:
            rpc("ge", "createwallet", "lab")
    height = int(rpc("ge", "getblockcount"))
    if height < 105:
        mine(105 - height)
    # Keep interrupted registrations resumable inside this private test directory.
    for k in ("ge", "am", "writer"):
        progress = STATE / f"{k}-registration.json"
        if progress.exists():
            reg = json.loads(progress.read_text())
        else:
            txid, salt = rpc("ge", "name_new", name(k))
            reg = {"commit": txid, "salt": salt}
            progress.write_bytes(encode(reg))
        if "reveal" not in reg:
            tx = rpc("ge", "gettransaction", reg["commit"])
            if tx["confirmations"] < 12:
                mine(12 - tx["confirmations"])
            reg["reveal"] = rpc(
                "ge", "name_firstupdate", name(k), reg["salt"], reg["commit"], encode(pin(k)).decode()
            )
            progress.write_bytes(encode(reg))
        if rpc("ge", "gettransaction", reg["reveal"])["confirmations"] == 0:
            mine(1)
    ensure_lease()
    for site in ("ge", "am"):
        obs, names = observe(site)
        print(site, obs["height"], obs["block_hash"], list(names), flush=True)


def ensure_lease(ahead=0):
    # This laboratory mines on explicit commands only. Regtest lease length is 30 blocks.
    renewals = []
    for k in ("ge", "am", "writer"):
        x = rpc("ge", "name_show", name(k))
        if x["value"] != encode(pin(k)).decode():
            raise RuntimeError("refusing to replace an unrelated name")
        if x["expires_in"] <= 6 + ahead:
            renewals.append(rpc("ge", "name_update", name(k), x["value"]))
    if renewals:
        mine(1)
        for txid in renewals:
            if int(rpc("am", "getrawtransaction", txid, "true").get("confirmations", 0)) < 1:
                raise RuntimeError("unconfirmed operator renewal")

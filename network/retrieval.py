"""Transport of public proof objects. All indexing decisions are rechecked on receipt."""

from contextlib import closing
from http.client import HTTPConnection
import json
from urllib.parse import quote, unquote, urlsplit

from authority import Refusal, actor_name, collect, database, hex64, require, sl
from chain import rpc
from protocol import endpoint, HOST
from rescue import locator, passport


def material(pub):
    if "members_head" in pub:
        head = pub["members_head"]
        yield "", "", sl.object_id(head), sl.jcs_encode(head)
    for env in (pub["controller"], pub["manifest"], *(x["envelope"] for x in pub["records"])):
        yield env["payload"]["type"], sl.object_id(env["payload"]), sl.content_addr(env), sl.jcs_encode(env)
    for x in pub["records"]:
        if "body" in x:
            yield "", "", sl.object_id(x["body"]), sl.jcs_encode(x["body"])


def packet(site, txid):
    with closing(database(site)) as db:
        row = db.execute("SELECT packet FROM evidence WHERE txid=?", (hex64(txid),)).fetchone()
    require(row, "PROOF_UNAVAILABLE", 404)
    return json.loads(row[0])


def content(site, digest=None, typed=None):
    if digest is not None:
        hex64(digest)
    else:
        parts = typed.split("/")
        require(len(parts) == 2, "INVALID_REQUEST", 400)
        kind, ident = unquote(parts[0]), hex64(parts[1])
        require(quote(kind, safe="") == parts[0], "INVALID_REQUEST", 400)
    # A small, read-only lab index. A larger deployment indexes these columns directly.
    addresses = set()
    with closing(database(site)) as db:
        for (row,) in db.execute("SELECT packet FROM evidence"):
            for t, i, addr, data in material(json.loads(row)["publication"]):
                if digest is not None:
                    if addr == digest:
                        return data
                elif (t, i) == (kind, ident):
                    addresses.add(addr)
    require(addresses, "PROOF_UNAVAILABLE", 404)
    return {"type": kind, "object_id": ident, "candidates": sorted(addresses)}


def fetch(peer, txid):
    conn = HTTPConnection(HOST, urlsplit(endpoint(peer, "http")).port, timeout=10)
    try:
        conn.request("GET", "/staya/v1/lab/packet/" + hex64(txid))
        response = conn.getresponse()
        require(response.status == 200, "PROOF_UNAVAILABLE", 503)
        body = response.read(2_097_153)
        require(len(body) <= 2_097_152, "WIRE_SIZE")
        item = json.loads(body)
        require(item["txid"] == txid, "PROOF_MISMATCH")
        return item
    finally:
        conn.close()


def recover(site, path):
    """A collar identifies the first transaction. Derive the name from the local ledger."""
    txid, vout, actor, _ = locator(path)
    require(vout == 0, "REGISTRATION_MISMATCH", 409)
    raw = rpc(site, "getrawtransaction", txid, "true")
    require(raw["confirmations"] > 0, "CHAIN_DEPTH_INSUFFICIENT", 503)
    initial = sl.parse_name_output_raw(bytes.fromhex(raw["vout"][vout]["scriptPubKey"]["hex"]))
    require(initial and initial["op"] == "NAME_FIRSTUPDATE", "REGISTRATION_MISMATCH", 409)
    alias = actor_name(initial["name_bytes"].decode("ascii"))
    peer = "ge" if site == "am" else "am"
    total = 0

    def rebuild(who, expected):
        nonlocal total
        history = rpc(site, "name_history", actor_name(who))
        require(0 < len(history) <= 256, "NAME_HISTORY_UNAVAILABLE", 503)
        # Restrict to the current registration. An older, reused name cannot replace it.
        start = None
        for idx in range(len(history) - 1, -1, -1):
            rec = history[idx]
            tx = rpc(site, "getrawtransaction", rec["txid"], "true")
            parsed = sl.parse_name_output_raw(bytes.fromhex(tx["vout"][rec["vout"]]["scriptPubKey"]["hex"]))
            if parsed and parsed["op"] == "NAME_FIRSTUPDATE":
                start = idx
                break
        require(start is not None, "NAME_HISTORY_UNAVAILABLE", 503)
        if expected:
            require(history[start]["txid"] == expected, "REGISTRATION_MISMATCH", 409)
        for step in history[start:]:
            try:
                current = packet(site, step["txid"])
            except Refusal as exc:
                if exc.status != 404:
                    raise
                current = fetch(peer, step["txid"])
                require(
                    current["name"] == who and current["registration"] == history[start]["txid"],
                    "REGISTRATION_MISMATCH",
                    409,
                )
                total += int(collect(site, current))
        return current["publication"]

    pet = rebuild(alias, txid)
    require(pet["controller"]["payload"]["actor_id"] == actor, "REGISTRATION_MISMATCH", 409)
    for record in pet["records"]:
        for route in record.get("body", {}).get("routes", []):
            rebuild(route["name"], None)
    result = passport(site, path)
    return {"restored": total, "subject": result["subject"], "managers": len(result["managers"])}

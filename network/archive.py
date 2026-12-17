"""Mine one public archive commitment and verify the transaction on the second node."""

import fcntl
import hashlib
import json

from chain import STATE, mine, observe, rpc, wait_for
from lab import page
from protocol import GENESIS, HEX, archival, eligible, encode, public, scope, sha, sign, signed, tags


def tree(ids):
    layer = [hashlib.sha256(b"\x00" + bytes.fromhex(k)).digest() for k in sorted(set(ids))]
    if not layer:
        raise ValueError("empty archive")
    while len(layer) > 1:
        parents = [hashlib.sha256(b"\x01" + a + b).digest() for a, b in zip(layer[::2], layer[1::2])]
        layer = parents + (layer[-1:] if len(layer) % 2 else [])
    return layer[0].hex()


def verify_pack(site, pack):
    base = {"events", "descriptor", "announcement"}
    if set(pack) not in (base, base | {"txid", "block_hash"}):
        raise ValueError("invalid archive fields")
    data = pack["events"]
    ids = [e["id"] for e in data]
    desc, notice = pack["descriptor"], pack["announcement"]
    previous = "previous_announcement_id"
    allowed = {
        "type",
        "network",
        "genesis",
        "scope",
        "seq",
        "event_count",
        "archive_bytes",
        "data_root",
        "archive_sha256",
    }
    seq = desc.get("seq")
    if (
        type(seq) is not int
        or not 1 <= seq < 1 << 53
        or set(desc) != (allowed if seq == 1 else allowed | {previous})
        or (seq > 1 and not HEX.fullmatch(desc[previous]))
        or type(desc["event_count"]) is not int
        or type(desc["archive_bytes"]) is not int
    ):
        raise ValueError("invalid archive descriptor")
    if not data or ids != sorted(set(ids)) or not all(eligible(site, e) and archival(e) for e in data):
        raise ValueError("invalid public batch")
    blob = b"".join(encode(e) + b"\n" for e in data)
    if not (
        len(blob) <= 8 * 1024 * 1024
        and len(data) <= 4096
        and desc["event_count"] == len(data)
        and desc["type"] == "staya-public-archive/1"
        and desc["scope"] == scope(site)
        and desc["network"] == "namecoin:regtest"
        and desc["genesis"] == GENESIS
        and desc["archive_bytes"] == len(blob)
        and desc["archive_sha256"] == sha(blob)
        and desc["data_root"] == tree(ids)
    ):
        raise ValueError("invalid archive descriptor")
    if (
        not signed(notice)
        or notice["pubkey"] != public(site)
        or notice["kind"] != 1
        or notice["id"] in ids
        or tags(notice, "staya-archive") != [["staya-archive", "1", sha(encode(desc))]]
    ):
        raise ValueError("invalid announcement")
    return "534c53430101" + tree(ids + [notice["id"]])


def verify_mined(site, pack, observer="am"):
    payload = verify_pack(site, pack)
    if not HEX.fullmatch(pack["txid"]) or not HEX.fullmatch(pack["block_hash"]):
        raise ValueError("invalid archive receipt")
    tx = rpc(observer, "getrawtransaction", pack["txid"], "true")
    if tx.get("confirmations", 0) < 1 or tx["blockhash"] != pack["block_hash"]:
        raise ValueError("missing confirmed transaction")
    # OP_RETURN followed by a 38-byte direct push, independent of the change position.
    outputs = [x for x in tx["vout"] if x["scriptPubKey"]["hex"].startswith("6a")]
    if len(outputs) != 1 or outputs[0]["value"] != 0 or outputs[0]["scriptPubKey"]["hex"] != "6a26" + payload:
        raise ValueError("wrong SLSC commitment")
    return payload


def chosen_notes(notes):
    """A NIP-01 ID excludes signatures. Select the smallest signed variant."""
    by_id = {}
    for event in notes:
        key = event["id"]
        if not signed(event):
            raise ValueError("unsigned archive event")
        if key not in by_id or event["sig"] < by_id[key]["sig"]:
            by_id[key] = event
    return [by_id[k] for k in sorted(by_id)]


def anchor(site):
    folder = STATE / site / "archives"
    folder.mkdir(exist_ok=True)
    with (STATE / "mine.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        from contextlib import closing
        from enrollment import journal, before_issue, replicate

        with closing(journal()) as store:
            before_issue(store, 1)
        replicate()
        history = sorted(folder.glob("*.json"))
        from recovery import MAX_SEGMENTS, check_prefix, directory, make_directory, publish_directory

        if len(history) >= MAX_SEGMENTS:
            raise ValueError("archive capacity")
        if history or (STATE / site / "archive-head.json").exists():
            # Detect gaps and an invalid predecessor before funding another anchor.
            prior = directory(site, site)
            check_prefix(prior["payload"], make_directory(site)["payload"])
        previous = json.loads(history[-1].read_bytes()) if history else None
        if previous:
            verify_mined(site, previous)
        observe(site)
        result = page(site, limit=100)
        notes = []
        while True:
            notes.extend(i["event"] for i in result["items"])
            if "next_cursor" not in result:
                break
            result = page(site, cursor=result["next_cursor"], limit=100)
        events = chosen_notes([e for e in notes if archival(e)])
        # Verify named historical authors separately from the public event file.
        from writers import personal, read, verify

        for event in events:
            if personal(event):
                verify(site, event, read(site, event["id"]))
        blob = b"".join(encode(n) + b"\n" for n in events)
        desc = dict(
            type="staya-public-archive/1",
            network="namecoin:regtest",
            genesis=GENESIS,
            scope=scope(site),
            seq=len(history) + 1,
            event_count=len(events),
            archive_bytes=len(blob),
            archive_sha256=sha(blob),
            data_root=tree([n["id"] for n in events]),
        )
        if previous:
            desc["previous_announcement_id"] = previous["announcement"]["id"]
        announcement = sign(
            site, 1, [["staya-archive", "1", sha(encode(desc))]], "Public archive · Staya regtest"
        )
        pack = dict(descriptor=desc, events=events, announcement=announcement)
        payload = verify_pack(site, pack)
        raw = rpc("ge", "createrawtransaction", "[]", json.dumps([{"data": payload}]))
        funded = rpc("ge", "fundrawtransaction", raw)
        final = rpc("ge", "signrawtransactionwithwallet", funded["hex"])
        if not final["complete"]:
            raise RuntimeError("regtest funding incomplete")
        pack["txid"] = rpc("ge", "sendrawtransaction", final["hex"])
        pack["block_hash"] = mine(1)
        wait_for(lambda: verify_mined(site, pack))
        dst = folder / f"{desc['seq']:08d}.json"
        dst.with_suffix(".part").write_bytes(encode(pack))
        dst.with_suffix(".part").replace(dst)
        roots = STATE / site / "roots"
        roots.mkdir(exist_ok=True)
        ref = roots / (payload[12:] + ".json")
        ref.with_suffix(".part").write_bytes(encode(pack))
        ref.with_suffix(".part").replace(ref)
        publish_directory(site)
        print(
            json.dumps(
                dict(
                    site=site,
                    count=len(events),
                    seq=desc["seq"],
                    commitment=payload,
                    txid=pack["txid"],
                    block_hash=pack["block_hash"],
                    verified_by="am",
                )
            )
        )
        return pack

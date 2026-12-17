"""Signed public stream heads, independent import and deterministic cold replay."""

from __future__ import annotations

import fcntl
import json
import os
import re
import tempfile
import time
from http.client import HTTPConnection, HTTPException
from pathlib import Path
from urllib.parse import urlsplit

from archive import chosen_notes, verify_mined
from chain import STATE, observe, rpc
import writers
from authority import Refusal
from protocol import (
    GENESIS,
    HEX,
    HOST,
    SITES,
    assignment,
    encode,
    endpoint,
    name,
    pin,
    public,
    scope,
    sha,
    sign,
    signed,
)

TYPE = "staya-lab-archive-head/1"
MEDIA = {
    "data": "application/x-ndjson",
    "descriptor": "application/json",
    "announcement": "application/json",
    "receipt": "application/json",
}
MAX_PACK = 9 * 1024 * 1024
MAX_SEGMENTS = 256


def require(condition, code="ARCHIVE_CONFLICT"):
    if not condition:
        raise ValueError(code)


def other(site):
    require(site in SITES)
    return "am" if site == "ge" else "ge"


def storage(host, publisher):
    require(host in SITES and publisher in SITES)
    return STATE / host if host == publisher else STATE / host / "replicas" / publisher


def save(path, data):
    path.parent.mkdir(exist_ok=True, parents=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        out.write(data)
        out.flush()
        os.fsync(out.fileno())
    os.replace(out.name, path)


def events_bytes(items):
    return b"".join(encode(x) + b"\n" for x in items)


def set_digest(items):
    return sha(b"".join(bytes.fromhex(k) for k in sorted({e["id"] for e in items})))


def parts(publisher, pack, observer):
    """Derive the exact position from the observer. Do not trust a peer's receipt."""
    root = verify_mined(publisher, pack, observer)[12:]
    block = rpc(observer, "getblock", pack["block_hash"], "1")
    require(block["confirmations"] > 0 and block["hash"] == pack["block_hash"])
    receipt = dict(
        network="namecoin:regtest",
        genesis=GENESIS,
        root=root,
        txid=pack["txid"],
        block_hash=block["hash"],
        height=block["height"],
        position=block["tx"].index(pack["txid"]),
    )
    blobs = dict(
        data=events_bytes(pack["events"]),
        descriptor=encode(pack["descriptor"]),
        announcement=encode(pack["announcement"]),
        receipt=encode(receipt),
    )
    locators = {
        role: {"path": f"lab/content/{root}/{role}", "sha256": sha(data), "bytes": len(data)}
        for role, data in blobs.items()
    }
    item = {
        "seq": pack["descriptor"]["seq"],
        "root": root,
        "announcement_id": pack["announcement"]["id"],
        "receipt": receipt,
        "locators": locators,
    }
    return item, blobs


def header(publisher):
    return {
        "type": TYPE,
        "network": "namecoin:regtest",
        "genesis": GENESIS,
        "publisher": publisher,
        "scope": scope(publisher),
        "operator": assignment(publisher)["operator"],
        "assignment_sha256": sha(encode(assignment(publisher))),
        "retention": "local-until-removed",
    }


def verify_head(publisher, document):
    payload = document["payload"]
    sig = document["signature"]
    base = header(publisher)
    require(
        set(document) == {"payload", "signature"}
        and set(payload) == set(base) | {"entries", "set_sha256", "count"}
    )
    require(all(payload[k] == v for k, v in base.items()))
    require(signed(sig) and sig["pubkey"] == public(publisher) and sig["kind"] == 1)
    require(sig["tags"] == [["staya-archive-head", "1", sha(encode(payload))]] and sig["content"] == TYPE)
    entries = payload["entries"]
    require(isinstance(entries, list) and 1 <= len(entries) <= MAX_SEGMENTS)
    require(type(payload["count"]) is int and 0 < payload["count"] <= MAX_SEGMENTS * 4096)
    require(HEX.fullmatch(payload["set_sha256"]))
    for seq, item in enumerate(entries, 1):
        require(type(item["seq"]) is int and item["seq"] == seq and HEX.fullmatch(item["root"]))
        require(HEX.fullmatch(item["announcement_id"]) and set(item["locators"]) == set(MEDIA))
    require(len({r["root"] for r in entries}) == len(entries))
    require(len({r["announcement_id"] for r in entries}) == len(entries))
    return payload


def check_prefix(old, new):
    if old is None:
        return
    a, b = old["entries"], new["entries"]
    require(len(b) >= len(a), "ARCHIVE_ROLLBACK")
    require(a == b[: len(a)] and (len(b) > len(a) or old == new))


def check_parent(pack, expected):
    require(pack["descriptor"].get("previous_announcement_id") == expected, "ARCHIVE_PARENT")


def make_directory(site):
    history = sorted((STATE / site / "archives").glob("*.json"))
    require(0 < len(history) <= MAX_SEGMENTS)
    entries = []
    unique = set()
    previous = None
    for seq, path in enumerate(history, 1):
        require(path.name == f"{seq:08d}.json", "ARCHIVE_GAP")
        pack = json.loads(path.read_bytes())
        require(pack["descriptor"]["seq"] == seq)
        check_parent(pack, previous)
        entry, _ = parts(site, pack, site)
        entries.append(entry)
        previous = entry["announcement_id"]
        unique.update(e["id"] for e in pack["events"])
    payload = dict(
        header(site),
        entries=entries,
        count=len(unique),
        set_sha256=sha(b"".join(bytes.fromhex(k) for k in sorted(unique))),
    )
    signature = sign(
        site, 1, [["staya-archive-head", "1", sha(encode(payload))]], TYPE, pack["announcement"]["created_at"]
    )
    document = dict(payload=payload, signature=signature)
    verify_head(site, document)
    return document


def publish_directory(site):
    path = storage(site, site) / "archive-head.json"
    document = make_directory(site)
    if path.exists():
        prior = verify_head(site, json.loads(path.read_bytes()))
        check_prefix(prior, document["payload"])
    save(path, encode(document))


def selected(host, publisher):
    obs, _ = observe(host)
    record = rpc(host, "name_show", name(publisher))
    require(
        not record.get("expired") and record["value"] == encode(pin(publisher)).decode(), "ARCHIVE_ASSIGNMENT"
    )
    return obs


def directory(host, publisher):
    folder = storage(host, publisher)
    path = folder / "archive-head.json"
    if path.is_file():
        doc = json.loads(path.read_bytes())
        verify_head(publisher, doc)
        # A stop between writing a confirmed pack and replacing the head
        # should never silently advertise a shorter local history.
        if (
            host == publisher
            and (folder / "archives" / f"{len(doc['payload']['entries']) + 1:08d}.json").is_file()
        ):
            recovered = make_directory(publisher)
            check_prefix(doc["payload"], recovered["payload"])
            return recovered
        return doc
    # Read the previous kit's already anchored, signed packs without rewriting them.
    if host == publisher and (folder / "archives" / "00000001.json").exists():
        return make_directory(publisher)
    raise FileNotFoundError


def root_data(host, root):
    for publisher in (host, other(host)):
        folder = storage(host, publisher)
        path = folder / "roots" / (root + ".json")
        if not path.exists():
            continue
        pack = json.loads(path.read_bytes())
        require(set(pack) == {"descriptor", "announcement", "events", "txid", "block_hash"})
        row, blobs = parts(publisher, pack, host)
        require(row["root"] == root)
        return pack, blobs
    raise FileNotFoundError


def content_response(handler, role, blob):
    """BEP 19 over a single checked content object. No arbitrary paths or redirects."""
    size = len(blob)
    requested = handler.headers.get_all("Range", []) if handler.command == "GET" else []
    start, stop = 0, size
    if requested:
        match = re.fullmatch(r"bytes=([0-9]{0,12})-([0-9]{0,12})", requested[0])
        if len(requested) == 1 and match and any(match.groups()):
            left, right = match.groups()
            start = int(left) if left else max(0, size - int(right))
            stop = min(size, int(right) + 1) if left and right else size
        else:
            start = size
        if start >= stop:
            handler.send_response(416)
            handler.send_header("Content-Range", f"bytes */{size}")
            handler.send_header("Content-Length", "0")
            handler.send_header("X-Staya-Lab", "synthetic")
            handler.end_headers()
            return
    handler.send_response(206 if requested else 200)
    if requested:
        handler.send_header("Content-Range", f"bytes {start}-{stop - 1}/{size}")
    handler.send_header("Accept-Ranges", "bytes")
    handler.send_header("Content-Type", "application/octet-stream" if role == "object" else MEDIA[role])
    handler.send_header("Content-Length", str(stop - start))
    handler.send_header("X-Staya-Lab", "synthetic")
    handler.send_header(
        "Cache-Control", "public, immutable, max-age=86400" if role == "object" else "no-store"
    )
    handler.end_headers()
    if handler.command != "HEAD":
        handler.wfile.write(blob[start:stop])


def serve(handler, host, route):
    """Allow only fixed local origin labels and content-addressed resource components."""
    parts_url = route.split("/")
    try:
        if len(parts_url) == 3 and parts_url[:2] == ["lab", "directories"] and parts_url[-1] in SITES:
            publisher = parts_url[-1]
            obs = selected(host, publisher)
            doc = directory(host, publisher)
            require(obs["block_hash"] == rpc(host, "getbestblockhash"), "TIP_CHANGED")
            return handler.reply(200, dict(origin=host, observation=obs, directory=doc))
        if len(parts_url) == 2 and parts_url[0] == "archives" and HEX.fullmatch(parts_url[1]):
            return handler.reply(200, root_data(host, parts_url[1])[0])
        if (
            len(parts_url) == 4
            and parts_url[:2] == ["lab", "content"]
            and HEX.fullmatch(parts_url[2])
            and parts_url[3] in MEDIA
        ):
            role = parts_url[3]
            blob = root_data(host, parts_url[2])[1][role]
            return content_response(handler, role, blob)
        return handler.error(400, "INVALID_REQUEST")
    except FileNotFoundError:
        return handler.error(404, "ARCHIVE_GAP")
    except (ValueError, TypeError, KeyError, IndexError):
        return handler.error(409, "ARCHIVE_CONFLICT")


def read(via, path):
    conn = HTTPConnection(HOST, urlsplit(endpoint(via, "http")).port, timeout=15)
    try:
        conn.request("GET", "/staya/v1/" + path)
        res = conn.getresponse()
        require(res.getheader("X-Staya-Lab") == "synthetic")
        if res.status == 404:
            raise FileNotFoundError
        require(res.status == 200, "SOURCE_UNAVAILABLE" if res.status == 503 else "ARCHIVE_CONFLICT")
        data = res.read(MAX_PACK + 1)
        require(len(data) <= MAX_PACK)
        return data
    finally:
        conn.close()


def ingest(action, publisher, via=None):
    """Stage a whole prefix. A failed verification preserves every prior complete head and export."""
    copying = action == "replicate"
    peer = publisher if copying else (via or publisher)
    host = other(publisher) if copying else peer
    context = selected(host, publisher)
    initial = json.loads(read(peer, "lab/directories/" + publisher))
    observed = initial["observation"]
    now = int(time.time())
    require(initial["origin"] == peer and observed["assurance"] == "fixture")
    require(observed["observed_at"] <= now < observed["valid_until"] and now - observed["observed_at"] <= 30)
    require(all(observed[k] == context[k] for k in ("height", "block_hash")), "TIP_CHANGED")
    doc = initial["directory"]
    payload = verify_head(publisher, doc)
    folder = storage(host, publisher)
    dest = STATE / host / "rebuild" / publisher
    latest = (folder if copying else dest) / "archive-head.json"
    if latest.exists():
        check_prefix(verify_head(publisher, json.loads(latest.read_bytes())), payload)
    missing = []
    published = {}
    previous = None
    inserted = 0
    with tempfile.TemporaryDirectory(dir=STATE / host, prefix=".intake-") as stage:
        staged = Path(stage)
        authors = {}
        for row in payload["entries"]:
            try:
                data = read(peer, "archives/" + row["root"])
            except FileNotFoundError:
                missing.append(row["seq"])
                previous = row["announcement_id"]
                continue
            pack = json.loads(data)
            require(encode(pack) == data)
            material, _ = parts(publisher, pack, host)
            require(row == material)
            check_parent(pack, previous)
            previous = row["announcement_id"]
            for event in pack["events"]:
                if writers.personal(event) and event["id"] not in authors:
                    try:
                        proof = writers.fetch(peer, event)
                        writers.verify(host, event, proof)
                    except Refusal:
                        raise ValueError("ARCHIVE_AUTHOR_UNAVAILABLE") from None
                    authors[event["id"]] = encode(proof)
                prior = published.get(event["id"])
                if not prior or event["sig"] < prior["sig"]:
                    published[event["id"]] = event
            if copying:
                (staged / (row["root"] + ".json")).write_bytes(data)
        if missing:
            return dict(code="ARCHIVE_GAP", scope=payload["scope"], missing=missing)
        notes = chosen_notes(list(published.values()))
        digest = set_digest(notes)
        require(digest == payload["set_sha256"] and len(notes) == payload["count"])
        require(rpc(host, "getbestblockhash") == context["block_hash"], "TIP_CHANGED")
        tail = json.loads(read(peer, "lab/directories/" + publisher))
        require(
            tail["directory"] == doc and tail["observation"]["block_hash"] == context["block_hash"],
            "TIP_CHANGED",
        )
        if copying:
            for key, proof in authors.items():
                path = folder / "authors" / (key + ".json")
                if not path.exists() or path.read_bytes() != proof:
                    save(path, proof)
            target = folder / "roots"
            target.mkdir(exist_ok=True, parents=True)
            for f in staged.iterdir():
                existing = target / f.name
                if existing.exists() and f.read_bytes() == existing.read_bytes():
                    continue
                os.replace(f, existing)
                inserted += 1
        else:
            save(dest / (doc["signature"]["id"] + ".ndjson"), events_bytes(notes))
        save(latest, encode(doc))
    return dict(
        code="COMPLETE",
        scope=payload["scope"],
        network=payload["network"],
        genesis=GENESIS,
        publisher=publisher,
        observer=host,
        via=peer,
        segments=len(payload["entries"]),
        inserted=inserted,
        events=len(notes),
        set_sha256=digest,
        head=doc["signature"]["id"],
        height=context["height"],
        block_hash=context["block_hash"],
    )


def run(action, publisher, via):
    try:
        with (STATE / "archive-intake.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result = ingest(action, publisher, via)
    except FileNotFoundError:
        result = {"code": "ARCHIVE_HEAD_UNAVAILABLE"}
    except (OSError, HTTPException, RuntimeError):
        result = {"code": "SOURCE_UNAVAILABLE"}
    except (ValueError, KeyError, TypeError, IndexError) as err:
        result = {
            "code": str(err)
            if str(err)
            in (
                "TIP_CHANGED",
                "SOURCE_UNAVAILABLE",
                "ARCHIVE_ROLLBACK",
                "ARCHIVE_PARENT",
                "ARCHIVE_ASSIGNMENT",
                "ARCHIVE_AUTHOR_UNAVAILABLE",
            )
            else "ARCHIVE_CONFLICT"
        }
    print(encode(result).decode())
    if result["code"] != "COMPLETE":
        raise SystemExit(2)

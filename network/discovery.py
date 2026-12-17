"""A single optional public manifest locator, independent of room posting."""

import json
import time

import authority as auth
from chain import observe, rpc
from protocol import HEX, encode, sha

KIND = 30079
LABEL = "seallink-manifest"


def filter_ok(q):
    return (
        set(q) <= {"authors", "kinds", "#d", "limit"}
        and q.get("kinds") == [KIND]
        and type(q["kinds"][0]) is int
        and q.get("#d") == [LABEL]
        and type(q.get("limit", 1)) is int
        and q.get("limit", 1) == 1
        and isinstance(q.get("authors"), list)
        and len(q["authors"]) == 1
        and isinstance(q["authors"][0], str)
        and HEX.fullmatch(q["authors"][0])
    )


def resolve(site, alias):
    """Return authenticated lookup inputs without the bytes that the relay must supply."""
    who = auth.Subject(site, auth.actor_name(alias), auth.observe_view(site, [alias]))
    who.selected(auth.PERSON)
    record = who.publication
    key = record.get("nostr")
    auth.require(key is not None, "NO_DISCOVERY_KEY", 404)
    observed = rpc(site, "name_show", alias)
    value = auth.publication_value(record)
    auth.require(
        not observed.get("expired")
        and observed["txid"] == who.packet["txid"]
        and observed["value"].encode() == auth.sl.jcs_encode(value),
        "MANIFEST_MISMATCH",
    )
    view, _ = observe(site)
    auth.require(view["block_hash"] == who.chain.tip_hash, "TIP_CHANGED", 503)
    proof = dict(
        subject=who.summary(),
        value=value,
        proof=dict(controller=record["controller"], roles=record["roles"]),
        observation=view,
    )
    return proof, record["manifest"]


def admit(site, event):
    tags = event["tags"]
    auth.require(
        len(tags) == 2
        and tags[0] == ["d", LABEL]
        and len(tags[1]) == 3
        and tags[1][:2] == ["staya-name", "1"]
    )
    auth.require(abs(event["created_at"] - time.time()) <= 120)
    data = event["content"].encode()
    auth.require(len(data) <= 65536, "WIRE_SIZE")
    view, current = resolve(site, tags[1][2])
    auth.require(
        event["pubkey"] == view["value"]["nostr"]
        and data == auth.sl.jcs_encode(current)
        and sha(data) == view["value"]["m"]["h"],
        "MANIFEST_MISMATCH",
    )
    auth.check_envelope(current, "seallink-manifest/2")
    return view["observation"]["block_hash"]


def store(db, event):
    # The only admitted address is (30079, author, seallink-manifest).
    old = db.execute("SELECT event FROM manifests WHERE author=?", (event["pubkey"],)).fetchone()
    if old:
        previous = json.loads(old[0])
        if previous["id"] == event["id"]:
            return "duplicate: already stored" if previous == event else "invalid: different signed bytes"
        if (-event["created_at"], event["id"]) >= (-previous["created_at"], previous["id"]):
            return "restricted: superseded manifest"
    elif db.execute("SELECT count(*) FROM manifests").fetchone()[0] >= 2048:
        return "restricted: manifest store full"
    with db:
        db.execute("INSERT OR REPLACE INTO manifests VALUES (?,?)", (event["pubkey"], encode(event)))
    return ""

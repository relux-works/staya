"""One private finder note per explicit submit. Operators retain opaque envelopes."""

import base64
import json
import sqlite3
import time
from contextlib import closing

import authority as auth
from authority import fields, require
from chain import STATE
from protocol import endpoint, sha, signed, tags
from rescue import decode, passport

TTL = 2 * 24 * 3600
LIMIT = 12


def store(site):
    conn = sqlite3.connect(STATE / site / "inbox.sqlite", timeout=5)
    conn.execute(
        "CREATE TABLE IF NOT EXISTS notes (digest TEXT PRIMARY KEY, recipient TEXT, envelope TEXT, received INTEGER)"
    )
    conn.execute("CREATE TABLE IF NOT EXISTS consumed (id TEXT PRIMARY KEY, deadline INTEGER)")
    return conn


def check_shape(envelope, recipient):
    require(isinstance(envelope, str) and len(envelope) <= 12288, "INVALID_ENVELOPE")
    fields5 = envelope.split(".")
    require(len(fields5) == 5 and fields5[1] == "", "INVALID_ENVELOPE")
    protected, _, iv, data, tag = fields5
    header = json.loads(decode(protected, len(protected) * 6 // 8))
    fields(header, ("alg", "enc", "typ", "kid", "epk"))
    require(
        (header["alg"], header["enc"], header["typ"], header["kid"])
        == ("ECDH-ES", "A256GCM", "staya-sighting/1", recipient),
        "WRONG_RECIPIENT",
    )
    ephemeral = header["epk"]
    fields(ephemeral, ("kty", "crv", "x", "y"))
    require(ephemeral["kty"] == "EC" and ephemeral["crv"] == "P-256", "WIRE_KEY")
    for coord in ("x", "y"):
        decode(ephemeral[coord], 32)
    decode(iv, 12)
    decode(tag, 16)
    require(0 < len(decode(data, len(data) * 6 // 8)) <= 6144, "WIRE_SIZE")


def receive(site, req):
    fields(req, ("locator", "revision", "recipient", "envelope"))
    recipient = auth.hex64(req["recipient"])
    check_shape(req["envelope"], recipient)
    card = passport(site, req["locator"])
    require(card["card"]["state"] != "returned", "ALREADY_RETURNED", 409)
    require(req["revision"] == card["card"]["sequence"], "PROFILE_CHANGED", 409)
    require(any(x["actor"] == recipient for x in card["managers"]), "RECIPIENT_NOT_CURRENT", 409)
    digest = sha(req["envelope"].encode())
    now = int(time.time())
    with closing(store(site)) as db, db:
        db.execute("DELETE FROM notes WHERE received<=?", (now - TTL,))
        if not db.execute("SELECT 1 FROM notes WHERE digest=?", (digest,)).fetchone():
            count = db.execute(
                "SELECT count(*) FROM notes WHERE recipient=? AND received>?", (recipient, now - 3600)
            ).fetchone()[0]
            require(count < LIMIT, "SIGHTING_LIMIT", 429)
            db.execute("INSERT INTO notes VALUES (?,?,?,?)", (digest, recipient, req["envelope"], now))
    return {"receipt": digest}


def fetch(site, req, raw, authorization):
    fields(req, ("name", "nonce", "actor"))
    auth.hex64(req["nonce"])
    handle = auth.actor_name(req["name"])
    require(
        handle.startswith(("id/staya-u-", "staya/")) and authorization.startswith("Nostr "),
        "ACCESS_DENIED",
        403,
    )
    event = json.loads(base64.b64decode(authorization[6:], validate=True))
    now = int(time.time())
    require(
        signed(event)
        and event["kind"] == 27235
        and not event["content"]
        and abs(event["created_at"] - now) < 60
        and tags(event, "method") == [["method", "POST"]]
        and tags(event, "u") == [["u", endpoint(site, "http") + "/lab/inbox"]]
        and tags(event, "payload") == [["payload", sha(raw)]],
        "ACCESS_DENIED",
        403,
    )
    who = auth.Subject(site, handle, auth.observe_view(site, [handle]))
    profile = who.selected(auth.PERSON)["body"]
    require(
        who.actor == req["actor"] and profile.get("inbox_reader") == event["pubkey"], "ACCESS_DENIED", 403
    )
    with closing(store(site)) as db, db:
        db.execute("DELETE FROM consumed WHERE deadline<=?", (now,))
        db.execute("DELETE FROM notes WHERE received<=?", (now - TTL,))
        accepted = db.execute(
            "INSERT OR IGNORE INTO consumed VALUES (?,?)", (event["id"], event["created_at"] + 60)
        )
        require(accepted.rowcount == 1, "REQUEST_REPEATED", 409)
        messages = [
            {"id": row[0], "envelope": row[1], "received": row[2]}
            for row in db.execute(
                "SELECT digest,envelope,received FROM notes WHERE recipient=? ORDER BY received DESC,digest",
                (who.actor,),
            )
        ]
    return {"items": messages}

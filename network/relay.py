"""Small NIP-01 relay for the public note profile. Loopback only."""

import asyncio
import json
import secrets
import sqlite3
import subprocess
import time
from contextlib import suppress
from http import HTTPStatus
from http.client import HTTPConnection, HTTPException
from urllib.parse import urlsplit

from websockets.asyncio.client import connect
from websockets.asyncio.server import serve
from websockets.exceptions import ConnectionClosed

from chain import STATE, observe, rpc
import writers
import discovery
from authority import Refusal
from protocol import (
    HOST,
    SITES,
    WRITER,
    eligible,
    encode,
    endpoint,
    name,
    note,
    pin,
    public,
    scope,
    sign,
    signed,
    tags,
)


def check_arrangement():
    """Cross-check the peer's advertised lab identity against AM's own Namecoin view."""
    ref = rpc("am", "name_show", name("ge"))
    if ref.get("expired") or ref["value"] != encode(pin("ge")).decode():
        raise ValueError("unselected peer")
    c = HTTPConnection(HOST, urlsplit(endpoint("ge", "ws")).port, timeout=3)
    try:
        c.request("GET", "/", headers={"Accept": "application/nostr+json"})
        response = c.getresponse()
        if response.status != 200 or json.loads(response.read()).get("self") != public("ge"):
            raise ValueError("wrong service identity")
    finally:
        c.close()


async def send(ws, message):
    await ws.send(encode(message).decode())


async def read_notes(site):
    """Independent replay via the public WebSocket, never another site's database."""
    events = []
    async with asyncio.timeout(6):
        async with connect(endpoint(site, "ws"), proxy=None) as ws:
            await send(ws, ["REQ", "history", {"kinds": [1], "limit": 2048}])
            async for raw in ws:
                msg = json.loads(raw)
                if msg[:2] == ["EOSE", "history"]:
                    return events
                if msg[:2] == ["EVENT", "history"]:
                    if not eligible(site, msg[2]):
                        raise ValueError("unverified public note")
                    events.append(msg[2])
                if msg[0] in ("CLOSED", "NOTICE"):
                    raise ValueError("relay read refused")
    raise ValueError("incomplete subscription")


async def publish(site, event, *, authenticate=True):
    async with asyncio.timeout(8):
        async with connect(endpoint(site, "ws"), proxy=None) as ws:
            kind, challenge = json.loads(await ws.recv())
            if kind != "AUTH":
                raise ValueError("challenge missing")
            if authenticate:
                proof = sign(WRITER, 22242, [["relay", endpoint(site, "ws")], ["challenge", challenge]])
                await send(ws, ["AUTH", proof])
                answer = json.loads(await ws.recv())
                if answer[:3] != ["OK", proof["id"], True]:
                    raise ValueError("authentication declined")
            await send(ws, ["EVENT", event])
            reply = json.loads(await ws.recv())
            if reply[:2] != ["OK", event["id"]]:
                raise ValueError("unexpected receipt")
            return reply[2:]


def matches(event, query):
    if event["kind"] == discovery.KIND and not discovery.filter_ok(query):
        return False
    if "#d" in query and tags(event, "d") != [["d", discovery.LABEL]]:
        return False
    for field, key in (("ids", "id"), ("kinds", "kind"), ("authors", "pubkey")):
        if field in query and event[key] not in query[field]:
            return False
    return query.get("since", 0) <= event["created_at"] <= query.get("until", 2**53 - 1)


def valid_filter(query):
    if not isinstance(query, dict):
        return False
    if "#d" in query or (isinstance(query.get("kinds"), list) and discovery.KIND in query["kinds"]):
        return bool(discovery.filter_ok(query))
    if set(query) - {"ids", "kinds", "authors", "since", "until", "limit"}:
        return False
    for field in ("ids", "kinds", "authors"):
        if field in query and not isinstance(query[field], list):
            return False
    for field in ("since", "until", "limit"):
        if field in query and (type(query[field]) is not int or query[field] < 0):
            return False
    return True


async def run(site):
    db = sqlite3.connect(STATE / site / "relay.sqlite")
    db.execute("CREATE TABLE IF NOT EXISTS notes (id TEXT PRIMARY KEY, created INTEGER, event BLOB)")
    db.execute("CREATE TABLE IF NOT EXISTS manifests (author TEXT PRIMARY KEY, event BLOB)")
    db.execute("CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY)")
    db.execute(
        "CREATE TABLE IF NOT EXISTS admissions (id TEXT PRIMARY KEY, actor TEXT, height INTEGER, evidence BLOB)"
    )

    def stored(event):
        row = db.execute("SELECT event FROM notes WHERE id=?", (event["id"],)).fetchone()
        if not row:
            return None
        return "duplicate: already stored" if row[0] == encode(event) else "invalid: different signed bytes"

    def store(event, evidence=None):
        with db:
            duplicate = stored(event)
            if duplicate:
                return duplicate
            if db.execute("SELECT count(*) FROM notes").fetchone()[0] >= 2048:
                return "rate-limited: fixture capacity"
            if writers.personal(event):
                if evidence is None:
                    return "restricted: unverified writer binding"
                height = evidence["receipt"]["height"]
                actor = writers.identity(event)[1]
                if site == "ge":
                    if rpc(site, "getbestblockhash") != evidence["receipt"]["block_hash"]:
                        return "error: chain changed"
                    debits = db.execute(
                        "SELECT count(*) FROM admissions WHERE actor=? AND height>?",
                        (actor, height - writers.WINDOW),
                    ).fetchone()[0]
                    if debits >= writers.LIMIT:
                        return "rate-limited: public posting allowance"
                db.execute(
                    "INSERT INTO admissions VALUES (?,?,?,?)", (event["id"], actor, height, encode(evidence))
                )
            db.execute(
                "INSERT INTO notes VALUES (?, ?, ?)", (event["id"], event["created_at"], encode(event))
            )
        return ""

    if not db.execute("SELECT 1 FROM settings WHERE name='seeded'").fetchone():
        seed = (
            ["A quiet walk in Vake Park. Meet by the fountain.", "Walking together near the lake."]
            if site == "ge"
            else ["Saturday in Arabkir. Bring water and a spare leash.", "A new route through the park."]
        )
        for i, text in enumerate(seed):
            store(note(site, text, 1700000400 - i * 60, mirror=site == "ge" and i == 0))
        with db:
            db.execute("INSERT INTO settings VALUES ('seeded')")

    readers = {}

    async def announce(event):
        for peer, subs in list(readers.items()):
            for sub, filters in list(subs.items()):
                if any(matches(event, query) for query in filters):
                    with suppress(ConnectionClosed, TimeoutError):
                        await asyncio.wait_for(send(peer, ["EVENT", sub, event]), 2)

    async def mirror():
        while True:
            try:
                await asyncio.to_thread(check_arrangement)
                for event in await read_notes("ge"):
                    if not eligible(site, event) or stored(event):
                        continue
                    try:
                        evidence = (
                            await asyncio.to_thread(writers.mirror, event)
                            if writers.personal(event)
                            else None
                        )
                    except (
                        Refusal,
                        HTTPException,
                        RuntimeError,
                        ValueError,
                        OSError,
                        TimeoutError,
                        KeyError,
                        TypeError,
                        subprocess.TimeoutExpired,
                    ):
                        continue
                    if not store(event, evidence):
                        await announce(event)
            except (
                ConnectionClosed,
                HTTPException,
                OSError,
                ValueError,
                KeyError,
                TimeoutError,
                RuntimeError,
                subprocess.TimeoutExpired,
            ):
                pass  # One operator can continue serving its retained, verified copies.
            await asyncio.sleep(3)

    async def session(ws):
        challenge = secrets.token_hex(32)
        auth = None
        readers[ws] = {}
        try:
            await send(ws, ["AUTH", challenge])
            async for raw in ws:
                try:
                    msg = json.loads(raw)
                    if not isinstance(msg, list) or len(msg) < 2:
                        raise ValueError
                    kind, arg, *rest = msg
                except (ValueError, TypeError, RecursionError):
                    await send(ws, ["NOTICE", "invalid: expected a Nostr message"])
                    continue
                if kind == "REQ" and isinstance(arg, str) and 0 < len(arg) <= 64:
                    if not 1 <= len(rest) <= 8 or not all(map(valid_filter, rest)):
                        await send(ws, ["CLOSED", arg, "unsupported: filter"])
                        continue
                    found = {}
                    rows = [
                        json.loads(r[0])
                        for r in db.execute("SELECT event FROM notes ORDER BY created DESC, id")
                    ]
                    for query in rest:
                        if discovery.filter_ok(query):
                            row = db.execute(
                                "SELECT event FROM manifests WHERE author=?", (query["authors"][0],)
                            ).fetchone()
                            if row:
                                selected = json.loads(row[0])
                                if (
                                    signed(selected)
                                    and selected["kind"] == discovery.KIND
                                    and matches(selected, query)
                                ):
                                    found[selected["id"]] = selected
                            continue
                        for event in [e for e in rows if matches(e, query)][: query.get("limit", 2048)]:
                            found[event["id"]] = event
                    readers[ws][arg] = rest
                    for event in found.values():
                        await send(ws, ["EVENT", arg, event])
                    await send(ws, ["EOSE", arg])
                elif kind == "CLOSE" and isinstance(arg, str):
                    readers[ws].pop(arg, None)
                elif kind in ("AUTH", "EVENT") and isinstance(arg, dict):
                    event, reason = arg, ""
                    if not signed(event) or rest:
                        reason = "invalid: event signature or shape"
                    elif kind == "AUTH":
                        if (
                            not challenge
                            or event["kind"] != 22242
                            or event["content"]
                            or abs(time.time() - event["created_at"]) > 120
                            or tags(event, "relay") != [["relay", endpoint(site, "ws")]]
                            or tags(event, "challenge") != [["challenge", challenge]]
                        ):
                            reason = "invalid: authentication context"
                        else:
                            auth, challenge = event["pubkey"], None
                    elif not auth or auth != event["pubkey"]:
                        reason = "auth-required: authenticate the author"
                    elif event["kind"] == discovery.KIND:
                        try:
                            tip = await asyncio.to_thread(discovery.admit, site, event)
                            if await asyncio.to_thread(rpc, site, "getbestblockhash") != tip:
                                reason = "error: chain unavailable"
                            else:
                                reason = discovery.store(db, event)
                        except Refusal as error:
                            reason = (
                                "error: chain unavailable"
                                if error.status == 503
                                else "restricted: invalid manifest selection"
                            )
                        except (KeyError, TypeError, ValueError, IndexError):
                            reason = "restricted: invalid manifest selection"
                        except (RuntimeError, OSError, sqlite3.Error, subprocess.TimeoutExpired):
                            reason = "error: chain unavailable"
                    elif writers.personal(event) and site == "am":
                        reason = "restricted: membership required"
                    elif not eligible(site, event) or tags(event, "staya-scope") != [
                        ["staya-scope", "1", scope(site)]
                    ]:
                        reason = "restricted: author, audience or scope"
                    else:
                        try:
                            await asyncio.to_thread(observe, site)
                            known = stored(event)
                            if known:
                                reason = known
                            elif writers.personal(event):
                                proof = await asyncio.to_thread(writers.admit, event)
                                reason = store(event, proof)
                            else:
                                reason = store(event)
                        except Refusal as refused:
                            reason = (
                                "error: chain unavailable"
                                if refused.status == 503
                                else "restricted: unverified writer binding"
                            )
                        except (RuntimeError, OSError, ValueError, TimeoutError, subprocess.TimeoutExpired):
                            reason = "error: chain unavailable"
                    await send(
                        ws, ["OK", event.get("id", ""), not reason or reason.startswith("duplicate:"), reason]
                    )
                    if kind == "EVENT" and not reason:
                        await announce(event)
                else:
                    await send(ws, ["NOTICE", "unsupported: message"])
        except ConnectionClosed:
            pass
        finally:
            readers.pop(ws, None)

    def info(connection, request):
        if request.headers.get("Accept") == "application/nostr+json":
            response = connection.respond(
                HTTPStatus.OK,
                encode(
                    dict(
                        name="Staya lab / " + SITES[site],
                        pubkey=public("admin/" + site),
                        self=public(site),
                        supported_nips=[1, 11, 42],
                        description="Public reads. A direct post requires NIP-42 and a selected lab author. Arabkir requires additional membership.",
                    )
                ).decode(),
            )
            del response.headers["Content-Type"]
            response.headers["Content-Type"] = "application/nostr+json"
            response.headers["Access-Control-Allow-Origin"] = "*"
            return response
        return None

    async with serve(
        session,
        HOST,
        urlsplit(endpoint(site, "ws")).port,
        process_request=info,
        max_size=131072,
        origins=[None],
    ):
        if site == "am":
            await mirror()
        else:
            await asyncio.Future()

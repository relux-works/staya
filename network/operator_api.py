"""Loopback HTTP operator for public streams and disposable identity experiments."""

import asyncio
import json
import secrets
import sqlite3
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlsplit

from chain import STATE, observe
from protocol import HOST, GENESIS, assignment, encode, endpoint, public, scope, sha, tags, WRITER
from relay import read_notes
import authority
import enrollment
import rescue
import sightings
import retrieval
import writers
import membership
import member_journal
import recovery
import inclusion
import discovery


def run(site):
    member_journal.initialize(site)
    store = STATE / site / "pages.sqlite"
    with sqlite3.connect(store) as db:
        db.execute("CREATE TABLE IF NOT EXISTS snapshots (id TEXT PRIMARY KEY, deadline INTEGER, data BLOB)")
        db.execute(
            "CREATE TABLE IF NOT EXISTS cursors (cursor TEXT PRIMARY KEY, snapshot TEXT, offset INTEGER, UNIQUE(snapshot,offset))"
        )
    entry = assignment(site)
    context = {"network": "namecoin:regtest", "genesis": GENESIS}
    base = "/staya/v1/"

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, code, body):
            content = encode(body)
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(content)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Staya-Lab", "synthetic")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(content)

        def error(self, status, reason):
            return self.reply(status, {"type": "staya-stream-error/1", "code": reason})

        def do_POST(self):
            try:
                host = urlsplit(endpoint(site, "http")).netloc
                origin = self.headers.get("Origin")
                finder = self.path == base + "lab/sighting" and origin == "http://" + host
                authority.require(
                    self.headers.get("Host") == host
                    and self.headers.get("X-Staya-Lab") == "regtest"
                    and (finder or not origin),
                    "LAB_ONLY",
                    403,
                )
                authority.require(
                    self.headers.get_content_type() == "application/json", "INVALID_REQUEST", 400
                )
                length = int(self.headers.get("Content-Length", "0"))
                authority.require(0 < length <= 2 * 1024 * 1024, "WIRE_SIZE", 413)

                def unique(pairs):
                    obj = dict(pairs)
                    authority.require(len(obj) == len(pairs), "WIRE_DUPLICATE", 400)
                    return obj

                raw = self.rfile.read(length)
                req = json.loads(raw, object_pairs_hook=unique)
                if self.path == base + "lab/sighting":
                    return self.reply(200, sightings.receive(site, req))
                if self.path == base + "lab/member":
                    return self.reply(200, membership.check(site, req))
                if self.path == base + "lab/links":
                    return self.reply(200, membership.links(site, req))
                if self.path == base + "lab/seal-spend" and site == "ge":
                    return self.reply(200, enrollment.spend_seal(req))
                if self.path == base + "lab/inbox":
                    return self.reply(
                        200, sightings.fetch(site, req, raw, self.headers.get("Authorization", ""))
                    )
                if self.path == base + "lab/recover":
                    authority.fields(req, ("locator",))
                    return self.reply(200, retrieval.recover(site, req["locator"]))
                if self.path == base + "lab/fund" and site == "ge":
                    return self.reply(200, enrollment.sponsor(req))
                if self.path == base + "lab/deposit" and site == "ge":
                    return self.reply(200, enrollment.deposit(req))
                if self.path == base + "lab/holder-funding" and site == "ge":
                    return self.reply(200, enrollment.holder_funding(req))
                if self.path == base + "lab/status":
                    return self.reply(200, enrollment.status(site, req))
                if self.path == base + "lab/publish" and site == "ge":
                    result = enrollment.publish(req)
                    return self.reply(200, dict(result, mirrored=enrollment.replicate()))
                if self.path == base + "lab/proofs" and site == "am":
                    return self.reply(200, {"inserted": authority.collect(site, req)})
                if self.path == base + "lab/sync" and site == "ge":
                    return self.reply(200, {"mirrored": enrollment.replicate()})
                return self.error(404, "UNKNOWN_OPERATION")
            except authority.Refusal as exc:
                return self.error(exc.status, exc.code)
            except (ValueError, KeyError, TypeError, OverflowError, IndexError, RecursionError):
                return self.error(400, "INVALID_REQUEST")
            except (OSError, RuntimeError, subprocess.TimeoutExpired, sqlite3.Error):
                return self.error(503, "SOURCE_UNAVAILABLE")

        def do_HEAD(self):
            if self.path.startswith((base + "lab/content/", base + "objects/")):
                return self.do_GET()
            return self.error(404, "SCOPE_UNKNOWN")

        def do_GET(self):
            try:
                self.dispatch()
            except authority.Refusal as exc:
                self.error(exc.status, exc.code)
            except (BrokenPipeError, ConnectionResetError):
                pass
            except (
                OSError,
                ValueError,
                RuntimeError,
                KeyError,
                TypeError,
                subprocess.TimeoutExpired,
                sqlite3.Error,
            ):
                self.error(503, "SOURCE_UNAVAILABLE")

        def dispatch(self):
            url = urlsplit(self.path)
            route = url.path
            if route == "/lab/finder.mjs":
                from pathlib import Path

                code = Path(__file__).with_name("finder.mjs").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "text/javascript")
                self.send_header("Content-Length", str(len(code)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(code)
                return
            if route.startswith("/lab/p/"):
                try:
                    authority.require(self.path == route, "INVALID_COLLAR", 400)
                    page = rescue.viewer(site, route)
                    status = 200
                except authority.Refusal as refused:
                    page = rescue.unavailable(refused.code)
                    status = refused.status
                except (OSError, RuntimeError, subprocess.TimeoutExpired, sqlite3.Error):
                    page = rescue.unavailable("SOURCE_UNAVAILABLE")
                    status = 503
                self.send_response(status)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.send_header("Content-Length", str(len(page)))
                self.send_header(
                    "Content-Security-Policy",
                    "default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self'; form-action 'none'; base-uri 'none'; frame-ancestors 'none'",
                )
                self.send_header("Cache-Control", "no-store")
                self.send_header("Referrer-Policy", "no-referrer")
                self.end_headers()
                self.wfile.write(page)
                return
            if route.startswith(base + "lab/p/"):
                authority.require(self.path == route, "INVALID_COLLAR", 400)
                return self.reply(200, rescue.passport(site, route.removeprefix(base[:-1])))
            if not route.startswith(base):
                return self.error(404, "SCOPE_UNKNOWN")
            if route.startswith(base + "lab/discovery/"):
                authority.require(self.path == route, "INVALID_REQUEST", 400)
                selection, _ = discovery.resolve(site, route.removeprefix(base + "lab/discovery/"))
                return self.reply(200, selection)
            if route.startswith(base + "lab/inclusion/"):
                if route != self.path:
                    return self.error(400, "INVALID_REQUEST")
                txid = route.removeprefix(base + "lab/inclusion/")
                return self.reply(200, inclusion.inclusion(site, txid))
            if route.startswith(base + "lab/packet/"):
                return self.reply(200, retrieval.packet(site, route.removeprefix(base + "lab/packet/")))
            if route.startswith(base + "envelopes/"):
                return self.reply(200, retrieval.content(site, typed=route.removeprefix(base + "envelopes/")))
            if route.startswith(base + "objects/"):
                if route != self.path:
                    return self.error(400, "INVALID_REQUEST")
                data = retrieval.content(site, digest=route.removeprefix(base + "objects/"))
                return recovery.content_response(self, "object", data)
            if route == base + "lab/offer":
                return self.reply(
                    200,
                    dict(
                        context,
                        expires_at=int(time.time()) + 900,
                        budget=enrollment.BUDGET,
                        fee=enrollment.FEE,
                        max_names=enrollment.MAX_BATCH,
                        sponsorship="registration-only",
                        member_slots=enrollment.SLOTS,
                        member_seal_amount=enrollment.SEAL_AMOUNT,
                        reference=authority.REVISION,
                    ),
                )
            if route.startswith(base + "lab/admissions/"):
                authority.require(self.path == route, "INVALID_REQUEST", 400)
                key = route.removeprefix(base + "lab/admissions/")
                evidence = writers.read(site, key)
                authority.require(key == evidence["event"]["id"], "EVENT_MISMATCH")
                writers.verify(site, evidence["event"], evidence)
                return self.reply(200, evidence)
            if route.startswith(base + "lab/circle/"):
                authority.require(self.path == route, "INVALID_REQUEST", 400)
                name = authority.registered(route.removeprefix(base + "lab/circle/"), "id/staya-o-")
                org = authority.Subject(site, name, authority.observe_view(site, [name]))
                authority.require(
                    authority.profile_kind(org.publication) == authority.ORGANIZATION, "PROFILE_MISMATCH"
                )
                org.selected(authority.ORGANIZATION)
                return self.reply(200, dict(org.summary(), publication=org.publication))
            if route.startswith(base + "lab/section/"):
                authority.require(self.path == route, "INVALID_REQUEST", 400)
                name = authority.actor_name(route.removeprefix(base + "lab/section/"))
                subject = authority.Subject(site, name, authority.observe_view(site, [name]))
                return self.reply(200, subject.private_section_proof())
            if route.startswith(base + "lab/person/"):
                authority.require(self.path == route, "INVALID_REQUEST", 400)
                name = authority.registered(route.removeprefix(base + "lab/person/"), "id/staya-u-")
                subject = authority.Subject(site, name, authority.observe_view(site, [name]))
                authority.require(
                    authority.profile_kind(subject.publication) == authority.PERSON, "PROFILE_MISMATCH"
                )
                profile = subject.selected(authority.PERSON)
                return self.reply(
                    200, dict(subject.summary(), profile=profile["body"], publication=subject.publication)
                )
            if route == base + "capabilities":
                return self.reply(
                    200,
                    dict(
                        context,
                        version="0.1.0-draft.2",
                        classes=["operator"],
                        operations=[
                            "bootstrap",
                            "streams_scope",
                            "archives_root",
                            "objects_digest",
                            "envelopes_type_id",
                        ],
                        proof_source="fixture+namecoin-regtest",
                    ),
                )
            if route.startswith((base + "archives/", base + "lab/directories/", base + "lab/content/")):
                if self.path != route:
                    return self.error(400, "INVALID_REQUEST")
                return recovery.serve(self, site, route.removeprefix(base))
            if route in (base + "bootstrap", base + "lab"):
                if url.query:
                    return self.error(400, "INVALID_REQUEST")
                obs, names = observe(site)
                if route == base + "lab":
                    return self.reply(
                        200,
                        dict(
                            context,
                            observation=obs,
                            names=names,
                            relay_pubkey=public(site),
                            writer_pubkey=public(WRITER),
                        ),
                    )
                # These pointers are deliberately synthetic until current-selection support lands.
                proof = {
                    k: sha(("fixture/" + site + "/" + k).encode())
                    for k in ("statement_id", "statement_addr", "service_binding_addr", "relay_binding_addr")
                }
                return self.reply(
                    200,
                    dict(
                        context,
                        type="staya-bootstrap/1",
                        observation=obs,
                        entries=[{"assignment": entry, "proof": proof}],
                    ),
                )
            if not route.startswith(base + "streams/"):
                return self.error(404, "SCOPE_UNKNOWN")
            try:
                fields = parse_qsl(url.query, strict_parsing=True, keep_blank_values=True, max_num_fields=5)
            except ValueError:
                return self.error(400, "INVALID_REQUEST")
            q = dict(fields)
            required = {"revision", "policy_sha256", "audience"}
            lim = q.get("limit", "25")
            if (
                len(fields) != len(q)
                or not required <= q.keys()
                or set(q) - required - {"limit", "cursor"}
                or not lim.isascii()
                or not lim.isdigit()
                or len(lim) > 3
                or lim.startswith("0")
                or int(lim) > 100
                or not q["revision"].isascii()
                or not q["revision"].isdigit()
                or q["revision"].startswith("0")
            ):
                return self.error(400, "INVALID_REQUEST")
            if q["audience"] != "public":
                return self.error(403, "ACCESS_DENIED")
            if route != base + "streams/" + scope(site):
                return self.error(404, "SCOPE_UNKNOWN")
            obs, _ = observe(site)
            if q["revision"] != str(entry["revision"]):
                return self.error(409, "ASSIGNMENT_CHANGED")
            if q["policy_sha256"] != entry["policy_sha256"]:
                return self.error(409, "POLICY_CHANGED")
            now = int(time.time())
            with sqlite3.connect(store, timeout=5) as db:
                db.execute("DELETE FROM snapshots WHERE deadline<=?", (now,))
                db.execute("DELETE FROM cursors WHERE snapshot NOT IN (SELECT id FROM snapshots)")
                if "cursor" in q:
                    row = db.execute(
                        "SELECT s.id,c.offset,s.data FROM cursors c JOIN snapshots s "
                        "ON s.id=c.snapshot WHERE c.cursor=?",
                        (q["cursor"],),
                    ).fetchone()
                    if not row:
                        return self.error(409, "CURSOR_STALE")
                    snapshot, offset, data = row
                    page = json.loads(data)
                    if page["assignment"] != entry or page["tip"] != obs["block_hash"]:
                        return self.error(409, "CURSOR_STALE")
                    items = page["items"]
                else:
                    events = asyncio.run(read_notes(site))
                    items = [
                        {"origin_scope": tags(event, "staya-scope")[0][2], "event": event}
                        for event in sorted(events, key=lambda x: (-x["created_at"], x["id"]))
                    ]
                    data = encode({"assignment": entry, "tip": obs["block_hash"], "items": items})
                    offset, snapshot = 0, sha(data)
                    db.execute("INSERT OR REPLACE INTO snapshots VALUES (?,?,?)", (snapshot, now + 300, data))
                end = offset + int(lim)
                result = dict(
                    context,
                    type="staya-page/1",
                    scope=scope(site),
                    operator=entry["operator"],
                    observation=obs,
                    revision=entry["revision"],
                    policy_sha256=entry["policy_sha256"],
                    audience="public",
                    snapshot=snapshot,
                    items=items[offset:end],
                )
                if end < len(items):
                    db.execute(
                        "INSERT OR IGNORE INTO cursors VALUES (?,?,?)", (secrets.token_hex(24), snapshot, end)
                    )
                    result["next_cursor"] = db.execute(
                        "SELECT cursor FROM cursors WHERE snapshot=? AND offset=?", (snapshot, end)
                    ).fetchone()[0]
            return self.reply(200, result)

    with ThreadingHTTPServer((HOST, urlsplit(endpoint(site, "http")).port), Handler) as httpd:
        httpd.serve_forever()

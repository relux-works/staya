"""Read-only public HTTP operator with immutable, expiring local cursors."""

import asyncio
import json
import secrets
import sqlite3
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qsl, urlsplit

from chain import STATE, observe
from protocol import HEX, HOST, GENESIS, assignment, encode, endpoint, public, scope, sha, tags, WRITER
from relay import read_notes


def run(site):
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
            self.wfile.write(content)

        def error(self, status, reason):
            return self.reply(status, {"type": "staya-stream-error/1", "code": reason})

        def do_GET(self):
            try:
                self.dispatch()
            except (BrokenPipeError, ConnectionResetError):
                pass
            except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired, sqlite3.Error):
                self.error(503, "SOURCE_UNAVAILABLE")

        def dispatch(self):
            url = urlsplit(self.path)
            route = url.path
            if not route.startswith(base):
                return self.error(404, "SCOPE_UNKNOWN")
            if route == base + "capabilities":
                return self.reply(
                    200,
                    dict(
                        context,
                        version="0.1.0-draft.2",
                        classes=["operator"],
                        operations=["bootstrap", "streams_scope", "archives_root"],
                        proof_source="fixture+namecoin-regtest",
                    ),
                )
            if route.startswith(base + "archives/"):
                from archive import verify_mined

                root = route.removeprefix(base + "archives/")
                if not HEX.fullmatch(root):
                    return self.error(400, "INVALID_REQUEST")
                path = STATE / site / "roots" / (root + ".json")
                if not path.exists():
                    return self.error(404, "SCOPE_UNKNOWN")
                pack = json.loads(path.read_bytes())
                if verify_mined(site, pack, site)[12:] != root:
                    return self.error(503, "SOURCE_UNAVAILABLE")
                return self.reply(200, pack)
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

"""Explicitly requested, state-changing regtest acceptance exercise."""

import asyncio
import json
from copy import deepcopy
from http.client import HTTPConnection
from urllib.parse import urlsplit

from chain import observe, rpc, wait_for
from lab import get, page, pause, resume
from protocol import GENESIS, HOST, SITES, eligible, endpoint, note, public, scope, sign, WRITER
from relay import publish, read_notes
from archive import anchor, verify_mined


def require(ok, what):
    if not ok:
        raise ValueError(what)


def check():
    # Confirm independent node agreement and the public relay identity.
    tips = []
    for site in SITES:
        obs, names = observe(site)
        tips.append(obs["block_hash"])
        require(len(names) == 2 and rpc(site, "getblockhash", 0) == GENESIS, "chain")
        require(get(site, "bootstrap")["observation"]["block_hash"] == tips[-1], "bootstrap")
        conn = HTTPConnection(HOST, urlsplit(endpoint(site, "ws")).port, timeout=5)
        try:
            conn.request("GET", "/", headers={"Accept": "application/nostr+json"})
            info = json.loads(conn.getresponse().read())
            require(info["self"] == public(site) and info["self"] != info["pubkey"], "NIP-11 identity")
        finally:
            conn.close()
    require(tips[0] == tips[1], "node disagreement")
    print("Two operators and both Namecoin views agree", tips[0], flush=True)

    # Public reads, scoped delivery, subscription history and idempotent writes.
    local = note("ge", "Local walk · GE only", 1700000491)
    shared = note("ge", "Partner walk · GE and AM", 1700000492, mirror=True)
    own = note("am", "Local walk · AM only", 1700000493)
    first = page("ge", limit=1)
    cursor = first["next_cursor"]
    before = page("ge", limit=1, cursor=cursor)
    for site, event in [("ge", local), ("ge", shared), ("am", own)]:
        require(asyncio.run(publish(site, event))[0], "authorized publication")
    ok, message = asyncio.run(publish("ge", local))
    require(ok and message.startswith("duplicate:"), "duplicate write")
    require(before["items"] == page("ge", limit=1, cursor=cursor)["items"], "stable continuation")
    require(page("am", 409, cursor=cursor)["code"] == "CURSOR_STALE", "cross-origin cursor")
    require(page("ge", 409, revision=10)["code"] == "ASSIGNMENT_CHANGED", "revision")
    require(page("ge", 409, policy_sha256="0" * 64)["code"] == "POLICY_CHANGED", "policy")
    require(page("ge", 403, audience="members")["code"] == "ACCESS_DENIED", "private projection")
    require(page("ge", 400, limit=101)["code"] == "INVALID_REQUEST", "limit")
    print("NIP-01, NIP-11, NIP-42, duplicate and pagination checks passed", flush=True)

    # None of these ineligible lab events may be retained as a note.
    marked = sign(
        WRITER,
        1,
        [["staya-scope", "1", scope("ge")], ["staya-audience", "1", "members"]],
        "Restricted fixture",
    )
    wrong = note("am", "Other destination")
    damaged = dict(local, content="changed text")
    for event, auth, reason in [
        (marked, True, "restricted:"),
        (wrong, True, "restricted:"),
        (damaged, True, "invalid:"),
        (note("ge", "Unsigned connection"), False, "auth-required:"),
    ]:
        allowed, reply = asyncio.run(publish("ge", event, authenticate=auth))
        require(not allowed and reply.startswith(reason), "unexpected relay admission")
    notes = asyncio.run(read_notes("ge"))
    require(marked not in notes and wrong not in notes and damaged not in notes, "refused body persisted")
    require(sum(e["id"] == local["id"] for e in notes) == 1, "replay changed cardinality")
    require(all(eligible("ge", e) for e in notes) and own not in notes, "GE origin filter")
    wait_for(lambda: shared in asyncio.run(read_notes("am")), 20)

    # Disconnect the original HTTP and WS processes. The retained copy stays readable.
    pause("ge")
    try:
        try:
            get("ge", "bootstrap")
        except OSError:
            pass
        else:
            raise ValueError("GE endpoint did not stop")
        peer = asyncio.run(read_notes("am"))
        require(local not in peer and shared in peer and own in peer, "AM retention and mirror opt-in")
        require(shared in [x["event"] for x in page("am", limit=100)["items"]], "AM HTTP mirror")
    finally:
        resume("ge")
    require(local in asyncio.run(read_notes("ge")), "GE durable recovery")
    print("Scope, consent, outage, restart and exact mirror bytes passed", flush=True)

    # Test the archive digest independently of the node that mined it.
    for site in SITES:
        pack = anchor(site)
        root = verify_mined(site, pack)[12:]
        require(get(site, "archives/" + root) == pack, "root lookup")
        bad = deepcopy(pack)
        bad["events"][0]["content"] += "!"
        try:
            verify_mined(site, bad)
        except ValueError as exc:
            require(str(exc) == "invalid public batch", "unexpected archive error")
        else:
            raise ValueError("altered archive accepted")
    print("Both SLSC payloads confirmed. Changed bytes rejected.", flush=True)

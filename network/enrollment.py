"""Bounded test-coin sponsorship and idempotent publication of holder-signed changes."""

import fcntl
import json
import sqlite3
import time
from contextlib import closing
from http.client import HTTPConnection
from urllib.parse import urlsplit

from coincurve import PublicKey

import authority as auth
import inclusion
from authority import actor_name, fields, hex64, require, sl
from chain import STATE, ensure_lease, mine, observe, rpc
from protocol import GENESIS, HOST, encode, endpoint, sha

BUDGET = 20_000_000
FEE = 200_000
MAX_BATCH = 4
SEAL_AMOUNT = 1_000_000
SLOTS = 8


def journal():
    db = sqlite3.connect(STATE / "ge" / "enrollment.sqlite", timeout=10)
    db.execute(
        "CREATE TABLE IF NOT EXISTS requests (op TEXT, phase TEXT, fingerprint TEXT, body BLOB, PRIMARY KEY(op,phase))"
    )
    db.execute(
        "CREATE TABLE IF NOT EXISTS rolls (prior TEXT PRIMARY KEY, name TEXT, txid TEXT, raw TEXT, packet BLOB)"
    )
    return db


def cached(db, op, phase, request=None):
    row = db.execute("SELECT fingerprint,body FROM requests WHERE op=? AND phase=?", (op, phase)).fetchone()
    if not row:
        return None
    if request is not None:
        require(row[0] == sha(encode(request)), "OPERATION_CONFLICT", 409)
    return json.loads(row[1])


def record(db, op, phase, request, data):
    with db:
        db.execute("INSERT INTO requests VALUES (?,?,?,?)", (op, phase, sha(encode(request)), encode(data)))


def known(txid):
    try:
        return rpc("ge", "getrawtransaction", hex64(txid), "true")
    except RuntimeError as err:
        if "error code: -5\n" in str(err):
            return None
        raise


def broadcast(raw):
    parsed = sl.parse_raw_tx(bytes.fromhex(raw))
    txid = parsed["txid"]
    saved = known(txid)
    if saved:
        require(saved["hex"] == raw, "OPERATION_CONFLICT", 409)
        return saved.get("confirmations", 0)
    trial = rpc("ge", "testmempoolaccept", json.dumps([raw]))[0]
    require(trial["txid"] == txid and trial.get("allowed"), "REGTEST_TX_REFUSED")
    require(rpc("ge", "sendrawtransaction", raw) == txid, "CHAIN_MISMATCH")
    return 0


def available(name):
    try:
        return bool(
            rpc("ge", "name_show", actor_name(name), json.dumps({"allowExpired": True})).get("expired")
        )
    except RuntimeError as err:
        if "name never existed" in str(err):
            return True
        raise


def sign_funding(outputs):
    blank = rpc("ge", "createrawtransaction", "[]", json.dumps(outputs))
    funded = rpc("ge", "fundrawtransaction", blank)
    require(funded["fee"] <= 0.02, "FUNDING_LIMIT")
    signed = rpc("ge", "signrawtransactionwithwallet", funded["hex"])
    require(signed["complete"], "SPONSOR_UNAVAILABLE", 503)
    return signed["hex"]


def circle_funding(outputs):
    # The regtest mining wallet can hold legacy outputs. Create a dedicated
    # SegWit parent so the transaction that creates the seals satisfies W.
    address = rpc("ge", "getnewaddress", "", "bech32")
    script = rpc("ge", "getaddressinfo", address)["scriptPubKey"]
    require(script.startswith("0014") and len(script) == 44, "CHAIN_SCRIPT_UNSUPPORTED")
    sats = BUDGET + SLOTS * SEAL_AMOUNT + FEE
    parent = sign_funding([{address: sats / 100_000_000}])
    source = sl.parse_raw_tx(bytes.fromhex(parent))
    selected = [v for v in source["vout"] if v["script_pubkey"].hex() == script and v["value_sat"] == sats]
    require(len(selected) == 1, "FUNDING_LIMIT")
    coin = {"txid": source["txid"], "vout": selected[0]["n"]}
    blank = rpc("ge", "createrawtransaction", json.dumps([coin]), json.dumps(outputs))
    prev = [dict(coin, scriptPubKey=script, amount=sats / 100_000_000)]
    child = rpc("ge", "signrawtransactionwithwallet", blank, json.dumps(prev), "ALL")
    require(child["complete"], "SPONSOR_UNAVAILABLE", 503)
    tx = sl.parse_raw_tx(bytes.fromhex(child["hex"]))
    require(len(tx["vin"]) == 1 and sum(x["value_sat"] for x in tx["vout"]) == sats - FEE, "FUNDING_LIMIT")
    vin = tx["vin"][0]
    require(
        vin["prev_txid"] == coin["txid"]
        and vin["prev_vout"] == coin["vout"]
        and not vin["script_sig"]
        and len(vin["witness"]) == 2
        and vin["witness"][0][-1:] == b"\x01"
        and "0014" + sl.hash160(vin["witness"][1]).hex() == script,
        "CHAIN_TX_CONSTRUCTION",
    )
    return parent, child["hex"]


def funding_targets(req):
    recipients = {}
    destinations = []
    for item in req["recipients"]:
        fields(item, ("name", "pubkey", "actor"))
        name = actor_name(item["name"])
        require(name not in recipients and available(name), "NAME_IN_USE", 409)
        raw = bytes.fromhex(item["pubkey"])
        require(len(raw) == 33 and PublicKey(raw).format() == raw, "WIRE_KEY")
        script = "0014" + sl.hash160(raw).hex()
        require(script not in [r["program"] for r in recipients.values()], "DUPLICATE_ADDRESS")
        destinations.append((raw.hex(), BUDGET))
        recipients[name] = {"program": script, "actor": hex64(item["actor"])}
    keys = req.get("seal_keys", [])
    orgs = [
        n
        for n in recipients
        if n.startswith("id/staya-o-") or (n.startswith("staya/") and "seal_keys" in req)
    ]
    require(
        isinstance(keys, list)
        and (
            (len(keys) == SLOTS and len(orgs) == len(recipients) == 1)
            or ("seal_keys" not in req and not orgs)
        ),
        "FUNDING_LIMIT",
    )
    seals = []
    programs = {entry["program"] for entry in recipients.values()}
    for pk in keys:
        raw = bytes.fromhex(pk)
        require(len(raw) == 33 and PublicKey(raw).format().hex() == pk, "WIRE_KEY")
        program = "0014" + sl.hash160(raw).hex()
        require(program not in programs, "DUPLICATE_ADDRESS")
        programs.add(program)
        destinations.append((pk, SEAL_AMOUNT))
        seals.append({"program": program})
    return recipients, seals, destinations


def sponsor(req):
    fields(req, ("operation", "expires_at", "network", "genesis", "budget", "recipients"), ("seal_keys",))
    op = hex64(req["operation"])
    require(req["network"] == auth.NETWORK and req["genesis"] == GENESIS, "CHAIN_MISMATCH")
    require(req["budget"] == BUDGET and 1 <= len(req["recipients"]) <= MAX_BATCH, "FUNDING_LIMIT")
    with (STATE / "mine.lock").open("a") as lock, closing(journal()) as db:
        fcntl.flock(lock, fcntl.LOCK_EX)
        require(not cached(db, op, "holder-fund"), "OPERATION_CONFLICT", 409)
        prepared = cached(db, op, "fund", req)
        if not prepared:
            require(int(time.time()) < req["expires_at"] <= int(time.time()) + 1800, "OFFER_EXPIRED", 409)
            require(
                db.execute("SELECT count(*) FROM requests WHERE phase='fund'").fetchone()[0] < 64,
                "SPONSOR_BUDGET_EXHAUSTED",
                409,
            )
            observe("ge")
            recipients, seals, destinations = funding_targets(req)
            outputs = []
            for pk, amount in destinations:
                descriptor = rpc("ge", "getdescriptorinfo", f"wpkh({pk})")["descriptor"]
                address = rpc("ge", "deriveaddresses", descriptor)[0]
                outputs.append({address: amount / 100_000_000})
            before_issue(db, 17 if seals else 16)
            parent, raw = circle_funding(outputs) if seals else (None, sign_funding(outputs))
            tx = sl.parse_raw_tx(bytes.fromhex(raw))
            for entry in recipients.values():
                matches = [out for out in tx["vout"] if out["script_pubkey"].hex() == entry["program"]]
                require(len(matches) == 1 and matches[0]["value_sat"] == BUDGET, "FUNDING_LIMIT")
                entry.update(txid=tx["txid"], vout=matches[0]["n"], value=BUDGET)
            prepared = {"funding": recipients, "raw": raw}
            if seals:
                prepared["parent"] = parent
                for entry in seals:
                    matches = [out for out in tx["vout"] if out["script_pubkey"].hex() == entry["program"]]
                    require(len(matches) == 1 and matches[0]["value_sat"] == SEAL_AMOUNT, "FUNDING_LIMIT")
                    entry.update(txid=tx["txid"], vout=matches[0]["n"], value=SEAL_AMOUNT)
                prepared["seals"] = seals
            # Retain the precise transaction before any external effect.
            record(db, op, "fund", req, prepared)
        if "parent" in prepared and broadcast(prepared["parent"]) == 0:
            mine(1)
        if broadcast(prepared["raw"]) == 0:
            mine(1)
        result = {
            "operation": op,
            "network": auth.NETWORK,
            "genesis": GENESIS,
            "funding": prepared["funding"],
        }
        if "seals" in prepared:
            result["seals"] = prepared["seals"]
        return result


def checked_deposit(txid, program, value):
    """Read an existing regular coin. Both observers must see the same unspent output."""
    hex64(txid)
    require(
        isinstance(program, str) and program.startswith("0014") and len(program) == 44, "DEPOSIT_MISMATCH"
    )
    require(
        type(value) is int and value in (BUDGET + FEE, 2 * BUDGET + FEE, BUDGET + SLOTS * SEAL_AMOUNT + FEE),
        "FUNDING_LIMIT",
    )
    view, _ = observe("ge")
    peer, _ = observe("am")
    require(peer["block_hash"] == view["block_hash"], "TIP_CHANGED", 503)
    tx = known(txid)
    require(tx and tx.get("confirmations", 0) >= 1 and tx.get("blockhash"), "DEPOSIT_UNCONFIRMED", 409)
    raw = bytes.fromhex(tx["hex"])
    require(1 <= len(raw) <= 400000, "WIRE_SIZE")
    decoded = sl.parse_raw_tx(raw)
    require(
        decoded["txid"] == txid
        and decoded["version"] in (1, 2)
        and all(v["prev_txid"] != "0" * 64 for v in decoded["vin"]),
        "DEPOSIT_MISMATCH",
    )
    matches = [v for v in decoded["vout"] if v["script_pubkey"].hex() == program]
    require(len(matches) == 1 and matches[0]["value_sat"] == value, "DEPOSIT_MISMATCH")
    out = dict(txid=txid, vout=matches[0]["n"], program=program, value=value)
    for site in ("ge", "am"):
        utxo = rpc(site, "gettxout", txid, out["vout"], "true")
        require(isinstance(utxo, dict), "DEPOSIT_SPENT", 409)
        require(
            utxo.get("bestblock") == view["block_hash"]
            and utxo["confirmations"] > 0
            and utxo["scriptPubKey"]["hex"] == program
            and not utxo["coinbase"],
            "TIP_CHANGED",
            503,
        )
    return view, out, tx, raw


def deposit(req):
    """Read-only lookup for a wallet-generated payment destination."""
    fields(req, ("network", "genesis", "txid", "program", "value"))
    require(req["network"] == auth.NETWORK and req["genesis"] == GENESIS, "CHAIN_MISMATCH")
    view, out, tx, raw = checked_deposit(req["txid"], req["program"], req["value"])
    proof = inclusion.make_proof("ge", out["txid"], tx, raw)
    require(rpc("ge", "getbestblockhash") == view["block_hash"], "TIP_CHANGED", 503)
    return dict(observation=view, output=out, transaction=proof)


def holder_funding(req):
    """Relay only a holder-signed, exact-value split. No sponsor wallet operation."""
    fields(
        req,
        ("operation", "expires_at", "network", "genesis", "budget", "recipients", "holder"),
        ("seal_keys",),
    )
    op = hex64(req["operation"])
    require(req["network"] == auth.NETWORK and req["genesis"] == GENESIS, "CHAIN_MISMATCH")
    require(req["budget"] == BUDGET and 1 <= len(req["recipients"]) <= 2, "FUNDING_LIMIT")
    fields(req["holder"], ("split",))
    split = req["holder"]["split"]
    fields(split, ("source", "txid", "raw"))
    source = split["source"]
    fields(source, ("txid", "vout", "program", "value"))
    require(type(source["vout"]) is int and 0 <= source["vout"] < 2**32, "DEPOSIT_MISMATCH")
    with (STATE / "mine.lock").open("a") as lock, closing(journal()) as db:
        fcntl.flock(lock, fcntl.LOCK_EX)
        require(not cached(db, op, "fund"), "OPERATION_CONFLICT", 409)
        prepared = cached(db, op, "holder-fund", req)
        if not prepared:
            recipients, seals, _ = funding_targets(req)
            amount = len(recipients) * BUDGET + len(seals) * SEAL_AMOUNT + FEE
            require(source["value"] == amount, "FUNDING_LIMIT")
            _, coin, _, _ = checked_deposit(source["txid"], source["program"], amount)
            require(coin == source, "DEPOSIT_MISMATCH")
            raw = split["raw"]
            require(isinstance(raw, str) and len(raw) <= 4096, "WIRE_SIZE")
            tx = sl.parse_raw_tx(bytes.fromhex(raw))
            expected = [*recipients.values(), *seals]
            require(
                tx["version"] == 2
                and tx["locktime"] == 0
                and len(tx["vin"]) == 1
                and len(tx["vout"]) == len(expected)
                and tx["txid"] == hex64(split["txid"]),
                "WRONG_TEMPLATE",
            )
            verify_input(tx, coin)
            for i, (expected_output, actual) in enumerate(zip(expected, tx["vout"])):
                due = BUDGET if i < len(recipients) else SEAL_AMOUNT
                require(
                    actual["value_sat"] == due
                    and actual["script_pubkey"].hex() == expected_output["program"]
                    and expected_output["program"] != coin["program"],
                    "FUNDING_LIMIT",
                )
                expected_output.update(value=due, txid=tx["txid"], vout=i)
            prepared = dict(raw=raw, funding=recipients)
            if seals:
                prepared["seals"] = seals
            # An interrupted relay resumes this exact signed byte string.
            record(db, op, "holder-fund", req, prepared)
        if not known(split["txid"]):
            before_issue(db, 1)
        if broadcast(prepared["raw"]) == 0:
            mine(1)
        result = dict(operation=op, network=auth.NETWORK, genesis=GENESIS, funding=prepared["funding"])
        if "seals" in prepared:
            result["seals"] = prepared["seals"]
        return result


def verify_input(tx, prev):
    vin = tx["vin"][0]
    require(
        vin["prev_txid"] == prev["txid"]
        and vin["prev_vout"] == prev["vout"]
        and vin["sequence"] == 0xFFFFFFFD
        and vin["script_sig"] == b"",
        "WRONG_PREDECESSOR",
    )
    require(
        len(vin["witness"]) == 2
        and vin["witness"][0][-1:] == b"\x01"
        and "0014" + sl.hash160(vin["witness"][1]).hex() == prev["program"],
        "NAME_WRITER_UNVERIFIED",
    )
    sig, key = vin["witness"]
    digest = sl.compute_bip143_sighash(tx, 0, b"\x76\xa9\x14" + sl.hash160(key) + b"\x88\xac", prev["value"])
    try:
        verified = len(key) == 33 and PublicKey(key).verify(sig[:-1], digest, hasher=None)
    except ValueError:
        verified = False
    require(verified, "NAME_WRITER_UNVERIFIED")


def parse_spend(raw, prev, expected_script=None, *, seal_return=None):
    require(isinstance(raw, str) and len(raw) <= 4096)
    tx = sl.parse_raw_tx(bytes.fromhex(raw))
    require(
        tx["version"] == (2 if seal_return else 0x7100)
        and tx["locktime"] == 0
        and len(tx["vin"]) == len(tx["vout"]) == 1,
        "WRONG_TEMPLATE",
    )
    verify_input(tx, prev)
    out = tx["vout"][0]
    if seal_return:
        require(
            prev["value"] == SEAL_AMOUNT
            and out["value_sat"] == SEAL_AMOUNT - FEE
            and out["script_pubkey"].hex() == seal_return,
            "FUNDING_LIMIT",
        )
        return tx["txid"], None
    require(out["value_sat"] == prev["value"] - FEE and out["value_sat"] >= 1_000_000, "FUNDING_LIMIT")
    details = sl.parse_name_output_raw(out["script_pubkey"])
    require(details and details["minimal_pushes"], "NAME_VALUE_INVALID")
    program = details["trailing_script_pubkey"]
    require(program.startswith("0014") and len(program) == 44, "NAME_WRITER_UNVERIFIED")
    if expected_script is not None:
        require(out["script_pubkey"] == expected_script, "NAME_VALUE_INVALID")
    return {"txid": tx["txid"], "vout": 0, "program": program, "value": out["value_sat"]}, details


def spend_seal(req):
    """Only return one prefunded individual seal to its original registered organization key."""
    fields(req, ("operation", "transaction"))
    op = hex64(req["operation"])
    raw = req["transaction"]
    require(isinstance(raw, str) and len(raw) <= 4096)
    tx = sl.parse_raw_tx(bytes.fromhex(raw))
    require(len(tx["vin"]) == 1, "WRONG_TEMPLATE")
    vin = tx["vin"][0]
    with (STATE / "mine.lock").open("a") as lock, closing(journal()) as db:
        fcntl.flock(lock, fcntl.LOCK_EX)
        prepared = cached(db, op, "spend-member-seal", req)
        if not prepared:
            for (body,) in db.execute("SELECT body FROM requests WHERE phase IN ('fund','holder-fund')"):
                data = json.loads(body)
                prev = next(
                    (
                        x
                        for x in data.get("seals", ())
                        if x["txid"] == vin["prev_txid"] and x["vout"] == vin["prev_vout"]
                    ),
                    None,
                )
                if prev:
                    destination = next(iter(data["funding"].values()))["program"]
                    txid, _ = parse_spend(raw, prev, seal_return=destination)
                    prepared = dict(operation=op, txid=txid)
                    break
            require(prepared, "SEAL_UNAVAILABLE", 503)
            record(db, op, "spend-member-seal", req, prepared)
        if not known(prepared["txid"]):
            before_issue(db, 1)
        if broadcast(raw) == 0:
            mine(1)
    return dict(prepared, mirrored=replicate())


def lease_steps(packet, previous, renewals):
    # Preauthorized spends may change only the output key and bounded fee.
    require(isinstance(renewals, list) and len(renewals) <= 8, "FUNDING_LIMIT")
    value = sl.jcs_encode(auth.publication_value(packet["publication"]))
    for raw in renewals:
        out, details = parse_spend(raw, previous)
        require(
            details["op"] == "NAME_UPDATE"
            and details["name_bytes"] == packet["name"].encode()
            and details["value_bytes"] == value
            and out["program"] != previous["program"],
            "NAME_WRITER_UNVERIFIED",
        )
        yield {
            "prior": previous["txid"],
            "name": packet["name"],
            "txid": out["txid"],
            "raw": raw,
            "packet": dict(packet, txid=out["txid"]),
        }
        previous = out


def before_issue(db, ahead, skip=()):
    ensure_lease(ahead=ahead + 1)
    # The full plan is persisted before use. A crash between confirmation and
    # indexing can therefore be recovered from the same signed bytes.
    ready = []
    for (name,) in db.execute("SELECT DISTINCT name FROM rolls"):
        if name in skip:
            continue
        tip = rpc("ge", "name_show", name, '{"allowExpired":true}')
        if tip.get("expired"):
            continue
        recovery = db.execute("SELECT packet FROM rolls WHERE txid=?", (tip["txid"],)).fetchone()
        if recovery:
            # Only an interrupted local roll needs recovery. Rechecking every
            # already indexed signature on each new block scales with all wallets.
            with closing(auth.database("ge")) as evidence:
                existing = evidence.execute(
                    "SELECT packet FROM evidence WHERE txid=?", (tip["txid"],)
                ).fetchone()
            if existing:
                require(existing[0] == recovery[0], "EVIDENCE_CONFLICT", 409)
            else:
                auth.collect("ge", json.loads(recovery[0]))
        if tip["expires_in"] > ahead + 4:
            continue
        row = db.execute(
            "SELECT raw,packet FROM rolls WHERE prior=? AND name=?", (tip["txid"], name)
        ).fetchone()
        if row:
            ready.append(row)
    if ready:
        for raw, _ in ready:
            broadcast(raw)
        mine(1)
        for _, data in ready:
            auth.collect("ge", json.loads(data))


def status(site, request):
    fields(request, ("names",))
    names = request["names"]
    require(isinstance(names, list) and 1 <= len(names) <= MAX_BATCH)
    response = {}
    for name in names:
        address = rpc(site, "name_show", actor_name(name), '{"allowExpired":true}')
        require(not address["expired"], "NAME_EXPIRED", 410)
        response[name] = {field: address[field] for field in ("txid", "height", "expires_in")}
    return response


def validate_changes(db, op, changes):
    funded = (cached(db, op, "fund") or cached(db, op, "holder-fund") or {}).get("funding", {})
    commits = []
    packets = []
    rolls = []
    names = set()
    for change in changes:
        fields(change, ("publication", "transaction"), ("commit", "renewals"))
        pub = change["publication"]
        value = auth.validate_publication(pub)
        name = pub["name"]
        require(name not in names, "NAME_IN_USE", 409)
        names.add(name)
        alias = name.encode()
        actor = pub["controller"]["payload"]["actor_id"]
        if "commit" in change:
            auth.validate_transition(pub, None, None)
            require(name in funded and funded[name]["actor"] == actor, "WRONG_RECIPIENT")
            require(available(name), "NAME_IN_USE", 409)
            coin = funded[name]
            out, body = parse_spend(change["commit"], coin)
            require(body["op"] == "NAME_NEW" and out["program"] == coin["program"], "NAME_WRITER_UNVERIFIED")
            final, details = parse_spend(change["transaction"], out)
            require(
                details["op"] == "NAME_FIRSTUPDATE" and final["program"] == out["program"],
                "NAME_WRITER_UNVERIFIED",
            )
            salt = details["rand_bytes"]
            require(len(salt) == 20 and body["hash20"] == sl.hash160(salt + alias).hex(), "BAD_COMMITMENT")
            commits.append(change["commit"])
            registration = final["txid"]
        else:
            existing, bundle = auth.history("ge", name)
            require(existing["publication"]["controller"]["payload"]["actor_id"] == actor, "WRONG_RECIPIENT")
            prev = existing["txid"]
            old = sl.parse_raw_tx(bytes.fromhex(known(prev)["hex"]))["vout"][0]
            parsed = sl.parse_name_output_raw(old["script_pubkey"])
            old_program = parsed["trailing_script_pubkey"]
            final, details = parse_spend(
                change["transaction"], dict(txid=prev, vout=0, program=old_program, value=old["value_sat"])
            )
            require(
                details["op"] == "NAME_UPDATE" and old_program != final["program"], "NAME_WRITER_UNVERIFIED"
            )
            if auth.validate_transition(pub, existing["publication"], final["program"]):
                check_handover_contact(pub, changes)
            old_pin = auth.publication_value(existing["publication"])
            require(
                old_pin == auth.publication_value(pub)
                or pub["manifest"]["payload"]["seq"] > old_pin["m"]["s"],
                "MANIFEST_ROLLBACK",
            )
            registration = existing["registration"]
        require(details["name_bytes"] == alias and details["value_bytes"] == value, "NAME_VALUE_INVALID")
        packet = dict(name=name, registration=registration, txid=final["txid"], publication=pub)
        packets.append(packet)
        rolls.extend(lease_steps(packet, final, change.get("renewals", [])))
    require(set(funded) == {c["publication"]["name"] for c in changes if "commit" in c}, "WRONG_RECIPIENT")
    return commits, packets, rolls


def check_handover_contact(pet, changes):
    """The successor's fresh bilateral contact must be part of the prepared batch."""
    card = next(r["body"] for r in pet["records"] if "body" in r)
    route = card["routes"][0]
    manager = next((c["publication"] for c in changes if c["publication"]["name"] == route["name"]), None)
    require(manager is not None, "CONTACT_MISMATCH")
    profile = next((r["body"] for r in manager["records"] if "body" in r), {})
    require(
        profile.get("inbox_key") == route["inbox_key"] and profile.get("actor_id") == route["actor_id"],
        "CONTACT_MISMATCH",
    )
    link_id = route["subject_statement_id"]
    for pub, peer, direction in ((pet, manager, "subject"), (manager, pet, "manager")):
        other = peer["controller"]["payload"]
        for rec in pub["records"]:
            p = rec["envelope"]["payload"]
            subject = p["subject"]
            if (
                subject.get("peer_actor_id") != other["actor_id"]
                or subject.get("direction_role") != direction
            ):
                continue
            require(subject["peer_controller_epoch"] == other["controller_epoch"], "CONTACT_MISMATCH")
            require("contact" in subject.get("roles", ()), "CONTACT_MISMATCH")
            match = sl.object_id(p) if direction == "subject" else subject["managed_statement_id"]
            require(match == link_id, "CONTACT_MISMATCH")
            break
        else:
            raise auth.Refusal("CONTACT_MISMATCH")


def publish(req):
    fields(req, ("operation", "changes"))
    op = hex64(req["operation"])
    changes = req["changes"]
    require(1 <= len(changes) <= MAX_BATCH)
    with (STATE / "mine.lock").open("a") as lock, closing(journal()) as db:
        fcntl.flock(lock, fcntl.LOCK_EX)
        done = cached(db, op, "done", req)
        if done:
            return done
        observe("ge")
        planned = cached(db, op, "plan", req)
        if not planned:
            commits, packets, rolls = validate_changes(db, op, changes)
            planned = {"commits": commits, "packets": packets, "rolls": rolls}
            record(db, op, "plan", req, planned)
        if planned["commits"]:
            before_issue(db, 14, {p["name"] for p in planned["packets"]})
            confirmations = [broadcast(raw) for raw in planned["commits"]]
            if min(confirmations) < 13:
                mine(13 - min(confirmations))
        else:
            before_issue(db, 1, {p["name"] for p in planned["packets"]})
        depths = [broadcast(c["transaction"]) for c in changes]
        if min(depths) < 1:
            mine(1)
        ensure_lease()
        for packet in planned["packets"]:
            auth.collect("ge", packet)
        with db:
            for roll in planned.get("rolls", []):
                db.execute(
                    "INSERT OR REPLACE INTO rolls VALUES (?,?,?,?,?)",
                    (roll["prior"], roll["name"], roll["txid"], roll["raw"], encode(roll["packet"])),
                )
        reply = {
            "operation": op,
            "names": [{k: i[k] for k in ("name", "registration", "txid")} for i in planned["packets"]],
        }
        record(db, op, "done", req, reply)
        return reply


def replicate():
    """Copy confirmed public evidence over HTTP. A paused peer can catch up later."""
    with closing(auth.database("ge")) as db:
        db.execute("CREATE TABLE IF NOT EXISTS mirrored (txid TEXT PRIMARY KEY)")
        rows = db.execute(
            "SELECT txid,packet FROM evidence WHERE txid NOT IN (SELECT txid FROM mirrored) ORDER BY height,txid"
        ).fetchall()
        for txid, packet in rows:
            conn = HTTPConnection(HOST, urlsplit(endpoint("am", "http")).port, timeout=15)
            try:
                conn.request(
                    "POST",
                    "/staya/v1/lab/proofs",
                    packet,
                    {"Content-Type": "application/json", "X-Staya-Lab": "regtest"},
                )
                res = conn.getresponse()
                res.read()
                if res.status != 200:
                    return False
                with db:
                    db.execute("INSERT OR IGNORE INTO mirrored VALUES (?)", (txid,))
            except (OSError, RuntimeError):
                return False
            finally:
                conn.close()
    return True

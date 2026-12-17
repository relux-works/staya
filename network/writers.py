"""Admission-time, key-specific public posting in the registered regtest room."""

import json
import sqlite3
from contextlib import closing
from http.client import HTTPConnection
from urllib.parse import urlsplit

import authority as auth
from authority import fields, require, sl
from chain import STATE, rpc
from protocol import (
    GENESIS,
    HOST,
    WRITER,
    assignment,
    eligible,
    encode,
    endpoint,
    public,
    scope,
    sha,
    sign,
    signed,
    tags,
)

LIMIT = 6
WINDOW = 10
TYPE = "staya-lab-publication/1"


def personal(event):
    return event["pubkey"] != public(WRITER)


def identity(event):
    require(eligible("ge", event) and personal(event), "AUTH_KEY_UNPINNED")
    _, _, alias, actor, registration, txid, _, binding = tags(event, "staya-actor")[0]
    return auth.actor_name(alias), actor, registration, txid, binding


def binding_for(event, packet):
    alias, actor, registration, txid, binding = identity(event)
    fields(packet, ("name", "txid", "registration", "publication"))
    pub = packet["publication"]
    p = pub["controller"]["payload"]
    require(
        packet["name"] == pub["name"] == alias
        and packet["txid"] == txid
        and packet["registration"] == registration
        and p["actor_id"] == actor
        and p["controller_epoch"] == 1,
        "AUTH_KEY_UNPINNED",
    )
    for rec, cert in auth.certs(pub):
        env = rec["envelope"]
        data = env["payload"]
        if data["type"] == "seallink-transport-binding/2" and sl.object_id(data) == binding:
            require(
                data["key_data"] == event["pubkey"]
                and data["transport"] == "nostr"
                and data["purpose"] == "signing"
                and data["endpoint"] == endpoint("ge", "ws"),
                "AUTH_KEY_UNPINNED",
            )
            return env, cert
    raise auth.Refusal("AUTH_KEY_UNPINNED")


def stamp(event, height, block_hash):
    return dict(
        type=TYPE,
        network=auth.NETWORK,
        genesis=GENESIS,
        publisher="ge",
        scope=scope("ge"),
        revision=assignment("ge")["revision"],
        event_id=event["id"],
        event_sha256=sha(encode(event)),
        height=height,
        block_hash=block_hash,
    )


def admit(event):
    alias = identity(event)[0]
    who = auth.Subject("ge", alias, auth.observe_view("ge", [alias]))
    env, proof = binding_for(event, who.packet)
    auth.checked(
        who.verifier.verify_transport_binding_v2(
            env, alias, who.chain, who.bundle, cert_proof=proof, require_current_cert=True
        )
    )
    receipt = stamp(event, who.chain.tip_height, who.chain.tip_hash)
    witness = sign("ge", 1, [["staya-publication", "1", sha(encode(receipt))]], TYPE)
    return dict(event=event, receipt=receipt, witness=witness, packet=who.packet)


def verify(site, event, evidence):
    """Validate a confirmed past binding without treating it as live posting authority."""
    fields(evidence, ("event", "receipt", "witness", "packet"))
    require(evidence["event"] == event, "EVENT_MISMATCH")
    receipt, witness, packet = evidence["receipt"], evidence["witness"], evidence["packet"]
    height, block_hash = receipt["height"], auth.hex64(receipt["block_hash"])
    require(type(height) is int and 0 < height < 1 << 53 and receipt == stamp(event, height, block_hash))
    require(
        signed(witness)
        and witness["pubkey"] == public("ge")
        and witness["kind"] == 1
        and witness["content"] == TYPE
        and witness["tags"] == [["staya-publication", "1", sha(encode(receipt))]],
        "UNVERIFIED_ADMISSION",
    )
    require(rpc(site, "getblockhash", height) == block_hash, "CHAIN_MISMATCH")
    alias, _, registration, txid, _ = identity(event)
    value = auth.validate_publication(packet["publication"])
    env, _ = binding_for(event, packet)
    require(env["payload"]["not_before"] <= height < env["payload"]["not_after"], "CRED_WINDOW_CLOSED")
    # Name history is supplied by the receiving node. Match the actual
    # registration and the exact update in force at the relay's observation.
    history = [row for row in rpc(site, "name_history", alias) if row["height"] <= height]
    require(
        history
        and history[-1]["txid"] == txid
        and history[-1]["value"].encode() == value
        and 0 <= height - history[-1]["height"] < 30,
        "MANIFEST_MISMATCH",
    )
    for row in reversed(history):
        raw = rpc(site, "getrawtransaction", row["txid"], "true")
        require(raw.get("confirmations", 0) > 0, "CHAIN_MISMATCH")
        script = bytes.fromhex(raw["vout"][row["vout"]]["scriptPubKey"]["hex"])
        update = sl.parse_name_output_raw(script)
        if update and update["op"] == "NAME_FIRSTUPDATE":
            require(row["txid"] == registration and row["vout"] == 0, "REGISTRATION_MISMATCH")
            return
    raise auth.Refusal("REGISTRATION_MISMATCH")


def read(site, key):
    auth.hex64(key)
    with closing(sqlite3.connect(STATE / site / "relay.sqlite", timeout=6)) as db:
        row = db.execute("SELECT evidence FROM admissions WHERE id=?", (key,)).fetchone()
    if row:
        return json.loads(row[0])
    for publisher in ("ge", "am"):
        path = STATE / site / "replicas" / publisher / "authors" / (key + ".json")
        if path.exists():
            return json.loads(path.read_bytes())
    raise auth.Refusal("PROOF_UNAVAILABLE", 404)


def fetch(peer, event):
    conn = HTTPConnection(HOST, urlsplit(endpoint(peer, "http")).port, timeout=12)
    try:
        conn.request("GET", "/staya/v1/lab/admissions/" + auth.hex64(event["id"]))
        res = conn.getresponse()
        require(res.status == 200 and res.getheader("X-Staya-Lab") == "synthetic", "PROOF_UNAVAILABLE", 503)
        raw = res.read(2_097_153)
        require(len(raw) <= 2_097_152, "WIRE_SIZE")
        return json.loads(raw)
    finally:
        conn.close()


def mirror(event):
    proof = fetch("ge", event)
    verify("am", event, proof)
    return proof

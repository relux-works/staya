"""Bridge to the pinned SealLink v2 reference. Reads are rebuilt from a local node."""

from __future__ import annotations
import json
import os
import re
import sqlite3
import sys
from contextlib import closing

from chain import BIN, STATE, directory, rpc, rpc_port
from proof_source import REVISION, verify
from protocol import GENESIS, HEX, encode, sha, endpoint

REFERENCE = verify()
os.environ["SEALLINK_ROOT"] = str(REFERENCE)
sys.path.insert(0, str(REFERENCE / "tools"))
import nc_rpc_adapter as adapter  # noqa: E402
import seallink_ref as sl  # noqa: E402
import seallink_verifier as sv  # noqa: E402

NETWORK = "namecoin:regtest"
NAME = re.compile(r"(?:id/staya-[upo]-|staya/)[a-z0-9][a-z0-9-]{0,23}")
ORGANIZATION = "org.staya.circle/profile"
PERSON = "org.staya.person/profile"
RESCUE = "org.staya.pet/rescue"
PRIVATE = {"org.staya.pet/care", "org.staya.person/receiving"}


class Refusal(Exception):
    def __init__(self, code, status=422):
        super().__init__(code)
        self.code = code
        self.status = status


def require(condition, code="WIRE_MEMBER", status=422):
    if not condition:
        raise Refusal(code, status)


def fields(obj, required, allowed=()):
    require(isinstance(obj, dict) and set(required) <= set(obj) <= set(required) | set(allowed))


def hex64(value):
    require(isinstance(value, str) and HEX.fullmatch(value))
    return value


def actor_name(value):
    require(isinstance(value, str) and NAME.fullmatch(value), "NAME_VALUE_INVALID")
    return value


def registered(handle, prefix):
    """An explicit handle has no implicit legacy alias and no fallback."""
    return actor_name(handle if handle.startswith("staya/") else prefix + handle)


def profile_kind(pub):
    """A shared namespace requires exactly one signed public profile.

    The requesting role, spelling and human-readable display are not proof.
    certs() verifies each envelope, body pin and selected tree below.
    """
    alias = actor_name(pub["name"])
    for prefix, kind in (("id/staya-o-", ORGANIZATION), ("id/staya-p-", RESCUE), ("id/staya-u-", PERSON)):
        if alias.startswith(prefix):
            return kind
    records = pub["records"]
    require(isinstance(records, list) and 1 <= len(records) <= 32)
    kinds = []
    for record in records:
        payload = record["envelope"]["payload"]
        require(isinstance(payload, dict))
        if payload.get("statement_kind") == "profile-section":
            subject = payload["subject"]
            if subject["section_kind"] in (PERSON, RESCUE, ORGANIZATION):
                kinds.append(subject["section_kind"])
    require(len(kinds) == 1, "PROFILE_MISMATCH")
    return kinds[0]


def verifier():
    return sv.Tier1Verifier(
        pinned_network=NETWORK, pinned_genesis=GENESIS, enabled_profiles=frozenset({"seallink_v2"})
    )


def observe_view(site, names, *, seals=()):
    def reader(k):
        return adapter.make_cli_rpc(BIN, directory(k), rpc_port(k), regtest=True)

    peer = "ge" if site == "am" else "am"
    observer = adapter.ColdNamecoinObserver(
        reader(site),
        [(peer, reader(peer))],
        network=NETWORK,
        clock_mode="regtest_deterministic",
        allow_local_clock_for_testing=True,
    )
    raw = observer.build_chain_view(
        extra_names=sorted(set(names)), extra_outpoints=list(seals), retry_on_tip_change=1
    )
    require(raw["network"] == NETWORK and raw["genesis"] == GENESIS, "CHAIN_MISMATCH")
    return sv.ChainView(raw)


def check_envelope(obj, expected):
    ok, err = verifier().verify_v2_wire_bytes(sl.jcs_encode(obj), expected_type=expected)
    if not ok:
        raise Refusal(err)
    payload = obj["payload"]
    require(payload["network"] == NETWORK and payload["genesis"] == GENESIS, "CHAIN_MISMATCH")
    return payload


def check_subject(p, identity):
    require(all(p.get(k) == v for k, v in identity.items()), "CONTROLLER_CONTINUITY_INVALID")


def publication_value(pub):
    result = {
        "link": {"v": 2, "c": "r", "ctrl": sl.object_id(pub["controller"]["payload"])},
        "m": {"h": sl.content_addr(pub["manifest"]), "s": pub["manifest"]["payload"]["seq"]},
    }
    if "nostr" in pub:
        result["nostr"] = hex64(pub["nostr"])
    return result


def certs(pub, *, check=False):
    """Rebuild the sparse tree independently of the native signer. No private bodies are accepted."""
    fields(pub, ("name", "controller", "roles", "manifest", "records"), ("detached", "members_head", "nostr"))
    name = actor_name(pub["name"])
    if check:
        check_envelope(pub["controller"], "seallink-controller-record/2")
        check_envelope(pub["manifest"], "seallink-manifest/2")
    cr = pub["controller"]["payload"]
    identity = {k: cr[k] for k in ("network", "genesis", "actor_id", "controller_epoch")}
    require(sl.object_id(pub["roles"]) == cr["role_policies_sha256"], "CONTROLLER_CONTINUITY_INVALID")
    manifest = pub["manifest"]["payload"]
    check_subject(manifest, identity)
    kind = profile_kind(pub)
    if "nostr" in pub:
        from coincurve import PublicKeyXOnly

        require(kind == PERSON, "PROFILE_MISMATCH")
        try:
            PublicKeyXOnly(bytes.fromhex(hex64(pub["nostr"])))
        except ValueError:
            raise Refusal("WIRE_KEY") from None
    if kind == ORGANIZATION:
        head = pub.get("members_head")
        require(isinstance(head, dict) and head.get("set_kind") == "members", "MANIFEST_MISMATCH")
        check_subject(head, identity)
        if check:
            ok, answer = verifier().verify_v2_unsigned_object(head, expected_type="seallink-set-head/2")
            if not ok:
                raise Refusal(answer)
        require(
            manifest["sets"].get("members") == {"root_sha256": sl.object_id(head), "seq": head["seq"]},
            "MANIFEST_MISMATCH",
        )
        require(set(manifest["sets"]) == {"members", "certs"} and len(pub["records"]) == 1)
    else:
        require("members_head" not in pub and set(manifest["sets"]) == {"certs"})
    require(manifest["role_policy_sha256"] == pub["roles"]["manifest"], "WIRE_SIGNATURE")
    require(isinstance(pub["records"], list) and 1 <= len(pub["records"]) <= 32)
    leaves, items = {}, {}
    for rec in pub["records"]:
        fields(rec, ("salt", "envelope"), ("body",))
        env = rec["envelope"]
        transport = env["payload"]["type"] == "seallink-transport-binding/2"
        if check:
            check_envelope(env, "seallink-transport-binding/2" if transport else "seallink-statement/2")
        p = env["payload"]
        check_subject(p, identity)
        require(p["role_policy_sha256"] == manifest["role_policy_sha256"], "WIRE_SIGNATURE")
        s = p.get("subject", {})
        if transport:
            require(
                kind == PERSON
                and p.get("key_data") != pub.get("nostr")
                and "body" not in rec
                and "seal" not in p
                and p["transport"] == "nostr"
                and p["purpose"] == "signing"
                and p["key_alg"] == "bip340"
                and p["endpoint"] == endpoint("ge", "ws"),
                "WRONG_TRANSPORT",
            )
        elif p["statement_kind"] == "profile-section":
            if s["section_kind"] in PRIVATE:
                require(kind != ORGANIZATION)
                expected = "org.staya.pet/care" if kind == RESCUE else "org.staya.person/receiving"
                require(s["section_kind"] == expected, "PROFILE_MISMATCH")
                require(s["visibility"] == "private" and "body" not in rec and "locators" not in p)
            else:
                require(s["section_kind"] == kind and s["visibility"] == "public" and "body" in rec)
                require(p["body_sha256"] == sha(sl.jcs_encode(rec["body"])), "WIRE_VALUE")
                from rescue import validate_body

                validate_body(rec, name, identity, kind)
        else:
            require(p["statement_kind"] == "identity-link" and "body" not in rec)
            if s["relation"] in ("member-of", "same-controller"):
                require(
                    kind == PERSON and s["peer_actor_id"] != identity["actor_id"] and "seal" not in p,
                    "PROFILE_MISMATCH",
                )
                plain = {"relation", "peer_actor_id", "peer_controller_epoch"}
                if s["relation"] == "member-of" and "member_entry_id" in s:
                    require(set(s) == plain | {"roles", "member_entry_id"} and s.get("roles") == ["member"])
                else:
                    require(set(s) == plain, "PROFILE_MISMATCH")
            else:
                require(s["relation"] == "managed-by" and kind != ORGANIZATION)
                require(
                    s["direction_role"] == ("subject" if kind == RESCUE else "manager"), "PROFILE_MISMATCH"
                )
        scope = sv.scope_key_v2(p)
        key = "cert:" + scope
        require(key not in items, "MANIFEST_MISMATCH")
        leaf = dict(
            identity,
            salt=hex64(rec["salt"]),
            scope_key=scope,
            record_family="transport-binding" if transport else "statement",
            seq=p["seq"],
            record_object_id=sl.object_id(p),
            record_content_addr=sl.content_addr(env),
        )
        leaves[key] = sl.tagged_hash("seallink-cert-entry/2", sl.jcs_encode(leaf)).hex()
        items[key] = (rec, leaf)
    head = dict(
        identity,
        type="seallink-set-head/2",
        set_kind="certs",
        seq=manifest["seq"],
        merkle_root=sl.smt_root(leaves),
    )
    require(
        manifest["sets"]["certs"] == {"root_sha256": sl.object_id(head), "seq": head["seq"]},
        "MANIFEST_MISMATCH",
    )
    return [
        (rec, {"head": head, "entry": leaf, "proof": sl.smt_prove(leaves, key)})
        for key, (rec, leaf) in items.items()
    ]


def validate_publication(pub):
    certs(pub, check=True)
    cr = pub["controller"]["payload"]
    fields(pub["roles"], ("manifest",))
    require("terminated" not in cr and len(policy_keys(pub)) == 3, "CONTROLLER_CONTINUITY_INVALID")
    if "prev_ctrl_id" not in cr:
        require("detached" not in pub, "CONTROLLER_CONTINUITY_INVALID")
        source = {
            k: cr[k]
            for k in (
                "controller_policy_sha256",
                "recovery_policy_sha256",
                "network",
                "genesis",
                "genesis_nonce",
                "created_at",
            )
        }
        require(
            sl.derive_actor_id_v2(source) == cr["actor_id"] and cr["controller_epoch"] == 1,
            "CONTROLLER_CONTINUITY_INVALID",
        )
        require(cr["controller_policy_sha256"] == sl.object_id(pub["controller"]["policy"]), "WIRE_SIGNATURE")
    return sl.jcs_encode(publication_value(pub))


def policy_keys(pub):
    p = pub["controller"]["payload"]
    return {p["controller_policy_sha256"], p["recovery_policy_sha256"], pub["roles"]["manifest"]}


def validate_transition(pub, prior, output_program):
    """Accept only the lab's genesis, unchanged control or complete row 7b.

    Check this before any batch spends and again when importing from a peer.
    Cold observation still replays the full upstream controller reducer.
    """
    p = pub["controller"]["payload"]
    if prior is None:
        require("prev_ctrl_id" not in p, "CONTROLLER_CONTINUITY_INVALID")
        return False
    old = prior["controller"]["payload"]
    require(prior["name"] == pub["name"] and profile_kind(prior) == profile_kind(pub), "PROFILE_MISMATCH")
    if p == old:
        if "members_head" in prior:
            a, b = prior["members_head"], pub["members_head"]
            require(a == b or b["seq"] > a["seq"], "MANIFEST_ROLLBACK")
        require(
            all(pub.get(key) == prior.get(key) for key in ("controller", "roles", "detached")),
            "CONTROLLER_CONTINUITY_INVALID",
        )
        return False
    require(
        profile_kind(pub) == RESCUE
        and pub["name"] == prior["name"]
        and all(p[k] == old[k] for k in ("network", "genesis", "created_at", "genesis_nonce", "actor_id"))
        and p.get("prev_ctrl_id") == sl.object_id(old)
        and p["controller_epoch"] == old["controller_epoch"] + 1
        and not policy_keys(prior) & policy_keys(pub),
        "CONTROLLER_CONTINUITY_INVALID",
    )
    require(sl.object_id(pub["controller"]["policy"]) == old["controller_policy_sha256"], "WIRE_SIGNATURE")
    proofs = pub.get("detached", {})
    require(isinstance(proofs, dict))
    required = {
        "recovery_consent": old["recovery_policy_sha256"],
        "successor_acceptance": p["controller_policy_sha256"],
    }
    require(required.keys() <= proofs.keys(), "CONTROLLER_PROOF_UNAVAILABLE", 503)
    fields(proofs, required)
    for role, expected in required.items():
        proof = proofs[role]
        fields(proof, ("policy", "sigs"))
        require(sl.object_id(proof["policy"]) == expected, "WIRE_SIGNATURE")
        check_envelope({"payload": p, **proof}, "seallink-controller-record/2")
    body = next((r["body"] for r in pub["records"] if "body" in r), {})
    require(body.get("handover_program") == output_program, "NAME_WRITER_UNVERIFIED")
    before = next((r["body"] for r in prior["records"] if "body" in r), {})
    require(
        body["instances"] == before["instances"]
        and all(body["card"][k] == before["card"][k] for k in ("display", "species", "state"))
        and len(body["routes"]) == 1
        and len(pub["records"]) == 2,
        "PROFILE_MISMATCH",
    )
    return True


def database(site):
    conn = sqlite3.connect(STATE / site / "identity.sqlite", timeout=10)
    conn.execute(
        "CREATE TABLE IF NOT EXISTS evidence (txid TEXT PRIMARY KEY, name TEXT, actor TEXT, registration TEXT, height INTEGER, packet BLOB)"
    )
    conn.execute("CREATE INDEX IF NOT EXISTS lookup_name ON evidence(name,height)")
    conn.execute("CREATE INDEX IF NOT EXISTS lookup_registration ON evidence(registration)")
    return conn


def collect(site, packet):
    """Index only signed public material pinned by a confirmed output in this site's own chain."""
    fields(packet, ("txid", "name", "publication", "registration"))
    pub = packet["publication"]
    value = validate_publication(pub)
    alias = actor_name(packet["name"])
    registration = hex64(packet["registration"])
    require(alias == pub["name"])
    txid = hex64(packet["txid"])
    raw = rpc(site, "getrawtransaction", txid, "true")
    require(raw.get("confirmations", 0) >= 1, "CHAIN_DEPTH_INSUFFICIENT", 503)
    script = bytes.fromhex(raw["vout"][0]["scriptPubKey"]["hex"])
    parsed = sl.parse_name_output_raw(script)
    require(
        parsed
        and parsed["op"] == ("NAME_FIRSTUPDATE" if txid == registration else "NAME_UPDATE")
        and parsed.get("name_bytes") == alias.encode()
        and parsed["value_bytes"] == value,
        "NAME_VALUE_INVALID",
    )
    height = rpc(site, "getblockheader", raw["blockhash"])["height"]
    actor = pub["controller"]["payload"]["actor_id"]
    with closing(database(site)) as db, db:
        predecessor = None
        if txid != registration:
            vin = raw["vin"]
            require(len(vin) == 1 and vin[0]["vout"] == 0, "WRONG_PREDECESSOR")
            row = db.execute(
                "SELECT packet FROM evidence WHERE name=? AND actor=? AND registration=? AND txid=?",
                (alias, actor, registration, vin[0]["txid"]),
            ).fetchone()
            require(row, "CONTROLLER_PROOF_UNAVAILABLE", 503)
            predecessor = json.loads(row[0])["publication"]
        validate_transition(pub, predecessor, parsed["trailing_script_pubkey"])
        data = encode(packet)
        prior = db.execute("SELECT packet FROM evidence WHERE txid=?", (txid,)).fetchone()
        if prior:
            require(prior[0] == data, "EVIDENCE_CONFLICT", 409)
            return False
        db.execute(
            "INSERT INTO evidence VALUES (?,?,?,?,?,?)", (txid, alias, actor, registration, height, data)
        )
    return True


def alias_for(site, registration):
    with closing(database(site)) as db:
        row = db.execute(
            "SELECT name FROM evidence WHERE txid=? AND registration=?", (registration, registration)
        ).fetchone()
    require(row, "CONTROLLER_PROOF_UNAVAILABLE", 503)
    return row[0]


def history(site, name):
    actor_name(name)
    # The ordinary RPC hides expired values. Request the status explicitly
    # so a known expiry is distinguishable from an unavailable observer.
    observed = rpc(site, "name_show", name, '{"allowExpired":true}')
    require(not observed.get("expired"), "NAME_EXPIRED", 410)
    with closing(database(site)) as db:
        current = db.execute(
            "SELECT registration FROM evidence WHERE name=? AND txid=?", (name, observed["txid"])
        ).fetchone()
        require(current, "MANIFEST_UNAVAILABLE", 503)
        packets = [
            json.loads(x[0])
            for x in db.execute(
                "SELECT packet FROM evidence WHERE registration=? ORDER BY height,txid", current
            )
        ]
    bundle = {
        k: {}
        for k in (
            "controller_records",
            "role_policy_maps",
            "detached_proofs",
            "manifests",
            "credential_breaks",
        )
    }
    active = None
    for packet in packets:
        pub = packet["publication"]
        if packet["txid"] == observed["txid"]:
            active = packet
        ctrl = sl.object_id(pub["controller"]["payload"])
        bundle["controller_records"][ctrl] = pub["controller"]
        bundle["role_policy_maps"][sl.object_id(pub["roles"])] = pub["roles"]
        bundle["manifests"][sl.content_addr(pub["manifest"])] = pub["manifest"]
        if "detached" in pub:
            bundle["detached_proofs"][ctrl] = pub["detached"]
    require(active is not None, "MANIFEST_UNAVAILABLE", 503)
    return active, bundle


def checked(result):
    if result.verdict != "ADMIT":
        code = result.refusal_code or "CONTROLLER_PROOF_UNAVAILABLE"
        raise Refusal(code, 503 if "UNAVAILABLE" in code else 422)
    require(result.details.get("selection_status") == "current", "MANIFEST_MISMATCH")
    return result.details


class Subject:
    def __init__(self, site, name, chain):
        self.site = site
        self.name = name
        self.chain = chain
        self.packet, self.bundle = history(site, name)
        self.publication = self.packet["publication"]
        self.actor = self.publication["controller"]["payload"]["actor_id"]
        self.epoch = self.publication["controller"]["payload"]["controller_epoch"]
        self.records = certs(self.publication)
        self.verifier = verifier()
        self.state, code = self.verifier.resolve_controller_v2(
            name,
            chain,
            self.bundle,
            expected_actor_id=self.actor,
            expected_controller_epoch=self.epoch,
            require_manifest=True,
        )
        if code:
            raise Refusal(code, 503 if "UNAVAILABLE" in code else 422)
        lineage = chain.get_name(name)
        require(
            lineage["registration"] == {"txid": self.packet["registration"], "vout": 0},
            "REGISTRATION_MISMATCH",
            409,
        )
        require(lineage["updates"][-1]["txid"] == self.packet["txid"], "MANIFEST_MISMATCH")

    def find(self, *, section=None, peer=None, direction=None):
        for rec, proof in self.records:
            sub = rec["envelope"]["payload"].get("subject", {})
            if section and sub.get("section_kind") == section:
                return rec, proof
            if peer and sub.get("peer_actor_id") == peer and sub.get("direction_role") == direction:
                return rec, proof
        raise Refusal("MANIFEST_MISMATCH")

    def selected(self, section):
        rec, proof = self.find(section=section)
        checked(
            self.verifier.verify_statement_v2(
                rec["envelope"],
                self.name,
                self.chain,
                self.bundle,
                cert_proof=proof,
                require_current_cert=True,
            )
        )
        return rec

    def relationship(self, manager):
        subject, cert = self.find(peer=manager.actor, direction="subject")
        reply, proof = manager.find(peer=self.actor, direction="manager")
        args = {
            "name": manager.name,
            "proof_bundle": manager.bundle,
            "statement": reply["envelope"],
            "cert_proof": proof,
        }
        return checked(
            self.verifier.verify_statement_v2(
                subject["envelope"],
                self.name,
                self.chain,
                self.bundle,
                cert_proof=cert,
                require_current_cert=True,
                manager=args,
            )
        )

    def ancestry(self):
        """Prior controller links in forward order, without historical private material."""
        result = []
        p = self.publication["controller"]["payload"]
        while "prev_ctrl_id" in p:
            key = p["prev_ctrl_id"]
            env = self.bundle["controller_records"][key]
            p = env["payload"]
            item = {"controller": env, "roles": self.bundle["role_policy_maps"][p["role_policies_sha256"]]}
            if key in self.bundle["detached_proofs"]:
                item["detached"] = self.bundle["detached_proofs"][key]
            result.append(item)
        return list(reversed(result))

    def private_section_proof(self):
        """Return a public inclusion or absence proof, without taking an opening as input."""
        section = (
            "org.staya.pet/care" if profile_kind(self.publication) == RESCUE else "org.staya.person/receiving"
        )
        result = {
            "subject": self.summary(),
            "controllers": self.ancestry()
            + [
                {k: self.publication[k] for k in ("controller", "roles", "detached") if k in self.publication}
            ],
            "manifest": self.publication["manifest"],
        }
        scope = sv.scope_key_v2(
            {
                "type": "seallink-statement/2",
                "statement_kind": "profile-section",
                "subject": {"section_kind": section},
            }
        )
        key = "cert:" + scope
        leaves = {}
        for record, cert in self.records:
            proof = cert["proof"]
            if proof["key_str"] == key:
                self.selected(section)
                return dict(result, cert=cert, statement=record["envelope"])
            leaves[proof["key_str"]] = proof["value"]
        return dict(result, cert={"head": self.records[0][1]["head"], "proof": sl.smt_prove(leaves, key)})

    def summary(self):
        return {
            "name": self.name,
            "actor": self.actor,
            "epoch": self.epoch,
            "registration": self.packet["registration"],
            "txid": self.packet["txid"],
            "revision": self.publication["manifest"]["payload"]["seq"],
            "height": self.chain.tip_height,
            "block": self.chain.tip_hash,
            "source": self.site,
            "reference": REVISION,
        }

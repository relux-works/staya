"""Read-only presentation of one invitation-only circle membership."""

import authority as auth
import member_journal
from authority import fields, hex64, require, sl


def check(site, req):
    fields(
        req, ("org_name", "member_name", "org_registration", "member_registration", "statement_id", "proof")
    )
    group = auth.actor_name(req["org_name"])
    user = auth.actor_name(req["member_name"])
    require(
        group != user
        and group.startswith(("id/staya-o-", "staya/"))
        and user.startswith(("id/staya-u-", "staya/")),
        "AFFILIATION_INVALID",
    )
    proof = req["proof"]
    fields(proof, ("head", "entry", "proof"))
    entry = proof["entry"]
    ok, code = auth.verifier().verify_v2_unsigned_object(entry, expected_type="seallink-member-entry/2")
    if not ok:
        raise auth.Refusal(code)
    seal = entry["seal"]
    chain = auth.observe_view(site, [group, user], seals=[(seal["txid"], seal["vout"])])
    issuer = auth.Subject(site, group, chain)
    subject = auth.Subject(site, user, chain)
    require(
        issuer.packet["registration"] == hex64(req["org_registration"])
        and subject.packet["registration"] == hex64(req["member_registration"]),
        "REGISTRATION_MISMATCH",
        409,
    )
    issuer.selected(auth.ORGANIZATION)
    subject.selected(auth.PERSON)
    ident = sl.object_id(entry)
    require(
        entry["member_actor_id"] == subject.actor
        and entry["member_controller_epoch"] == subject.epoch
        and entry["org_actor_id"] == issuer.actor
        and entry["org_controller_epoch"] == issuer.epoch,
        "AFFILIATION_INVALID",
    )
    for record, cert in subject.records:
        env = record["envelope"]
        p = env["payload"]
        relation = p.get("subject", {})
        if relation.get("relation") != "member-of" or relation.get("peer_actor_id") != issuer.actor:
            continue
        require(
            relation["peer_controller_epoch"] == issuer.epoch
            and relation["member_entry_id"] == ident
            and sl.object_id(p) == req["statement_id"],
            "AFFILIATION_INVALID",
        )
        auth.checked(
            subject.verifier.verify_statement_v2(
                env, user, chain, subject.bundle, cert_proof=cert, require_current_cert=True
            )
        )
        roles = sorted(set(entry.get("roles", ())).intersection(relation.get("roles", ())))
        require(roles == ["member"], "AFFILIATION_INVALID")
        with member_journal.transaction(site) as journal:
            decision = issuer.verifier.verify_set_entry_v2(
                proof, group, chain, issuer.bundle, journal=journal
            )
            if decision.verdict != "ADMIT":
                code = decision.refusal_code or "AFFILIATION_UNAVAILABLE"
                raise auth.Refusal(code, 503 if "UNAVAILABLE" in code or code.startswith("JOURNAL_") else 422)
            require(decision.details["entry_id"] == ident, "AFFILIATION_INVALID")
        return dict(
            entry_id=ident,
            statement_id=req["statement_id"],
            issuer=issuer.actor,
            member=subject.actor,
            roles=roles,
            source=site,
            height=chain.tip_height,
            block=chain.tip_hash,
        )
    raise auth.Refusal("AFFILIATION_INVALID")

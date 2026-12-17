"""Read-only presentation of one invitation-only circle membership."""

import authority as auth
import member_journal
from chain import observe
from authority import fields, hex64, require, sl


def selected_link(actor, peer, relation):
    for record, cert in actor.records:
        env = record["envelope"]
        subject = env["payload"].get("subject", {})
        if subject.get("relation") != relation or subject.get("peer_actor_id") != peer.actor:
            continue
        require(subject["peer_controller_epoch"] == peer.epoch, "PROFILE_MISMATCH")
        auth.checked(
            actor.verifier.verify_statement_v2(
                env, actor.name, actor.chain, actor.bundle, cert_proof=cert, require_current_cert=True
            )
        )
        return sl.object_id(env["payload"])
    return None


def links(site, req):
    """Current public declarations only. This path never opens a roster or applies a grant."""
    fields(req, ("person", "other", "relation"))
    name = auth.actor_name(req["person"])
    other = auth.actor_name(req["other"])
    relation = req["relation"]
    require(relation in ("member-of", "same-controller") and name != other, "PROFILE_MISMATCH")
    chain = auth.observe_view(site, [name, other])
    subject = auth.Subject(site, name, chain)
    target = auth.Subject(site, other, chain)
    expected = auth.ORGANIZATION if relation == "member-of" else auth.PERSON
    require(
        subject.actor != target.actor
        and auth.profile_kind(subject.publication) == auth.PERSON
        and auth.profile_kind(target.publication) == expected,
        "PROFILE_MISMATCH",
    )
    subject.selected(auth.PERSON)
    target.selected(expected)
    left = selected_link(subject, target, relation)
    right = selected_link(target, subject, relation) if relation == "same-controller" else None
    observed, _ = observe(site)
    require(observed["block_hash"] == chain.tip_hash, "TIP_CHANGED", 503)
    return dict(
        person=dict(summary=subject.summary(), publication=subject.publication, statement=left),
        other=dict(summary=target.summary(), publication=target.publication, statement=right),
        observation=observed,
    )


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
            and relation.get("member_entry_id") == ident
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

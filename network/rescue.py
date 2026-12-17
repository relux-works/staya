"""Read a regtest-only collar through the receiving operator's current evidence."""

from __future__ import annotations
import base64
import binascii
import html
import re
import struct

import authority as auth
from authority import Refusal, Subject, actor_name, fields, hex64, require, sl
from protocol import encode, endpoint, sha

PREFIX = "/lab/p/"
NET = "nmc-regtest"


def unpad(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def decode(text, size):
    require(
        isinstance(text, str) and re.fullmatch("[A-Za-z0-9_-]+", text) and len(text) == (size * 8 + 5) // 6,
        "INVALID_COLLAR",
        400,
    )
    try:
        value = base64.urlsafe_b64decode(text + "=" * (-len(text) % 4))
    except binascii.Error:
        raise Refusal("INVALID_COLLAR", 400)
    require(len(value) == size and unpad(value) == text, "INVALID_COLLAR", 400)
    return value


def collar(token, instance=None):
    decode(token, 68)
    if instance is not None:
        decode(instance, 16)
        return f"{PREFIX}2/{NET}/{token}/{instance}"
    return f"{PREFIX}1/{NET}/{token}"


def locator(path):
    parts = path.split("/")
    require(len(parts) in (6, 7) and parts[:3] == ["", "lab", "p"] and parts[4] == NET, "INVALID_COLLAR", 400)
    instance = parts[6] if len(parts) == 7 else None
    require(path == collar(parts[5], instance), "INVALID_COLLAR", 400)
    raw = decode(parts[5], 68)
    txid, vout, actor = struct.unpack(">32sI32s", raw)
    return txid.hex(), vout, actor.hex(), instance


def public_text(value, limit):
    require(isinstance(value, str) and value.strip() and len(value) <= limit, "WIRE_VALUE")
    return value


def validate_body(record, alias, identity):
    body = record["body"]
    if alias.startswith("id/staya-o-"):
        fields(body, ("type", "name", "display", "admission", "actor_id", "role"))
        require(
            body["type"] == "staya-lab-circle/1"
            and body["name"] == alias
            and body["actor_id"] == identity["actor_id"]
            and body["admission"] == "invitation"
            and body["role"] == "member",
            "PROFILE_MISMATCH",
        )
        public_text(body["display"], 80)
        return
    if alias.startswith("id/staya-u-"):
        fields(body, ("type", "actor_id", "name", "display", "inbox_key"), ("inbox_reader",))
        if "inbox_reader" in body:
            hex64(body["inbox_reader"])
        require(
            body["type"] == "staya-lab-person/1"
            and body["name"] == alias
            and body["actor_id"] == identity["actor_id"],
            "PROFILE_MISMATCH",
        )
        public_text(body["display"], 80)
        require(decode(body["inbox_key"], 65)[0] == 4, "WIRE_KEY")
        return
    fields(body, ("type", "card", "routes", "instances"), ("handover_program",))
    if "handover_program" in body:
        require(
            identity["controller_epoch"] > 1 and re.fullmatch("0014[0-9a-f]{40}", body["handover_program"]),
            "NAME_WRITER_UNVERIFIED",
        )
    require(body["type"] == "staya-lab-rescue/1")
    card = body["card"]
    fields(
        card, ("pet_actor", "display", "species", "epoch", "sequence", "state", "manager_refs", "contact_ref")
    )
    require(
        card["pet_actor"] == identity["actor_id"]
        and card["epoch"] == identity["controller_epoch"]
        and card["sequence"] == record["envelope"]["payload"]["seq"],
        "PROFILE_MISMATCH",
    )
    public_text(card["display"], 80)
    public_text(card["species"], 48)
    require(card["state"] in ("normal", "lost", "returned"), "PROFILE_MISMATCH")
    routes = body["routes"]
    # The contact commitment covers the JCS array with fixed ASCII keys.
    # The upstream object_id API accepts a top-level object only.
    require(
        isinstance(routes, list) and 1 <= len(routes) <= 8 and card["contact_ref"] == sha(encode(routes)),
        "CONTACT_MISMATCH",
    )
    for route in routes:
        fields(route, ("name", "actor_id", "inbox_key", "subject_statement_id"))
        require(actor_name(route["name"]).startswith("id/staya-u-"))
        hex64(route["actor_id"])
        hex64(route["subject_statement_id"])
        require(decode(route["inbox_key"], 65)[0] == 4, "WIRE_KEY")
    require(
        len({r["actor_id"] for r in routes}) == len(routes)
        and [r["subject_statement_id"] for r in routes] == card["manager_refs"],
        "PROFILE_MISMATCH",
    )
    require(isinstance(body["instances"], list) and len(body["instances"]) <= 8)
    require(len({hex64(x) for x in body["instances"]}) == len(body["instances"]), "TAG_CONFLICT")


def passport(site, path):
    registration, vout, actor, instance = locator(path)
    require(vout == 0, "REGISTRATION_MISMATCH", 409)
    alias = auth.alias_for(site, registration)
    require(alias.startswith("id/staya-p-"), "REGISTRATION_MISMATCH", 409)
    # Hints only select which independent name histories to fetch.
    packet, _ = auth.history(site, alias)
    require(
        packet["registration"] == registration
        and packet["publication"]["controller"]["payload"]["actor_id"] == actor,
        "REGISTRATION_MISMATCH",
        409,
    )
    route_names = {
        r["name"]
        for rec in packet["publication"]["records"]
        if rec["envelope"]["payload"]["subject"].get("section_kind") == auth.RESCUE
        for r in rec["body"]["routes"]
    }
    view = auth.observe_view(site, [alias, *route_names])
    pet = Subject(site, alias, view)
    require(pet.actor == actor and pet.packet["registration"] == registration, "REGISTRATION_MISMATCH", 409)
    body = pet.selected(auth.RESCUE)["body"]
    if instance:
        require(sha(decode(instance, 16)) in body["instances"], "TAG_RETIRED", 410)
    managers = []
    missing = 0
    for route in body["routes"]:
        try:
            who = Subject(site, route["name"], view)
            require(who.actor == route["actor_id"], "AFFILIATION_INVALID")
            person = who.selected(auth.PERSON)["body"]
            require(person["inbox_key"] == route["inbox_key"], "CONTACT_MISMATCH")
            relation, _ = pet.find(peer=who.actor, direction="subject")
            require(
                sl.object_id(relation["envelope"]["payload"]) == route["subject_statement_id"],
                "AFFILIATION_INVALID",
            )
            decision = pet.relationship(who)
            require("contact" in decision["bilateral_roles"], "CONTACT_MISMATCH")
            managers.append(
                {
                    "name": who.name,
                    "actor": who.actor,
                    "display": person["display"],
                    "inbox": person["inbox_key"],
                    "roles": decision["bilateral_roles"],
                    "publication": who.publication,
                }
            )
        except (Refusal, RuntimeError):
            # One unconfirmed or ended relationship never confers a route or removes another.
            missing += 1
    return {
        "subject": pet.summary(),
        "ancestry": pet.ancestry(),
        "card": body["card"],
        "managers": managers,
        "unconfirmed": missing,
        "tag": "instance" if instance else "reference",
        "publication": pet.publication,
    }


def unavailable(code):
    title, detail = {
        "NAME_EXPIRED": ("Registration expired", "The previous profile is no longer active."),
        "REGISTRATION_MISMATCH": (
            "Different registration",
            "The spelling now refers to a different profile.",
        ),
        "TAG_RETIRED": ("Retired collar", "This tag is no longer active."),
        "INVALID_COLLAR": ("Invalid collar", "This is not a supported test locator."),
    }.get(code, ("Current proof unavailable", "Try the other local operator or check again later."))
    return (
        '<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        f"<title>Staya Lab</title><main><p>Staya · Regtest</p><h1>{title}</h1><p>{detail}</p>"
        "<p>Contact delivery is disabled. No report or location was sent.</p></main></html>"
    ).encode()


def viewer(site, path):
    data = passport(site, path)
    subject, card = data["subject"], data["card"]
    names = ", ".join(html.escape(m["display"]) for m in data["managers"])
    alternative = "am" if site == "ge" else "ge"
    other = endpoint(alternative, "http").removesuffix("/staya/v1") + path
    title = html.escape(card["display"])
    manager = names or "No confirmed contact route"
    form = ""
    if data["managers"] and card["state"] != "returned":
        options = "".join(
            f'<option value="{m["actor"]}" data-key="{m["inbox"]}">{html.escape(m["display"])} · {html.escape(m["name"])}</option>'
            for m in data["managers"]
        )
        form = f"""<form id="sighting" data-revision="{card["sequence"]}" autocomplete="off">
<h2>Contact one manager</h2>
<label>Send to <select required id="recipient"><option value="">Choose a person</option>{options}</select></label>
<p><label>Private note<textarea id="note" required maxlength="600" rows="3" placeholder="Use test data only"></textarea></label></p>
<small>The operator sees the selected route and delivery time. This lab clears expired messages on access after 48 hours.</small>
<p><label><input required type="checkbox" id="consent"> Send this note only to the person I chose.</label></p>
<button type="submit">Encrypt and send</button>
<p role="status" id="sent"></p></form><script type="module" src="/lab/finder.mjs"></script>"""
    return f"""<!doctype html><html lang="en"><meta charset=utf-8>
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title} · Staya Lab</title>
<style>body{{background:#faf8ef;color:#164438;font:17px/1.55 system-ui;max-width:36rem;margin:6vh auto;padding:1rem}}
article{{background:#fffef8;border:1px solid #d4ddcc;border-radius:24px;padding:1.5rem}}
h1{{font:3rem/1.1 Georgia;margin:.6em 0 .2em}}small,a{{color:#456c61}}code{{overflow-wrap:anywhere}}
strong{{color:#973c22}}button{{padding:.8em 1.3em;border-radius:14px;background:#174a37;color:white;border:none}}
textarea{{width:100%;font-size:inherit;box-sizing:border-box}}</style>
<header>STAYA &nbsp; / &nbsp; NAMECOIN REGTEST</header>
<article><h1>{title}</h1><strong>{html.escape(card["species"])} · {card["state"]}</strong>
<p>Profile managed by<br><b>{manager}</b></p>
<small>Checked at block {subject["height"]} by {site.upper()} · {data["tag"]} · Revision {card["sequence"]}</small>
<p>Reading this page sends no sighting or location.</p>
{form}
<details><summary>Evidence</summary><p>Profile authority verified by this operator against the local test chain. Physical ownership is outside this proof.</p>
Actor<br><code>{subject["actor"]}</code><br>Block<br><code>{subject["block"]}</code>
<br>Candidate SealLink reference<br><code>{subject["reference"]}</code></details></article>
<p><a href="{other}">Check through {alternative.upper()} instead</a></p></html>""".encode()

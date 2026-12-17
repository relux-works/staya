"""Synthetic identity and the public Nostr subset of the loopback lab."""

import hashlib
import json
import os
import re
import time
from pathlib import Path
from coincurve import PrivateKey, PublicKeyXOnly

HOST = "127.0.0.1"
GENESIS = "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"
SITES = {"ge": "Vake", "am": "Arabkir"}
SOURCE = Path(__file__).resolve().parents[1]
FIXTURE = json.loads((SOURCE / "fixtures/streams.json").read_bytes())
BASE = int(os.environ.get("STAYA_LAB_BASE", "34760"))
if not 1024 <= BASE <= 65522:
    raise ValueError("Use an unprivileged loopback port range.")
HEX = re.compile("[a-f0-9]{64}")
LAB_PREFIX = "staya-regtest-public-v1/"
WRITER = "public-demo-writer"


def encode(obj, *, sort=True):
    # The lab uses fixed ASCII keys and safe integers. NIP-01 hashes an array.
    return json.dumps(obj, separators=(",", ":"), sort_keys=sort, ensure_ascii=False).encode()


def sha(data):
    return hashlib.sha256(data).hexdigest()


def key(label):
    # Public, reproducible fixture keys. Never import an account or use outside regtest.
    return PrivateKey(hashlib.sha256((LAB_PREFIX + label).encode()).digest())


def public(label):
    return key(label).public_key_xonly.format().hex()


def index(site):
    return list(SITES).index(site)


def endpoint(site, channel):
    port = BASE + 10 * index(site)
    if channel == "http":
        return f"http://{HOST}:{port}/staya/v1"
    return f"ws://{HOST}:{port + 1}"


def assignment(site):
    entry = FIXTURE["directories"][site]["entries"][0]["assignment"]
    return {**entry, "policy_sha256": sha(encode({"writer": public(WRITER), "profile": "staya-lab/1"}))}


def scope(site):
    return assignment(site)["scope"]


def name(site):
    return "id/staya-lab-" + site


def pin(site):
    if site == "writer":
        return {"lab": 1, "pubkey": public(WRITER), "members": ["am"], "registered": ["ge", "am"]}
    return {"lab": 1, "assignment": sha(encode(assignment(site))), "relay": public(site)}


def event_digest(event):
    return sha(
        encode(
            [0, event["pubkey"], event["created_at"], event["kind"], event["tags"], event["content"]],
            sort=False,
        )
    )


def sign(label, kind, tags, content="", created=None):
    event = dict(
        kind=kind,
        pubkey=public(label),
        created_at=created if created is not None else int(time.time()),
        tags=tags,
        content=content,
    )
    event["id"] = event_digest(event)
    event["sig"] = key(label).sign_schnorr(bytes.fromhex(event["id"]), aux_randomness=bytes(32)).hex()
    return event


def note(site, text, created=None, mirror=False):
    tags = [["staya-scope", "1", scope(site)], ["staya-audience", "1", "public"]]
    if mirror:
        tags.append(["staya-mirror", "1", scope("am")])
    return sign(WRITER, 1, tags, text, created)


def tags(event, label):
    return [tag for tag in event["tags"] if tag[0] == label]


def signed(event):
    fields = {"id", "pubkey", "sig", "created_at", "kind", "tags", "content"}
    if not isinstance(event, dict) or set(event) != fields:
        return False
    if not all(isinstance(event[k], str) for k in ("id", "pubkey", "sig", "content")):
        return False
    if (
        not HEX.fullmatch(event["id"])
        or not HEX.fullmatch(event["pubkey"])
        or not re.fullmatch("[a-f0-9]{128}", event["sig"])
    ):
        return False
    if any(type(event[k]) is not int or not 0 <= event[k] < 2**53 for k in ("kind", "created_at")):
        return False
    limit = 65536 if event["kind"] == 30079 else 4096
    if not isinstance(event["tags"], list) or len(event["tags"]) > 32 or len(event["content"]) > limit:
        return False
    if any(
        not isinstance(t, list)
        or not 1 <= len(t) <= 8
        or any(not isinstance(x, str) or len(x) > 512 for x in t)
        for t in event["tags"]
    ):
        return False
    try:
        return event_digest(event) == event["id"] and PublicKeyXOnly(bytes.fromhex(event["pubkey"])).verify(
            bytes.fromhex(event["sig"]), bytes.fromhex(event["id"])
        )
    except (ValueError, UnicodeError):
        return False


def eligible(site, event):
    """Static shape only. Registered keys additionally require an admission proof."""
    if not signed(event) or event["kind"] != 1:
        return False
    if tags(event, "staya-pet"):
        return False
    if event["pubkey"] == public(WRITER):
        if tags(event, "staya-actor"):
            return False
    else:
        actor = tags(event, "staya-actor")
        if len(actor) != 1 or len(actor[0]) != 8 or actor[0][1] != "1":
            return False
        _, _, alias, identity, registration, txid, epoch, binding = actor[0]
        if (
            not re.fullmatch(r"(?:id/staya-u-|staya/)[a-z0-9][a-z0-9-]{0,23}", alias)
            or epoch != "1"
            or not all(HEX.fullmatch(v) for v in (identity, registration, txid, binding))
            or tags(event, "staya-scope") != [["staya-scope", "1", scope("ge")]]
            or tags(event, "staya-mirror") not in ([], [["staya-mirror", "1", scope("am")]])
            or tags(event, "staya-retain") not in ([], [["staya-retain", "1", "archive"]])
            or len(tags(event, "staya-request")) != 1
        ):
            return False
    if tags(event, "staya-audience") != [["staya-audience", "1", "public"]]:
        return False
    origin = tags(event, "staya-scope")
    if origin == [["staya-scope", "1", scope(site)]]:
        return True
    # The lab appointment permits only GE to AM and requires author opt-in.
    return (
        site == "am"
        and origin == [["staya-scope", "1", scope("ge")]]
        and scope("ge") in assignment(site)["mirror_origins"]
        and tags(event, "staya-mirror") == [["staya-mirror", "1", scope(site)]]
    )


def archival(event):
    return event["pubkey"] == public(WRITER) or tags(event, "staya-retain") == [
        ["staya-retain", "1", "archive"]
    ]

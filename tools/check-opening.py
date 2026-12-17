"""Local-only cross-check of a synthetic direct presentation against SealLink 4A."""

import hashlib
import json
import os
from pathlib import Path
import sys

import jsonschema

ROOT = Path(__file__).resolve().parents[1]
SCHEMA = ROOT / "fixtures" / "direct-presentation.schema.json"
PIN = "7b546b29a425cab48b7110417efebbf677a00320ae3dbc87327ec7e97d4137bc"


def verify():
    state = Path(os.environ["STAYA_LAB_DIR"]).resolve()
    if os.environ.get("STAYA_LAB_BASE") != "35760" or "/.temp/identity." not in str(state):
        raise ValueError("Isolated test lab required")
    sys.path.insert(0, str(ROOT / "network"))
    import authority as auth

    raw = SCHEMA.read_bytes()
    if hashlib.sha256(raw).hexdigest() != PIN:
        raise ValueError("Unpinned direct-presentation schema")
    packet = json.loads(sys.stdin.buffer.read(2_097_153))
    meta = packet["presentation"]
    jsonschema.Draft202012Validator(json.loads(raw)).validate(meta)
    evidence = packet["evidence"]
    name = auth.actor_name(evidence["subject"]["name"])
    subject = auth.Subject("ge", name, auth.observe_view("ge", [name]))
    statement = evidence["statement"]
    payload = statement["payload"]
    if (
        subject.actor != meta["subject"]
        or meta["proof_ref"] != auth.sl.content_addr(statement)
        or meta["commitment"] != payload["body_sha256"]
        or meta["revision"] != payload["seq"]
    ):
        return "REFUSE/WRONG_SUBJECT"
    opening = packet["opening"]
    # Read only. No grant, invocation, reservation or executor journal.
    result = subject.verifier.verify_private_section_disclosure_v2(
        statement,
        auth.sl.jcs_encode(opening["body"]),
        opening["salt"],
        name,
        subject.chain,
        subject.bundle,
        cert_proof=evidence["cert"],
        require_current_cert=True,
    )
    if result.verdict == "ADMIT":
        return "ADMIT/" + result.details["selection_status"]
    return "REFUSE/" + result.refusal_code


if __name__ == "__main__":
    try:
        print(verify())
    except Exception:
        # An upstream exception may quote its input. Never echo an opening.
        print("Unavailable synthetic input or verifier", file=sys.stderr)
        sys.exit(1)

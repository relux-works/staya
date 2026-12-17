"""Local manifest-head journal for membership. The separate witness is on the same test host."""

import fcntl
import json
import os
import tempfile
from contextlib import contextmanager

import authority as auth
from chain import STATE
from protocol import GENESIS, encode, sha

SCOPE = (auth.NETWORK, GENESIS)


def write(path, value):
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        out.write(encode(value))
        out.flush()
        os.fsync(out.fileno())
    os.replace(out.name, path)
    fd = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def snapshot(journal):
    return {"entries": journal.entries, "commitment": journal.commitment}


@contextmanager
def transaction(site):
    # Serialize and compare the entire old witness under one cross-process lock.
    # Publish the store first. The reference can complete one verified tail if
    # the process stopped between these two atomic replacements.
    data = STATE / site / "member-heads.json"
    witness = STATE / "witness" / (site + ".json")
    key = sha(encode(["staya-lab-roster-journal/1", site, *SCOPE]))
    with (STATE / site / "membership.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            before = json.loads(witness.read_bytes())
            stored = json.loads(data.read_bytes())
            journal = auth.sv.FencedJournalV2.replay_persisted_entries(
                key,
                stored["entries"],
                chain_scope=SCOPE,
                external_witness=dict(before),
                store_commitment=stored["commitment"],
            )
            if before != journal.external_witness:
                write(witness, journal.external_witness)
                before = dict(journal.external_witness)
        except (OSError, KeyError, TypeError, ValueError, AttributeError) as err:
            raise auth.Refusal(
                "JOURNAL_FENCED" if str(err) == "JOURNAL_FENCED" else "JOURNAL_LOST", 503
            ) from None
        yield journal
        if before == journal.external_witness:
            return
        auth.require(
            journal.pos == before["pos"] + 1 and witness.read_bytes() == encode(before), "JOURNAL_FENCED", 503
        )
        write(data, snapshot(journal))
        write(witness, journal.external_witness)


def initialize(site):
    """The first service start is the sole creation boundary. Never reset a missing half."""
    data = STATE / site / "member-heads.json"
    witness = STATE / "witness" / (site + ".json")
    marker = STATE / site / "membership.lock"
    if marker.exists() or data.exists() or witness.exists():
        return
    with marker.open("x") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        key = sha(encode(["staya-lab-roster-journal/1", site, *SCOPE]))
        journal = auth.sv.FencedJournalV2(key, chain_scope=SCOPE)
        write(data, snapshot(journal))
        write(witness, journal.external_witness)

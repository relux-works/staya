"""Transaction inclusion witnesses for public Staya regtest records only."""

from base64 import b64encode
from hashlib import sha256

from authority import NAME, hex64, require, sl
from chain import rpc
from protocol import GENESIS


def double(data):
    return sha256(sha256(data).digest()).digest()


def public_output(tx):
    for output in tx["vout"]:
        script = output["script_pubkey"]
        if (
            len(script) == 40
            and script.startswith(bytes.fromhex("6a26534c53430101"))
            and not output["value_sat"]
        ):
            return True
        if tx["version"] == 0x7100:
            info = sl.parse_name_output_raw(script)
            if info and info["op"] in ("NAME_FIRSTUPDATE", "NAME_UPDATE"):
                return NAME.fullmatch(info["name_bytes"].decode("ascii")) is not None
    return False


def branch(txids, index, expected_root):
    require(2 <= len(txids) <= 65536 and 0 < index < len(txids), "CHAIN_MISMATCH")
    current = [bytes.fromhex(hex64(h))[::-1] for h in txids]
    result = []
    while len(current) > 1:
        if len(current) % 2:
            current.append(current[-1])
        result.append(current[index ^ 1][::-1].hex())
        current = [double(a + b) for a, b in zip(current[::2], current[1::2])]
        index //= 2
    require(current[0][::-1].hex() == expected_root, "CHAIN_MISMATCH")
    return result


def inclusion(site, txid):
    """A proof of past inclusion conveys no proof of a current unspent output."""
    hex64(txid)
    try:
        tx = rpc(site, "getrawtransaction", txid, "true")
    except RuntimeError:
        require(False, "PROOF_UNAVAILABLE", 404)
    require(tx.get("confirmations", 0) > 0 and tx.get("blockhash"), "PROOF_UNAVAILABLE", 404)
    raw = bytes.fromhex(tx["hex"])
    require(1 <= len(raw) <= 400000, "WIRE_SIZE")
    decoded = sl.parse_raw_tx(raw)
    require(decoded["txid"] == txid and public_output(decoded), "PROOF_UNAVAILABLE", 404)
    return make_proof(site, txid, tx, raw)


def make_proof(site, txid, tx, raw):
    """Build the bounded branch after the caller selects its permitted object."""
    block = rpc(site, "getblock", tx["blockhash"], "1")
    require(block["confirmations"] > 0 and txid in block["tx"], "CHAIN_MISMATCH")
    pos = block["tx"].index(txid)
    path = branch(block["tx"], pos, block["merkleroot"])
    require(rpc(site, "getblockhash", block["height"]) == block["hash"], "CHAIN_MISMATCH")
    return dict(
        type="staya-lab-inclusion/1",
        network="namecoin:regtest",
        genesis=GENESIS,
        txid=txid,
        block_hash=block["hash"],
        height=block["height"],
        total=len(block["tx"]),
        position=pos,
        siblings=path,
        raw=b64encode(raw).decode("ascii"),
    )

"""Explicit public archive and manifest transport on loopback. No untrusted network hints."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
import authority as auth
from chain import STATE, rpc
from protocol import HOST, encode, endpoint, sha
import recovery
import writers

try:
    import libtorrent as lt
except ImportError as exc:
    raise SystemExit("Install the optional libtorrent wheel with sh network/setup-swarm.sh") from exc


def check(ok, code):
    if not ok:
        raise ValueError(code)


class PublicBytes:
    """Bind one local immutable name or feed selection before contacting the transport."""

    def __init__(self, publisher, via, manifest=None):
        self.via = via
        self.publisher = publisher
        self.observer = recovery.other(via)
        self.subject = None
        self.catalog = None
        self.parts = {}
        if manifest is not None:
            alias = auth.actor_name(manifest)
            self.subject = auth.Subject(self.observer, alias, auth.observe_view(self.observer, [alias]))
            observed = rpc(self.observer, "name_show", alias)
            value = json.loads(observed["value"])
            self.digest = auth.hex64(value["m"]["h"])
            self.name = self.digest
            self.path = "objects/" + self.name
            self.length = len(auth.sl.jcs_encode(self.subject.publication["manifest"]))
            self.pin = self.subject.packet["txid"]
            return
        obs = recovery.selected(self.observer, publisher)
        result = json.loads(recovery.read(via, "lab/directories/" + publisher))
        check(
            result["origin"] == via and result["observation"]["block_hash"] == obs["block_hash"],
            "TIP_CHANGED",
        )
        self.catalog = recovery.verify_head(publisher, result["directory"])
        self.block = obs["block_hash"]
        row = self.catalog["entries"][-1]
        self.pin = row["root"]
        self.name = "data"
        base = "lab/content/" + self.pin + "/"
        self.path = base + self.name
        self.digest = auth.hex64(row["locators"]["data"]["sha256"])
        self.length = row["locators"]["data"]["bytes"]
        for role in ("announcement", "descriptor", "receipt"):
            obj = recovery.read(via, base + role)
            expected = row["locators"][role]
            check(expected["sha256"] == sha(obj) and expected["bytes"] == len(obj), "ARCHIVE_CONFLICT")
            self.parts[role] = json.loads(obj)
        check(self.parts["receipt"] == row["receipt"], "ARCHIVE_CONFLICT")

    @property
    def source(self):
        return endpoint(self.via, "http") + "/" + self.path

    def validate(self, data):
        check(len(data) == self.length and sha(data) == self.digest, "CONTENT_MISMATCH")
        if self.subject:
            parsed = json.loads(data)
            check(auth.sl.jcs_encode(parsed) == data, "NONCANONICAL")
            auth.check_envelope(parsed, "seallink-manifest/2")
            check(parsed == self.subject.publication["manifest"], "MANIFEST_MISMATCH")
            check(rpc(self.observer, "name_show", self.subject.name)["txid"] == self.pin, "NAME_CHANGED")
            return
        events = [json.loads(line) for line in data.split(b"\n")[:-1]]
        check(recovery.events_bytes(events) == data, "NONCANONICAL")
        receipt = self.parts["receipt"]
        pack = dict(
            descriptor=self.parts["descriptor"],
            announcement=self.parts["announcement"],
            txid=receipt["txid"],
            block_hash=receipt["block_hash"],
            events=events,
        )
        row, _ = recovery.parts(self.publisher, pack, self.observer)
        check(row == self.catalog["entries"][-1], "ARCHIVE_CONFLICT")
        parent = self.catalog["entries"][-2]["announcement_id"] if len(self.catalog["entries"]) > 1 else None
        recovery.check_parent(pack, parent)
        for event in events:
            if writers.personal(event):
                writers.verify(self.observer, event, writers.fetch(self.via, event))
        check(recovery.selected(self.observer, self.publisher)["block_hash"] == self.block, "TIP_CHANGED")

    def fetch(self):
        data = recovery.read(self.via, self.path)
        self.validate(data)
        return data


def build_info(directory, name):
    file = directory / name
    storage = lt.file_storage()
    storage.add_file(name, file.stat().st_size)
    builder = lt.create_torrent(storage, 16384, lt.create_torrent.v2_only)
    builder.set_priv(True)
    lt.set_piece_hashes(builder, str(directory))
    # Keep only the content metadata and piece layers. Endpoints are chosen
    # by the local operator and never taken from a wire locator.
    content = builder.generate()
    data = lt.bencode({k: v for k, v in content.items() if k in (b"info", b"piece layers")})
    info = lt.torrent_info(data)
    hashes = info.info_hashes()
    check(info.priv() and not hashes.has_v1() and hashes.has_v2(), "WRONG_TORRENT")
    check(not list(info.trackers()) and not list(info.web_seeds()), "UNTRUSTED_HINT")
    v2 = str(hashes.v2)
    check(sha(lt.bencode(content[b"info"])) == v2, "INFOHASH_MISMATCH")
    return data, v2


class Endpoint:
    def __init__(self, folder, meta):
        settings = dict(
            listen_interfaces="127.0.0.1:0",
            outgoing_interfaces=HOST,
            enable_dht=False,
            dht_bootstrap_nodes="",
            enable_lsd=False,
            enable_natpmp=False,
            enable_upnp=False,
            enable_outgoing_utp=False,
            enable_incoming_utp=False,
            ssrf_mitigation=True,
            allow_multiple_connections_per_ip=True,
            connections_limit=8,
        )
        self.session = lt.session(settings)
        limits = lt.ip_filter()
        limits.add_rule("0.0.0.0", "255.255.255.255", 1)
        limits.add_rule("::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff", 1)
        limits.add_rule(HOST, HOST, 0)
        self.session.set_ip_filter(limits)
        folder.mkdir(exist_ok=True)
        params = lt.add_torrent_params()
        params.ti = lt.torrent_info(meta)
        params.save_path = str(folder)
        params.flags &= ~(
            lt.torrent_flags.paused | lt.torrent_flags.auto_managed | lt.torrent_flags.seed_mode
        )
        params.flags |= lt.torrent_flags.disable_dht | lt.torrent_flags.disable_pex
        self.handle = self.session.add_torrent(params)

    def complete(self):
        deadline = time.monotonic() + 35
        while time.monotonic() < deadline:
            status = self.handle.status()
            if status.errc.value():
                raise ValueError("TRANSFER_ERROR")
            if status.is_seeding:
                return status
            time.sleep(0.05)
        raise ValueError("TRANSFER_TIMEOUT")

    def stop(self):
        self.session.pause()
        self.session.remove_torrent(self.handle)


def run(target, seconds=0):
    check(type(target.length) is int and 0 < target.length <= 8 * 1024 * 1024, "WIRE_SIZE")
    store = STATE / target.observer / "swarm" / target.digest
    store.mkdir(mode=0o700, parents=True, exist_ok=True)
    with (store / ".lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        transfer(target, store, seconds)


def transfer(target, store, seconds):
    cached = store / target.name
    reused = cached.exists()
    if reused:
        check(cached.stat().st_size == target.length, "CONTENT_MISMATCH")
        data = cached.read_bytes()
        target.validate(data)
    else:
        data = target.fetch()
        recovery.save(cached, data)
    meta, infohash = build_info(store, target.name)
    recovery.save(store / "public.torrent", meta)
    report = {
        "sha256": target.digest,
        "bytes": target.length,
        "selected_by": target.pin,
        "kind": "manifest" if target.subject else "public-events",
        "infohash_v2": infohash,
        "magnet": "magnet:?xt=urn:btmh:1220" + infohash,
        "source": target.source,
        "verified_by": target.observer,
        "libtorrent": lt.__version__,
        "cached": reused,
    }
    # An ordinary verified GET can directly supply the original data file to
    # libtorrent. Require a real disk check and zero payload redownload.
    peers = []
    try:
        origin = Endpoint(store, meta)
        peers.append(origin)
        check(origin.complete().total_payload_download == 0, "UNEXPECTED_DOWNLOAD")
        report["cache_seed"] = True
        if seconds:
            print(
                encode(dict(report, port=origin.session.listen_port(), seconds=seconds)).decode(), flush=True
            )
            time.sleep(seconds)
            return
        with tempfile.TemporaryDirectory(dir=STATE / target.observer, prefix=".swarm-") as temp:
            root = Path(temp)
            report["cache_peer_bytes"], _ = copy_from_peer(origin, root / "direct", meta, target, data)
            # This independent empty store can obtain bytes only through BEP 19.
            web = Endpoint(root / "web", meta)
            peers.append(web)
            base = target.source.rsplit("/", 1)[0] + "/"
            web.handle.add_url_seed(base)
            status = web.complete()
            web_file = root / "web" / target.name
            target.validate(web_file.read_bytes())
            report["webseed_bytes"] = status.total_payload_download
            check(status.total_payload_download == target.length, "WEBSEED_INCOMPLETE")
            # Reopen the same verified file in a fresh, peer-only session.
            # Neither final peer has any HTTP or tracker setting.
            web.stop()
            peers.remove(web)
            del web
            source = Endpoint(root / "web", meta)
            peers.append(source)
            check(source.complete().total_payload_download == 0, "UNEXPECTED_DOWNLOAD")
            report["peer_bytes"], report["peer_uploaded"] = copy_from_peer(
                source, root / "peer", meta, target, data
            )
            print(encode(report).decode(), flush=True)
    finally:
        for p in reversed(peers):
            p.stop()


def copy_from_peer(source, folder, meta, target, data):
    """An empty consumer gets only the local peer address and content-only metainfo."""
    download = Endpoint(folder, meta)
    try:
        for p in (source, download):
            check(
                not any(
                    list(func()) for func in (p.handle.url_seeds, p.handle.http_seeds, p.handle.trackers)
                ),
                "UNTRUSTED_HINT",
            )
        download.handle.connect_peer((HOST, source.session.listen_port()))
        received = download.complete().total_payload_download
        sent = source.handle.status().total_payload_upload
        check(received == target.length and sent >= target.length, "PEER_INCOMPLETE")
        final = (folder / target.name).read_bytes()
        check(final == data, "CONTENT_MISMATCH")
        target.validate(final)
        return received, sent
    finally:
        download.stop()


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("publisher", choices=("ge", "am"))
    parser.add_argument("--via", choices=("ge", "am"))
    parser.add_argument("--manifest", help="Resolve a currently selected public lab manifest only.")
    parser.add_argument("--seed-for", type=int, default=0, metavar="SECONDS")
    args = parser.parse_args()
    if not 0 <= args.seed_for <= 3600:
        parser.error("Choose a duration up to one hour")
    try:
        run(PublicBytes(args.publisher, args.via or args.publisher, args.manifest), args.seed_for)
    except (ValueError, KeyError, TypeError, RuntimeError, OSError, auth.Refusal) as error:
        print("Transfer refused:", str(error)[:112], file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

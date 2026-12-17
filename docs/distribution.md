# Public distribution on the local network

The optional distribution experiment answers one question. Can a reader get an immutable public object immediately over HTTP and seed the very same file to a second reader? Use either a public [stream segment](archive-lab.md) or the canonical signed manifest selected by a registered lab name. The only transport peers in this exercise run on the same computer.

## Run the two paths

Start at the repository root with Python 3.13. The standard lab remains usable without libtorrent. The optional [libtorrent 2.0.15](https://pypi.org/project/libtorrent/2.0.15/) wheel is pinned for macOS 15+ arm64 and glibc Linux x86_64.

```sh
sh network/setup.sh
sh network/setup-swarm.sh
network/staya up
network/staya anchor ge
network/staya replicate ge
network/staya swarm ge
network/staya pause ge
network/staya swarm ge --via am
network/staya resume ge
```

Run this sequence on disposable lab data. `anchor` creates a regtest transaction if the selected public data changed. Restore the paused service with `network/staya resume ge` if the command fails. Both Namecoin observers stay online during the outage.

For a signed public manifest, set `NAME` to the exact registered lab name. The local observer must already have its public controller history. Mirrored names can be read via either site.

```sh
network/staya swarm ge --via am --manifest "$NAME"
network/staya swarm ge --via am --seed-for 60
network/staya down
```

The second command announces the local TCP port on standard output, seeds the selected public archive for 60 seconds and stops. Durations are bounded to one hour. The regular command ends after its test transfers. Each command checks the selected object at startup. A long-running seed continues serving those immutable bytes through its deadline. It makes no claim about later name changes.

## What gets verified

1. Select a local source from the two known sites. Check the publisher assignment, signed directory, most recent segment, previous announcement, archive receipt, confirmed SLSC transaction, event signatures and any separate personal publication proofs. The other site's node supplies the chain view. A name lookup instead resolves the lineage, active manifest hash and signature and checks the transaction again.
2. A normal GET or previously cached file supplies the bytes. Verify the exact length and SHA-256 before creating [BEP 52](https://www.bittorrent.org/beps/bep_0052.html) v2 metainfo. A changed cache fails with `CONTENT_MISMATCH`. There is no silent repair. A libtorrent disk check must succeed with zero payload downloaded. A fresh consumer then downloads the verified file from that peer.
3. An empty, independent store uses [BEP 19](https://www.bittorrent.org/beps/bep_0019.html) HTTP byte ranges. HTTP implements GET and HEAD on exact object paths and rejects invalid or multipart ranges. This file is verified and reopened by another peer-only session. It supplies the complete file to one more empty consumer. Both final peers have no URL seeds or trackers. The receiver repeats the application-level checks.
4. Compare `bytes`, `cache_peer_bytes`, `webseed_bytes` and `peer_bytes` in the JSON output. Verify `peer_uploaded` covers the full file. The temporary receivers are discarded. The verified ordinary file and `public.torrent` live under `.temp/regtest/<observer>/swarm/<sha256>/` unless an isolated state directory was chosen.

The content address hashes the public file. The SLSC root commits the archive announcement and event set. The v2 infohash hashes the bencoded info dictionary, which includes the file name and piece tree. Each value has a different purpose. No archive, SealLink envelope or Namecoin frame changes to incorporate a URL.

## Scope and operations

This is a building block for an independent public archiver. It has no unattended crawler, global retention promise, general directory service or iOS background seeder. It accepts a site label and optionally a registered name. It cannot be directed to arbitrary paths, URLs, metainfo or magnets. It never selects private disclosures, wallet state, finder messages, grant presentations or arbitrary object IDs. It honors the [archive admission rule](publishing.md). An already downloaded public object may outlive its selection.

The experiment sets the v2 private flag, disables DHT, peer exchange, local discovery and automatic router port mapping, and confines peers to loopback. The WebSeed base is supplied locally. Neither the published metainfo nor the bare `btmh` string supplies network hints. Public resolution must separately satisfy [SealLink's locator registry](https://github.com/relux-works/seallink-spec/blob/7af01e2070c80dcd2feb7f4f96972f3d6ebf960d/registry/locator-schemes.json) and [SPEC-03 §4](https://github.com/relux-works/seallink-spec/blob/7af01e2070c80dcd2feb7f4f96972f3d6ebf960d/spec/SPEC-03-identity-and-custody.md). Do not publish the loopback URL as a production locator.

On macOS run `STAYA_SWARM=1 sh tools/check-identity.sh` after both setup commands. The Swift Testing case `webSeedEndpoints` checks the mirror during an origin outage, a multi-piece signed archive, a registered manifest, range boundaries, malformed ranges, unexpected query parameters and altered cached bytes. The default test run checks the HTTP paths only. Logs go under `.temp/identity.verify.*/swift.log`.

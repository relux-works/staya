# Staya · reference implementation

One reader, two communities, replaceable operators. Start with a neighborhood in Tbilisi and another in Yerevan. Read either feed, bring them together and see which operator served each signed note.

**Development preview.** Run the [local network](docs/regtest.md) with two HTTP operators, two Nostr relays, two Namecoin Core 28.0 regtest nodes and a [native Swift client](clients/apple/README.md) for macOS or iOS Simulator. Or open the offline viewer below. Both use the [Staya draft.2](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md) public stream shapes. The network uses real signatures and disposable regtest registrations. Its shared test author and synthetic appointments carry no production authority.

## Wallet and rescue pilot

Publish a [declaration of membership or a shared-control link](docs/circles.md#public-declarations). Checking a declaration uses the two selected manifests. Actual membership still requires the organization's authenticated roster and the member's exact acceptance.

Both local relays can deliver an opt-in [SealLink manifest over Nostr](docs/publishing.md#discover-a-signed-manifest). The reader verifies the discovery key in the actual name transaction and checks the signed envelope received in kind 30079.

Registration can use the lab sponsor or a [holder-paid regtest output](docs/identity-lab.md#paying-with-test-coins). The second path verifies a deposit at a new wallet address, signs the allocation locally and uses no sponsor payment. It remains limited to the private chain.

Enter `staya/ivan` and `staya/rex` to request those exact public regtest names. A bare handle still selects the existing `id/staya-…` spelling. The [name rules](docs/identity-lab.md#choosing-a-name) explain shared uniqueness, old wallets and privacy.

The [Swift light reader](docs/regtest-reader.md) checks public transaction inclusion against headers fetched directly from both local Namecoin peers. An optional, read-only iPhone sample replays two name operations and two public archives offline.

Register a person and a pet with separate local keys, confirm a second manager in another wallet and issue two independently revocable collar instances. Open an anonymous card through either operator, send one encrypted note, and verify recovery after the home HTTP service stops. [Wallet guide and trust boundaries](docs/identity-lab.md) · [Pinned verifier inputs](network/authority.lock.json).

Two holders can also [transfer control of a pet profile](docs/identity-lab.md#transfer-control-between-wallets) using separate encrypted wallets. The original registration, actor and active tags survive the change. New control and recovery keys take effect together.

The wallet can [share a care sheet or synthetic payee instructions](docs/identity-lab.md#share-a-private-extract) as a file encrypted to one registered person. Check a retained copy against either operator. This direct presentation needs no grant. Payments and delegated reads are outside the pilot.

Use the native Archives tab to [rebuild public history](docs/archive-lab.md) from either copy and export the verified set in event ID order. It reports the exact missing segments if a retained chain is incomplete.

Enable [personal Nostr posting](docs/publishing.md) in Wallet to sign with a registered Vake identity. The active wallet uses its own selected key. New publications have separate choices for room mirroring and archive retention. A locked wallet leaves the shared demonstration composer available.

Each encrypted wallet also keeps its [room choices, per-source position, local filters and unsigned Vake draft](clients/apple/README.md#personal-reading-state). A new registration with the same spelling receives a different identity. Old tags cannot reach it.

Use a separate [organization wallet](docs/circles.md) for invitation-only membership. Verify both sides against a new roster head, refresh an unchanged entry’s proof, withdraw an individual seal and rejoin under a new ID. The pilot circle carries no neighborhood posting authority.

The Apple wallet signs ML-DSA-65 statements and regtest name transactions on the client. Operators verify the selected public proofs against mined names using a pinned SealLink 4A candidate. Everything runs locally. The feed demonstration still uses its own synthetic author. Keep real data and mainnet funds out of this pilot.

## Run the network

For a clean, separate Mac lab see [the offline kit](tools/offline/README.md). Its packaged app uses its own wallet directory and ports 36760–36773. It can run alongside the workspace lab. The archive contains no pre-enrolled accounts or chain state. Native Python 3.13 remains a prerequisite.

Use an Apple Silicon Mac or x86_64 Linux with Python 3.13. Initial setup downloads pinned dependencies to `.temp/`. Subsequent runs can start offline. Use only disposable test notes.

```sh
sh network/setup.sh
network/staya up
network/staya status
```

On macOS, from the repository root, run `(cd clients/apple && sh build-mac.sh)` and open `build/StayaLab.app`. The client reads both scopes and publishes to an explicit destination. Run `network/staya down` to stop the processes. See [network commands and data retention](docs/regtest.md) and [client build and Swift Testing](clients/apple/README.md).

## Run the reader

Use Node.js 22 or newer. No package install, local server, account or network is required.

```sh
node tools/lab.mjs check
node tools/lab.mjs build
```

Open `build/staya.html` in a browser. Try hiding the Vake copy of the shared post. The Arabkir copy should remain visible. Disconnect Arabkir, switch back to both and restore it. Preview a destination without sending anything. Reset returns to the initial local state.

## Where to work

| Question | Source |
|---|---|
| What is implemented and what runs where? | [Reference architecture](docs/architecture.md) |
| How are authority, retries and private data handled? | [Integration contracts](docs/contracts.md) |
| What has the lab demonstrated and what does the upstream team still need to decide? | [SealLink integration report](docs/seallink-integration.md), [97-rule evidence index](docs/field-evidence.md) and [open decisions](UNRESOLVED_QUESTIONS.md) |
| What can teams build in parallel? | [Milestones and acceptance](docs/delivery.md) |
| How do the pieces connect? | [Architecture diagrams](diagrams/README.md) |
| Which protocol bytes are used? | [Source lock](sources.json) and [fixture attribution](fixtures/LICENSE.md) |

The [technical portal](https://relux-works.github.io/staya-landing/spec/) serves the English specification. Application-specific changes go through [staya-spec](https://github.com/relux-works/staya-spec). Reusable wire, identity and authority changes go through [seallink-spec](https://github.com/relux-works/seallink-spec).

## Tools

The Apple Silicon kit includes an optional **Test WebSeed and BitTorrent.command** for macOS 15+. Run **Archive public posts.command** first. A builder supplying offline inputs can set `STAYA_LOCAL_WHEELS` to the combined pinned wheel directory, `STAYA_SWARM_NOTICES` to the three matching upstream license files and `STAYA_NC_COPYING` to the nc28.0 license. The builder checks the same hashes in both modes.

- `bash tools/build-offline-kit.sh` builds an Apple Silicon ZIP and SHA-256 file under `build/` from a clean Git tree. Run `sh network/setup.sh` on the builder first to cache the digest-pinned reference inputs and Namecoin archive. The builder uses the standard Xcode toolchain and Python 3.13. The development-only `--staged` option uses the exact Git index tree.
- `bash tools/check-offline-kit.sh build/Staya-Offline-<tree>.zip` exercises an extracted kit with a temporary home, damage detection, the offline runtime, five native checks, a service restart, archive import and recovery with the original site stopped. Use a locally built ZIP and run `sh clients/apple/prepare.sh` on the developer Mac first. Evidence stays under `.temp/offline-verify.*`. The exercise fails before starting a second offline lab on occupied ports.

- `network/staya anchor ge` mines a public regtest snapshot. `network/staya replicate ge` transfers the signed stream to the other local store. `network/staya rebuild ge --via am` verifies and writes the export under `.temp/regtest/am/rebuild/ge/`. Swap the site labels to reverse direction.
- `sh network/setup-swarm.sh` installs optional libtorrent after the regular setup. `network/staya swarm ge --via am` verifies a replicated public file and tests HTTP, WebSeed and peer-only transfers. `.temp/regtest/<observer>/swarm/` retains the verified file and v2 metainfo. See [public distribution](docs/distribution.md) for manifest transfers, bounded seeding and Swift checks.

- `sh tools/check-identity.sh` runs native signature, encrypted storage and network checks on a separate pair of disposable nodes. It prints the local evidence directory. No graphical tests.
- `sh tools/check-identity.sh --example` creates and verifies a fresh offline iPhone example. Only the printed `.temp/identity.verify.*/StayaSample.json` goes into the optional signed app resource. The command stops both sample nodes before replay.
- The same driver runs `tools/check-opening.py` through a private pipe on synthetic data. The CLI replays a submitted extract against SealLink 4A and [the pinned Staya presentation schema](fixtures/direct-presentation.schema.json). It prints only the result. See the [local invocation](docs/identity-lab.md#reproducible-checks).
- `.temp/network-env/bin/python3 -I network/proof_source.py` checks the downloaded SealLink source set against its SHA-256 lock and prints the path. Setup installs these inputs and pinned schema dependencies under `.temp/`.

- `node tools/lab.mjs check` verifies the fixture digest, signed-event IDs, scope selection, expected ordered projections, interruption and retry examples. It writes a short report to stdout. The pinned specification runner verifies BIP-340 signatures. The offline viewer accepts only the exact prechecked corpus.
- `node tools/lab.mjs build` runs the same checks and writes a portable standalone reader to `build/staya.html`. Generated HTML stays out of Git.
- `mkdir -p build && dot -Tsvg diagrams/graphviz/operator-boundaries.dot -o build/operators.svg` renders a view with Graphviz. See the [diagram instructions](diagrams/README.md) for the second view.
- `network/staya check` exercises the two running operators, adds test notes, interrupts the Georgian service, resumes it and mines public archives. Receipts and logs stay under `.temp/regtest/`. The Swift tests use the native networking layer with no UI automation.

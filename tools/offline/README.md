# Staya Offline Lab

This kit is for an Apple Silicon Mac running macOS 14 or newer with a native Python 3.13 installation. It includes the Staya app, the two lab operators, two Nostr relays, the digest-pinned SealLink verifier inputs, seven regular Python wheels, an optional libtorrent wheel for macOS 15+ and the official Namecoin Core 28.0 archive. Python itself is a prerequisite. No Git checkout, Xcode build, package index or external operator is required to use the kit.

Keep the extracted folder together. Use **Verify kit.command** to check the local package contents and app signature. **Start Staya.command** prepares the local environment, starts the two nodes and both sites, then opens the app. The first launch creates a fresh test chain. **Status Staya.command** prints the two observations. **Stop Staya.command** stops the lab services. Quit the app separately. There is no login item.

The app uses dedicated loopback ports 36760–36773. Its encrypted wallets, runtime and regtest chain are stored under `~/Library/Application Support/works.relux.staya.lab.offline/`. They survive shutdown and are separate from the workspace edition. Do not import a wallet or tag from a different test chain. An exported wallet file by itself cannot restore a deleted chain.

## Try the two sites

New in this build, use explicit `staya/` names, choose the local sponsor or an existing exact regtest deposit, and inspect current statements between accounts. Try the [signed membership and shared-control paths](Guides/circles.md) and [manifest discovery](Guides/publishing.md). The native reader checks transaction inclusion directly against both packaged Namecoin nodes. Keep both nodes up for those checks. All keys and coins are for this disposable chain only.

To test [WebSeed and BitTorrent](Guides/distribution.md), first start the network and run **Archive public posts.command**. On macOS 15 or newer run **Test WebSeed and BitTorrent.command**. It uses the included wheel and downloads the latest public segment through each mirror, verifies both peer paths and exits. A run consumes no external network capacity and creates no new archive transaction. A missing archive must be created first. The source-checkout commands in Guides are for developers.

1. In Walks switch between Vake and Arabkir. The unauthenticated demonstration uses a publicly reproducible writer. Public fixture profiles have no production authority.
2. In Wallet register a person and pet using invented names. Use a fresh test passphrase. Keep an encrypted backup after each change. Local names expire after 30 mined blocks. Limited pre-signed renewals are optional. Only explicit activity mines blocks.
3. In Rescue paste the copied test collar URL. Choose another operator. A scan sends no message. A finder can explicitly choose one contact for a private note.
4. Create a second wallet to try a transfer, co-management or encrypted care sheet. Use a separate organization wallet to try individual member invitations and withdrawal. The [wallet guide](Guides/identity-lab.md) and [circle guide](Guides/circles.md) describe the steps. Use **Start Staya.command** in place of the developer setup steps in those guides.
5. To publish as a registered author, enable the dedicated Vake signing key. Decide separately whether to allow an Arabkir room copy and archive retention.
6. To create public test snapshots, run **Archive public posts.command**. This deliberately mines regtest commitments and copies the public packs to the partner store. Then choose Archives and verify the same publisher through each site. This does not copy encrypted wallets, inboxes or private sections.

This development build has a local ad hoc signature. No Developer ID or Apple notarization is claimed. Observe normal macOS security policy. There are no real payments or live community appointments. Keep real personal data, medical information, payment credentials and mainnet funds out of the pilot.

## Package contents and limits

The digest list detects missing or damaged files. Use the published ZIP digest from the delivery channel for an external comparison. The service processes and nodes share the same Mac. The set of demo signing keys is intentionally reproducible. Wallet material and operator databases are generated after extraction and never bundled.

The source Git tree is in `Resources/TREE`. [Staya reference source](https://github.com/relux-works/staya) · [Staya specification](https://github.com/relux-works/staya-spec) · [SealLink specification](https://github.com/relux-works/seallink-spec) · [Namecoin Core 28.0](https://github.com/namecoin/namecoin-core/tree/nc28.0). See the accompanying licenses in the app resources, wheel metadata, `Resources/Namecoin-COPYING.txt`, `Resources/fixtures/LICENSE.md` and `Resources/authority/LICENSE.md`.

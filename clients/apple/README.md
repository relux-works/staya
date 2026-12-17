# Staya Lab · SwiftUI for iPhone, Simulator and Mac

Live operation requires the two local nodes and operators. A physical device has its own loopback interface. Use the [offline example and Namecoin verification guide](../../docs/regtest-reader.md) to include a signed public test history in a development build. Leave the sample out for the regular network client.

The shared Swift package contains a native feed reader, the [encrypted regtest wallet and collar viewer](../../docs/identity-lab.md), an HTTP and WebSocket client, narrow C adapters to libsecp256k1 and mldsa-native and Swift Testing checks. Use a local [two-operator stack](../../docs/regtest.md). It talks only to the four loopback services. Test data only.

## Prepare

Use Xcode with Swift 6, macOS 14 or newer, an available iOS 17+ simulator and XcodeGen. Start the lab from the repository root, then enter this directory.

```sh
sh network/setup.sh
network/staya up
cd clients/apple
sh prepare.sh
swift test
STAYA_NETWORK=1 swift test
```

The preparation script downloads the pinned [libsecp256k1 0.6.0](https://github.com/bitcoin-core/secp256k1/tree/v0.6.0) and [mldsa-native 2.1.0](https://github.com/pq-code-package/mldsa-native/tree/v2.1.0) sources into the ignored `.vendor/` directory. It checks both archive digests before extraction. The notices travel with both local app builds. No developer account is needed. The first test command runs signature and audience checks. The second also publishes test notes on both relays, checks idempotency, visibility and a common chain tip. Use a newly provisioned lab for this bounded first-page exercise. These are model and network tests only.

## Run

On Mac run `sh build-mac.sh` from this directory. Open `../../build/StayaLab.app`. The app has a local ad hoc signature. For iOS run `xcodegen generate`, open `StayaLab.xcodeproj` and select the StayaLab scheme with an iPhone Simulator. The simulator shares the Mac's loopback network. The development build does not route to a physical phone.

**Try it.** Read both neighborhoods. Filter to Vake or Arabkir. Open Copies on a mirrored event and hide one copy. Refresh a single paused source after resuming it. Compose a synthetic note, choose a separate destination and explicitly allow mirroring if desired. The destination defaults to no selection. Nothing goes to a public network. Local display filters and pending composition live in memory. After an ambiguous outcome keep the app open and reconcile the original signed ID. A repeated note with the same ID remains a single record.

## Personal reading state

The registration form also offers an [organization wallet](../../docs/circles.md). Its separate deposit pool, private roster and membership documents are distinct from a personal profile. Keep the newest encrypted backup after every issuer change.

Open a wallet to keep a personal reader. In Walks choose **Combined** and select the included rooms. Opening a single room is a temporary view. It preserves the combined selection and the other operator’s continuation. An empty combined selection and a failed source are displayed separately.

The Copies menu saves a position in one room, hides one serving copy or blocks the author across both rooms. A personal block uses the actor ID across rotations. A shared test-writer block applies to every note by that fixture key. Use the corresponding jump button when the saved note is in the loaded pages. If a source changed, fetch older pages as needed to find the marker. Hidden notes remain excluded.

The wallet stores its last view, room choices, opaque cursors, read markers, hides, blocks and local unsigned Vake draft in the same encrypted container. The caller revalidates the first page and reconstructs the prior range only under the same chain, scope, assignment, policy, operator and snapshot. An invalidated cursor reopens only that room. The app never forwards a cursor between origins. It does not cache feed bodies for offline authority. An unsigned draft does not carry consent to post, mirror or archive. Signing replaces it with the exact pending event. The shared demo view stays in memory.

These behaviors follow [Staya §3](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/03-clients.md) and [§11](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md).

## Boundaries

The [personal posting guide](../../docs/publishing.md) explains opt-in transport keys, destination checks, encrypted pending messages and historical admission evidence. With an unlocked account, the Walks tab signs only under its selected personal key. The [Archives tab](../../docs/archive-lab.md) can verify retained public packs through the other site.

Run `sh tools/check-identity.sh` at the repository root for the isolated local wallet journey, including the Apple and Web Crypto round trip. The script exercises no UI. The ordinary `swift test` command skips tests that require an external operator, a web cryptography runtime or control of an isolated process.

The core checks exact expected laboratory scope, operator, policy, observation freshness, audience tags, ordering, note ID and BIP-340 signature. The UI shows the operator's reported regtest height. An unavailable source is marked separately. A mirror must retain the exact signed original and the author's mirror opt-in. Fixture authorization remains explicit until the pinned SealLink proof stack is independently available. The shared demonstration key is public. Do not use it for personal communications or funds.

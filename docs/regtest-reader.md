# Verifying a public record on an Apple device

The native reader can verify that the transaction for a displayed public record appears in a particular regtest block. The interactive path obtains headers from two Namecoin Core processes. An optional offline example carries the relevant headers and four inclusion proofs in the development app.

## What the reader checks

| Read | Independent checks on the device | Still reported by a service |
|---|---|---|
| Archive restore | Both signed trees, announcement and entry signatures, raw transaction ID, path to the block and exact zero-value SLSC output | Availability of all relevant archives and current operator appointment |
| Collar lookup | Controller and manifest signatures for the supported profile, card commitments and the returned pet name's actual `NAME_FIRSTUPDATE` or `NAME_UPDATE` output | Completeness of name history, latest unspent status and service availability |
| Public wallet-authored note in a feed or archive | BIP-340 signature, signed admission receipt, selected Nostr binding, registration or update output for that binding, and the receipt block | Completeness of intervening updates and membership decisions |
| Built-in public example | A registration followed by its direct spend, both public manifestations and two signed archive segments | Nothing is fetched during replay. The example's horizon is historical. |

The shared test author remains a public fixture. Signature checks on that author never establish the identity of a person. A holder receipt alone is a separate acknowledgement path. Later feed and archive reads verify inclusion for personal events.

## Live path

1. Use `sh network/setup.sh` and `network/staya up`. Launch the Mac client or the iOS Simulator. Open Archives or a registered pet card. Both HTTP and peer ports belong to the same local lab. The default peers are `127.0.0.1:34763` and `127.0.0.1:34773`. Each port is three above the site's HTTP base. A stopped web origin can still be served through the mirror if both nodes are available.
2. The reader speaks the regtest peer protocol, starting with `version` and `verack`, then `getheaders` from a pinned genesis hash. It checks message magic, framing, checksum, a bounded page count, header links, version and chain ID, median time past and fixed regtest difficulty. For merged mining it checks the parent work, parent coinbase path, merged-mining commitment, auxiliary index and chain branch. Both peers must yield the selected height and hash. Inconsistent tips fail the read. Retry on a stable tip.
3. `GET /staya/v1/lab/inclusion/{txid}` returns the public transaction, block hash, height, position, transaction count and sibling hashes for a supported published Staya name or SLSC record. It exposes no arbitrary RPC method, private key or signing operation. The reader computes the non-witness txid, reconstructs the Bitcoin-style transaction Merkle path and matches the output to the application evidence. A name record commits the logical controller ID and the exact signed manifest address.
4. `sh tools/check-identity.sh` exercises the live paths in a scratch copy. `verifyRegtestBlocks` checks valid name and archive transactions and refuses changed transaction bytes, an extra or wrong sibling, a different name value, an incorrect chain link, a malformed auxiliary parent, insufficient work, a wrong block and an older tip. `boundedRegtestReader` checks size and encoding limits. No UI run is required.

## Physical iPhone

The phone's loopback is the phone. No development service is published on the LAN. For a self-contained build, run these commands in a clean local working copy on a Mac configured for the lab.

```sh
sh network/setup.sh
sh tools/check-identity.sh --example
```

The printed sample path is inside an isolated `.temp/identity.verify.*/` directory. Set `SAMPLE` to that exact file. Keep the generated resource local. Use a clean build directory for a different sample or a build without one.

```sh
cd clients/apple
sh prepare.sh
cp "$SAMPLE" .vendor/StayaSample.json
xcodegen generate
open StayaLab.xcodeproj
```

Build the StayaLab scheme for the selected device with its approved Apple Development provisioning. The optional resource adds the **Offline** tab. It shows Rex, two public rooms, inclusion heights and the hashes checked on this device. Select **Verify again** to replay the same evidence. Only the app-bundled sample is read. No file from a peer or an external URL is accepted. The other tabs use the separate local-service configuration.

The example is generated from a new regtest and has a 4 MiB limit. Its test stops the network, replays the evidence, checks an altered header and sibling, swaps the two room proofs and refuses trailing data. The example excludes wallet state, private key material and physical collar serials. Never package the surrounding temporary directory.

## Assurance limit

This is a bounded inclusion reader with up to 8,192 headers, canonical lab AuxPoW, two local peer processes and a fixed network. It does not maintain mainnet state, implement retargets, select competing forks by accumulated work, validate every transaction or check the entire UTXO set. A Merkle path cannot establish that a later spend was never withheld. The operator still checks current state with Namecoin Core. Two processes under one owner provide a useful comparison and share a failure domain.

The reference boundary is [SealLink SPEC-02 §1.1](https://github.com/relux-works/seallink-spec/blob/7af01e2070c80dcd2feb7f4f96972f3d6ebf960d/spec/SPEC-02-ledger-and-names.md), [ADR-027](https://github.com/relux-works/seallink-spec/blob/7af01e2070c80dcd2feb7f4f96972f3d6ebf960d/decisions/ADR-027-mandatory-spv-checkpoint-and-pruned-sidecar-pattern.md) and [Namecoin Core nc28.0 AuxPoW](https://github.com/namecoin/namecoin-core/blob/nc28.0/src/auxpow.cpp). The [Staya public-stream profile](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md) and proof shapes on this lab API remain separate. No Tier 2 or production assurance is claimed.

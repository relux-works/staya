# Rebuild a public archive through a second operator

Choose **Archives** in the Apple client. Select the original publisher and then the operator to read from. Rebuild and verify. The result shows the number of signed packs, distinct public events, signed head, event-set digest and observed block. Export writes one event per line in ID order. A current feed may contain later posts outside this archive. The index and public events remain separate from wallets, inboxes and private extracts.

This implements a local version of [Staya §6](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/06-network.md) STY-ARC-001..007 and the public recovery exercise in [FIELD 10](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/vectors/FIELD.md). It follows the independent storage model in [Swarma chapter 27](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/27-socialnyj-sloj.md) and the separation of publication and permission in [chapter 6](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/06-granty.md). The directory format and endpoints below are laboratory extensions. The development kit uses public fixture signers and local Namecoin assignment pins. Anyone with the fixture seeds can reproduce the demo signatures. The two stores, service processes and nodes share a host. No production authority, exhaustive remote retention or independent administration is claimed.

## Reproduce

After [local setup](regtest.md) start the lab. To create a new public snapshot for Vake, run `network/staya anchor ge`. Each anchor mines a new regtest transaction and can advance the leases of unrelated test names. If an anchor is already available, start with replication.

```sh
network/staya up
network/staya replicate ge
network/staya rebuild ge --via ge
network/staya pause ge
network/staya rebuild ge --via am
network/staya resume ge
```

Compare `network`, `genesis`, `scope`, `height`, `block_hash`, `head` and `set_sha256`. At the same block and signed head they must agree. The second rebuild uses only the retained Armenian copy and its node. The pause stops the specified HTTP and WebSocket processes. Node comparison and the other operator stay available. To copy Arabkir to Vake, run `network/staya replicate am`. Use `network/staya rebuild am --via ge` to read that copy. The CLI does not silently consult the other provider. Importing an archive cannot insert a post into a room or confer a posting right.

`replicate` validates the full signed prefix and the destination node’s active-chain confirmations before replacing its selected head. Repeating the command with unchanged bytes reports `inserted = 0`. A later observed directory cannot omit or replace previously accepted segments. `rebuild` writes a deduplicated UTF-8 NDJSON export under `.temp/regtest/<observer>/rebuild/<publisher>/<head>.ndjson`. Each line ends in LF. The corresponding `archive-head.json` records the last successful selection. The independent copy lives in `.temp/regtest/<observer>/replicas/<publisher>/`. Both stores retain the selected data until removed locally. The Apple client compares successive heads within the current app session. The CLI persists its previous head across runs.

A failure exits with status 2. `ARCHIVE_GAP` reports the missing sequence numbers. A conflicting segment, changed block or lower head prevents replacement of the last successful export. A newer cumulative snapshot cannot stand in for a missing predecessor. An unavailable head cannot be treated as an empty feed.

## Evidence and transport

Personal wallet posts require specific [archive consent](publishing.md). Their public admission proofs are retrieved and verified separately at `lab/admissions/{event_id}`. A retained proof accompanies its associated archive and does not place the event in the local relay. The older shared test writer has a separate fixture rule.

The signed `staya-lab-archive-head/1` payload commits the scope, publisher, operator, assignment digest, regtest genesis, retention label, ordered entries, distinct event count and SHA-256 of the concatenated sorted unique binary IDs. The signed kind 1 event has a single `["staya-archive-head","1",SHA256(JCS(payload))]` tag. The directory and archive announcements stay outside the data stream. An entry includes its sequence, SLSC root, announcement ID, receipt and four typed content locators with digests and sizes. At most 256 segments are admitted in this lab. The [archive descriptor](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/schemas/archive.schema.json) and the exploratory 38-byte SLSC payload remain unchanged.

| GET route under `/staya/v1/` | Content |
|---|---|
| `lab/directories/{ge,am}` | Signed index for the named publisher, serving operator and fresh regtest observation |
| `archives/{root}` | Complete signed public pack for the final 32-byte Merkle root |
| `lab/content/{root}/data` | The exact canonical NDJSON bytes |
| `lab/content/{root}/descriptor` | The canonical archive descriptor |
| `lab/content/{root}/announcement` | The signed kind 1 announcement |
| `lab/content/{root}/receipt` | Transaction ID, block hash, height, zero-based position, root and chain binding |

The full-node reader verifies the independently observed block, transaction and exact standalone SLSC output. Reorganization or incompatible observations interrupt reconstruction. The [native reader](regtest-reader.md) also requests headers directly from both local nodes and checks each transaction path and SLSC output. It verifies signatures and both archive trees, checks the hashes of all four representations and derives the same set digest using an independent recursive Merkle implementation. The CLI and app keep the lexicographically smallest signature among the valid presented variants of one event ID.

## Regression exercise

`sh tools/check-identity.sh` runs the Swift Testing archive exercise in a disposable checkout. It includes multiple real anchors, CLI and native byte equality, typed lookups, repeat import, an unanchored tail, restart, unavailable source, omitted pack, substituted root, bad signature, wrong parent and changed block. The missing-pack control temporarily moves synthetic bytes out of all three test paths and restores them after the check. It never operates on the interactive lab.

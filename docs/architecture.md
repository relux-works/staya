# Reference architecture

## Independent communities

A family in Georgia manages a pet profile. A finder in Armenia scans the same public collar after the Georgian viewer has disappeared. Both readers must agree on the original registration and the current authorized relationships. Availability comes from independently retained evidence. The Namecoin ledger anchors the selected history and commitments. A digest alone cannot supply missing bytes.

Three different identities participate in this flow. The pet retains a portable actor and registration. Each human signs with their own role and device. An operator is an appointed service actor for a specific scope. A community may replace the service while preserving its rooms. The same service may host multiple communities. A service identity is never a shortcut to membership.

The offline scenario concentrates on a public feed. Two synthetic operators serve a room with the same local slug. The client checks the pinned corpus, projects each eligible source, combines identical public events and retains the permitted origins. The [network development kit](regtest.md) exercises HTTP, opt-in mirror delivery, native signing and regtest commitments. Its authority inputs remain test-only.

The [identity and rescue pilot](identity-lab.md) adds native Swift keys, sponsored registration, controller and manifest proofs against a pinned SealLink 4A candidate and a separate contact inbox. The Swift client checks selected records and delegates the chain view to a lab operator. The Rust and Kotlin components below describe the target architecture.

## System boundaries

| Component | Owned state | Primary interface and failure boundary |
|---|---|---|
| Mobile reader and wallet host | Selected account, per-scope continuation, local filters, drafts and OS key handles | Native Swift and Kotlin hosts call the Rust boundary. A missing proof pauses the dependent action. |
| Public web viewer | Short-lived, explicitly public data and a portable lookup path | Anonymous browser rendering and alternate origins. A scan creates no sighting. |
| Operator API | Assignments, policy revisions, public snapshots, membership applications and durable operation IDs | Draft.2 HTTP contracts, replacing one operator without resetting other subscriptions. |
| Relay and import worker | Original signed events, authorized source copies, route outcomes, scoped quota ledger | NIP-01 notes. NIP-42 connection authentication. Peer imports preserve the original actor. |
| Moderation and issuer console | Case evidence, scoped decisions, protected review materials, claim lifecycle | Authorized action, effect receipt, appeal and reissuance. Public and confidential projections are separate. |
| Archive worker | Public packs, signed descriptors, inclusion receipts and gap reports | Replicate through independent stores. Recover by verified stream heads. |
| Private delivery | Device directory references, encrypted queues, key packages and group commits | MLS conversations, ciphertext attachments and opt-in wake notifications. The delivery worker has no blanket right to read content. |

These are ownership boundaries. A small operator can start with a single API process, a transactional database with an outbox, a relay, an archive worker and an independent proof service. Split processes as scaling, access or maintenance requires. Keep the recovery signer, sponsor funds and journal witness in separate administrative domains.

## Repository and dependency map

| Location | Implementation decision |
|---|---|
| [staya-spec](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec-config.json) | English BCP 14 rules, schemas, wire examples and class obligations. The application consumes immutable pins. |
| [staya-landing](https://github.com/relux-works/staya-landing) | Technical portal, human and machine discovery. A product home can link the same stable paths. |
| [seallink-core-rs](https://github.com/relux-works/seallink-core-rs) | Shared typed observation boundary. Planned client-side proof validation and key-handle adapters for both native platforms. |
| [seallink-go](https://github.com/relux-works/seallink-go) | Byte-address checking, then independent server verification and CLI. |
| [seallink-infra](https://github.com/relux-works/seallink-infra) | Read-only mirrors, historical observers, sponsor and renewal operations, witness service. |
| This repository | The reader in `web/`, approved synthetic inputs in `fixtures/`, checks in `tools/`, native app in `clients/apple/` and the loopback stack in `network/`. Planned Android, production operator services, private delivery and console share one release history. |

The design follows Swarma's [authority boundary](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/06-granty.md) and [independent retrieval model](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/27-socialnyj-sloj.md). The pinned SealLink specification owns wire semantics. Reuse the current public [SealLink authority model](https://github.com/relux-works/seallink-spec/blob/9abfe735c417efbc908a0e4c7a40f26bf2eabf57/spec/SPEC-00-architecture.md). Staya refines relationships and application data in the [community chapter](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/02-communities.md). Use [the dependency table](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/DEPENDENCIES.md) for pending integration gates. Prototype examples exercise only the declared public stream subset.

## Deployment and trust

Each country can run its own community roots, service domains, governance keys and visibility policy. Start with Georgia → Tbilisi → Vake and Armenia → Yerevan → Arabkir. Batumi and Gyumri add a second branch in each country. Both parties sign the same child terms. Only one current primary parent is selected. Bound traversal to eight edges and report incomplete ancestry. Parentage helps discovery. Every appointment, room permission and sponsored allowance requires a separate policy decision.

For real actions use a Tier 1 observer with a locally controlled indexed full node and an independently administered comparison source. Record network, genesis, evaluation point, observation horizon, block hashes and age. A connected phone identifies the provider and trust mode. Light-client inclusion alone leaves the completeness of later spends unresolved. Do not represent the lab as either assurance tier.

Select storage by audience. Public notes, public rescue details and signed public outcomes can be mirrored within their retention policy. Community material requires independent room checks. A selected-recipient body and salt travel only over a confidential channel. Keys, precise location and private case evidence stay out of public indexes, telemetry, archives and push payloads. Use synthetic data for the initial operator exercises.

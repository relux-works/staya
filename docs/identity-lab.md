# Local wallets, managed profiles and collar recovery

This is a disposable, opt-in integration for **Namecoin regtest**. The local stack runs a separate Apple key store and two lab operators. A person and a pet have separate actors, registrations, rolling output keys and post-quantum records. The operator checks the reference controller and current cert paths against a fresh two-node observation. The public feed's shared demonstration key remains independent of every wallet key.

## Try the end-to-end path

1. Start the [two operators](regtest.md). Open the [native client](../clients/apple/README.md). Select Wallet and register a human and pet together, or add a pet to an existing human later. Use invented data. Handles are 1–24 lowercase ASCII letters, digits or hyphens, beginning with a letter or digit. The two namespaces are `id/staya-u-` and `id/staya-p-`. Display and species are independent.
2. Read the cost and publication choices. Choose a new local passphrase. No service sees that passphrase. A 15-minute lab offer covers 0.20 test NMC per name. The wallet signs two fixed-fee (0.002 each) spends to register. It can separately authorize up to eight additional 0.002 rolling renewals of exactly that revision. Only synthetic regtest value is used. Control and recovery each have a separate 1-of-1 key in the encrypted wallet. They share one failure domain. A real deployment needs independently guarded recovery.
3. Wait for the two confirmations of identity at the application layer. The sponsor mines on the GE node and publishes the exact public records. The AM operator receives those records over the loopback HTTP API and builds the proof against its own node and the comparison RPC. Use **Check the second operator** after a temporary failure. The client exposes tag export only after that second verification.
4. Export an encrypted backup to a location you control. Repeat after a change. An older copy can recognize its pre-signed unchanged-content renewals. A new unrecognized spend suspends further editing from that copy. Keep the latest backup and its passphrase separate. Restore creates a different file and never replaces the previous wallet.
5. Open a tag on either side, copy its lab URL or export the NDEF bytes. A finder may use the public route without an account. Mark the pet lost, add a second tag and retire the first. A returned card blocks new reports. A scan itself never sends a location or a message.
6. To try real co-management, lock the first wallet and create a second person without a pet. Unlock the first wallet, prepare an invitation for the second handle and export the file privately. Accept it from the second wallet, then verify and publish the link from the first. Either wallet can end its side independently. An invitation is a public-key proof with potentially identifying relationship data. Send the file only to the intended person.

If the app stops, unlock the same file and resume the existing request. The client resubmits the original request first. An unused expired offer can be renewed under the same operation ID. When adding a pet to an existing person, you can discard an unsigned application after a refusal, for example if the handle is taken. An already funded test output may remain. Discard is unavailable once a transaction is signed.

## Protocol boundary

[Staya identity](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/01-identity.md) and [the collar contract](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/04-pets.md) own the application behavior. The project still pins the published draft.2 dependency in `sources.json`. This additional lab consumes the exact [SealLink PR 4A candidate](https://github.com/relux-works/seallink-spec/tree/4fa3187dc51c8c8fcb70209fdea32fe2421d9974) listed in [authority.lock.json](../network/authority.lock.json). Its trust and availability boundaries follow SPEC-00 Joint ADR 4, SPEC-01 §7.1 and SPEC-03. Operator input code, schemas and registries are verified by SHA-256 at setup and again before loading. The Apple client builds and signs records independently using [mldsa-native](https://github.com/pq-code-package/mldsa-native/tree/v2.1.0) and [libsecp256k1](https://github.com/bitcoin-core/secp256k1/tree/v0.6.0).

The reader recognizes only these additional lab paths on its two fixed loopback origins.

| Path | Meaning |
|---|---|
| `/lab/p/1/nmc-regtest/{token}` | Immutable registration reference without a tag instance |
| `/lab/p/2/nmc-regtest/{token}/{instance}` | Same reference plus one revocable 16-byte random instance |

Use the displayed registration transaction ID in its given order, a big-endian 4-byte output index and the actor's 32 bytes. Encode the 68-byte result and the optional instance independently with canonical unpadded base64url. The NDEF URI record uses HTTP prefix code 3 only within this loopback kit. The production profile requires HTTPS and the mainnet code. Never put a lab locator on an actual collar. A tag conveys no authority. The digital link describes profile management and establishes no physical ownership.

### Current relationship

The human's profile section `org.staya.person/profile` commits the human label and separate public encryption and inbox-read keys. The pet's public `org.staya.pet/rescue` section commits the rescue-card body, public routes and SHA-256 digests of active instance IDs. `manager_refs` holds the subject-side statement payload IDs. `contact_ref` is SHA-256 of the JCS route array. Store only public routing data there. Public references may survive in earlier revisions.

Each selected statement has a salted certificate leaf. The native wallet independently builds the 256-level sparse root. The manifest points to the complete set-head ID. Reconstruct the inclusion proof, check current selection, both directions of the management link, exact subject-statement ID, role intersection, actor and epoch. Withholding an approval never produces management rights. A withdrawn manager cannot receive a new report. The name output commits a controller payload ID and the complete signed manifest address. After a change the native wallet rolls its own output key.

The encrypted local file includes approved funding intent and exact pending signed bytes. A retry resumes that operation. The operator caches the funding and submission transactions before broadcast, checks the fixed one-output template, signature, name and fee and calls testmempoolaccept. It commits only after observing the chain. A batch spans multiple real transactions. A confirmed spend cannot be rolled back by a failed HTTP response. The operator and wallet must reconcile by exact transaction ID. Regtest consumes 30-block leases quickly. Check remaining blocks before mining. An expired name requires a new registration and must never redirect the previous tag.

### Finder privacy

A finder chooses one currently eligible contact and enters synthetic text. The lab uses compact JWE with ECDH-ES on P-256 and A256GCM ([RFC 7516](https://www.rfc-editor.org/rfc/rfc7516.html) and [RFC 7518 §4.6](https://www.rfc-editor.org/rfc/rfc7518.html#section-4.6)). Web Crypto and Swift both implement the envelope. The receiving wallet reads the queues under its separate [NIP-98](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/98.md) HTTP identity. The service sees recipient, route, timing and approximate length. The text should exist only at the endpoints. A browser trusts the operator that supplies its page and encryption script. The dedicated native reader also rechecks the signed profile locally. The sender is anonymous and unverified. This feature is single-message intake. Group messaging has its own MLS contract.

Each site limits new reports per recipient to 12 per hour. A duplicate of the same encrypted bytes maps to one receipt during queue retention. Expired messages are removed on queue access after 48 hours. Data already received can be retained by the recipient. Reports never enter the public Nostr relay or SLSC archive.

## Operating the lab

Start with `sh network/setup.sh` and `network/staya up`. A trusted offline input tree may be supplied via `STAYA_PROOF_INPUT`. It must match every pin. The new helper `network/proof_source.py` verifies `.temp/authority/<revision>`. The existing operator and public stream routes continue to work. All identity mutation requests use JSON, a loopback Host and the explicit `X-Staya-Lab: regtest` marker.

| Route under `/staya/v1/` | Scope |
|---|---|
| `GET lab/offer`, `POST lab/fund`, `POST lab/publish` | GE test sponsor, committed native transactions and original request replay |
| `POST lab/status`, `GET lab/person/{handle}` | Lease observations and selected human profile |
| `GET lab/p/...` | Verified public passport, manager evidence and block context |
| `GET objects/{address}`, `GET envelopes/{encoded-type}/{id}` | Immutable bytes or typed candidates |
| `GET lab/packet/{txid}`, `POST lab/proofs`, `POST lab/sync` | Transfer of public evidence, with independent receiver verification |
| `POST lab/recover` | Derive names and transaction history from the local chain, then retrieve missing public bytes from the other operator |
| `POST lab/sighting`, `POST lab/inbox` | Queue encrypted reports and read one recipient's messages |

A wallet can restore a missing mirror through the other origin. Retain at least one copy of the signed records. An anchor cannot reconstruct erased bytes. Stopping a site's HTTP and relay processes leaves the independent full-node comparison path running. Both sites still share the same physical computer.

## Reproducible checks

On an Apple Silicon development host with Xcode, Node 22+, Python 3.13 and the normal lab dependencies, run `sh tools/check-identity.sh` from the repository. It creates a separate checkout of the needed inputs, temporary HOME, cache, wallet data and two disposable Namecoin nodes. It uses ports 35760–35773. Do not point it at an active user lab. Swift Testing exercises the public and rejected paths, encrypted backup, native transactions, NDEF, private delivery, Web Crypto interoperability and independent relationships. The recovery exercise starts without any copy of the new actor at AM, rebuilds it and then shuts the original HTTP service down. The shell driver also checks node restart and original Nostr and archive behavior. It prints its evidence directory under `.temp/identity.verify.*`. It never launches UI tests.

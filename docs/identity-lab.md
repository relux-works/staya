# Local wallets, managed profiles and collar recovery

This is a disposable, opt-in integration for **Namecoin regtest**. The local stack runs a separate Apple key store and two lab operators. A person and a pet have separate actors, registrations, rolling output keys and post-quantum records. The operator checks the reference controller and current cert paths against a fresh two-node observation. The public feed's shared demonstration key remains independent of every wallet key.

## Choosing a name

| Typed handle | Exact regtest name |
|---|---|
| `staya/ivan`, `staya/rex` or `staya/club` | Same string for any of the three actor kinds |
| `ivan` as a person | `id/staya-u-ivan` |
| `rex` as a pet | `id/staya-p-rex` |
| `club` as an organization | `id/staya-o-club` |

The slug has 1–24 lowercase ASCII letters, digits or dashes and begins with a letter or digit. Qualified names share one namespace. A person, animal and organization cannot all register `staya/rex` simultaneously. The selected public profile supplies the kind. A typed name by itself authorizes no operation. The current registration cannot switch kinds. After expiry a new registration has a separate identity and cannot inherit the earlier collar, membership or key.

Use the same spelling for invitations, recipient selection and transfers. An explicit name never falls back to the bare handle or vice versa. Wallet files use a flat local filename. They retain the exact public name inside the encrypted backup. Upgrading does not rename existing registrations or move their coins. Earlier readers may reject new spellings. The app does not reserve the prefix or imply that the same mainnet names are available.

Names are public and can identify a person or association. Use disposable non-identifying names for experiments. The offline example creates synthetic `staya/ivan` and `staya/rex` records only on an isolated fresh chain.

## Paying with test coins

**Private regtest only.** Never send coins from a public network. The current pilot can spend a single exact deposit to create a selected registration. It does not scan an existing wallet, import private keys, select arbitrary coins, make change, recover unrelated amounts or offer general withdrawals.

1. On the local Mac or Simulator choose **Pay from my own regtest coins**. Create the encrypted profile and back it up first. This path skips the sponsor offer. The one-time address derives from a separate key in this wallet. A physical device also needs connectivity to the same development network to complete registration.
2. Using a separate wallet on this exact private chain, transfer the displayed amount to the displayed `ncrt1` address in a single regular P2WPKH output. Pay the sending wallet's fee separately. Wait for the payment to be mined. The registration service never receives the payer's private key. Name availability can still change between these steps.
3. Paste the funding transaction ID. The service compares the output and its unspent state across both local nodes. The native reader checks the transaction path using independently downloaded headers, output program and exact amount. A missing confirmation, wrong amount, duplicate destination or spent output stops the request.
4. Confirm the selected profiles. The device signs an exact one-input allocation and persists the encrypted request before broadcast. GE checks the template and submits the holder's bytes. The ordinary commit, reveal, confirmation and optional renewal flow continues from the new outputs. After interruption, reopen the same wallet and resume the pending operation. Never pay a second time just because a reply was lost.

| Registration | Deposit in test NMC | Allocation before commit and reveal |
|---|---:|---|
| Person or additional pet | 0.202 | One 0.20 name output and a 0.002 allocation fee |
| Person with pet | 0.402 | Two 0.20 name outputs and a 0.002 allocation fee |
| Organization | 0.282 | One 0.20 name output, eight 0.01 membership seals and a 0.002 allocation fee |

Commit and reveal cost 0.004 per name from its allocation. Each subsequent name operation spends 0.002 from the previous name output. A plan of up to eight signed renewals preserves a record for a bounded period. It does not create eight independent fee UTXOs.

Use `sh tools/check-identity.sh` for the automated, disposable exercise. The Swift Testing cases compare a version-zero [BIP 173](https://github.com/bitcoin/bips/blob/master/bip-0173.mediawiki) address with nc28.0, create test deposits with the lab faucet and inspect the sponsor ledger before and after the flow. They also check rejected payments, recovery, actual bilateral membership and spending exactly one of the resulting seals. The node still mines regtest blocks and submits transactions. Physical devices still need access to the services for live registration.

## Try the end-to-end path

These steps create personal wallets. The separate [circle workflow](circles.md) registers an organization with its own roster and revocation outputs.

1. Start the [two operators](regtest.md). Open the [native client](../clients/apple/README.md). Select Wallet and register a human and pet together, or add a pet to an existing human later. Use invented data. Handles are 1–24 lowercase ASCII letters, digits or hyphens, beginning with a letter or digit. The two namespaces are `id/staya-u-` and `id/staya-p-`. Display and species are independent.
2. Read the cost and publication choices. Choose a new local passphrase. No service sees that passphrase. A 15-minute lab offer covers 0.20 test NMC per name. The wallet signs two fixed-fee (0.002 each) spends to register. It can separately authorize up to eight additional 0.002 rolling renewals of exactly that revision. Only synthetic regtest value is used. Control and recovery each have a separate 1-of-1 key in the encrypted wallet. They share one failure domain. A real deployment needs independently guarded recovery.
3. Wait for the two confirmations of identity at the application layer. The sponsor mines on the GE node and publishes the exact public records. The AM operator receives those records over the loopback HTTP API and builds the proof against its own node and the comparison RPC. Use **Check the second operator** after a temporary failure. The client exposes tag export only after that second verification.
4. Export an encrypted backup to a location you control. Repeat after a change. An older copy can recognize its pre-signed unchanged-content renewals. A new unrecognized spend suspends further editing from that copy. Keep the latest backup and its passphrase separate. Restore creates a different file and never replaces the previous wallet.
5. Open a tag on either side, copy its lab URL or export the NDEF bytes. A finder may use the public route without an account. Mark the pet lost, add a second tag and retire the first. A returned card blocks new reports. A scan itself never sends a location or a message.
6. To try real co-management, lock the first wallet and create a second person without a pet. Unlock the first wallet, prepare an invitation for the second handle and export the file privately. Accept it from the second wallet, then verify and publish the link from the first. Either wallet can end its side independently. An invitation is a public-key proof with potentially identifying relationship data. Send the file only to the intended person.

If the app stops, unlock the same file and resume the existing request. The client resubmits the original request first. An unused expired offer can be renewed under the same operation ID. When adding a pet to an existing person, you can discard an unsigned application after a refusal, for example if the handle is taken. An already funded test output may remain. Discard is unavailable once a transaction is signed.

## Transfer control between wallets

Use two separate wallets with active regtest names. The receiving wallet must have an empty pet slot. Back up both encrypted files. Keep the passphrases separate. A management invitation grants no transfer rights.

1. In the current wallet, check the other operator and enter the recipient’s registered handle under **Transfer pet control**. Prepare a request and export it privately. It contains the active collar instance IDs and identifies the intended recipient. Verify that person independently.
2. In the receiving wallet, import the request. Check the name, subject ID, species and epoch. The recipient generates new control, recovery, manifest and name-output keys. Accept the proposed contact link. Back up this wallet **before** giving the exported acceptance to the sender. The signed response authorizes a specific update to the recipient’s name. Both files belong on a private channel.
3. In the original wallet, import the response, verify the intended person and confirm the transfer. The app checks the proposal, adds both incumbent signatures, signs the pet name spend to the chosen program and removes the outgoing human link. The lab mines three separate name updates. Each pays 0.002 test NMC. A funding failure or interruption can leave a partially processed batch. Preserve the encrypted pending state and retry the exact same operation.
4. In the recipient wallet, choose **Verify and take control**. Both human and pet records must match the prepared evidence. The original tag must now resolve to the recipient. The previous contacts, private files, accumulated inbox and authorizations do not follow the pet. Save fresh backups.

Before the final signature the holder may invalidate a request by renewing. The recipient can discard the response only after independently observing an incompatible output at the old epoch. A stale registration, missing proof or incomplete controller history blocks acceptance. Never delete a pending received wallet on an ambiguous result. Losing the receiving wallet after a transfer may make this single-recovery-key demonstration irrecoverable.

### What the verifier checks

This path implements the full handover in [Staya STY-PET-003](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/04-pets.md) and [SealLink SPEC-03 row 7b](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/spec/SPEC-03-identity-and-custody.md). The lab supports a 1-of-1 incumbent controller, 1-of-1 prior recovery and 1-of-1 successor. All three sign the same controller record. The successor and prior recovery proofs are detached. Verify the prior payload ID, registration, actor, epoch increment, policy separation, exact signed manifest, new route and its accepted counterpart. The successor independently computes the expected transaction ID without ever receiving the previous spending key. The signed public rescue body commits the output program on the transition revision. Later unchanged renewals can rotate the script.

The exchanged offer and response are local application messages. Neither appears on a public retrieval route. The operator validates the controller transition before publication, rechecks it on import and applies the upstream continuity verifier to the observed ledger. The Apple reader verifies the sequence of controller signatures and roles from genesis. It relies on the chosen operator for the current chain view. Being a contact does not authorize a transfer or prove physical ownership.

## Share a private extract

Use only invented information. This exercise follows [Staya draft.2 §5](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/05-disclosure.md), field scenario 4, and [SealLink SPEC-03](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/spec/SPEC-03-identity-and-custody.md). The holder chooses a recipient and sends a selected, independently committed copy. No grant, invocation, reservation, background read right or payment permission is created.

1. Register two people. In the first wallet’s **Private extracts** section choose the pet’s care sheet or the human’s payee instructions. Enter the other handle and purpose. Leave any unneeded care fields empty. Payee examples use the issuer’s public label, the literal method `local-demo`, GEL or AMD and a `DEMO-` reference. This client cannot place a payment or verify a bank account.
2. Review the fields and confirm the publication of the salted commitment. A revision spends 0.002 test NMC. The operator receives a signed private statement with a type and commitment. Its public record has no body or private locator. The body and independent opening salt remain inside the encrypted wallet. Back it up.
3. Expand the committed copy. Verify its contents and intended handle again and choose **Verify recipient and export**. The sender fetches the selected proof and recipient key at a common block before encrypting the file. Pass the encrypted `.staya-extract` to the recipient. The compact JWE uses a different media type from finder reports and carries a recipient ID in its protected header. Treat metadata and the file as private.
4. From the second wallet open the file. The app checks the registered recipient, subject, revision, full committed body, signing policies, controller sequence and compressed certificate path locally. A signed copy can be inspected offline. The app relies on a new operator observation for current status. Choose a site and check the current selection. Payee fields in the receiving view stay hidden pending the check. Recheck before relying on any instructions. A revision change requires a new copy and a fresh decision.
5. Try changing the public rescue state and then withdrawing the extract. A refreshed inclusion path for the same statement preserves the current claim. Withdrawal is proven by a non-inclusion path. A different statement, a control change and an unavailable operator have different outcomes. The recipient can keep a copy after withdrawal. The application makes no erasure promise.

The nested `presentation` follows [direct-presentation.schema.json](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/schemas/direct-presentation.schema.json). The local binding uses `proof_ref = content_addr(statement_envelope)`. The signed commitment is `H_tag("seallink-clause/1", body_salt || JCS(body))`. The random 32-byte body salt is independent of the published cert leaf salt. A fresh extract binds the sender and recipient actor IDs, registration transaction IDs, epochs, the recipient key fingerprint, section, revision, purpose and every selected field. An edited subset fails verification. A direct care note is a holder assertion only. Clinical qualifications require separate evidence. The app supports one current extract per kind per subject.

## Protocol boundary

[Staya identity](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/01-identity.md) and [the collar contract](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/04-pets.md) own the application behavior. The project still pins the published draft.2 dependency in `sources.json`. This additional lab consumes the exact [SealLink PR 4A candidate](https://github.com/relux-works/seallink-spec/tree/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c) listed in [authority.lock.json](../network/authority.lock.json). Its trust and availability boundaries follow SPEC-00 Joint ADR 4, SPEC-01 §7.1 and SPEC-03. Operator input code, schemas and registries are verified by SHA-256 at setup and again before loading. The Apple client builds and signs records independently using [mldsa-native](https://github.com/pq-code-package/mldsa-native/tree/v2.1.0) and [libsecp256k1](https://github.com/bitcoin-core/secp256k1/tree/v0.6.0).

The reader recognizes only these additional lab paths on its two fixed loopback origins.

| Path | Meaning |
|---|---|
| `/lab/p/1/nmc-regtest/{token}` | Immutable registration reference without a tag instance |
| `/lab/p/2/nmc-regtest/{token}/{instance}` | Same reference plus one revocable 16-byte random instance |

Use the displayed registration transaction ID in its given order, a big-endian 4-byte output index and the actor's 32 bytes. Encode the 68-byte result and the optional instance independently with canonical unpadded base64url. The NDEF URI record uses HTTP prefix code 3 only within this loopback kit. The production profile requires HTTPS and the mainnet code. Never put a lab locator on an actual collar. A tag conveys no authority. The digital link describes profile management and establishes no physical ownership.

A known expired name returns `NAME_EXPIRED` (410). After a new registration of the same spelling, the historical locator returns `REGISTRATION_MISMATCH` (409). Neither response offers a contact form. An earlier encrypted report stays addressed to its original actor. A retained signed note refers to its admitted block and includes the original actor identifier in the reader. New posting and delivery decisions use current evidence. The isolated name-reuse exercise covers both human and animal re-registration through real regtest transactions.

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
| `POST lab/deposit`, `POST lab/holder-funding` | Check the holder's selected deposit and relay its exact signed allocation without a sponsor payment |
| `POST lab/status`, `GET lab/person/{handle}` | Lease observations and selected human profile |
| `GET lab/p/...` | Verified public passport, manager evidence and block context |
| `GET objects/{address}`, `GET envelopes/{encoded-type}/{id}` | Immutable bytes or typed candidates |
| `GET lab/section/{name}` | Public controller path, manifest and inclusion or absence proof for the one supported private section. The registered name includes `id/`. No opening is accepted. |
| `GET lab/packet/{txid}`, `POST lab/proofs`, `POST lab/sync` | Transfer of public evidence, with independent receiver verification |
| `POST lab/recover` | Derive names and transaction history from the local chain, then retrieve missing public bytes from the other operator |
| `POST lab/sighting`, `POST lab/inbox` | Queue encrypted reports and read one recipient's messages |

A wallet can restore a missing mirror through the other origin. Retain at least one copy of the signed records. An anchor cannot reconstruct erased bytes. Stopping a site's HTTP and relay processes leaves the independent full-node comparison path running. Both sites still share the same physical computer.

## Reproducible checks

The driver uses `STAYA_LAB_PYTHON -I -B tools/check-opening.py` with an isolated `STAYA_LAB_DIR` and port base 35760. Here `STAYA_LAB_PYTHON` denotes the laboratory venv executable. Swift passes a synthetic decrypted document on standard input. No HTTP service receives it. The tool verifies the pinned [draft.2 fixture](../fixtures/direct-presentation.schema.json) digest `7b546b29a425cab48b7110417efebbf677a00320ae3dbc87327ec7e97d4137bc`, validates the nested presentation and calls `verify_private_section_disclosure_v2` against the live GE node and the supplied proof. It returns only a verdict and selection status or refusal code. The test checks edited fields, changed salt, an obsolete path and its refreshed counterpart, independently from the native verifier. A bounded privacy check looks for the exact care marker and two synthetic salt strings in operator files and logs outside node directories, with a separate positive detector control. The check does not cover operating-system caches or memory.

On an Apple Silicon development host with Xcode, Node 22+, Python 3.13 and the normal lab dependencies, run `sh tools/check-identity.sh` from the repository. It creates a separate checkout of the needed inputs, temporary HOME, cache, wallet data and two disposable Namecoin nodes. It uses ports 35760–35773. Do not point it at an active user lab. Swift Testing exercises the public and rejected paths, encrypted backup, native transactions, NDEF, private delivery, Web Crypto interoperability and independent relationships. The recovery exercise starts without any copy of the new actor at AM, rebuilds it and then shuts the original HTTP service down. The shell driver also checks node restart and original Nostr and archive behavior. It prints its evidence directory under `.temp/identity.verify.*`. It never launches UI tests.

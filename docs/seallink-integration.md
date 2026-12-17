# Staya on SealLink

**Integration report for SealLink architects** · Staya draft.2 · 17 December 2026

In the Tbilisi and Yerevan exercise, the second operator recovered a public pet profile and verified the original registration. A finder could still read it after the first service stopped. In a separate run, the same tag survived two transfers. Re-registration of the name to another actor stopped delivery through the old tag.

### What to prioritize

| Priority | Requested outcome | Acceptance signal |
|---|---|---|
| P0 | A portable, read-only proof interface across independent operators | An empty reader reconstructs the current actor and selected record, rejects a substituted registration and reports missing bytes separately. |
| P0 | A documented action registration path for two-party applications | An executor can distinguish an unsupported action from an invalid grant and a changed booking. A refused request consumes no allowance. |
| P0 | Selected community and service appointments | A client checks the community statement, operator identity, TLS key and relay identity at one identified horizon. |
| P0 for 4B | Device removal and professional credentials | Test ownership transfer, ordinary key rotation, historical validity and unavailable evidence separately. |
| P1 | A reviewed public archive binding | A second store can return the exact signed bytes, authenticated head, receipt and any missing range. |

### Scope of the evidence

The [tested Staya revision](https://github.com/relux-works/staya/tree/41c11467ac6b6d23ff77ebe4f9388d3779658f20) ran **32 Swift Testing cases** in a new local network. Five selected checks ran again against the extracted Mac bundle. The separately pinned SealLink Core suite replayed **873 cases with zero failures**. These runs have different denominators. The package checks overlap the primary run.

The [rule index](field-evidence.md) covers 97 draft.2 rules. It records 24 directly observed behaviors, 40 partial demonstrations, two upstream-only controls, one explicit refusal and 30 open rules. Each label describes a bounded observation. These figures are unsuitable for calculating protocol conformance.

## 01 · Source and ownership

### Review inputs

The [English application specification](https://github.com/relux-works/staya-spec/tree/5d4ab477066bdffa279f3b84aa8aa280fe525726) owns product behavior, actor roles, audiences, wire examples and field acceptance. Its [dependency record](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/DEPENDENCIES.md) retains SealLink `9abfe735`. The implementation adds a separate, digest-checked [experimental input](https://github.com/relux-works/staya/blob/41c11467ac6b6d23ff77ebe4f9388d3779658f20/network/authority.lock.json) at [SealLink 4A f02d1d21](https://github.com/relux-works/seallink-spec/tree/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c). This leaves the published baseline unchanged.

[Swarma chapter 6](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/06-granty.md) separates controlled actions from direct transmission. [Chapter 27](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/27-socialnyj-sloj.md) motivates independent public retrieval. Reuse SealLink for authority and continuity. Keep application-specific professions, communities, activity policy and recipients in Staya.

| Where | What the team can inspect |
|---|---|
| [staya-spec](https://github.com/relux-works/staya-spec/tree/5d4ab477066bdffa279f3b84aa8aa280fe525726) | Chapters 00–11, [field exercises](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/vectors/FIELD.md), JSON Schemas and OpenAPI catalog |
| [staya-landing](https://github.com/relux-works/staya-landing/tree/b0316fc52527e7ae6f9db184a87beb0c50ca8285) | [Published English specification and technical reader](https://relux-works.github.io/staya-landing/spec/) |
| [staya / network](https://github.com/relux-works/staya/tree/41c11467ac6b6d23ff77ebe4f9388d3779658f20/network) | Two HTTP operators, two Nostr relays, two indexed Namecoin nodes, admission, receipt and public replay |
| [staya / clients / apple](https://github.com/relux-works/staya/tree/41c11467ac6b6d23ff77ebe4f9388d3779658f20/clients/apple) | Native Swift client, wallet, restricted serialization, signatures, Merkle proofs and [executable cases](https://github.com/relux-works/staya/tree/41c11467ac6b6d23ff77ebe4f9388d3779658f20/clients/apple/Tests/StayaCoreTests) |
| [seallink-go](https://github.com/relux-works/seallink-go/tree/3b2cf6253b3da1538e6d443cb6c7b6a92ed7a220) | Bounded byte-address verification and CLI |
| [seallink-core-rs](https://github.com/relux-works/seallink-core-rs/tree/4c7bebdff984d1c30a94fe069212a62f8fbd8631) | Typed network, subject, registration, evaluation and horizon correlation |
| [seallink-infra](https://github.com/relux-works/seallink-infra/tree/cff00e54412452b9cb3443cdbc66d24a79e03edf) | Local proof mirror and operator service boundaries |

### What has actually crossed the SDK boundary

In a separate run the Go checker matched the 7,538-byte signed manifest from each operator against the name pin. Appending one ASCII space returned a content-address mismatch. The Rust example correlated real observations at evaluation height 340 and horizon 341 using disposable substitutions for the example identifiers. Its original negative comparisons also ran. Neither SDK independently verified the complete controller history.

### Interfaces to keep stable

Keep the selected network and genesis, registration outpoint, actor, epoch, block hashes and profile explicit at the SDK boundary. Return the raw signed bytes alongside a typed verdict. A mobile client needs to distinguish an unauthenticated locator, an authenticated past statement, an active selection and an unavailable current proof. The operator may change without changing the reference.

## 02 · Identity, custody and recovery

### Start with the registration

The [wallet pilot](identity-lab.md) uses separate registered actors for a human, a pet and an organization. Controls and manifests use ML-DSA-65. Name outputs use holder-controlled compressed secp256k1 keys and SegWit signatures. Each person’s inbox has a separate P-256 key and a distinct read credential. A relay signing key is optional. An issuer’s membership seal keys are independent of the name-spending key.

A sponsor supplies a bounded test output. The native wallet constructs and signs `NAME_NEW`, `NAME_FIRSTUPDATE` and rolling `NAME_UPDATE` operations. The encrypted file retains the request before an external effect. The service caches exact funded and signed plans and rejects conflicting retries. The client handles occupied names, unused expired offers and recovery after losing the response. Unrecognized spends suspend edits.

An original reference contains the registration transaction ID, output index and actor. Resolve its active lineage independently. Use the controller payload ID for `link.ctrl` and the complete signed address for the manifest. Verify the role policy and the whole set-head ID before verifying a leaf. On a current claim, require the current selection. A missing proof pauses reliance. A confirmed withdrawal has different consequences.

### Relationships and transfer

The two-wallet exercise verified a signed subject statement and a reciprocal manager statement referencing that exact payload. Ending one side removed its contact route. A contact relationship confers no automatic edit, disclosure or transfer permission.

For [SPEC-03 row 7b](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/spec/SPEC-03-identity-and-custody.md), the incumbent, prior recovery signer and successor authorize the same new controller record. The recipient can predict the SegWit outpoint before the incumbent signs. The tests rejected omitted and substituted consent and a different output owner before the batch spent any of the three names.

The same collar survived epochs 1, 2 and 3. The returning household generated fresh recovery and controller keys. A reader missing an intermediate step refused the truncated path. Confirmed expiry produced HTTP 410. Registering identical spellings to other actors produced HTTP 409 at the old locator. Earlier reports remained inaccessible to the replacement.

### Required implementation boundary

Expose the resolved registration, active actor, controller and role epochs, evaluation and horizon heights and hashes, selection status, proof completeness and actionable refusal in one typed result. The Apple reader currently depends on its selected operator for the chain view. Both control and recovery secrets share one encrypted file in this pilot. Hardware separation and independent recovery remain release work.

## 03 · Membership and the journal

### One participant’s proof

The [circle pilot](circles.md) provisions an independent organizational wallet. The issuer sends an encrypted one-use invitation. The person separately approves the public association and signs a selected `member-of` statement naming the exact member entry. An accepted invitation alone leaves the applicant pending. The issuer then publishes a masked roster head and supplies one encrypted proof.

The issuer commits the complete head ID under `sets.members`. The Swift wallet builds a 34-step masked tree with a fresh secret slot seed and a salt per entry. The untagged entry ID and the tagged Merkle leaf have different purposes. Each receiving operator checks the same actor and epoch pairs, current statement, exact entry ID, mutually confirmed role and individual revocation output.

| Exercise | Observed outcome |
|---|---|
| Member has yet to sign | Issuer refuses confirmation. |
| Another person joins | First entry ID survives. The old path fails. A refreshed proof succeeds. |
| Issuer withdraws one entry | The original proof reports `SEAL_SPENT`. The unrelated participant remains current. |
| First person joins again | New ID, acceptance and seal. Earlier proof fails against the changed head. |
| Person leaves | The reciprocal link is missing. The previous invitation cannot be accepted again by that wallet. |

### Two integration findings

A valid output script alone did not satisfy the reference. The first funding transaction used a legacy input. The lab now creates a native SegWit parent before funding the individual seals. This is test-only grouped funding. It exposes a relationship between outputs. A production wallet should plan funding privacy explicitly.

Live set verification needed a journal. A separate local store and witness per operator now retain accepted manifest heads. A restart completed one verified pending tail. A corrupted commitment returned `JOURNAL_LOST` while the peer stayed operational. The stores share a host, so this does not qualify an external witness.

### What remains

Specify roster refresh and selective proof delivery in the shared retrieval API. Preserve a distinction between a locally issued record and fresh bilateral membership. A production grant needs `affiliation_ref`, permanent non-revival at the executor and authenticated closure of earlier pending work. This lab does not turn an unrelated circle into an Arabkir posting appointment.

## 04 · Private copies and future access

### Direct presentation works without a grant

The holder chooses one recipient, purpose, section and field set. The client creates a fresh signed extract. Its private commitment uses `H_tag("seallink-clause/1", body_salt || JCS(body))`. The 32-byte body salt is independent of the public certificate leaf salt. The public statement has no body or locator. An encrypted file supplies the opening, signed statement, inclusion path, manifest and controller sequence.

Swift and SealLink verified a care sheet and synthetic receiving instructions. Removing one field or changing the salt failed. An unrelated public change required a new path and preserved the selected statement. A later withdrawal changed current status while leaving the recipient's existing copy readable. A replaced payment revision requires new evidence. No bank account, transfer or settlement was involved.

### The action that remains unsupported

A service answering a future protected request has to make a new authorization decision. The [Staya delegated-read example](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/vectors/records.json#L122-L146) uses `care/read`. The [4A action registry](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/registry/actions.json) supplies mail and agent actions. The [admission reducer](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/tools/seallink_verifier.py#L6080-L6094) performs a registry lookup before executing a request.

| Signed synthetic control | Reference result | Journal delta |
|---|---|---:|
| `agent/brief` and its registered target | ADMIT | +1 |
| `care/read` with the same reference target | ACTION_UNSUPPORTED | 0 |
| `care/read` with the Staya `care-sheet` resource | ACTION_UNSUPPORTED | 0 |

The [reproducible probe](care-action-probe.md) used the upstream [Core fixture builder](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/tools/build_core_authority_v2_suite.py#L887-L969) with fresh matching grant and invocation signatures and a new fenced journal per row. It changed the action and target while retaining the fixture's other inputs. This checks dispatch only. No protected care service or real booking was exercised.

### Decision requested from SealLink

Choose a versioned application profile mechanism for `care/read` or a specified, explicitly enabled extension interface. Pin subject, recipient and executor, resource, field set, slot, exact expected revision, expiry, revocation, quota and proof requirements. Test unknown action, cancelled slot, changed field set, new affiliation, repeated nonce and post-revocation settlement. Retain direct disclosure when the holder sends a selected copy.

## 05 · Relays, reader state and recovery

### Admission and transport

The wallet registers a separate BIP-340 transport key for the exact local Nostr endpoint under its manifest role. Both sites distinguish the [NIP-11 service key](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/11.md) from the administrative contact. A [NIP-42 challenge](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/42.md) precedes posting. The [NIP-01 event](https://github.com/nostr-protocol/nips/blob/adf7c72659a9b4e61231bbf042b9af31e66bd082/01.md) retains its original signed bytes across a permitted mirror. Its historical receipt binds the admitted key, actor, registration and block.

Vake accepts the registered author. Arabkir requires additional membership for a direct post. An allowed mirror preserves the author. New writes under an old key failed after rotation and withdrawal. Exact duplicates did not debit again. The seventh new note within the six-post test allowance was refused. The allowance is local policy.

The [native reader](../clients/apple/README.md) keeps room choices, pagination context, positions, local hides, blocked authors and unsigned drafts inside the encrypted wallet. An independent room change leaves the other cursor intact. A local hide removes one copy. A viewer block covers both copies.

### Public history

The [archive exercise](archive-lab.md) uses signed stream directories and the exploratory 38-byte SLSC commitment. The second site imports the public packs over HTTP, checks the confirmed outputs and retains the original scope. Swift and Python independently reproduced the ordered public data and event-set digest. Removing a middle pack returned a specific missing sequence. A substituted root failed. The previous complete export survived. A new live tail stayed separate.

Request a stable directory, bounded object and typed-candidate retrieval contract, including unavailable versus invalid results. Distinguish each content hash, signed-envelope address, payload ID, Merkle root and receipt. A ledger pin cannot recover erased data. A relay receipt alone establishes no remote retention.

### Lab paths to exercise

On the selected origin use `/staya/v1/objects/{address}` for immutable bytes and `/staya/v1/envelopes/{type}/{id}` for a set of signed candidates. The lab’s packet route supplies the controller chain material. The archive reader traverses a signed directory, locates each full pack and checks its descriptor, announcement, canonical event file and receipt. Keep the independent origin available while restoring, then stop the original HTTP and relay processes and repeat the checks.

### Confidence boundary

Both sites have separate databases and full nodes on one Mac. The community appointments and service signers are synthetic. Registry-backed community statements, independently administered HTTPS service bindings, authenticated cutover and remote retention remain open. The browser trusts its supplying operator. One encrypted finder note is distinct from a group messaging protocol.

## 06 · Delivery and the next gates

### Keep the release responsibilities separate

**4A** supplies the experimental reference used here. Preserve object and signed-envelope identity, fresh and historical proof behavior, membership refresh, explicit opt-in and journal restart semantics when updating the implementation pin. A passing Staya run cannot approve an upstream release.

**4B** should expose device enrollment, revocation and credential verification to applications. Staya needs issuance time, evaluation height, observation horizon, both block hashes, issuer eligibility and the authenticated subject epoch. Test routine key rotation, a real handover and recovery, unavailable status, permanent withdrawal and reversible log revocation separately. Employment, qualification and permission to read medical information require distinct decisions.

For organizational approvals, first filter exact document, scope, purpose, policy, authority and lifecycle. Count distinct eligible organizations only afterward. Removing one act must preserve another qualifying act from that organization. Confirmation of a signed document should identify its exact signed bytes. An item withdrawal should follow its logical ID across signing subsets.

**4C and release qualification** retain their own Curator convergence, cross-repository evidence and independent implementation gates. Device-group messaging, moderation authority, live bookings and professional badges remain outside this report.

### How to reproduce the local observations

| Check | Entry point and output |
|---|---|
| Main Apple lab | `sh tools/check-identity.sh` prints the disposable evidence directory and runs the two-node network, Swift tests, original relay and archive exercises. |
| Portable Mac kit | `bash tools/build-offline-kit.sh` produces a ZIP and external checksum. `bash tools/check-offline-kit.sh ZIP` checks a fresh installation, corruption detection, five native cases and offline reconstruction. |
| Core input | Replay `tools/build_core_authority_v2_suite.py` at the pinned SealLink commit. The upstream vector file measured 13,606,730 bytes. |
| Staya wire input | Use the [published field scenarios](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/vectors/FIELD.md) alongside the [evidence index](field-evidence.md). |

The Mac app and iOS simulator build completed. The simulator process launched through the CLI. No UI, screenshot, real device, physical collar, mainnet payment, hosted operator or production key-custody qualification was performed.

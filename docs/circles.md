# Invitation-only circle pilot

Three encrypted test wallets can exercise a real bilateral membership, including renewal of the roster proof, individual withdrawal and re-entry. The organization has a separate registration and role key. The lab grants one test role, `member`. It supplies no file, payment, employment, credential, moderator or posting authority. It does not change the Vake or Arabkir appointment fixtures.

This experiment follows [Staya §2 STY-ORG-004..008](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/02-communities.md), [SealLink SPEC-03](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/spec/SPEC-03-identity-and-custody.md), [SPEC-02](https://github.com/relux-works/seallink-spec/blob/f02d1d2191d0d79ddfcf8cf13c6d415ad224ab9c/spec/SPEC-02-ledger-and-names.md), and the boundaries in Swarma [chapter 6](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/06-granty.md) and [chapter 27](https://github.com/relux-works/swarma-docs/blob/dac2201adb3e956685cd67d5c5cf10c04986401d/book/ru/27-socialnyj-sloj.md). The [pinned experimental verifier](../network/authority.lock.json) supplies the wire, ledger, revocable seal and current-statement checks.

## Walk through a membership

1. In Wallet create an organization using **Register a separate organization**. It receives a new `id/staya-o-` test name. Use fictional data and opt in to the limited renewals if trying multiple registrations. Back up the encrypted issuer wallet. Create two separate person wallets. Check the remaining blocks on each name before starting.
2. As the issuer enter the first registered person's handle. Allocate an invitation. This binds one of eight dedicated seal outputs. Export the encrypted invitation to the intended person. No membership has been issued yet.
3. As the person import the encrypted invitation. Check the issuer and decide whether to publish the association. Accepting and consenting to a public relationship are separate actions. This pilot supports explicit public association only. If accepted, the person publishes a current signed `member-of` statement referencing the exact entry. At this point the person's declaration is pending.
4. As the issuer select **Check signed acceptance**. The wallet checks the actor, epoch, entry ID and role. Confirm the roster update, back up and export the current encrypted proof. A public observer sees a masked root. The issuer keeps the roster in its encrypted wallet. The person's separately published association remains public.
5. As the person import the proof. Choose a verifier and explicitly present the selected leaf. The receiving operator sees one entry, the inclusion path, its seal and the relevant actor references. The operator returns the matching entry ID, statement ID, actor, issuer, roles and block. A saved proof must be rechecked before use.
6. Issue the second invitation and repeat the flow. The first person now needs a refreshed proof. The first entry's ID and seal remain unchanged. A stale proof gives `MANIFEST_MISMATCH`. Export a new proof for the first person.
7. Withdraw just the first entry as issuer. A spend confirmed against its still selected proof returns `SEAL_SPENT`. The other person's status remains valid. Starting again requires a new invitation, a new entry, a new seal, a new acceptance and another updated roster. An earlier proof cannot serve the new entry. A person can independently remove the selected declaration. A missing reciprocal statement cannot confirm membership.

## What is published and paid

The sponsor funds 0.20 **test** NMC for the organization name and eight separate 0.01 test NMC seal outputs. The lab wallet first constructs a SegWit parent so the funding transaction satisfies Witness Profile W regardless of the input type in the sponsor's mining wallet. The parent and funding plan are retained before broadcast. An identical operation obtains the same eight outputs. They must have different vouts and scripts and match the individual wallet-derived public keys in order. Funding together exposes the relationship between these test outputs. Independent funding and separate custody would be required for stronger production privacy.

The issuer's name update publishes the signed manifest and the complete `SetHead/2` for `sets.members`. The pin is the hash of that head. The masked tree uses 34 levels, a fresh 32-byte mask for a changed roster, individually salted leaves and keyed slot selection. The encrypted issuer file holds the roster, per-person proof material and the mask seed. The roster entry ID is SHA-256 over canonical entry bytes. Its Merkle path uses the type-tagged digest.

Withdrawal spends one dedicated seal using a native SegWit signature and a fixed 0.002 test NMC fee. The operator accepts only the return of 0.008 test NMC to the original organization's funding key. The spending transaction never sends money to the person. The issuer retains the withdrawn entry in the current tree until the next roster change, so an unaffected person's path remains usable during an individual withdrawal. The original slot cannot be reused. Replenishment and open event enrollment are outside this bounded pilot.

## Local verifier

| Method and path under `/staya/v1/` | Function |
|---|---|
| `GET lab/circle/{handle}` | Current public organization profile and selected roster head |
| `POST lab/member` | Present one roster proof, verify member and issuer evidence, and check the active-chain seal |
| `POST lab/seal-spend` | GE accepts the exact signed withdrawal and returns a repeatable receipt |
| `POST lab/links` | Read the two current public profiles at a common observation and check selected statements without issuing or changing membership |
| `POST lab/fund` | GE supports a separate, explicit organizational funding request |

The submitting client reconstructs the issuer's selected root and the 34-step path. The operator observes both subjects and the outpoint against its local full node and the comparison node. It applies `verify_statement_v2` with current selection and `verify_set_entry_v2` under a site-specific `FencedJournalV2`. The member journal stores accepted manifest heads. It stores no full roster, opening salt or grant. A separate local witness records the committed hash and position. Under an exclusive lock the operator replays the store, checks the previous witness, persists the next store and advances the witness. A single verified outstanding write can complete after a stop. An invalid prefix fails closed. Both files share the same host and cannot establish external rollback resistance.

Run `sh tools/check-identity.sh`. Swift Testing uses real disposable registrations, distinct deposits, two operators and one individual spend. It checks rejected disclosures, mismatched paths, multiple recipients, repeat requests, the closure result, another member's survival, re-entry, journal restart and an intentionally damaged isolated commitment. It performs no graphical tests.

## Public declarations

A signed declaration is a separate public action. The person can choose **Public identity links** in Wallet, enter a circle handle, inspect the selected organization and publish a `member-of` statement. Use the exact handle originally entered for each account. A bare handle and a `staya/` name are different records.

An organization can use **Check an applicant** with the person's handle. Nothing is added to the roster. The declaration carries the peer actor and epoch only. The organization can issue an invitation under the normal policy. The person must explicitly accept the specific entry before the issuer can confirm it. Acceptance replaces the earlier statement and binds its new entry ID. Check the membership presentation separately for the current role, seal and inclusion. The public link reader never returns an entitlement.

For two personal accounts choose **Shared control**. Publish from the first account, open the other encrypted wallet and check the first handle. The second account can sign its own reciprocal statement. The reader shows a two-sided claim only while both current selections point to one another at the observed epochs. The underlying keys, private disclosures, posting rights, grants and memberships remain independent. A shared-control assertion does not verify a legal identity.

Each public change spends a regular name update. Withdraw a local statement by its exact ID even if the other actor becomes unreachable. A stale local statement cannot remove a subsequent entry-linked acceptance. Earlier data can persist in public history.

The roles follow [Staya community rules STY-ORG-004 and STY-ORG-010](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/02-communities.md) and [SealLink SPEC-03](https://github.com/relux-works/seallink-spec/blob/7af01e2070c80dcd2feb7f4f96972f3d6ebf960d/spec/SPEC-03-identity-and-custody.md). Run `sh tools/check-identity.sh` for `independentDeclarations` and `linkedAccounts`. The cases use real regtest names and different wallets, exercise withdrawal and replacement and reject a role mismatch, self-link, missing consent and premature confirmation.

# Integration contracts

The public definitions live in the [HTTP catalog](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/api/openapi.json) and [stream profile](https://github.com/relux-works/staya-spec/blob/5d4ab477066bdffa279f3b84aa8aa280fe525726/spec/11-streams.md). These notes allocate work across the reference implementation. Names in parentheses describe local records, not new protocol types.

## 1. Identity and public recovery

A user may begin as a guest. The onboarding service returns a capped, expiring offer. Persist the idempotency key and approved terms before funding a holder-controlled output. The wallet resumes the same registration across retries. Track the reservation, required Namecoin activation interval, confirmations, lease renewal and backup separately. A change of sponsor leaves the holder's keys unchanged. Warn about losing the recovery quorum before the first confirmation.

A portable profile is keyed by network, genesis, registration transaction and output, and actor ID. On a collar scan, resolve that exact lineage. Verify candidate controller envelopes by typed payload ID, then resolve the signed manifest by its full byte address. Check set heads and current relationship proofs before resolving a contact route. Keep issuer, role policy, observation hashes and evidence status with the local projection. An unavailable route permits a dated public display and suspends new private delivery. Always ask before attaching a photo or position.

Give each consenting manager a distinct bilateral link with current evidence on both sides. Management is a profile relationship. Check an editorial grant separately, and apply the controller threshold for ownership changes. A household transfer that replaces recovery needs the current controller, previous recovery consent and a distinct successor acceptance over the same record. Keep the pet's actor ID and collar. Re-evaluate grants, contacts and private delivery routes after an epoch change. Retiring one v2 collar instance leaves its siblings independent.

## 2. Stream state and two independent services

Persist the selected set per local account. Keep a separate view selector, scroll anchor, filters and drafts. Index service state by account, community, scope, assigned operator and origin, revision, audience, policy and ordering. Store the snapshot ID, continuation and accepted items atomically. Keep the original event by ID and a separate row per eligible serving copy.

| Incoming result | Transaction | UI |
|---|---|---|
| Valid first or next page | Check the entire page before replacing the stored snapshot or appending its continuation | Display eligible events, retaining origin and serving sources |
| Complete empty page | Record success with no next cursor | Show a completed, empty scope |
| No response or 503 | Keep last good checkpoint. Suspend new reliance on that source | Signal an incomplete view. Continue the other feed |
| 409 or assignment change | Resolve only that service and prepare a new snapshot | Preserve drafts and all unrelated subscription state |
| Permission loss | Remove restricted projections, outstanding delivery rights and dependent previews | Indicate access ended. Keep independently public copies |
| Local hide or appeal reversal | Recompute the affected serving projection | A mirrored copy can remain visible. A personal block applies everywhere |

For public reads, validate the actor's signed assignment, operator bindings, event ID, signature, scope and audience. Apply visibility before collapsing copies. The reader sorts by descending author time and ascending event ID. Rank is independent of the ledger horizon. Late items enter on refresh. New writes require explicit account, audience and scope selection independent of visible tabs. Bind local approval to the exact destination revision. For an ambiguous outcome reconcile the same signed ID before retransmission. Never duplicate an accepted write to a second destination.

## 3. Relationships, sponsorship and moderation

A declaration of interest can precede admission. A bounded enrollment service checks acceptance and a qualifying event or invitation. Batch confirmed roster changes while retaining per-entry revocation and stable entry IDs. The mutual roles are the intersection of the member and organization assertions. A refreshed path preserves an unchanged grant. Re-enrollment creates a new relationship. Every dependent grant must requalify its subject at use.

One operator may separately allow public reads, rate-limited registered writes, sponsored partner writes and authenticated mirror delivery. Route an imported note under the original event ID. Check the peer's appointment separately from the author. Charge shared allowances once per actor and destination. Recognition is directional and stops at the declared boundary. A membership subsidy conveys no private room rights.

For moderation, bind the NIP-32 label ID, subject, scope, reason, policy revision, predecessor and case to an authorized invocation. Require the current moderator relationship and a grant to the actual resource. Store the committed outcome and recoverable receipt delivery together. Protect complainant identity. A reviewer can publish a scoped reversal with a new receipt. A foreign community chooses whether to use the signed history.

## 4. Professional and private actions

Separate the subject credential, current employment, local issuer acceptance and appointment. A trainee stays a trainee in search, chat and booking. Verify issuance at I, subject status at E and applicable break evidence known through H. Keep unverified cause, verified withdrawal, reversible log revocation and inability to retrieve evidence distinct. A document approval, copy attestation and party assent have separate meanings. After the SealLink product modules land, bind Staya's status reference and timestamp units in the application specification before live issuance.

Use direct confidential disclosure for a selected care extract or receiving instructions. Verify a separately committed extract with its private salt. No grant is needed for this direct delivery. Confirm a new revision before payment. The payment instruction does not establish bank settlement. A fresh read by an executor needs a live bounded grant and explicit decryption capability. Recheck the slot and authority before each effect. Commit one reservation, settle against its original buckets and allow reconciliation after closure. A lost response leaves the hold pending until the outcome is known.

For private messages verify the intended device, credential and current MLS roster. Handle replacement as a device revocation followed by the group change. Suspend sensitive sends until the commit is applied. Encrypt attachments before upload. Prefer local translation and ask before sending content outside the conversation. Restoring an identity does not recover prior message keys.

## 5. Failure and recovery

An operator advertises its network, versions and evidence class. Keep signed inputs distinct from local results. Resolve unknown context as unsupported, missing evidence as unavailable, and an authenticated refusal as refused. Track accepted-but-unsettled effects by an idempotent operation identifier. Keep the recovery witness outside the service backup domain.

For provider migration, commit a source fence over the prior journal prefix, preserve outstanding operations and make the exact fence bytes recoverable before delivery. A destination requires holder assent and a matching authenticated acceptance. No new source effects are permitted after the fence. Public archives restore separately from signed heads, receipts and replicated packs. Report incomplete ranges explicitly. The mobile wallet exports only holder-approved data.

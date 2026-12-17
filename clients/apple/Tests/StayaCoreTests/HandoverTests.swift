import Foundation
import Testing

@testable import StayaCore

// Two wallets exchange only public intent files. Until the actual name spend,
// the independently verified collar must continue to route to the old holder.
@Test(
  .enabled(if: ProcessInfo.processInfo.environment["STAYA_FAMILY"] == "1"),
  arguments: ["", "staya/"])
func transferAndReopen(prefix: String) async throws {
  let network = WalletNetwork()
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let handle = prefix + "take-" + suffix
  let oldFile = isolatedFile("incumbent")
  let newFile = isolatedFile("successor")
  defer {
    try? FileManager.default.removeItem(at: oldFile)
    try? FileManager.default.removeItem(at: newFile)
  }
  let oldKey = try WalletFile(passphrase: UUID().uuidString)
  let newKey = try WalletFile(passphrase: UUID().uuidString)
  var seller = try await network.resume(
    Household(
      handle: "old-" + suffix, display: "Kim", petHandle: prefix + "cat-" + suffix,
      petDisplay: "Sunny",
      species: "cat", publish: true, authorizeRenewals: true), vault: oldKey, file: oldFile)
  let recipient = try await network.resume(
    Household(
      handle: handle, display: "Lee", publish: true, authorizeRenewals: true),
    vault: newKey, file: newFile)
  seller = try seller.applying(try await network.leases(for: seller))
  // A preexisting direct copy stays with its recipient. The new controller
  // must publish a fresh extract to make any new current claim.
  let marker = UUID().uuidString
  let draft = DirectDraft(
    kind: .care, handle: handle, purpose: "Visit", fields: ["routine": marker])
  seller = try await network.resume(
    seller.commitSection(draft, consent: true), vault: oldKey, file: oldFile)
  let retained = try recipient.openSection(await seller.exportSection(.care, consent: true))
  #expect(try await retained.status(site: .ge) == .current)
  let current = seller
  let previous = try #require(current.pet)
  let tag = try current.collar(instance: current.tagIDs[0])
  let offered = try await current.proposeTransfer(to: handle)
  let request = try #require(offered.handoverOffer)
  let sent = try TransferOffer(data: request.encoded)
  await #expect(throws: IdentityError.noConsent) {
    try await recipient.acceptTransfer(sent, consent: false)
  }
  await #expect(throws: LabError.denied) {
    try await current.acceptTransfer(sent, consent: true)
  }
  let tentative = try await recipient.acceptTransfer(sent, consent: true)
  try newKey.save(tentative, to: newFile)
  let before = try newKey.saved(at: newFile)
  let signed = try #require(before.transferResponse)
  let prepared = try TransferResponse(data: signed.encoded)
  let fresh = try #require(before.incoming?.animal)
  for (body, subject) in [(try request.encoded, previous), (try signed.encoded, fresh)] {
    let text = String(decoding: body, as: UTF8.self)
    #expect(!text.contains(marker) && !text.contains(retained.opening.salt))
    for secret in [subject.seed, subject.recovery, recipient.owner.seed, current.owner.seed] {
      #expect(!text.contains(secret.base64EncodedString()))
    }
  }
  #expect(before.petID == nil)
  #expect(fresh.recovery != previous.recovery)
  #expect(fresh.seed != previous.seed)
  #expect(fresh.registration == previous.registration)
  #expect(fresh.epoch == previous.epoch + 1)
  let oldView = try await network.passport(tag, site: .am)
  #expect(oldView.managers.map(\.actor) == [current.ownerID])
  await #expect(throws: IdentityError.invalid("HANDOVER_PENDING")) {
    try await before.completeTransfer()
  }
  await #expect(throws: IdentityError.noConsent) {
    try await offered.approveTransfer(prepared, consent: false)
  }
  var changed = prepared
  changed.plan.destination = try previous.l1(13).program.hex
  let swapped = changed
  await #expect(throws: LabError.signature) {
    try await offered.approveTransfer(swapped, consent: true)
  }
  let approved = try await offered.approveTransfer(prepared, consent: true)
  let batch = try #require(approved.pending)
  let i = try #require(batch.changes.firstIndex { $0.publication.name == previous.name })
  let genuine = batch.changes[i]
  let proofs = try #require(genuine.publication.detached)
  let consent = try proofs.field("recovery_consent")
  let acceptance = try proofs.field("successor_acceptance")
  // Missing consent, a substituted signer, or a controller change that leaves
  // the old script owner in charge must fail before any of the three spends.
  func expectRefusal(_ publication: Publication, _ code: String, transaction: String? = nil)
    async throws
  {
    var changes = batch.changes
    changes[i] = Change(
      publication: publication, commit: nil,
      transaction: transaction ?? genuine.transaction, renewals: genuine.renewals)
    let attempt = Batch(operation: batch.operation, changes: changes)
    await #expect(throws: IdentityError.invalid(code)) { try await network.send(attempt) }
  }
  var broken = genuine.publication
  broken.detached = ["successor_acceptance": acceptance]
  let absent = Batch(
    operation: batch.operation,
    changes: batch.changes.map {
      $0.publication.name == previous.name
        ? Change(
          publication: broken, commit: nil, transaction: genuine.transaction,
          renewals: genuine.renewals) : $0
    })
  await #expect(throws: IdentityError.unavailable("CONTROLLER_PROOF_UNAVAILABLE")) {
    try await network.send(absent)
  }
  broken.detached = ["recovery_consent": acceptance, "successor_acceptance": acceptance]
  try await expectRefusal(broken, "WIRE_SIGNATURE")
  broken.detached = ["recovery_consent": consent, "successor_acceptance": consent]
  try await expectRefusal(broken, "WIRE_SIGNATURE")
  let wrongDestination = try previous.l1(previous.keyIndex).update(
    name: previous.name, value: genuine.publication.nameValue(), from: #require(previous.outpoint),
    to: previous.l1(previous.keyIndex + 1))
  try await expectRefusal(
    genuine.publication, "NAME_WRITER_UNVERIFIED", transaction: wrongDestination.raw)
  let untouched = try await network.leases(for: current)
  #expect(untouched[current.ownerName]?.txid == current.owner.outpoint?.txid)
  #expect(untouched[previous.name]?.txid == previous.outpoint?.txid)
  #expect(
    try await network.leases(for: recipient)[recipient.ownerName]?.txid
      == recipient.owner.outpoint?.txid)

  // Lose the first delivery acknowledgement and reopen both encrypted files.
  // Matching retries must yield the original exact transaction set.
  try oldKey.save(approved, to: oldFile)
  let first = try await network.send(batch)
  let released = try await network.resume(oldKey.saved(at: oldFile), vault: oldKey, file: oldFile)
  #expect(released.petID == nil && released.managerNames.isEmpty && released.tagIDs.isEmpty)
  #expect(released.lastReceipt?.names.map(\.txid) == first.names.map(\.txid))
  let accepted = try await newKey.saved(at: newFile).completeTransfer()
  try newKey.save(accepted, to: newFile)
  #expect(accepted.petID == previous.id)
  #expect(accepted.pet?.epoch == 2)
  #expect(accepted.section(.care) == nil)
  #expect(try await retained.status(site: .ge) == .differentController)
  #expect(retained.fields["routine"] == marker)
  #expect(accepted.pet?.registration == previous.registration)
  #expect(try accepted.collar(instance: accepted.tagIDs[0]) == tag)
  let successorView = try await network.passport(tag, site: .am)
  #expect(successorView.epoch == 2)
  #expect(successorView.managers.map(\.actor) == [recipient.ownerID])
  #expect(successorView.unconfirmed == 0)
  #expect(successorView.revision == oldView.revision + 1)
  let latest = try await network.leases(for: current)
  #expect(throws: IdentityError.conflict) { try current.applying(latest) }
  let oldAttempt = try #require(current.changingStatus(.returned).pending)
  await #expect(throws: IdentityError.invalid("WRONG_PREDECESSOR")) {
    try await network.send(oldAttempt)
  }
  let updated = try await network.resume(
    accepted.changingStatus(.lost), vault: newKey, file: newFile)
  #expect(updated.pet?.epoch == 2)
  for site in Site.allCases {
    let report = try await network.passport(tag, site: site)
    #expect(report.status == "lost")
    #expect(report.actorID == previous.id && report.epoch == 2)
    #expect(report.managers.map(\.actor) == [recipient.ownerID])
  }

  // An offer does not displace existing authority. A confirmed renewal
  // invalidates the exact pending spend and makes the proposed keys disposable.
  let target = String(released.ownerName.dropFirst("id/staya-u-".count))
  let cancel = try await updated.proposeTransfer(to: target)
  let cancelled = try await released.acceptTransfer(#require(cancel.handoverOffer), consent: true)
  await #expect(throws: LabError.denied) { try await cancelled.releaseStaleResponse() }
  let stillOwner = try await network.resume(cancel.renew(), vault: newKey, file: newFile)
  let ready = try await cancelled.releaseStaleResponse()
  #expect(!ready.awaitingReceipt && ready.petID == nil)
  let stale = try #require(cancelled.transferResponse)
  await #expect(throws: IdentityError.conflict) {
    try await cancel.approveTransfer(stale, consent: true)
  }

  // Returning to the first household requires a genuinely fresh controller
  // and recovery policy. Keep the exact same original physical tag reference.
  let final = try await stillOwner.proposeTransfer(to: target)
  let waiting = try await ready.acceptTransfer(#require(final.handoverOffer), consent: true)
  try oldKey.save(waiting, to: oldFile)
  let readyToSend = try await final.approveTransfer(
    #require(waiting.transferResponse), consent: true)
  #if os(macOS)
    let outage = ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"
    if outage { try isolatedSite(.am, "pause") }
    defer { if outage { try? isolatedSite(.am, "resume") } }
  #endif
  let sentBack = try await network.resume(readyToSend, vault: newKey, file: newFile)
  #expect(sentBack.petID == nil)
  #if os(macOS)
    if outage {
      #expect(!sentBack.replicated)
      try isolatedSite(.am, "resume")
      let recovered = try await network.recover(tag, site: .am)
      #expect(recovered.epoch == 3 && recovered.actorID == previous.id)
    }
  #endif
  let restored = try await oldKey.saved(at: oldFile).completeTransfer()
  #expect(restored.pet?.epoch == 3)
  #expect(restored.pet?.recovery != previous.recovery && restored.pet?.seed != previous.seed)
  #expect(restored.pet?.recovery != fresh.recovery && restored.pet?.seed != fresh.seed)
  #expect(try restored.collar(instance: restored.tagIDs[0]) == tag)
  let check = try await network.passport(tag, site: .ge)
  #expect(check.managers.map(\.actor) == [current.ownerID])
  #expect(check.ancestry?.count == 2)
  var truncated = check
  truncated.ancestry?.removeLast()
  #expect(throws: LabError.signature) { try truncated.verify(ticket: tag, site: .ge) }
}

import Foundation
import Testing

@testable import StayaCore

// Match NIP-11 self to the service pin even when the administrative contact
// happens to equal the expected service key.
@Test func nip11ServiceIdentity() throws {
  let key = Site.ge.archiveKey
  try RelayInfo(pubkey: Site.am.archiveKey, service: key, supported_nips: [1, 11, 42]).check(.ge)
  #expect(throws: LabError.wrongSource) {
    try RelayInfo(pubkey: key, service: nil, supported_nips: [1, 11, 42]).check(.ge)
  }
  #expect(throws: LabError.wrongSource) {
    try RelayInfo(pubkey: key, service: Site.am.archiveKey, supported_nips: [1, 11, 42]).check(.ge)
  }
}

// Confirm a personally signed post through one relay and an opt-in copy at
// the partner. The trace controls a disposable pair only.
@Test(
  .enabled(if: ProcessInfo.processInfo.environment["STAYA_POSTING"] == "1"),
  arguments: ["", "staya/"])
func holderSignedPosts(prefix: String) async throws {
  let service = WalletNetwork()
  let feed = LabClient()
  let file = isolatedFile("posts")
  defer { try? FileManager.default.removeItem(at: file) }
  let key = try WalletFile(passphrase: UUID().uuidString)
  let who = UUID().uuidString.prefix(7).lowercased()
  let user = try await service.resume(
    Household(
      handle: prefix + "speaker-" + who, display: "Speaker",
      publish: true, authorizeRenewals: true), vault: key, file: file)
  #expect(user.postKey == nil)
  #expect(throws: IdentityError.noConsent) { try user.setPosting(enabled: true, consent: false) }
  #expect(throws: LabError.denied) {
    try user.queuePost("no binding", to: .ge, mirror: false, archive: false, consent: true)
  }
  let enabled = try await service.resume(
    user.setPosting(enabled: true, consent: true), vault: key, file: file)
  let firstKey = try #require(enabled.postKey)
  let inboxKey = try enabled.owner.readerKey
  #expect(firstKey != Note.writer && firstKey != inboxKey)
  #expect(throws: IdentityError.noConsent) {
    try enabled.queuePost("no choice", to: .ge, mirror: false, archive: true, consent: false)
  }
  #expect(throws: LabError.denied) {
    try enabled.queuePost(
      "membership required", to: .am, mirror: false, archive: true, consent: true)
  }
  var prefs = enabled.reader
  prefs.draft = "An unsigned draft"
  let pending = try enabled.savingReader(prefs).queuePost(
    "A wallet walk / " + who, to: .ge, mirror: true, archive: true, consent: true)
  let shared = try #require(pending.queuedPost)
  #expect(pending.reader.draft.isEmpty)
  try key.save(pending, to: file)
  #expect(shared.pubkey == firstKey)
  #expect(shared.taggedActor == user.ownerID)
  #expect(throws: IdentityError.conflict) { try pending.setPosting(enabled: false, consent: true) }
  try await feed.submitPersonal(shared, wallet: enabled)
  // Lose the current acknowledgement. Resume encrypted bytes and reconcile
  // their exact ID and signature without charging another publication.
  let reconciled = try await service.flushPost(key.saved(at: file), vault: key, file: file)
  #expect(reconciled.queuedPost == nil)
  #expect(try key.saved(at: file).queuedPost == nil)
  try await feed.submitPersonal(shared, wallet: enabled)
  let home = try await feed.load(.ge)
  #expect(home.items.filter { $0.event == shared }.count == 1)
  var copied = false
  for _ in 0..<18 {
    if try await feed.load(.am).items.contains(where: { $0.event == shared }) {
      copied = true
      break
    }
    try await Task.sleep(for: .milliseconds(350))
  }
  #expect(copied)
  let historical = try await feed.publicationProof(shared.id, via: .am)
  #expect(historical?.event == shared)
  try historical?.check(shared)
  // Wrong NIP-42 key and an unselected actor claim must not persist.
  let local = try #require(
    enabled.queuePost("local / " + who, to: .ge, mirror: false, archive: false, consent: true)
      .queuedPost)
  await #expect(throws: LabError.rejected("auth-required: authenticate the author")) {
    try await feed.sendNote(local, to: .ge, proof: nil)
  }
  #expect(try await feed.publicationProof(local.id, via: .ge) == nil)
  try await feed.submitPersonal(local, wallet: enabled)
  await #expect(throws: LabError.rejected("restricted: membership required")) {
    try await feed.sendNote(local, to: .am, proof: enabled)
  }
  var falseTags = local.tags
  let idx = try #require(falseTags.firstIndex { $0.first == "staya-actor" })
  falseTags[idx][3] = String(repeating: "a", count: 64)
  let claim = try enabled.postSign(kind: 1, tags: falseTags, content: "bad actor")
  await #expect(throws: LabError.rejected("restricted: unverified writer binding")) {
    try await feed.sendNote(claim, to: .ge, proof: enabled)
  }
  #expect(try await feed.publicationProof(claim.id, via: .ge) == nil)
  // A new current binding must invalidate the old key for fresh writes.
  let stale = try #require(
    enabled.queuePost("obsolete key", to: .ge, mirror: false, archive: true, consent: true)
      .queuedPost)
  let rotated = try await service.resume(
    enabled.setPosting(enabled: true, consent: true), vault: key, file: file)
  #expect(rotated.postKey != firstKey)
  await #expect(throws: LabError.rejected("restricted: unverified writer binding")) {
    try await feed.sendNote(stale, to: .ge, proof: enabled)
  }
  #expect(try await feed.publicationProof(stale.id, via: .ge) == nil)
  let last = try #require(
    rotated.queuePost("new key", to: .ge, mirror: false, archive: true, consent: true).queuedPost)
  try await feed.submitPersonal(last, wallet: rotated)
  // Three posts already accepted. The allowance is per actor across key
  // rotation. Exact replays cannot consume an additional slot.
  for n in 4...6 {
    let permitted = try #require(
      rotated.queuePost("Allowance \(n)", to: .ge, mirror: false, archive: false, consent: true)
        .queuedPost)
    try await feed.submitPersonal(permitted, wallet: rotated)
  }
  try await feed.submitPersonal(last, wallet: rotated)
  let blocked = try rotated.queuePost(
    "Over budget", to: .ge, mirror: false, archive: false, consent: true)
  let overflow = try #require(blocked.queuedPost)
  await #expect(throws: LabError.rejected("rate-limited: public posting allowance")) {
    try await service.flushPost(blocked, vault: key, file: file)
  }
  #expect(try key.saved(at: file).queuedPost == overflow)
  #expect(try await feed.publicationProof(overflow.id, via: .ge) == nil)
  let resolved = try await service.clearPost(blocked, vault: key, file: file)
  #expect(resolved.queuedPost == nil)
  #expect(try key.saved(at: file).queuedPost == nil)
  let disabled = try await service.resume(
    rotated.setPosting(enabled: false, consent: true), vault: key, file: file)
  #expect(disabled.postKey == nil)
  let after = try #require(
    rotated.queuePost("withdrawn key", to: .ge, mirror: false, archive: true, consent: true)
      .queuedPost)
  await #expect(throws: LabError.rejected("restricted: unverified writer binding")) {
    try await feed.sendNote(after, to: .ge, proof: rotated)
  }
  #expect(try await feed.load(.ge).items.contains { $0.event == shared })
  #expect(try await feed.publicationProof(local.id, via: .am) == nil)
  #if os(macOS)
    if ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1" {
      // Archive opt-in is independent of the public mirror choice. The
      // retained pack includes both consented keys and excludes the third note.
      try isolatedLab(["anchor", "ge"])
      try isolatedLab(["replicate", "ge"])
      try isolatedSite(.ge, "pause")
      defer { try? isolatedSite(.ge, "resume") }
      let restored = try await ArchiveReader().restore(.ge, via: .am)
      #expect(restored.events.contains(shared) && restored.events.contains(last))
      #expect(!restored.events.contains(local))
      #expect(try await feed.load(.am).items.contains { $0.event == shared })
      #expect(!(try await feed.load(.am).items.contains { $0.event == last }))
    }
  #endif
}

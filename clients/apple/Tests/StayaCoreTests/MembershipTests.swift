import Foundation
import Testing

@testable import StayaCore

// Empty trees mask their root. A presented leaf has exactly 34 steps, and a
// fresh mask changes the proof without changing the logical entry ID.
@Test func maskedMembership() throws {
  let a: Wire = ["type": "seallink-member-entry/2", "salt": .text(try LabHash.random().hex)]
  let b: Wire = ["type": "seallink-member-entry/2", "salt": .text(try LabHash.random().hex)]
  let first = try MembershipTree([a], seed: LabHash.random())
  let both = try MembershipTree([a, b], seed: LabHash.random())
  let proof = try #require(both.paths[try a.id()])
  #expect(first.root != both.root)
  #expect(proof["steps"]?.values?.count == 34)
  #expect(try proof.field("leaf_digest").string != a.id())
  try MembershipTree.check(a, path: proof, root: both.root)
  #expect(throws: LabError.signature) { try MembershipTree.check(b, path: proof, root: both.root) }
  #expect(throws: LabError.signature) { try MembershipTree.check(a, path: proof, root: first.root) }
  #expect(throws: IdentityError.conflict) { try MembershipTree([a, a], seed: LabHash.random()) }
  #expect(throws: LabError.denied) { try MembershipTree([], seed: []) }
  let empty = try MembershipTree([], seed: LabHash.random())
  #expect(empty.paths.isEmpty && empty.root != first.root)
}

// Three independent wallets. No roster or masked seed in the public name
// packet. The admission, unrelated refresh and seal spend are real regtest
// observations checked via the pinned SealLink verifier by both operators.
@Test(
  .enabled(if: ProcessInfo.processInfo.environment["STAYA_MEMBERS"] == "1"),
  arguments: ["", "staya/"])
func bilateralMembership(prefix: String) async throws {
  let net = WalletNetwork()
  let suffix = UUID().uuidString.prefix(7).lowercased()
  // Exercise both qualified names and a mixed legacy second member.
  let org = prefix + "club-" + suffix
  let amy = prefix + "amy-" + suffix
  let lee = "lee-" + suffix
  let a = isolatedFile("issuer")
  let b = isolatedFile("member")
  let c = isolatedFile("second")
  defer { for f in [a, b, c] { try? FileManager.default.removeItem(at: f) } }
  let issuer = try WalletFile(passphrase: UUID().uuidString)
  let firstKey = try WalletFile(passphrase: UUID().uuidString)
  let secondKey = try WalletFile(passphrase: UUID().uuidString)
  func publish(_ family: Household) async throws -> Household {
    try await net.resume(family, vault: issuer, file: a)
  }
  func refresh(_ family: Household) async throws -> Household {
    try family.applying(await net.leases(for: family))
  }
  let request = try Household(
    handle: org, display: "Park club", publish: true, authorizeRenewals: true, organization: true)
  let expected = try #require(request.funding)
  // Only the advertised capacity is fundable. Refuse repeated destinations
  // and a short pool before signing or recording an operation.
  var short = expected
  short.seal_keys?.removeLast()
  let wrongCount = short
  await #expect(throws: IdentityError.invalid("FUNDING_LIMIT")) { try await net.fund(wrongCount) }
  var repeated = expected
  repeated.seal_keys = Array(repeating: try #require(expected.seal_keys?.first), count: 8)
  let duplicate = repeated
  await #expect(throws: IdentityError.invalid("DUPLICATE_ADDRESS")) {
    try await net.fund(duplicate)
  }
  let prefunded = try await net.fund(expected)
  let slotCoins = try #require(prefunded.seals)
  #expect(slotCoins.count == 8)
  #expect(Set(slotCoins.map(\.vout)).count == 8 && Set(slotCoins.map(\.program)).count == 8)
  #expect(try await net.fund(expected).seals == slotCoins)
  let swapped = FundingReply(
    operation: prefunded.operation, network: prefunded.network, genesis: prefunded.genesis,
    funding: prefunded.funding, seals: Array(slotCoins.reversed()))
  var unopened = request
  #expect(throws: LabError.wrongSource) { try unopened.funded(swapped) }
  #expect(unopened.pending == nil && unopened.owner.outpoint == nil)
  var club = try await publish(request)
  #expect(club.isOrganization && club.membersAvailable == 8)
  #expect(throws: LabError.denied) { try club.setPosting(enabled: true, consent: true) }
  var one = try await net.resume(
    Household(handle: amy, display: "Amy", publish: true, authorizeRenewals: true), vault: firstKey,
    file: b)
  var two = try await net.resume(
    Household(handle: lee, display: "Lee", publish: true, authorizeRenewals: true),
    vault: secondKey, file: c)
  club = try await refresh(club)
  one = try await refresh(one)
  club = try await publish(club.invitingMember(amy))
  #expect(club.membersAvailable == 7)
  let invite = try await club.membershipFile(amy)
  let invitation = try one.openMembership(invite)
  #expect(!invitation.included)
  #expect(invite.range(of: Data(invitation.entryID.utf8)) == nil)
  #expect(throws: LabError.denied) { try two.openMembership(invite) }
  let proposed = club
  let applicant = one
  await #expect(throws: IdentityError.conflict) { try await proposed.invitingMember(amy) }
  await #expect(throws: IdentityError.noConsent) {
    try await applicant.acceptMembership(invitation, consent: false, publishLink: true)
  }
  await #expect(throws: IdentityError.noConsent) {
    try await applicant.acceptMembership(invitation, consent: true, publishLink: false)
  }
  await #expect(throws: IdentityError.invalid("MEMBER_ACCEPTANCE_REQUIRED")) {
    try await proposed.confirmMember(amy)
  }
  one = try await net.resume(
    one.acceptMembership(invitation, consent: true, publishLink: true), vault: firstKey, file: b)
  let already = one
  await #expect(throws: IdentityError.conflict) {
    try await already.acceptMembership(invitation, consent: true, publishLink: true)
  }
  let prepared = try await club.confirmMember(amy)
  let publicBatch = try JSONEncoder().encode(#require(prepared.pending))
  let text = String(decoding: publicBatch, as: UTF8.self)
  #expect(!text.contains(one.ownerID) && !text.contains(invitation.entryID))
  club = try await publish(prepared)
  let proof = try one.openMembership(await club.membershipFile(amy))
  #expect(proof.included && proof.entryID == invitation.entryID)
  #if os(macOS)
    let fixture = ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"
    let journalDir = URL(
      fileURLWithPath: ProcessInfo.processInfo.environment["STAYA_LAB_DIR"] ?? "/")
    let witness = journalDir.appendingPathComponent("witness/am.json")
    let journal = journalDir.appendingPathComponent("am/member-heads.json")
    let before = try fixture ? Data(contentsOf: witness) : Data()
  #endif
  let initial = one
  var spliced = proof
  let path = try #require(proof.proof?["proof"])
  spliced.proof = try proof.proof?.adding([
    "proof": path.adding(["leaf_digest": .text(String(repeating: "0", count: 64))])
  ])
  let invalid = spliced
  await #expect(throws: LabError.signature) { try await initial.checkMembership(invalid, via: .am) }
  await #expect(throws: IdentityError.invalid("AFFILIATION_INVALID")) {
    let _: Membership = try await net.call(
      "member", site: .am, body: Data(invalid.presentation().bytes()))
  }
  #if os(macOS)
    if fixture { #expect(try Data(contentsOf: witness) == before) }
  #endif
  for site in Site.allCases {
    let status = try await one.checkMembership(proof, via: site)
    #expect(status.entry_id == proof.entryID && status.roles == ["member"])
    #expect(status.issuer == club.ownerID && status.member == one.ownerID)
  }
  #if os(macOS)
    if fixture {
      guard ProcessInfo.processInfo.environment["STAYA_LAB_BASE"] == "35760",
        journalDir.path.contains("/.temp/identity.")
      else { throw LabError.denied }
      let confirmed = try Data(contentsOf: witness)
      let store = try Data(contentsOf: journal)
      #expect(confirmed != before)
      // Model interruption after a durable store write but before publishing
      // the companion witness. A restart may complete the single verified tail.
      try isolatedSite(.am, "pause")
      defer { try? isolatedSite(.am, "resume") }
      defer {
        try? store.write(to: journal, options: .atomic)
        try? confirmed.write(to: witness, options: .atomic)
      }
      try before.write(to: witness, options: .atomic)
      try isolatedSite(.am, "resume")
      #expect(try await one.checkMembership(proof, via: .am).entry_id == proof.entryID)
      #expect(try Data(contentsOf: witness) == confirmed)
      #expect(try Data(contentsOf: journal) == store)
      // A divergent commitment cannot be repaired by accepting a new
      // presentation. The healthy site's own journal is unaffected.
      let corrupt = try JSONDecoder().decode(Wire.self, from: store).adding([
        "commitment": .text(String(repeating: "f", count: 64))
      ])
      try Data(corrupt.bytes()).write(to: journal, options: .atomic)
      await #expect(throws: IdentityError.unavailable("JOURNAL_LOST")) {
        try await initial.checkMembership(proof, via: .am)
      }
      #expect(try Data(contentsOf: witness) == confirmed)
      #expect(try await one.checkMembership(proof, via: .ge).entry_id == proof.entryID)
    }
  #endif
  // A second member changes the path. Only a fresh proof works for Amy.
  club = try await publish(club.invitingMember(lee))
  let request2 = try two.openMembership(await club.membershipFile(lee))
  two = try await net.resume(
    two.acceptMembership(request2, consent: true, publishLink: true), vault: secondKey, file: c)
  club = try await publish(club.confirmMember(lee))
  let joined = one
  await #expect(throws: IdentityError.invalid("MANIFEST_MISMATCH")) {
    try await joined.checkMembership(proof, via: .am)
  }
  let current = try one.openMembership(await club.membershipFile(amy))
  let another = try two.openMembership(await club.membershipFile(lee))
  #expect(current.entryID == proof.entryID && current.proof != proof.proof)
  #expect(try await one.checkMembership(current, via: .am).roles == ["member"])
  // Reopen an encrypted membership copy and verify status against the
  // other operator without disclosing any second roster entry.
  let kept = try await one.keepingMembership(current)
  try firstKey.save(kept, to: b)
  let restored = try firstKey.saved(at: b)
  let saved = try #require(restored.circles.first)
  #expect(try await restored.checkMembership(saved, via: .ge).entry_id == current.entryID)
  #expect(!String(decoding: try saved.presentation().bytes(), as: UTF8.self).contains(two.ownerID))
  // A valid signature with a different return address must not pay out
  // to the member. The original seal remains usable after this rejection.
  let alternate = try club.owner.sealKey(0).closeMemberSeal(slotCoins[0], returnTo: one.owner.l1(0))
  let badSpend = try SealSpend.Request(operation: LabHash.random().hex, transaction: alternate.raw)
  await #expect(throws: IdentityError.invalid("FUNDING_LIMIT")) {
    let _: SealReply = try await net.call("seal-spend", body: JSONEncoder().encode(badSpend))
  }
  #expect(try await one.checkMembership(current, via: .ge).entry_id == proof.entryID)
  // An authenticated, interrupted removal replays the exact signed bytes.
  let closing = try club.revokeMember(amy, consent: true)
  #expect(throws: IdentityError.noConsent) { try club.revokeMember(amy, consent: false) }
  try issuer.save(closing, to: a)
  let published = try await publish(closing)
  club = try await publish(closing)
  #expect(club.membersAvailable == published.membersAvailable)
  #expect(throws: IdentityError.conflict) { try club.revokeMember(amy, consent: true) }
  for site in Site.allCases {
    await #expect(throws: IdentityError.invalid("SEAL_SPENT")) {
      try await joined.checkMembership(current, via: site)
    }
    #expect(try await two.checkMembership(another, via: site).entry_id == another.entryID)
  }
  // Rejoining creates a new salt, entry ID, acceptance and outpoint.
  club = try await publish(club.invitingMember(amy))
  let renewed = try one.openMembership(await club.membershipFile(amy))
  #expect(renewed.entryID != current.entryID)
  one = try await net.resume(
    one.acceptMembership(renewed, consent: true, publishLink: true), vault: firstKey, file: b)
  club = try await publish(club.confirmMember(amy))
  let replaced = try one.openMembership(await club.membershipFile(amy))
  #expect(try await one.checkMembership(replaced, via: .am).entry_id == renewed.entryID)
  let after = one
  await #expect(throws: IdentityError.invalid("MANIFEST_MISMATCH")) {
    try await after.checkMembership(current, via: .ge)
  }
  let left = try await net.resume(one.leavingCircle(club.ownerID), vault: firstKey, file: b)
  await #expect(throws: IdentityError.conflict) {
    try await left.acceptMembership(renewed, consent: true, publishLink: true)
  }
  await #expect(throws: IdentityError.invalid("AFFILIATION_INVALID")) {
    try await left.checkMembership(replaced, via: .am)
  }
}

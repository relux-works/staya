import Foundation
import Testing

@testable import StayaCore

// A new on-chain registration of the same human and pet spelling must never
// redirect an old collar, its reports, grants of consent or past authorship.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_CONTINUITY"] == "1"))
func nameReuseIsNotIdentity() async throws {
  let transport = WalletNetwork()
  let client = LabClient()
  // Inspect only the HTTP status, no-store policy and contact-free response.
  // No rendered UI, image assertions or graphical session is involved.
  func unavailable(_ ticket: Collar, site: Site, code: Int, reason: String) async throws {
    guard let url = URL(string: ticket.url(site)) else { throw LabError.malformed }
    let (data, res) = try await LoopbackTransport.http.data(from: url)
    guard let response = res as? HTTPURLResponse else { throw LabError.wrongSource }
    let body = String(decoding: data, as: UTF8.self)
    #expect(response.statusCode == code)
    #expect(response.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    #expect(body.contains(reason) && !body.contains("<form") && !body.contains("data-key"))
    #expect(!body.contains("finder.mjs") && !body.contains("staya-sighting"))
  }
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let owner = "sam-" + suffix
  let animal = "ash-" + suffix
  let a = isolatedFile("a")
  let b = isolatedFile("b")
  let other = isolatedFile("other")
  defer { for file in [a, b, other] { try? FileManager.default.removeItem(at: file) } }
  let firstKey = try WalletFile(passphrase: UUID().uuidString)
  let secondKey = try WalletFile(passphrase: UUID().uuidString)
  let first = try await transport.resume(
    Household(
      handle: owner, display: "Sam", petHandle: animal,
      petDisplay: "Ash", publish: true), vault: firstKey, file: a)
  let old = try await transport.resume(
    first.setPosting(enabled: true, consent: true), vault: firstKey, file: a)
  let past = try #require(
    old.queuePost("Before name reuse", to: .ge, mirror: false, archive: true, consent: true)
      .queuedPost)
  try await client.submitPersonal(past, wallet: old)
  let reference = try old.collar(instance: nil)
  let instance = try old.collar(instance: old.tagIDs[0])
  let original = try await transport.passport(instance, site: .am)
  let route = try #require(original.managers.first)
  let saved = try transport.message("Old pet", ticket: instance, card: original, recipient: route)
  _ = try await transport.deliver(saved, site: .am)
  #expect(try await transport.pull(old, site: .am).count == 1)

  // The first wallet has no pre-authorized renewals. Normal sponsor activity
  // advances the 30-block regtest lifetime without modifying the original keys.
  for i in 0..<2 {
    _ = try await transport.resume(
      Household(handle: "next-\(i)-" + suffix, display: "Other", publish: true), vault: secondKey,
      file: other)
  }
  for site in Site.allCases {
    await #expect(throws: IdentityError.invalid("NAME_EXPIRED")) {
      try await transport.leases(for: old, from: site)
    }
    await #expect(throws: IdentityError.invalid("NAME_EXPIRED")) {
      try await transport.passport(reference, site: site)
    }
    try await unavailable(instance, site: site, code: 410, reason: "Registration expired")
  }
  // Past authorization stays pinned to the admitted block even before
  // anyone else has acquired the spelling.
  let aged = try await client.publicationProof(past.id, via: .ge)
  #expect(aged?.event.taggedActor == old.ownerID)
  try aged?.check(past)
  let fresh = try await transport.resume(
    Household(
      handle: owner, display: "Sam", petHandle: animal,
      petDisplay: "Ash", publish: true), vault: secondKey, file: b)
  let newTag = try fresh.collar(instance: fresh.tagIDs[0])
  #expect(fresh.ownerName == old.ownerName && fresh.petName == old.petName)
  #expect(fresh.ownerID != old.ownerID && newTag.actor != instance.actor)
  #expect(newTag.registration != instance.registration)
  let head = try await transport.leases(for: fresh)
  let restored = try firstKey.saved(at: a)
  #expect(throws: IdentityError.conflict) { try restored.applying(head) }
  for site in Site.allCases {
    let current = try await transport.passport(newTag, site: site)
    try await unavailable(instance, site: site, code: 409, reason: "Different registration")
    #expect(current.managers.map(\.actor) == [fresh.ownerID])
    for link in [reference, instance] {
      await #expect(throws: IdentityError.invalid("REGISTRATION_MISMATCH")) {
        try await transport.passport(link, site: site)
      }
      await #expect(throws: IdentityError.invalid("REGISTRATION_MISMATCH")) {
        try await transport.recover(link, site: site)
      }
    }
    await #expect(throws: IdentityError.invalid("REGISTRATION_MISMATCH")) {
      try await transport.deliver(saved, site: site)
    }
    #expect(try await transport.pull(fresh, site: site).isEmpty)
    await #expect(throws: IdentityError.invalid("ACCESS_DENIED")) {
      try await transport.pull(old, site: site)
    }
  }
  let accepted = try await client.publicationProof(past.id, via: .ge)
  #expect(accepted?.event.taggedActor == old.ownerID)
  #expect(accepted?.event.taggedActor != fresh.ownerID)
  try accepted?.check(past)
  let replay = try #require(
    old.queuePost("After name reuse", to: .ge, mirror: false, archive: false, consent: true)
      .queuedPost)
  await #expect(throws: LabError.rejected("restricted: unverified writer binding")) {
    try await client.sendNote(replay, to: .ge, proof: old)
  }
  let newCard = try await transport.passport(newTag, site: .ge)
  _ = try await transport.report(
    "New pet", locator: newTag, card: newCard, recipient: #require(newCard.managers.first),
    site: .ge, consent: true)
  let inbox = await transport.mailbox(fresh)
  #expect(inbox.messages.map(\.note.text) == ["New pet"])
  #expect(inbox.unavailable.isEmpty && inbox.unreadable == 0)
}

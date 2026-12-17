import Foundation
import Testing

@testable import StayaCore

// Fully qualified names are exact keys, never display aliases for a legacy
// name. Person, pet and organization share one explicitly selected space.
@Test func explicitStayaNames() throws {
  let old = try Household(
    handle: "ivan", display: "Ivan", petHandle: "rex", petDisplay: "Rex", publish: true)
  #expect(old.ownerName == "id/staya-u-ivan" && old.petName == "id/staya-p-rex")
  let direct = try Household(
    handle: "staya/ivan", display: "Ivan", petHandle: "staya/rex", petDisplay: "Rex", publish: true)
  #expect(direct.ownerName == "staya/ivan" && direct.petName == "staya/rex")
  let password = UUID().uuidString
  let file = try WalletFile(passphrase: password)
  let folder = try WalletFile.directory()
  let path = try WalletFile.newLocation(handle: "staya/ivan")
  #expect(path.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
  #expect(path.lastPathComponent.hasPrefix("staya-ivan-"))
  #expect(throws: LabError.denied) { try WalletFile.newLocation(handle: "../outside") }
  defer { try? FileManager.default.removeItem(at: path) }
  try file.save(direct, to: path)
  let (_, read) = try WalletFile.open(Data(contentsOf: path), passphrase: password)
  #expect(read.ownerName == "staya/ivan" && read.petName == "staya/rex")
  #expect(throws: IdentityError.conflict) {
    try Household(
      handle: "staya/rex", display: "Ivan", petHandle: "staya/rex", petDisplay: "Rex", publish: true
    )
  }
  for invalid in [
    "staya/", "staya//rex", "staya/REX", "staya/./rex", "staya/../rex", "staya/rex%2f",
    "staya/rex/1", "staya/-rex", "staya/rex\n", "staya/" + String(repeating: "z", count: 25),
  ] {
    #expect(ActorName.person.registered(invalid) == nil)
  }
  #expect(ActorName.person.handle("id/staya-p-rex") == nil)
  #expect(ActorName.person.handle("staya/ivan") == "staya/ivan")
  #expect(ActorName.pet.handle("id/staya-p-rex") == "rex")
}

#if os(macOS)
  // The second node must observe the exact qualified name and the signed
  // profile type. Reuse by another actor fails before any duplicate funding.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_WALLET"] == "1"))
  func qualifiedRegtestNames() async throws {
    let api = WalletNetwork()
    let suffix = UUID().uuidString.prefix(6).lowercased()
    let one = "staya/ivan-" + suffix
    let two = "staya/rex-" + suffix
    var home = try Household(
      handle: one, display: "Ivan", petHandle: two, petDisplay: "Rex", publish: true)
    try home.funded(try await api.fund(#require(home.funding)))
    try home.confirmed(try await api.send(#require(home.pending)))
    let person = try await api.manager(one, from: .am)
    #expect(person.name == one && person.actor == home.ownerID)
    let card = try await api.passport(home.collar(instance: nil), site: .am)
    #expect(card.subject.name == two && card.managers.map(\.name) == [one])
    let other = try Household(handle: two, display: "Other", publish: true, organization: true)
    let req = try #require(other.funding)
    await #expect(throws: IdentityError.invalid("NAME_IN_USE")) { try await api.fund(req) }
    await #expect(throws: IdentityError.invalid("PROFILE_MISMATCH")) {
      try await api.manager(two, from: .ge)
    }
    let original = try await api.passport(home.collar(instance: nil), site: .ge)
    #expect(original.subject.txid == card.subject.txid && original.actorID == card.actorID)
  }
#endif

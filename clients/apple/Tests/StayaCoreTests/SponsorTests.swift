import Foundation
import Testing

@testable import StayaCore

// Exercise a real isolated sponsor. Invalid offers and mismatched retries must
// not spend test funds a second time. Only the holder can update the name.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_FAMILY"] == "1"))
func sponsorAndAddPet() async throws {
  let net = WalletNetwork()
  try await net.checkSponsor()
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let handle = "lee-" + suffix
  var home = try Household(handle: handle, display: "Lee", publish: true, authorizeRenewals: true)
  let original = try #require(home.funding)
  let expired = FundingRequest(
    operation: original.operation, expires_at: 1, network: original.network,
    genesis: original.genesis, budget: original.budget, recipients: original.recipients)
  await #expect(throws: IdentityError.invalid("OFFER_EXPIRED")) { try await net.fund(expired) }
  let received = try await net.fund(original)
  await #expect(throws: IdentityError.invalid("OPERATION_CONFLICT")) { try await net.fund(expired) }
  try home.funded(received)
  let new = try #require(home.pending)
  let old = try #require(new.changes.first)
  let wrong = Change(
    publication: old.publication, commit: old.commit,
    transaction: "00", renewals: old.renewals)
  await #expect(throws: IdentityError.invalid("INVALID_REQUEST")) {
    try await net.send(Batch(operation: new.operation, changes: [wrong]))
  }
  try home.confirmed(try await net.send(new))
  // A new applicant cannot take over the active name with a different operation ID.
  let other = try Household(handle: handle, display: "Different", publish: true)
  let duplicate = try #require(other.funding)
  await #expect(throws: IdentityError.invalid("NAME_IN_USE")) { try await net.fund(duplicate) }
  let stale = home
  let vault = try WalletFile(passphrase: UUID().uuidString)
  let file = isolatedFile("later")
  defer { try? FileManager.default.removeItem(at: file) }
  // An interrupted add-pet application can be discarded while unsigned. A
  // holder can explicitly renew an expired offer under the same operation ID.
  var waiting = try home.startingPet(
    handle: "later-" + suffix, display: "Mira", species: "dog", publish: true)
  let cancelled = try waiting.cancelPetApplication()
  #expect(cancelled.petID == nil)
  #expect(cancelled.owner.records == home.owner.records)
  #expect(cancelled.owner.outpoint == home.owner.outpoint)
  #expect(!cancelled.awaitingReceipt)
  let expiredPet = try #require(waiting.funding)
  waiting.funding?.expires_at = 1
  let interrupted = waiting
  await #expect(throws: IdentityError.invalid("OFFER_EXPIRED")) {
    try await net.resume(interrupted, vault: vault, file: file)
  }
  let saved = try vault.saved(at: file)
  #expect(saved.funding?.operation == expiredPet.operation)
  #expect(saved.funding?.expires_at == 1)
  home = try await net.resume(saved, vault: vault, file: file, refreshExpired: true)
  #expect(home.lastReceipt?.operation == expiredPet.operation)
  #expect(throws: IdentityError.conflict) { try home.cancelPetApplication() }
  let pin = try home.collar(instance: nil)
  let current = try await net.passport(pin, site: .am)
  #expect(current.display == "Mira")
  #expect(current.managers.first?.actor == stale.ownerID)
  let newLease = try await net.leases(for: home)
  #expect(throws: IdentityError.conflict) { try stale.applying(newLease) }
  let bounced = try await net.resume(home.renew(), vault: vault, file: file)
  let second = try await net.passport(pin, site: .am)
  #expect(second.revision == current.revision + 1)
  #expect(second.actorID == current.actorID)
  #expect(bounced.pet?.outpoint?.program != home.pet?.outpoint?.program)
  #expect(bounced.pet?.registration == home.pet?.registration)
}

// A name already active at the sponsor must not leave an existing human
// unable to create a different pet or renew their own output.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_FAMILY"] == "1"))
func occupiedPetHandle() async throws {
  let net = WalletNetwork()
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let vault = try WalletFile(passphrase: UUID().uuidString)
  let file = isolatedFile("occupied")
  defer { try? FileManager.default.removeItem(at: file) }
  let initial = try Household(
    handle: "parent-" + suffix, display: "Parent", petHandle: "p-" + suffix, petDisplay: "Buddy",
    publish: true, authorizeRenewals: true)
  #expect(throws: IdentityError.conflict) { try initial.cancelPetApplication() }
  let active = try await net.resume(initial, vault: vault, file: file)
  let user = try await net.resume(
    Household(handle: "neighbor-" + suffix, display: "Neighbor", publish: true), vault: vault,
    file: file)
  let request = try user.startingPet(
    handle: "p-" + suffix, display: "Other", species: "dog", publish: true)
  await #expect(throws: IdentityError.invalid("NAME_IN_USE")) {
    try await net.resume(request, vault: vault, file: file)
  }
  let retained = try vault.saved(at: file).cancelPetApplication()
  #expect(retained.owner.outpoint == user.owner.outpoint)
  #expect(retained.pet == nil)
  let renewed = try await net.resume(retained.renew(), vault: vault, file: file)
  #expect(renewed.owner.revision == user.owner.revision + 1)
  let card = try await net.passport(active.collar(instance: nil), site: .am)
  #expect(card.actorID == active.petID)
  #expect(card.managers.map(\.actor) == [active.ownerID])
}

// A different actor or a missing selected record must fail the native binding.
@Test func rejectChangedSelection() throws {
  let home = try Household(
    handle: "vera", display: "Vera", petHandle: "rex", petDisplay: "Rex", publish: true)
  let human = try home.owner.publication()
  let pet = try #require(home.pet)
  try human.check(actor: home.ownerID, epoch: 1)
  #expect(throws: LabError.signature) { try human.check(actor: pet.id, epoch: 1) }
  let absent = Publication(
    name: human.name, controller: human.controller, roles: human.roles,
    manifest: human.manifest, records: Array(human.records.dropLast()))
  #expect(throws: LabError.signature) { try absent.check(actor: home.ownerID, epoch: 1) }
}

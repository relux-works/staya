import Foundation
import Testing

@testable import StayaCore

// A declaration consumes a name update only. A roster invitation, the
// member's exact acceptance and a verified live entry are separate steps.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_MEMBERS"] == "1"))
func independentDeclarations() async throws {
  let net = WalletNetwork()
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let org = "staya/team-" + suffix
  let person = "staya/hiker-" + suffix
  let x = isolatedFile("signed-user")
  let y = isolatedFile("signed-issuer")
  defer { for file in [x, y] { try? FileManager.default.removeItem(at: file) } }
  let vx = try WalletFile(passphrase: UUID().uuidString)
  let vy = try WalletFile(passphrase: UUID().uuidString)
  func human(_ h: Household) async throws -> Household {
    try await net.resume(h, vault: vx, file: x)
  }
  func circle(_ h: Household) async throws -> Household {
    try await net.resume(h, vault: vy, file: y)
  }
  let a = try await human(
    Household(handle: person, display: "Hiker", publish: true, authorizeRenewals: true))
  let group = try await circle(
    Household(
      handle: org, display: "Circle", publish: true, authorizeRenewals: true, organization: true))
  let user = try await a.applying(net.leases(for: a))
  let initial = try await user.inspectLink(.memberOf, handle: org, via: .ge)
  // An organization in the shared namespace cannot serve as a second human account.
  await #expect(throws: IdentityError.invalid("PROFILE_MISMATCH")) {
    _ = try await user.inspectLink(.sameController, handle: org, via: .ge)
  }
  #expect(initial.status == .none)
  #expect(throws: IdentityError.noConsent) { _ = try user.declaring(initial, consent: false) }
  #expect(throws: LabError.denied) { _ = try group.declaring(initial, consent: true) }
  let declared = try await human(user.declaring(initial, consent: true))
  let seen = try await group.inspectLink(.memberOf, handle: person, via: .am)
  #expect(throws: IdentityError.conflict) { _ = try declared.declaring(initial, consent: true) }
  #expect(seen.status == .declared && seen.peerActor == declared.ownerID)
  #expect(group.membersAvailable == 8 && group.invitations.isEmpty && declared.circles.isEmpty)
  #expect(declared.publicLinks.count == 1 && declared.postKey == nil)
  let subject = try #require(declared.owner.records.first { $0.peer == group.ownerID })
  #expect(try subject.statement["subject"]?["roles"] == nil)
  #expect(try subject.statement["subject"]?["member_entry_id"] == nil)
  let link = try #require(declared.publicLinks.first)
  let withdrawn = try await human(declared.removingLink(link, consent: true))
  #expect(try await group.inspectLink(.memberOf, handle: person, via: .ge).status == .none)
  let again = try await human(
    withdrawn.declaring(withdrawn.inspectLink(.memberOf, handle: org, via: .am), consent: true))
  let invited = try await circle(group.invitingMember(person))
  await #expect(throws: IdentityError.invalid("MEMBER_ACCEPTANCE_REQUIRED")) {
    _ = try await invited.confirmMember(person)
  }
  let invitation = try await again.openMembership(invited.membershipFile(person))
  let accepted = try await human(
    again.acceptMembership(invitation, consent: true, publishLink: true))
  #expect(accepted.publicLinks.isEmpty)
  #expect(try await invited.inspectLink(.memberOf, handle: person, via: .am).status == .entryLinked)
  #expect(throws: IdentityError.conflict) { _ = try accepted.removingLink(link, consent: true) }
  let confirmed = try await circle(invited.confirmMember(person))
  let proof = try await accepted.openMembership(confirmed.membershipFile(person))
  #expect(try await accepted.checkMembership(proof, via: .ge).roles == ["member"])
}

// Two separate encrypted wallets select opposite same-controller links.
// Losing either side removes reciprocity. No membership or key is shared.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_MEMBERS"] == "1"))
func linkedAccounts() async throws {
  let net = WalletNetwork()
  let label = UUID().uuidString.prefix(7).lowercased()
  let first = "staya/first-" + label
  let second = "second-" + label
  let x = isolatedFile("same-a")
  let y = isolatedFile("same-b")
  defer { for file in [x, y] { try? FileManager.default.removeItem(at: file) } }
  let vx = try WalletFile(passphrase: UUID().uuidString)
  let vy = try WalletFile(passphrase: UUID().uuidString)
  func left(_ h: Household) async throws -> Household {
    try await net.resume(h, vault: vx, file: x)
  }
  func right(_ h: Household) async throws -> Household {
    try await net.resume(h, vault: vy, file: y)
  }
  let a = try await left(
    Household(handle: first, display: "First", publish: true, authorizeRenewals: true))
  let b = try await right(
    Household(handle: second, display: "Second", publish: true, authorizeRenewals: true))
  let ready = try await a.applying(net.leases(for: a))
  await #expect(throws: LabError.denied) {
    _ = try await ready.inspectLink(.sameController, handle: first, via: .ge)
  }
  let request = try await ready.inspectLink(.sameController, handle: second, via: .ge)
  let half = try await left(ready.declaring(request, consent: true))
  let signed = try #require(half.owner.records.first { $0.peer == b.ownerID })
  let exact: Wire = [
    "relation": "same-controller", "peer_actor_id": .text(b.ownerID), "peer_controller_epoch": 1,
  ]
  #expect(try signed.statement["subject"] == exact)
  let seen = try await b.inspectLink(.sameController, handle: first, via: .am)
  #expect(seen.status == .peerOnly)
  #expect(try await half.inspectLink(.sameController, handle: second, via: .am).status == .declared)
  let accepted = try await right(b.declaring(seen, consent: true))
  let reopened = try vy.saved(at: y)
  #expect(reopened.ownerID == accepted.ownerID && reopened.ownerID != half.ownerID)
  #expect(reopened.circles.isEmpty && half.circles.isEmpty && reopened.postKey == nil)
  #expect(
    try await half.inspectLink(.sameController, handle: second, via: .ge).status == .reciprocal)
  #expect(
    try await reopened.inspectLink(.sameController, handle: first, via: .am).status == .reciprocal)
  let local = try #require(reopened.publicLinks.first)
  #expect(throws: IdentityError.noConsent) { _ = try reopened.removingLink(local, consent: false) }
  _ = try await right(reopened.removingLink(local, consent: true))
  #expect(try await half.inspectLink(.sameController, handle: second, via: .am).status == .declared)
}

import Foundation
import Testing

@testable import StayaCore

func isolatedFile(_ name: String) -> URL {
  FileManager.default.temporaryDirectory.appendingPathComponent(
    name + UUID().uuidString + ".wallet")
}

// Two separately encrypted wallets. A nomination is neither a public appointment
// nor a signing permission. End either side and the old pair ceases to be live.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_FAMILY"] == "1"))
func independentManagers() async throws {
  let suffix = UUID().uuidString.prefix(7).lowercased()
  let label = "robin-" + suffix
  let service = WalletNetwork()
  let fileA = isolatedFile("a")
  let fileB = isolatedFile("b")
  defer {
    try? FileManager.default.removeItem(at: fileA)
    try? FileManager.default.removeItem(at: fileB)
  }
  let password = UUID().uuidString
  let vaultA = try WalletFile(passphrase: password)
  let vaultB = try WalletFile(passphrase: UUID().uuidString)
  func submitA(_ a: Household) async throws -> Household {
    try await service.resume(a, vault: vaultA, file: fileA)
  }
  func submitB(_ b: Household) async throws -> Household {
    try await service.resume(b, vault: vaultB, file: fileB)
  }
  var a = try await submitA(
    Household(
      handle: "kim-" + suffix, display: "Kim", petHandle: "luna-" + suffix,
      petDisplay: "Luna", species: "cat", publish: true, authorizeRenewals: true))
  let tag = try a.collar(instance: a.tagIDs[0])
  let original = try await service.passport(tag, site: .am)
  #expect(original.managers.count == 1)
  var b = try await submitB(
    Household(handle: label, display: "Robin", publish: true, authorizeRenewals: true))
  let (_, restored) = try WalletFile.open(Data(contentsOf: fileA), passphrase: password)
  a = try restored.applying(try await service.leases(for: restored))
  a = try await a.invite(handle: label)
  let offer = try #require(a.currentInvite)
  let received = try ManagerInvite(data: offer.encoded)
  do {
    _ = try await a.confirmInvite()
    Issue.record("Accepted before peer consent")
  } catch let e as IdentityError {
    #expect(e == .invalid("The other wallet has not confirmed this invitation."))
  }
  do {
    _ = try await a.accepting(received, consent: true)
    Issue.record("Accepted invite meant for a different wallet")
  } catch let e as LabError {
    #expect(e == .denied)
  }
  do {
    _ = try await b.accepting(received, consent: false)
    Issue.record("Missing consent")
  } catch let e as IdentityError {
    #expect(e == .noConsent)
  }
  b = try await submitB(b.accepting(received, consent: true))
  let stillSolo = try await service.passport(tag, site: .ge)
  #expect(stillSolo.managers.count == 1)
  a = try await submitA(a.confirmInvite())
  let together = try await service.passport(tag, site: .am)
  #expect(Set(together.managers.map(\.actor)) == Set([a.ownerID, b.ownerID]))
  #expect(together.epoch == original.epoch)
  #expect(together.unconfirmed == 0)
  _ = try await submitB(b.leaveManagement(of: original.actorID))
  let solo = try await service.passport(tag, site: .am)
  #expect(solo.managers.map(\.actor) == [a.ownerID])
  #expect(solo.unconfirmed == 1)
  let removed = try await submitA(a.removingManager(name: b.ownerName))
  #expect(removed.petID == a.petID)
  let clean = try await service.passport(tag, site: .am)
  #expect(clean.managers.map(\.actor) == [a.ownerID])
  #expect(clean.unconfirmed == 0)
  print("Two consent paths and reverse withdrawal", a.ownerName, b.ownerName)
}

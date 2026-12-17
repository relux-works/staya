import CryptoKit
import Foundation
import Testing

@testable import StayaCore

// Only the three explicit loopback profiles are selectable. The packaged
// bundle has priority and never shares the workspace wallet directory.
@Test func isolatedPackagePaths() {
  #expect(Site.basePort(portableBundle: true, override: "35760") == 36760)
  #expect(Site.basePort(portableBundle: false, override: "35760") == 35760)
  #expect(Site.basePort(portableBundle: false, override: "36760") == 36760)
  #expect(Site.basePort(portableBundle: false, override: "443") == 34760)
  #expect(Site.basePort(portableBundle: false, override: nil) == 34760)
  #expect(Set([34760, 35760, 36760].map { WalletFile.walletPath(base: $0) }).count == 3)
  #expect(Site.ge.port + 10 == Site.am.port)
}

// A password-protected file supports restart with the same approved request.
// Seal again with a fresh nonce. Reject wrong passwords, modified bytes and cleartext.
@Test func encryptedWalletRoundTrip() throws {
  let credential = UUID().uuidString
  let vault = try WalletFile(passphrase: credential)
  let home = try Household(
    handle: "owner", display: "Sam", petHandle: "basil", petDisplay: "Basil", publish: true)
  let encrypted = try vault.seal(home)
  let (_, copy) = try WalletFile.open(encrypted, passphrase: credential)
  #expect(copy.ownerID == home.ownerID)
  #expect(copy.petID == home.petID)
  #expect(copy.funding?.operation == home.funding?.operation)
  #expect(try vault.seal(home) != encrypted)
  #expect(throws: IdentityError.incorrectPassword) {
    try WalletFile.open(encrypted, passphrase: UUID().uuidString)
  }
  var changed = encrypted
  changed[changed.endIndex - 1] ^= 1
  #expect(throws: IdentityError.incorrectPassword) {
    try WalletFile.open(changed, passphrase: credential)
  }
  #expect(throws: IdentityError.corruptWallet) {
    try WalletFile.open(JSONEncoder().encode(home), passphrase: credential)
  }
  #expect(throws: IdentityError.self) { try WalletFile(passphrase: "short") }
}

// Renewal recognizes only the exact signed transaction chain approved by this wallet.
@Test func renewalLimits() throws {
  var owner = try Identity(handle: "autumn", display: "Autumn", pet: false)
  try owner.personCard()
  let start = try owner.l1(0)
  let fund = Outpoint(
    txid: String(repeating: "1", count: 64), vout: 3, value: NameKey.budget,
    program: start.program.hex)
  let issue = try owner.issue(fund, renew: 2)
  #expect(issue.renewals.count == 2)
  let initial = owner.registration
  let advanced = owner.scheduled[1]
  try owner.observe(advanced.txid)
  #expect(owner.outpoint == advanced)
  #expect(owner.registration == initial)
  #expect(owner.keyIndex == 2)
  #expect(throws: IdentityError.conflict) { try owner.observe(initial?.txid) }
  #expect(owner.outpoint == advanced)
}

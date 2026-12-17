import Foundation
import Testing

@testable import StayaCore

// Check a published HASH160 vector and a Native SegWit key used in the one-output lab.
@Test func chainHashes() throws {
  #expect(Hash160.of(Array("hello".utf8)).hex == "b6a9c8c230722b7c748331a8b450f05566dc7d0f")
  let key = try NameKey([UInt8](repeating: 0, count: 31) + [1])
  #expect(key.program.hex == "0014751e76e8199196d454941c45d1b3a323f1433bd6")
  let wrong = Outpoint(
    txid: String(repeating: "1", count: 64), vout: 3, value: NameKey.budget, program: "")
  #expect(throws: IdentityError.self) {
    try key.commit(name: "id/staya-u-test", salt: [UInt8](repeating: 0, count: 20), funding: wrong)
  }
  #expect(throws: LabError.denied) {
    try key.update(name: "id/staya-u-test", value: [:], from: wrong, to: key)
  }
}

// Signing is verified before leaving the signer. Changing a signed field must invalidate it.
@Test func postQuantum() throws {
  let signer = try MLSigner(LabHash.random())
  let p: Wire = ["type": "seallink-statement/2", "a": 1, "b": "hello"]
  let env = try signer.sign(p)
  let pin = try signer.policy.id()
  try MLSigner.verify(env, expected: pin)
  let changed = try env.adding(["payload": p.adding(["a": 2])])
  #expect(throws: LabError.signature) { try MLSigner.verify(changed, expected: pin) }
  #expect(throws: LabError.signature) {
    try MLSigner.verify(env, expected: String(repeating: "0", count: 64))
  }
}

// One scope has exactly one live selection. Leaf order does not affect the root.
@Test func certs() throws {
  var member = try Identity(handle: "lee", display: "Lee", pet: false)
  try member.personCard()
  let a = try member.link(
    peer: String(repeating: "b", count: 64), epoch: 1, direction: "manager",
    accepting: String(repeating: "a", count: 64))
  try member.select(a)
  let root = try CertTree.root(member.records)
  let reverse = try CertTree.root(member.records.reversed())
  #expect(root == reverse)
  #expect(throws: IdentityError.conflict) { try CertTree.root([a, a]) }
  let manifest = try member.publication().manifest
  try MLSigner.verify(manifest, expected: member.roles["manifest"]?.string ?? "")
}

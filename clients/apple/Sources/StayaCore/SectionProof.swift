import Foundation

// Canonical SealLink SMT256. Bitmap bits are indexed from the root. The
// compressed sibling stream is consumed starting at the leaf. A supplied
// default subtree is non-canonical even when the computed hash would match.
struct SectionPath: Codable, Sendable {
  let bitmap_hex, key_str, root, state: String
  var siblings: [String]
  let value: String?

  func check(scope: String, leaf: String?) throws {
    guard key_str == "cert:" + scope, state == (leaf == nil ? "absent" : "included"),
      value == leaf
    else { throw LabError.signature }
    let bits = try parseHex(bitmap_hex, count: 32)
    let key = LabHash.sha(Array(key_str.utf8))
    guard bits.reduce(0, { $0 + $1.nonzeroBitCount }) == siblings.count else {
      throw LabError.signature
    }
    var node = CertTree.defaults[0]
    if let leaf {
      node = LabHash.tag("seallink-smt-leaf/1", key + (try parseHex(leaf, count: 32)))
    }
    var index = 0
    for h in 0..<256 {
      let i = 31 - h / 8
      let mask = UInt8(1 << (h % 8))
      var sib = CertTree.defaults[h]
      if bits[i] & mask != 0 {
        sib = try parseHex(siblings[index], count: 32)
        guard sib != CertTree.defaults[h] else { throw LabError.signature }
        index += 1
      }
      let pair = key[i] & mask == 0 ? node + sib : sib + node
      node = LabHash.tag("seallink-smt-node/1", pair)
    }
    guard node.hex == root else { throw LabError.signature }
  }
}

struct SectionCert: Codable, Sendable {
  let head: Wire
  var proof: SectionPath
  let entry: Wire?
}

struct SectionEvidence: Codable, Sendable {
  let subject: ObservedSubject
  let controllers: [ControllerStep]
  let manifest: Wire
  var cert: SectionCert
  let statement: Wire?

  func verify(_ kind: DisclosureKind) throws {
    let actor = subject.actor
    let epoch = subject.epoch
    let section = kind.scope
    // Retain already delivered encrypted extracts from the first pilot.
    // New observations below must use the active operator lock.
    guard
      [walletReference, "4fa3187dc51c8c8fcb70209fdea32fe2421d9974"].contains(subject.reference),
      subject.name.hasPrefix(kind == .care ? "id/staya-p-" : "id/staya-u-"),
      subject.height > 0, subject.revision > 0,
      let role = controllers.last?.roles["manifest"]?.string
    else { throw LabError.wrongSource }
    _ = try parseHex(subject.block, count: 32)
    _ = try parseHex(subject.registration, count: 32)
    _ = try parseHex(subject.txid, count: 32)
    try ControllerStep.verifyPath(controllers, actor: actor, epoch: epoch)
    try MLSigner.verify(manifest, expected: role)
    let shared: Wire = [
      "network": .text(LabHash.network), "genesis": .text(LabHash.genesis),
      "actor_id": .text(actor), "controller_epoch": .number(epoch),
    ]
    let head = try shared.adding([
      "type": "seallink-set-head/2", "set_kind": "certs", "seq": .number(subject.revision),
      "merkle_root": .text(cert.proof.root),
    ])
    let pin: Wire = ["root_sha256": .text(try head.id()), "seq": .number(subject.revision)]
    let expected = try shared.adding([
      "type": "seallink-manifest/2", "role_policy_sha256": .text(role),
      "seq": .number(subject.revision), "sets": ["certs": pin],
    ])
    guard cert.head == head, manifest["payload"] == expected else { throw LabError.signature }
    let scope: Wire = [
      "family": "statement", "statement_kind": "profile-section",
      "scope": ["section_kind": .text(section)],
    ]
    let key = try scope.id()
    if let statement {
      guard let entry = cert.entry, let salt = entry["salt"]?.string else {
        throw LabError.signature
      }
      _ = try parseHex(salt, count: 32)
      try MLSigner.verify(statement, expected: role)
      let record = SignedRecord(envelope: statement, salt: salt, body: nil)
      let payload = try record.statement
      guard let seq = payload["seq"]?.integer, seq > 0, seq <= subject.revision,
        let digest = payload["body_sha256"]?.string
      else { throw LabError.signature }
      _ = try parseHex(digest, count: 32)
      let target = try shared.adding([
        "type": "seallink-statement/2", "role_policy_sha256": .text(role),
        "statement_kind": "profile-section",
        "subject": ["section_kind": .text(section), "visibility": "private"],
        "seq": .number(seq), "body_sha256": .text(digest), "not_before": 0,
        "not_after": .number((1 << 53) - 1),
      ])
      guard payload == target, try record.entry(key) == entry else { throw LabError.signature }
      let leaf = LabHash.tag("seallink-cert-entry/2", try entry.bytes()).hex
      try cert.proof.check(scope: key, leaf: leaf)
    } else {
      guard cert.entry == nil else { throw LabError.signature }
      try cert.proof.check(scope: key, leaf: nil)
    }
  }
}

extension WalletNetwork {
  func sectionEvidence(_ kind: DisclosureKind, name: String, site: Site) async throws
    -> SectionEvidence
  {
    guard name.wholeMatch(of: /id\/staya-[up]-[a-z0-9][a-z0-9-]{0,23}/) != nil else {
      throw LabError.denied
    }
    let evidence: SectionEvidence
    do {
      evidence = try await call("section/" + name, site: site)
    } catch is URLError {
      throw IdentityError.unavailable("CURRENT_STATUS_UNAVAILABLE")
    }
    guard evidence.subject.reference == walletReference, evidence.subject.name == name,
      evidence.subject.source == site.rawValue
    else {
      throw LabError.wrongSource
    }
    try evidence.verify(kind)
    return evidence
  }
}

import CryptoKit
import Foundation

// The mobile wallet commits its own selected scope directory. The Python
// operator independently reconstructs it and generates 4A inclusion paths.
enum CertTree {
  static let defaults: [[UInt8]] = {
    var d = [LabHash.tag("seallink-smt-empty/1", [])]
    for i in 0..<256 { d.append(LabHash.tag("seallink-smt-node/1", d[i] + d[i])) }
    return d
  }()
  static func root(_ records: [SignedRecord]) throws -> String {
    var level = [[UInt8]: [UInt8]]()
    for record in records {
      let scope = try record.scopeKey()
      let path = LabHash.sha(Array(("cert:" + scope).utf8))
      guard level[path] == nil else { throw IdentityError.conflict }
      let leaf = LabHash.tag("seallink-cert-entry/2", try record.entry(scope).bytes())
      level[path] = LabHash.tag("seallink-smt-leaf/1", path + leaf)
    }
    // Each iteration clears one bit starting at the least significant bit.
    for step in 0..<256 {
      let octet = 31 - step / 8
      let mask = UInt8(1 << (step % 8))
      var parent = [[UInt8]: [UInt8]]()
      for path in level.keys {
        var left = path
        left[octet] &= ~mask
        if parent[left] != nil { continue }
        var right = left
        right[octet] |= mask
        let pair = (level[left] ?? defaults[step]) + (level[right] ?? defaults[step])
        parent[left] = LabHash.tag("seallink-smt-node/1", pair)
      }
      level = parent
    }
    return (level.values.first ?? defaults[256]).hex
  }
}

struct SignedRecord: Codable, Sendable, Equatable {
  let envelope: Wire
  let salt: String
  let body: Wire?
  var statement: Wire { get throws { try envelope.field("payload") } }
  var id: String { get throws { try statement.id() } }
  var peer: String? { envelope["payload"]?["subject"]?["peer_actor_id"]?.string }
  var direction: String? { envelope["payload"]?["subject"]?["direction_role"]?.string }
  var section: String? { envelope["payload"]?["subject"]?["section_kind"]?.string }

  func scopeKey() throws -> String {
    let p = try statement
    if let transport = p["transport"] {
      let scope: Wire = [
        "family": "transport-binding", "purpose": try p.field("purpose"),
        "transport": transport, "endpoint": try p.field("endpoint"),
      ]
      return try scope.id()
    }
    let sub = try p.field("subject")
    let kind = try p.field("statement_kind")
    var values = [String: Wire]()
    for field in ["peer_actor_id", "relation", "direction_role", "section_kind"] {
      if let value = sub[field] { values[field] = value }
    }
    let scope: Wire = ["family": "statement", "scope": .object(values), "statement_kind": kind]
    return try scope.id()
  }
  func entry(_ scope: String) throws -> Wire {
    let p = try statement
    let family: Wire = p["transport"] == nil ? "statement" : "transport-binding"
    return [
      "network": try p.field("network"), "genesis": try p.field("genesis"),
      "actor_id": try p.field("actor_id"), "controller_epoch": try p.field("controller_epoch"),
      "record_family": family, "scope_key": .text(scope), "salt": .text(salt),
      "seq": try p.field("seq"), "record_object_id": .text(try p.id()),
      "record_content_addr": .text(try envelope.id()),
    ]
  }
}

struct Publication: Codable, Sendable {
  let name: String
  var controller: Wire
  let roles: Wire
  let manifest: Wire
  let records: [SignedRecord]
  var detached: Wire?
  var members_head: Wire?
  var nostr: String?

  func nameValue() throws -> Wire {
    let base: Wire = [
      "link": ["v": 2, "c": "r", "ctrl": .text(try controller.field("payload").id())],
      "m": ["s": try manifest.field("payload").field("seq"), "h": .text(try manifest.id())],
    ]
    if let nostr { return try base.adding(["nostr": .text(nostr)]) }
    return base
  }
}

enum Section {
  static let circle = "org.staya.circle/profile"
  static let person = "org.staya.person/profile"
  static let rescue = "org.staya.pet/rescue"
  static let care = "org.staya.pet/care"
  static let payee = "org.staya.person/receiving"
}

struct Identity: Codable, Sendable {
  let name: String
  let id: String
  let display: String
  var controller: Wire
  var detached: Wire?
  var membersHead: Wire?
  let roles: Wire
  var epoch: Int
  let seed: Data
  let recovery: Data
  let inbox: Data
  var keyIndex = 0
  var revision = 0
  var outpoint: Outpoint?
  var registration: Outpoint?
  var scheduled = [Outpoint]()
  var records = [SignedRecord]()
  var openings: [String: PrivateOpening]?
  var discover: Bool?

  init(handle: String, display: String, pet: Bool, organization: Bool = false) throws {
    let kind: ActorName = organization ? .organization : pet ? .pet : .person
    guard let registered = kind.registered(handle),
      !display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      display.unicodeScalars.count <= 80
    else {
      throw IdentityError.invalid(
        "Use a short display name and a lowercase handle of 1–24 letters, digits or dashes.")
    }
    let seed = Data(try LabHash.random())
    let recovery = Data(try LabHash.random())
    let control = try MLSigner(LabHash.derive(seed, "control"))
    let manifest = try MLSigner(LabHash.derive(seed, "manifest"))
    let recoveryPolicy = try MLSigner(LabHash.derive(recovery, "recovery")).policy
    let pre: Wire = [
      "network": .text(LabHash.network), "genesis": .text(LabHash.genesis),
      "genesis_nonce": .text(try LabHash.random().hex),
      "created_at": .number(Int(Date().timeIntervalSince1970)),
      "controller_policy_sha256": .text(try control.policy.id()),
      "recovery_policy_sha256": .text(try recoveryPolicy.id()),
    ]
    let id = LabHash.tag("seallink-actor-id/2", try pre.bytes()).hex
    let roles: Wire = ["manifest": .text(try manifest.policy.id())]
    self.name = registered
    self.id = id
    self.display = display.precomposedStringWithCanonicalMapping
    self.seed = seed
    self.recovery = recovery
    self.inbox = P256.KeyAgreement.PrivateKey().rawRepresentation
    self.epoch = 1
    self.roles = roles
    self.controller = try control.sign(
      pre.adding([
        "type": "seallink-controller-record/2", "actor_id": .text(id), "controller_epoch": 1,
        "role_policies_sha256": .text(try roles.id()),
      ]))
  }

  func l1(_ n: Int) throws -> NameKey { try NameKey(LabHash.derive(seed, "l1/\(n)")) }

  init(successorTo current: Passport, initial: Outpoint) throws {
    let alias = current.publication.name
    guard let handle = ActorName.pet.handle(alias), current.epoch < (1 << 53) - 1 else {
      throw LabError.malformed
    }
    let keys = try Identity(
      handle: handle, display: current.display, pet: true)
    name = alias
    display = current.display
    id = current.actorID
    seed = keys.seed
    inbox = keys.inbox
    recovery = keys.recovery
    roles = keys.roles
    epoch = current.epoch + 1
    revision = current.revision
    registration = initial
    let prior = try current.publication.controller.field("payload")
    let new = try keys.controller.field("payload")
    let proposal = try prior.adding([
      "controller_epoch": .number(epoch), "prev_ctrl_id": .text(try prior.id()),
      "controller_policy_sha256": try new.field("controller_policy_sha256"),
      "recovery_policy_sha256": try new.field("recovery_policy_sha256"),
      "role_policies_sha256": try new.field("role_policies_sha256"),
    ])
    // This is the acceptance until the incumbent supplies the primary signature.
    controller = try MLSigner(LabHash.derive(keys.seed, "control")).sign(proposal)
  }

  var inboxKey: String {
    get throws {
      try P256.KeyAgreement.PrivateKey(rawRepresentation: inbox).publicKey.x963Representation.url64
    }
  }

  var common: Wire {
    [
      "network": .text(LabHash.network), "genesis": .text(LabHash.genesis),
      "actor_id": .text(id), "controller_epoch": .number(epoch),
    ]
  }

  func roleSign(_ type: String, fields: [String: Wire]) throws -> Wire {
    let signer = try MLSigner(LabHash.derive(seed, "manifest"))
    let payload = try common.adding([
      "type": .text(type),
      "role_policy_sha256": .text(try signer.policy.id()),
    ]).adding(fields)
    return try signer.sign(payload)
  }

  func statement(kind: String, subject: Wire, body: Wire? = nil, commitment: String? = nil) throws
    -> SignedRecord
  {
    var fields: [String: Wire] = [
      "statement_kind": .text(kind), "subject": subject, "seq": .number(revision + 1),
      "not_before": 0, "not_after": .number(9_007_199_254_740_991),
    ]
    if let body { fields["body_sha256"] = .text(try body.id()) }
    if let commitment { fields["body_sha256"] = .text(commitment) }
    return SignedRecord(
      envelope: try roleSign("seallink-statement/2", fields: fields),
      salt: try LabHash.random().hex, body: body)
  }

  func link(peer: String, epoch: Int, direction: String, accepting: String? = nil) throws
    -> SignedRecord
  {
    var link: [String: Wire] = [
      "relation": "managed-by", "direction_role": .text(direction),
      "peer_actor_id": .text(peer), "peer_controller_epoch": .number(epoch),
      "roles": ["contact", "profile"],
    ]
    if let accepting { link["managed_statement_id"] = .text(accepting) }
    return try statement(kind: "identity-link", subject: .object(link))
  }

  mutating func select(_ record: SignedRecord) throws {
    let key = try record.scopeKey()
    records = try records.filter { try $0.scopeKey() != key } + [record]
  }

  mutating func profile(section: String, body: Wire) throws {
    try select(
      statement(
        kind: "profile-section", subject: ["section_kind": .text(section), "visibility": "public"],
        body: body))
  }

  mutating func personCard() throws {
    let body: Wire = [
      "type": "staya-lab-person/1", "actor_id": .text(id), "name": .text(name),
      "display": .text(display), "inbox_key": .text(try inboxKey),
      "inbox_reader": .text(try readerKey),
    ]
    try profile(section: Section.person, body: body)
  }

  func publication() throws -> Publication {
    let seq: Wire = .number(revision + 1)
    let head = try common.adding([
      "type": "seallink-set-head/2", "set_kind": "certs",
      "seq": seq, "merkle_root": .text(try CertTree.root(records)),
    ])
    let pin: Wire = ["root_sha256": .text(try head.id()), "seq": seq]
    var sets: Wire = ["certs": pin]
    if let membersHead {
      sets = try sets.adding([
        "members": ["seq": membersHead.field("seq"), "root_sha256": .text(membersHead.id())]
      ])
    }
    let manifest = try roleSign("seallink-manifest/2", fields: ["seq": seq, "sets": sets])
    return Publication(
      name: name, controller: controller, roles: roles, manifest: manifest, records: records,
      detached: detached, members_head: membersHead,
      nostr: discover == true ? try discoveryAuthor(revision + 1) : nil)
  }
}

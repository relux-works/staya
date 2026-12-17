import Foundation

/// A deliberately separate loopback binding. Production nmc-main URLs cannot enter this lab.
public struct Collar: Sendable, Equatable {
  public let registration: String
  public let index: UInt32
  public let actor: String
  public let instance: String?

  init(registration: String, index: UInt32, actor: String, instance: String?) throws {
    _ = try parseHex(registration, count: 32)
    _ = try parseHex(actor, count: 32)
    if let instance { _ = try Data(canonical: instance, length: 16) }
    self.registration = registration
    self.index = index
    self.actor = actor
    self.instance = instance
  }

  public var path: String {
    let tx = (try? parseHex(registration, count: 32)) ?? []
    let pin = (try? parseHex(actor, count: 32)) ?? []
    let token = Data(tx + index.bigEndian.littleBytes + pin).url64
    if let instance { return "/lab/p/2/nmc-regtest/\(token)/\(instance)" }
    return "/lab/p/1/nmc-regtest/\(token)"
  }

  public func url(_ site: Site) -> String { "http://127.0.0.1:\(site.port)" + path }

  public init(locator: String) throws {
    let pieces = locator.split(separator: "/", omittingEmptySubsequences: false)
    guard let token = pieces.first(where: { $0.utf8.count == 91 }),
      let i = pieces.firstIndex(of: token)
    else { throw LabError.malformed }
    let bytes = [UInt8](try Data(canonical: String(token), length: 68))
    let tag = i + 1 < pieces.count ? String(pieces[i + 1]) : nil
    try self.init(
      registration: bytes.prefix(32).hex,
      index: bytes[32..<36].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) },
      actor: bytes.suffix(32).hex, instance: tag)
    guard locator == path || Site.allCases.contains(where: { locator == url($0) }) else {
      throw LabError.malformed
    }
  }

  // NFC Forum RTD URI, one short record, prefix 0x03 = http://.
  public func ndef(_ site: Site) -> Data {
    let body = [UInt8(3)] + Array(url(site).dropFirst(7).utf8)
    return Data([0xd1, 0x01, UInt8(body.count), 0x55] + body)
  }

  public init(ndef: Data) throws {
    let b = Array(ndef)
    guard b.count > 5, b[0] == 0xd1, b[1] == 1, Int(b[2]) == b.count - 4, b[3] == 0x55, b[4] == 3,
      let value = String(bytes: b.dropFirst(5), encoding: .utf8)
    else { throw LabError.malformed }
    try self.init(locator: "http://" + value)
  }
}

extension Household {
  public func collar(instance: String?) throws -> Collar {
    guard !awaitingReceipt, let pet, let first = pet.registration else {
      throw IdentityError.missing
    }
    if let instance, !tags.contains(instance) {
      throw IdentityError.invalid("This tag is not active.")
    }
    return try Collar(
      registration: first.txid, index: first.vout, actor: pet.id, instance: instance)
  }
}

struct ObservedSubject: Codable, Sendable {
  let name, actor, registration, txid, block, source, reference: String
  let height, revision, epoch: Int
}

public struct PublicManager: Codable, Sendable, Identifiable {
  public let name, actor, display: String
  let inbox: String
  public let roles: [String]
  let publication: Publication
  public var id: String { actor }
}

public struct Passport: Codable, Sendable {
  let subject: ObservedSubject
  let card: Wire
  let publication: Publication
  public let managers: [PublicManager]
  public let unconfirmed: Int
  let tag: String
  public var display: String { card["display"]?.string ?? "" }
  public var species: String { card["species"]?.string ?? "" }
  public var status: String { card["state"]?.string ?? "" }
  public var height: Int { subject.height }
  public var epoch: Int { subject.epoch }
  public var actorID: String { subject.actor }
  public var source: String { subject.source }
  public var blockHash: String { subject.block }
  public var revision: Int { subject.revision }

  func verify(ticket: Collar, site: Site) throws {
    guard subject.source == site.rawValue, subject.actor == ticket.actor,
      subject.registration == ticket.registration,
      ticket.index == 0, subject.name == publication.name,
      tag == (ticket.instance == nil ? "reference" : "instance"),
      subject.reference == walletReference
    else { throw LabError.wrongSource }
    try publication.check(actor: actorID, epoch: epoch)
    guard let profile = publication.records.first(where: { $0.section == Section.rescue }),
      let body = profile.body, body["card"] == card, card["epoch"]?.integer == epoch,
      card["pet_actor"]?.string == actorID, card["sequence"]?.integer == subject.revision,
      publication.manifest["payload"]?["seq"]?.integer == subject.revision,
      let routes = body["routes"]?.values,
      try body.field("routes").id() == card["contact_ref"]?.string,
      routes.count == managers.count + unconfirmed,
      Set(managers.map(\.actor)).count == managers.count
    else { throw LabError.signature }
    if let instance = ticket.instance {
      let ref = LabHash.sha(Array(try Data(canonical: instance, length: 16))).hex
      guard body["instances"]?.values?.contains(.text(ref)) == true else {
        throw IdentityError.invalid("TAG_RETIRED")
      }
    }
    for manager in managers {
      let other = manager.publication
      guard let epoch = other.controller["payload"]?["controller_epoch"]?.integer else {
        throw LabError.malformed
      }
      try other.check(actor: manager.actor, epoch: epoch)
      guard let human = other.records.first(where: { $0.section == Section.person })?.body,
        human["display"]?.string == manager.display, human["name"]?.string == manager.name,
        human["inbox_key"]?.string == manager.inbox, manager.name == other.name,
        let left = publication.records.first(where: {
          $0.direction == "subject" && $0.peer == manager.actor
        }),
        let right = other.records.first(where: { $0.direction == "manager" && $0.peer == actorID }),
        try right.statement["subject"]?["managed_statement_id"]?.string == left.id,
        try left.statement["subject"]?["peer_controller_epoch"]?.integer == epoch,
        try right.statement["subject"]?["peer_controller_epoch"]?.integer == self.epoch,
        let rolesLeft = try left.statement["subject"]?["roles"]?.values,
        let rolesRight = try right.statement["subject"]?["roles"]?.values,
        Set(rolesLeft.compactMap(\.string)).intersection(rolesRight.compactMap(\.string)).sorted()
          == manager.roles,
        manager.roles.contains("contact")
      else { throw LabError.denied }
      let linkID = try left.id
      guard card["manager_refs"]?.values?.contains(.text(linkID)) == true,
        routes.contains(where: {
          $0["subject_statement_id"]?.string == linkID && $0["actor_id"]?.string == manager.actor
            && $0["name"]?.string == manager.name && $0["inbox_key"]?.string == manager.inbox
        })
      else { throw LabError.denied }
    }
  }
}

let walletReference = "4fa3187dc51c8c8fcb70209fdea32fe2421d9974"

extension Publication {
  // The placing operator supplies the full ledger walk. The client additionally
  // checks the signed bytes and recomputes the complete small directory locally.
  func check(actor: String, epoch: Int) throws {
    let cr = try controller.field("payload")
    let manifestPayload = try manifest.field("payload")
    let preimageKeys = [
      "network", "genesis", "created_at", "genesis_nonce", "controller_policy_sha256",
      "recovery_policy_sha256",
    ]
    var preimage = [String: Wire]()
    for k in preimageKeys { preimage[k] = try cr.field(k) }
    guard epoch == 1, cr["prev_ctrl_id"] == nil,
      cr["type"] == "seallink-controller-record/2", cr["actor_id"]?.string == actor,
      cr["network"]?.string == LabHash.network, cr["genesis"]?.string == LabHash.genesis,
      cr["controller_epoch"]?.integer == epoch, cr["terminated"] != true,
      LabHash.tag("seallink-actor-id/2", try Wire.object(preimage).bytes()).hex == actor,
      let ctrl = cr["controller_policy_sha256"]?.string,
      let role = roles["manifest"]?.string, try roles.id() == cr["role_policies_sha256"]?.string,
      manifestPayload["type"] == "seallink-manifest/2",
      let seq = manifestPayload["seq"]?.integer,
      let setPin = manifestPayload["sets"]?["certs"], setPin["seq"]?.integer == seq
    else {
      throw LabError.signature
    }
    try MLSigner.verify(controller, expected: ctrl)
    for env in [manifest] + records.map(\.envelope) {
      let p = try env.field("payload")
      try MLSigner.verify(env, expected: role)
      guard p["role_policy_sha256"]?.string == role,
        p["actor_id"]?.string == actor, p["controller_epoch"]?.integer == epoch,
        p["network"]?.string == LabHash.network, p["genesis"]?.string == LabHash.genesis
      else {
        throw LabError.signature
      }
    }
    for entry in records {
      if let body = entry.body {
        guard try body.id() == entry.statement["body_sha256"]?.string else {
          throw LabError.signature
        }
      }
    }
    let head: Wire = [
      "type": "seallink-set-head/2", "network": .text(LabHash.network),
      "genesis": .text(LabHash.genesis),
      "actor_id": .text(actor), "controller_epoch": .number(epoch), "seq": .number(seq),
      "set_kind": "certs", "merkle_root": .text(try CertTree.root(records)),
    ]
    guard try head.id() == setPin["root_sha256"]?.string else { throw LabError.signature }
  }
}

extension WalletNetwork {
  public func recover(_ ticket: Collar, site: Site) async throws -> Passport {
    struct Result: Decodable, Sendable { let restored: Int }
    let _: Result = try await call(
      "recover", site: site, body: JSONEncoder().encode(["locator": ticket.path]))
    return try await passport(ticket, site: site)
  }

  public func passport(_ ticket: Collar, site: Site) async throws -> Passport {
    let value: Passport = try await call(String(ticket.path.dropFirst(5)), site: site)
    try value.verify(ticket: ticket, site: site)
    return value
  }
}

import Foundation

public enum CircleStatus: String, Codable, Sendable {
  case invited, issued, withdrawn
}

struct CircleTicket: Codable, Sendable {
  let issuer, issuerName, registration, member, memberName, memberRegistration, inbox,
    entryID: String
  let entry: Wire
  let authorization: Wire

  func validate(for identity: Identity) throws {
    guard member == identity.id, memberName == identity.name,
      memberRegistration == identity.registration?.txid,
      try inbox == identity.inboxKey,
      ActorName.organization.handle(issuerName) != nil,
      try entry.id() == entryID, entry["org_actor_id"]?.string == issuer,
      entry["member_actor_id"]?.string == member, entry["roles"] == ["member"],
      entry["member_controller_epoch"]?.integer == identity.epoch,
      entry["network"]?.string == LabHash.network, entry["genesis"]?.string == LabHash.genesis,
      entry["type"] == "seallink-member-entry/2", entry["org_controller_epoch"] == 1,
      authorization["payload"]
        == Self.intent(issuerName, registration, memberName, memberRegistration, entryID, inbox)
    else { throw LabError.denied }
  }

  static func intent(
    _ name: String, _ first: String, _ who: String, _ target: String, _ id: String, _ inbox: String
  ) -> Wire {
    [
      "type": "staya-lab-circle-invitation/1", "issuer": .text(name), "registration": .text(first),
      "member": .text(who), "member_registration": .text(target), "entry_id": .text(id),
      "inbox": .text(inbox),
    ]
  }

  func activeIssuer(site: Site) async throws -> CircleProfile {
    let result: CircleProfile = try await WalletNetwork().call(
      "circle/" + ActorName.organization.requireHandle(issuerName), site: site)
    guard result.actor == issuer, result.registration == registration, result.epoch == 1,
      result.name == issuerName,
      result.source == site.rawValue, result.reference == walletReference,
      result.publication.name == issuerName,
      let role = result.publication.roles["manifest"]?.string,
      let body = result.publication.records.first(where: { $0.section == Section.circle })?.body,
      body["actor_id"]?.string == issuer, body["name"]?.string == issuerName,
      body["admission"] == "invitation",
      body["role"] == "member", let head = result.publication.members_head, let seq = head["seq"],
      head["actor_id"]?.string == issuer, head["controller_epoch"] == 1,
      head["set_kind"] == "members",
      try result.publication.manifest["payload"]?["sets"]?["members"] == [
        "root_sha256": .text(head.id()), "seq": seq,
      ]
    else { throw LabError.signature }
    try result.publication.check(actor: issuer, epoch: 1)
    try MLSigner.verify(authorization, expected: role)
    return result
  }
}

struct CircleProfile: Decodable, Sendable {
  let actor, registration, name, source, reference, block: String
  let height, epoch: Int
  let publication: Publication
}

struct CircleRecord: Codable, Sendable {
  let ticket: CircleTicket
  var status: CircleStatus
  var selected = false
  var statementID: String?
  var spend: String?
}

public struct CircleListing: Identifiable, Sendable {
  public let id: String
  public let handle: String
  public let status: CircleStatus
}

struct JoinedCircle: Codable, Sendable {
  var ticket: CircleTicket
  var proof: Wire?
  let statementID: String
}

public struct MembershipFile: Codable, Sendable {
  static let media = "staya-circle/1"
  let ticket: CircleTicket
  var proof: Wire?
  let statementID: String?
  public var issuer: String { ticket.issuer }
  public var issuerName: String { ticket.issuerName }
  public var memberName: String { ticket.memberName }
  public var included: Bool { proof != nil }
  public var entryID: String { ticket.entryID }

  func presentation() throws -> Wire {
    guard let proof, let statementID else {
      throw IdentityError.invalid("MEMBER_ACCEPTANCE_REQUIRED")
    }
    return [
      "org_name": .text(issuerName), "member_name": .text(memberName),
      "org_registration": .text(ticket.registration),
      "member_registration": .text(ticket.memberRegistration),
      "statement_id": .text(statementID), "proof": proof,
    ]
  }
}

struct SealSpend: Codable, Sendable {
  struct Request: Codable, Sendable { let operation, transaction: String }
  let request: Request
  let entryID, txid: String
}
struct SealReply: Decodable, Sendable {
  let operation, txid: String
  let mirrored: Bool
}
public struct Membership: Decodable, Sendable {
  public let issuer, member, entry_id, statement_id, block, source: String
  public let roles: [String]
  public let height: Int
}

extension Household {
  public var isOrganization: Bool { roster != nil }
  public var membersAvailable: Int {
    guard let roster else { return 0 }
    return roster.seals.count - roster.records.count
  }
  public var invitations: [CircleListing] {
    (roster?.records ?? []).map { record in
      CircleListing(
        id: record.ticket.entryID,
        handle: ActorName.person.handle(record.ticket.memberName) ?? record.ticket.memberName,
        status: record.status)
    }
  }
  public var circles: [MembershipFile] {
    (affiliations ?? [:]).values.map {
      MembershipFile(ticket: $0.ticket, proof: $0.proof, statementID: $0.statementID)
    }
    .sorted { $0.issuerName < $1.issuerName }
  }

  public func invitingMember(_ handle: String, site: Site = .am) async throws -> Self {
    guard !awaitingReceipt, var list = roster, let original = owner.registration,
      membersAvailable > 0
    else { throw IdentityError.conflict }
    let member = try await WalletNetwork().manager(handle, from: site)
    guard let inbox = member.profile["inbox_key"]?.string,
      !list.records.contains(where: {
        $0.ticket.memberName == member.name && $0.status != .withdrawn
      })
    else { throw IdentityError.conflict }
    let i = list.records.count
    guard list.seals.indices.contains(i) else { throw IdentityError.corruptWallet }
    let coin = list.seals[i]
    let pk = try owner.sealKey(i).pub.hex
    let entry: Wire = [
      "type": "seallink-member-entry/2", "network": .text(LabHash.network),
      "genesis": .text(LabHash.genesis),
      "org_actor_id": .text(ownerID), "org_controller_epoch": .number(owner.epoch),
      "member_actor_id": .text(member.actor), "member_controller_epoch": .number(member.epoch),
      "salt": .text(try LabHash.random().hex), "roles": ["member"],
      "seal": [
        "txid": .text(coin.txid), "vout": .number(Int(coin.vout)),
        "script_policy": ["kind": "key", "pk": .text(pk)],
      ],
    ]
    let id = try entry.id()
    let intent = CircleTicket.intent(
      ownerName, original.txid, member.name, member.registration, id, inbox)
    let signature = try MLSigner(LabHash.derive(owner.seed, "manifest")).sign(intent)
    let ticket = CircleTicket(
      issuer: ownerID, issuerName: ownerName, registration: original.txid, member: member.actor,
      memberName: member.name, memberRegistration: member.registration, inbox: inbox, entryID: id,
      entry: entry, authorization: signature)
    list.records.append(CircleRecord(ticket: ticket, status: .invited))
    var next = self
    next.roster = list
    return next
  }

  public func membershipFile(_ handle: String, site: Site = .am) async throws -> Data {
    guard !awaitingReceipt, let roster,
      let record = roster.records.last(where: {
        $0.ticket.memberName == ActorName.person.registered(handle)
      }),
      record.status != .withdrawn
    else { throw IdentityError.conflict }
    let member = try await WalletNetwork().manager(handle, from: site)
    let ticket = record.ticket
    guard member.actor == ticket.member, member.registration == ticket.memberRegistration,
      member.profile["inbox_key"]?.string == ticket.inbox
    else { throw IdentityError.conflict }
    var proof: Wire?
    if record.selected {
      guard let head = owner.membersHead, let path = try roster.tree.paths[ticket.entryID] else {
        throw IdentityError.missing
      }
      proof = ["head": head, "entry": ticket.entry, "proof": path]
    }
    let doc = MembershipFile(ticket: ticket, proof: proof, statementID: record.statementID)
    let compact = try ReportEnvelope.sealData(
      Data(Wire.decode(doc).bytes()), to: ticket.inbox, recipient: ticket.member,
      type: MembershipFile.media)
    return Data(compact.utf8)
  }

  public func confirmMember(_ handle: String, site: Site = .am) async throws -> Self {
    guard !awaitingReceipt, var list = roster,
      let i = list.records.lastIndex(where: {
        $0.ticket.memberName == ActorName.person.registered(handle)
      }),
      list.records[i].status == .invited
    else { throw IdentityError.conflict }
    let t = list.records[i].ticket
    let member = try await WalletNetwork().manager(handle, from: site)
    guard member.actor == t.member, member.registration == t.memberRegistration,
      member.publication.controller["payload"]?["controller_epoch"]
        == t.entry["member_controller_epoch"],
      let response = member.publication.records.first(where: {
        $0.peer == ownerID && $0.envelope["payload"]?["subject"]?["relation"] == "member-of"
      }),
      try response.statement["subject"]?["member_entry_id"]?.string == t.entryID,
      try response.statement["subject"]?["peer_controller_epoch"]?.integer == owner.epoch,
      try response.statement["subject"]?["roles"] == ["member"]
    else { throw IdentityError.invalid("MEMBER_ACCEPTANCE_REQUIRED") }
    list.records[i].status = .issued
    list.records[i].statementID = try response.id
    try list.refresh()
    var next = self
    next.roster = list
    try next.owner.setRoster(list)
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }

  public func revokeMember(_ handle: String, consent: Bool) throws -> Self {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, let roster,
      let i = roster.records.lastIndex(where: {
        $0.ticket.memberName == ActorName.person.registered(handle)
      }),
      roster.records[i].status != .withdrawn, roster.seals.indices.contains(i)
    else { throw IdentityError.conflict }
    let spend = try owner.sealKey(i).closeMemberSeal(roster.seals[i], returnTo: owner.l1(0))
    var next = self
    next.closingSeal = try SealSpend(
      request: .init(operation: LabHash.random().hex, transaction: spend.raw),
      entryID: roster.records[i].ticket.entryID, txid: spend.outpoint.txid)
    return next
  }

  mutating func confirmRevocation(_ spend: SealSpend) throws {
    guard let i = roster?.records.firstIndex(where: { $0.ticket.entryID == spend.entryID }) else {
      throw IdentityError.conflict
    }
    roster?.records[i].status = .withdrawn
    roster?.records[i].spend = spend.txid
    closingSeal = nil
  }
}

extension Household {
  public func openMembership(_ encrypted: Data) throws -> MembershipFile {
    guard !isOrganization, encrypted.count <= 131072,
      let compact = String(data: encrypted, encoding: .utf8)
    else { throw LabError.denied }
    let raw = try ReportEnvelope.openData(
      compact, with: owner, type: MembershipFile.media, limit: 131072)
    let doc = try JSONDecoder().decode(MembershipFile.self, from: raw)
    guard try Data(Wire.decode(doc).bytes()) == raw else { throw LabError.malformed }
    try doc.ticket.validate(for: owner)
    return doc
  }

  public func acceptMembership(
    _ file: MembershipFile, consent: Bool, publishLink: Bool, site: Site = .am
  ) async throws -> Self {
    guard consent && publishLink else { throw IdentityError.noConsent }
    guard !awaitingReceipt, !isOrganization, !file.included,
      acceptedEntries?.contains(file.entryID) != true,
      affiliations?[file.issuer]?.ticket.entryID != file.entryID
    else { throw IdentityError.conflict }
    try file.ticket.validate(for: owner)
    let issuer = try await file.ticket.activeIssuer(site: site)
    var next = self
    next.acceptedEntries = (acceptedEntries ?? []).union([file.entryID])
    let declaration = try owner.statement(
      kind: "identity-link",
      subject: [
        "relation": "member-of", "peer_actor_id": .text(issuer.actor),
        "peer_controller_epoch": .number(issuer.epoch),
        "member_entry_id": .text(file.entryID), "roles": ["member"],
      ])
    try next.owner.select(declaration)
    var entries = affiliations ?? [:]
    entries[issuer.actor] = try JoinedCircle(ticket: file.ticket, statementID: declaration.id)
    next.affiliations = entries
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }

  public func checkMembership(_ file: MembershipFile, via site: Site) async throws -> Membership {
    try file.ticket.validate(for: owner)
    let issuer = try await file.ticket.activeIssuer(site: site)
    guard let proof = file.proof, let head = issuer.publication.members_head else {
      throw IdentityError.missing
    }
    guard proof["head"] == head else { throw IdentityError.invalid("MANIFEST_MISMATCH") }
    guard proof["entry"] == file.ticket.entry, let path = proof["proof"],
      let root = head["merkle_root"]?.string
    else { throw LabError.signature }
    try MembershipTree.check(file.ticket.entry, path: path, root: root)
    let result: Membership = try await WalletNetwork().call(
      "member", site: site, body: Data(file.presentation().bytes()))
    guard result.source == site.rawValue, result.issuer == file.issuer, result.member == ownerID,
      result.roles == ["member"], result.entry_id == file.entryID,
      result.statement_id == file.statementID,
      result.height == issuer.height, result.block == issuer.block
    else { throw LabError.wrongSource }
    return result
  }

  public func keepingMembership(_ file: MembershipFile, via site: Site = .am) async throws -> Self {
    _ = try await checkMembership(file, via: site)
    guard affiliations?[file.issuer]?.statementID == file.statementID else {
      throw IdentityError.conflict
    }
    var next = self
    next.affiliations?[file.issuer]?.proof = file.proof
    return next
  }

  public func leavingCircle(_ issuer: String) throws -> Self {
    guard !awaitingReceipt, affiliations?[issuer] != nil else { throw IdentityError.conflict }
    var next = self
    next.owner.records.removeAll {
      $0.peer == issuer && $0.envelope["payload"]?["subject"]?["relation"] == "member-of"
    }
    next.affiliations?.removeValue(forKey: issuer)
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }
}

import Foundation

public struct ManagerInvite: Codable, Sendable {
  let type: String
  let subject: SignedRecord
  let locator: String
  public let manager: String

  public var actor: String? { subject.peer }
  public var encoded: Data { get throws { try JSONEncoder().encode(self) } }
  public var petID: String { get throws { try Collar(locator: locator).actor } }
  public init(data: Data) throws {
    guard data.count <= 64 * 1024 else { throw LabError.malformed }
    self = try JSONDecoder().decode(Self.self, from: data)
    guard type == "staya-lab-manager/1", subject.body == nil, subject.direction == "subject" else {
      throw LabError.malformed
    }
  }
  init(statement: SignedRecord, ticket: Collar, manager: String) {
    type = "staya-lab-manager/1"
    subject = statement
    locator = ticket.path
    self.manager = manager
  }
}

struct ManagerProfile: Decodable, Sendable {
  let name, actor, source, registration, reference, txid, block: String
  let epoch, revision: Int
  let profile: Wire
  let publication: Publication
  func check(handle: String, site: Site) throws {
    guard reference == walletReference, source == site.rawValue, name == "id/staya-u-" + handle,
      publication.name == name,
      publication.records.first(where: { $0.section == Section.person })?.body == profile,
      profile["actor_id"]?.string == actor, profile["name"]?.string == name,
      publication.manifest["payload"]?["seq"]?.integer == revision
    else { throw LabError.wrongSource }
    try publication.check(actor: actor, epoch: epoch)
  }
}

extension WalletNetwork {
  func manager(_ handle: String, from site: Site) async throws -> ManagerProfile {
    guard handle.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,23}/) != nil else {
      throw IdentityError.invalid("Enter the registered manager handle.")
    }
    let profile: ManagerProfile = try await call("person/" + handle, site: site)
    try profile.check(handle: handle, site: site)
    return profile
  }
}

extension Household {
  // An invitation stays off chain until the peer's selected acceptance is checked.
  public func invite(handle: String, site: Site = .am) async throws -> Household {
    guard !awaitingReceipt, let pet, managers.count < 8 else { throw IdentityError.conflict }
    let other = try await WalletNetwork().manager(handle, from: site)
    guard !managers.contains(where: { $0.actor == other.actor }) else {
      throw IdentityError.conflict
    }
    let draft = try pet.link(peer: other.actor, epoch: other.epoch, direction: "subject")
    var next = self
    next.invitation = ManagerInvite(
      statement: draft, ticket: try collar(instance: nil), manager: handle)
    return next
  }

  public func accepting(_ offer: ManagerInvite, consent: Bool, site: Site = .am) async throws
    -> Self
  {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, offer.actor == ownerID, "id/staya-u-" + offer.manager == ownerName
    else {
      throw LabError.denied
    }
    let card = try await WalletNetwork().passport(Collar(locator: offer.locator), site: site)
    let p = try offer.subject.statement
    guard p["actor_id"]?.string == card.actorID, p["controller_epoch"]?.integer == card.epoch,
      p["network"]?.string == LabHash.network, p["genesis"]?.string == LabHash.genesis,
      p["type"] == "seallink-statement/2", p["statement_kind"] == "identity-link",
      p["subject"]?["relation"] == "managed-by", p["subject"]?["direction_role"] == "subject",
      p["subject"]?["peer_controller_epoch"]?.integer == owner.epoch,
      p["subject"]?["roles"] == ["contact", "profile"], p["seq"]?.integer == card.revision + 1,
      let role = card.publication.roles["manifest"]?.string, p["role_policy_sha256"]?.string == role
    else {
      throw IdentityError.conflict
    }
    try MLSigner.verify(offer.subject.envelope, expected: role)
    let id = try offer.subject.id
    if let old = owner.records.first(where: { $0.direction == "manager" && $0.peer == card.actorID }
    ),
      try old.statement["subject"]?["managed_statement_id"]?.string == id
    {
      return self
    }
    var next = self
    try next.owner.select(
      next.owner.link(peer: card.actorID, epoch: card.epoch, direction: "manager", accepting: id))
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }

  public func confirmInvite(site: Site = .am) async throws -> Self {
    guard let invite = invitation, let pet, try invite.petID == pet.id,
      try invite.subject.statement["seq"]?.integer == pet.revision + 1
    else {
      throw IdentityError.invalid("The profile changed. Issue a new invitation.")
    }
    let other = try await WalletNetwork().manager(invite.manager, from: site)
    let signedID = try invite.subject.id
    guard invite.actor == other.actor,
      let response = other.publication.records.first(where: {
        $0.peer == pet.id && $0.direction == "manager"
      }),
      try response.statement["subject"]?["managed_statement_id"]?.string == signedID,
      try response.statement["subject"]?["peer_controller_epoch"]?.integer == pet.epoch,
      try response.statement["subject"]?["roles"] == ["contact", "profile"],
      let inbox = other.profile["inbox_key"]?.string
    else {
      throw IdentityError.invalid("The other wallet has not confirmed this invitation.")
    }
    var next = self
    try next.pet?.select(invite.subject)
    next.managers.append(
      Manager(name: other.name, actor: other.actor, inbox: inbox, statementID: signedID))
    next.invitation = nil
    try next.enqueue(ownerChanged: false, petChanged: true)
    return next
  }

  // Ending an editorial relationship never changes the controller epoch.
  public func removingManager(name: String) throws -> Self {
    guard name != ownerName, let removed = managers.first(where: { $0.name == name }) else {
      throw LabError.denied
    }
    var next = self
    next.managers.removeAll { $0.name == name }
    next.pet?.records.removeAll { $0.direction == "subject" && $0.peer == removed.actor }
    try next.enqueue(ownerChanged: false, petChanged: true)
    return next
  }

  public func leaveManagement(of actor: String) throws -> Self {
    guard invitedFor.contains(actor) else { throw LabError.denied }
    var next = self
    next.owner.records.removeAll { $0.direction == "manager" && $0.peer == actor }
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }
}

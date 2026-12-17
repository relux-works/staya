import Foundation

// Neither file is an active appointment. The two account keys sign intents
// over the whole lab exchange. Only the three controller signatures and the
// actual holder spend authorize a new epoch under SPEC-03 row 7b.
private func intent<T: Encodable>(_ object: T, type: String) throws -> Wire {
  [
    "type": .text(type), "network": .text(LabHash.network), "genesis": .text(LabHash.genesis),
    "body_sha256": .text(try Wire.decode(object).id()),
  ]
}

struct OfferTerms: Codable, Sendable {
  let sender, recipient, recipientActor, locator: String
  let previous, registration: Outpoint
  let revision, epoch: Int
  let tags: [String]
  let nonce: String
}

public struct TransferOffer: Codable, Sendable {
  let terms: OfferTerms
  let signature: Wire
  public var recipient: String { terms.recipient }
  public var sender: String { terms.sender }
  public var petActor: String? { try? Collar(locator: terms.locator).actor }
  public var encoded: Data { get throws { try JSONEncoder().encode(self) } }
  static let type = "staya-lab-handover-offer/1"

  init(terms: OfferTerms, pet: Identity) throws {
    self.terms = terms
    signature = try MLSigner(LabHash.derive(pet.seed, "manifest")).sign(
      intent(terms, type: Self.type))
  }
  public init(data: Data) throws {
    guard data.count <= 65536 else { throw LabError.malformed }
    self = try JSONDecoder().decode(Self.self, from: data)
    guard try signature.field("payload") == intent(terms, type: Self.type),
      terms.tags.count <= 8, terms.epoch > 0, terms.revision > 0,
      terms.revision < (1 << 53) - 1, petActor != nil
    else { throw LabError.signature }
  }

  public func checked(at site: Site) async throws -> Passport {
    let tag = try Collar(locator: terms.locator)
    let current = try await WalletNetwork().passport(tag, site: site)
    let instances = try terms.tags.map {
      Wire.text(LabHash.sha(Array(try Data(canonical: $0, length: 16))).hex)
    }
    guard tag.instance == nil, tag.registration == terms.registration.txid,
      terms.registration.vout == 0,
      current.subject.txid == terms.previous.txid, terms.previous.vout == 0,
      current.revision == terms.revision, current.epoch == terms.epoch,
      current.managers.contains(where: { $0.name == terms.sender }),
      current.publication.records.first(where: { $0.section == Section.rescue })?.body?["instances"]
        == .list(instances),
      let issuer = current.publication.roles["manifest"]?.string,
      try signature.field("payload") == intent(terms, type: Self.type)
    else { throw IdentityError.conflict }
    try MLSigner.verify(signature, expected: issuer)
    return current
  }
}

struct TransferPlan: Codable, Sendable {
  let offerID: String
  let recipientPrior: String
  var destination: String
  let proposal: Publication
  let recipientChange: Change
  let recipientReceipt: Published.Receipt
  let renewals: [String]
}

public struct TransferResponse: Codable, Sendable {
  var plan: TransferPlan
  let signature: Wire
  public var encoded: Data { get throws { try JSONEncoder().encode(self) } }
  public var recipient: String { plan.recipientChange.publication.name }
  public var petName: String { plan.proposal.name }
  static let type = "staya-lab-handover-response/1"

  init(plan: TransferPlan, owner: Identity) throws {
    self.plan = plan
    signature = try MLSigner(LabHash.derive(owner.seed, "manifest")).sign(
      intent(plan, type: Self.type))
  }
  public init(data: Data) throws {
    guard data.count <= 1_048_576 else { throw LabError.malformed }
    self = try JSONDecoder().decode(Self.self, from: data)
    guard try signature.field("payload") == intent(plan, type: Self.type) else {
      throw LabError.signature
    }
  }

  func check(_ offer: TransferOffer, card: Passport, recipient: ManagerProfile) throws {
    let terms = offer.terms
    let proposal = plan.proposal
    let person = plan.recipientChange.publication
    guard try plan.offerID == Wire.decode(offer).id(),
      try signature.field("payload") == intent(plan, type: Self.type),
      let manifest = recipient.publication.roles["manifest"]?.string,
      recipient.actor == terms.recipientActor, person.name == recipient.name,
      recipient.txid == plan.recipientPrior,
      plan.recipientReceipt.name == recipient.name,
      plan.recipientReceipt.registration == recipient.registration,
      person.controller == recipient.publication.controller,
      person.manifest["payload"]?["seq"]?.integer == recipient.revision + 1,
      plan.recipientChange.commit == nil, proposal.detached == nil,
      proposal.name == card.subject.name, proposal.records.count == 2,
      let successor = proposal.controller["payload"]?["controller_policy_sha256"]?.string,
      proposal.manifest["payload"]?["seq"]?.integer == card.revision + 1
    else { throw LabError.signature }
    try MLSigner.verify(signature, expected: manifest)
    try person.check(actor: recipient.actor, epoch: recipient.epoch)
    try ControllerStep(proposal).checkSuccessor(to: ControllerStep(card.publication))
    try MLSigner.verify(proposal.controller, expected: successor)
    try proposal.checkContents(actor: card.actorID, epoch: card.epoch + 1)

    let original = card.publication.records.first { $0.section == Section.rescue }?.body
    guard let body = proposal.records.first(where: { $0.section == Section.rescue })?.body,
      body["handover_program"]?.string == plan.destination,
      body["instances"] == original?["instances"],
      body["card"]?["state"]?.string == card.status,
      body["card"]?["species"]?.string == card.species,
      body["card"]?["display"]?.string == card.display,
      let link = proposal.records.first(where: {
        $0.direction == "subject" && $0.peer == recipient.actor
      }),
      let accepted = person.records.first(where: {
        $0.direction == "manager" && $0.peer == card.actorID
      }),
      try link.statement["subject"]?["peer_controller_epoch"]?.integer == recipient.epoch,
      try accepted.statement["subject"]?["peer_controller_epoch"]?.integer == card.epoch + 1,
      try accepted.statement["subject"]?["managed_statement_id"]?.string == link.id,
      let inbox = recipient.profile["inbox_key"]?.string,
      person.records.first(where: { $0.section == Section.person })?.body == recipient.profile
    else { throw LabError.denied }
    let route = try Manager(
      name: recipient.name, actor: recipient.actor, inbox: inbox, statementID: link.id)
    guard body["routes"] == [route.route] else { throw LabError.denied }
  }
}

// This structure never leaves the recipient's encrypted vault.
struct IncomingTransfer: Codable, Sendable {
  let owner: Identity
  let animal: Identity
  let tags: [String]
  let manager: Manager
  let prior: String
  let response: TransferResponse
}

extension Household {
  public var handoverOffer: TransferOffer? { outgoing }
  public var transferResponse: TransferResponse? { incoming?.response }
  public var transferring: Bool { transferReceipts != nil }
  public var petEpoch: Int? { pet?.epoch }

  public func proposeTransfer(to handle: String, site: Site = .am) async throws -> Self {
    guard !awaitingReceipt, let pet, let point = pet.outpoint, let original = pet.registration
    else {
      throw IdentityError.conflict
    }
    let recipient = try await WalletNetwork().manager(handle, from: site)
    guard recipient.actor != ownerID else { throw LabError.denied }
    let terms = try OfferTerms(
      sender: ownerName, recipient: handle, recipientActor: recipient.actor,
      locator: collar(instance: nil).path, previous: point, registration: original,
      revision: pet.revision, epoch: pet.epoch, tags: tags, nonce: LabHash.random().hex)
    var next = self
    next.outgoing = try TransferOffer(terms: terms, pet: pet)
    return next
  }

  public func acceptTransfer(_ offer: TransferOffer, consent: Bool, site: Site = .am) async throws
    -> Self
  {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, pet == nil, offer.terms.recipientActor == ownerID,
      "id/staya-u-" + offer.recipient == ownerName
    else { throw LabError.denied }
    let card = try await offer.checked(at: site)
    guard let state = RescueState(rawValue: card.status) else { throw LabError.malformed }
    var successor = try Identity(successorTo: card, initial: offer.terms.registration)
    let link = try successor.link(peer: ownerID, epoch: owner.epoch, direction: "subject")
    try successor.select(link)
    var newOwner = owner
    try newOwner.select(
      newOwner.link(
        peer: card.actorID, epoch: successor.epoch, direction: "manager", accepting: link.id))
    let update = try newOwner.issue(nil, renew: renewalCount)
    let manager = try Manager(
      name: ownerName, actor: ownerID, inbox: owner.inboxKey, statementID: link.id)
    let program = try successor.l1(0).program.hex
    var draft = self
    draft.managers = [manager]
    draft.species = card.species
    draft.state = state
    draft.tags = offer.terms.tags
    draft.pet = successor
    try draft.refreshCard(destination: program)
    guard var animal = draft.pet, let first = owner.registration, let prior = owner.outpoint,
      let tip = newOwner.outpoint
    else {
      throw IdentityError.missing
    }
    let proposal = try animal.publication()
    let value = try proposal.nameValue()
    let future = try NameKey.preview(
      name: animal.name, value: value, from: offer.terms.previous, destination: program)
    animal.outpoint = future
    animal.revision += 1
    let rolls = try animal.schedule(after: future, value: value, count: renewalCount)
    let plan = try TransferPlan(
      offerID: Wire.decode(offer).id(), recipientPrior: prior.txid, destination: program,
      proposal: proposal, recipientChange: update,
      recipientReceipt: .init(name: ownerName, registration: first.txid, txid: tip.txid),
      renewals: rolls)
    let response = try TransferResponse(plan: plan, owner: owner)
    var next = self
    next.incoming = IncomingTransfer(
      owner: newOwner, animal: animal, tags: draft.tags,
      manager: manager, prior: offer.terms.previous.txid, response: response)
    return next
  }

  public func approveTransfer(_ response: TransferResponse, consent: Bool, site: Site = .am)
    async throws -> Self
  {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, let offer = outgoing, let pet, let old = pet.outpoint,
      old == offer.terms.previous, offer.terms.sender == ownerName, pet.id == offer.petActor
    else { throw IdentityError.conflict }
    let card = try await offer.checked(at: site)
    let recipient = try await WalletNetwork().manager(offer.recipient, from: site)
    try response.check(offer, card: card, recipient: recipient)
    var signed = response.plan.proposal
    let accept = signed.controller
    let payload = try accept.field("payload")
    let cold = try MLSigner(LabHash.derive(pet.recovery, "recovery")).sign(payload)
    signed.controller = try MLSigner(LabHash.derive(pet.seed, "control")).sign(payload)
    signed.detached = try [
      "recovery_consent": cold.detachedSignature(),
      "successor_acceptance": accept.detachedSignature(),
    ]
    try signed.check(
      actor: pet.id, epoch: pet.epoch + 1,
      ancestry: (card.ancestry ?? []) + [ControllerStep(card.publication)])
    let spend = try pet.l1(pet.keyIndex).update(
      name: pet.name, value: signed.nameValue(),
      from: old, destination: response.plan.destination)
    let change = Change(
      publication: signed, commit: nil, transaction: spend.raw, renewals: response.plan.renewals)
    var next = self
    next.owner.records.removeAll { $0.peer == pet.id && $0.direction == "manager" }
    let release = try next.owner.issue(nil, renew: renewalCount)
    guard let first = owner.registration, let tx = next.owner.outpoint else {
      throw IdentityError.missing
    }
    next.transferReceipts = [
      response.plan.recipientReceipt,
      .init(name: pet.name, registration: offer.terms.registration.txid, txid: spend.outpoint.txid),
      .init(name: ownerName, registration: first.txid, txid: tx.txid),
    ]
    next.pending = try Batch(
      operation: LabHash.random().hex, changes: [response.plan.recipientChange, change, release])
    return next
  }

  public func completeTransfer(site: Site = .am) async throws -> Self {
    guard let pending = incoming, let origin = pending.animal.registration else {
      throw IdentityError.conflict
    }
    let tag = try Collar(
      registration: origin.txid, index: origin.vout, actor: pending.animal.id, instance: nil)
    let passport = try await WalletNetwork().passport(tag, site: site)
    if passport.subject.txid == pending.prior { throw IdentityError.invalid("HANDOVER_PENDING") }
    let proposal = pending.response.plan.proposal
    guard passport.publication.manifest == proposal.manifest,
      passport.publication.controller["payload"] == proposal.controller["payload"],
      passport.publication.detached?["successor_acceptance"]
        == (try proposal.controller.detachedSignature()),
      passport.managers.map(\.actor) == [ownerID],
      passport.managers.first?.publication.manifest
        == pending.response.plan.recipientChange.publication.manifest,
      let status = RescueState(rawValue: passport.status)
    else { throw IdentityError.conflict }
    var next = self
    next.owner = pending.owner
    next.pet = pending.animal
    next.pet?.controller = passport.publication.controller
    next.pet?.detached = passport.publication.detached
    next.tags = pending.tags
    next.managers = [pending.manager]
    next.species = passport.species
    next.state = status
    next.incoming = nil
    let live = try await WalletNetwork().leases(for: next, from: site)
    guard live[pending.animal.name]?.txid == passport.subject.txid else {
      throw IdentityError.conflict
    }
    return try next.applying(live)
  }

  // A different confirmed outpoint at the old epoch proves this exact
  // handover spend is stale. Never discard keys for a live or pending transfer.
  public func releaseStaleResponse(site: Site = .am) async throws -> Self {
    guard let pending = incoming, let initial = pending.animal.registration else {
      throw IdentityError.conflict
    }
    let tag = try Collar(
      registration: initial.txid, index: initial.vout, actor: pending.animal.id, instance: nil)
    let current = try await WalletNetwork().passport(tag, site: site)
    var next = self
    next.incoming = nil
    let live = try await next.applying(WalletNetwork().leases(for: next, from: site))
    guard
      current.subject.txid != pending.prior
        || live.owner.outpoint?.txid != pending.response.plan.recipientPrior,
      current.epoch == pending.animal.epoch - 1,
      try current.publication.controller.field("payload").id()
        == pending.animal.controller["payload"]?["prev_ctrl_id"]?.string
    else { throw LabError.denied }
    return live
  }
}

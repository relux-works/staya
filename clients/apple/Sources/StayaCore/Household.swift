import Foundation

public enum RescueState: String, Codable, CaseIterable, Sendable {
  case normal, lost, returned
}

struct FundingRequest: Codable, Sendable {
  struct Recipient: Codable, Sendable {
    let name: String
    let actor: String
    let pubkey: String
  }
  var operation: String
  var expires_at: Int
  let network: String
  let genesis: String
  let budget: Int
  let recipients: [Recipient]
  var seal_keys: [String]?
  var holder: HolderPayment?
}

struct FundingReply: Decodable, Sendable {
  let operation: String
  let network: String
  let genesis: String
  let funding: [String: Outpoint]
  var seals: [Outpoint]?
}

struct Change: Codable, Sendable {
  let publication: Publication
  let commit: String?
  let transaction: String
  let renewals: [String]
}

struct Batch: Codable, Sendable {
  let operation: String
  let changes: [Change]
}

struct Published: Codable, Sendable {
  struct Receipt: Codable, Equatable, Sendable {
    let name: String
    let registration: String
    let txid: String
  }
  let operation: String
  let names: [Receipt]
  let mirrored: Bool
}

struct Manager: Codable, Sendable {
  let name: String
  let actor: String
  let inbox: String
  let statementID: String

  var route: Wire {
    [
      "name": .text(name), "actor_id": .text(actor), "inbox_key": .text(inbox),
      "subject_statement_id": .text(statementID),
    ]
  }
}

extension Identity {
  mutating func issue(_ funding: Outpoint?, renew: Int) throws -> Change {
    let signed = try publication()
    let value = try signed.nameValue()
    let current = try l1(keyIndex)
    let commitment: NameSpend?
    let next: NameSpend
    if let funding {
      guard outpoint == nil, revision == 0 else { throw IdentityError.conflict }
      let salt = try LabHash.random(20)
      let reservation = try current.commit(name: name, salt: salt, funding: funding)
      commitment = reservation
      next = try current.reveal(name: name, salt: salt, value: value, commit: reservation.outpoint)
      registration = next.outpoint
    } else {
      guard let outpoint else { throw IdentityError.missing }
      commitment = nil
      next = try current.update(name: name, value: value, from: outpoint, to: l1(keyIndex + 1))
      keyIndex += 1
    }
    revision += 1
    outpoint = next.outpoint
    let raw = try schedule(after: next.outpoint, value: value, count: renew)
    return Change(
      publication: signed, commit: commitment?.raw, transaction: next.raw, renewals: raw)
  }

  mutating func schedule(after start: Outpoint, value: Wire, count: Int) throws -> [String] {
    guard (0...8).contains(count) else { throw IdentityError.corruptWallet }
    scheduled = []
    var raw = [String]()
    var prior = start
    for step in 0..<count {
      guard prior.value >= 1_000_000 + NameKey.fee else { break }
      let roll = try l1(keyIndex + step).update(
        name: name, value: value, from: prior, to: l1(keyIndex + step + 1))
      prior = roll.outpoint
      scheduled.append(prior)
      raw.append(roll.raw)
    }
    return raw
  }

  mutating func observe(_ txid: String?) throws {
    guard let txid, let tip = outpoint else { throw IdentityError.missing }
    if tip.txid == txid { return }
    guard let i = scheduled.firstIndex(where: { $0.txid == txid }) else {
      throw IdentityError.conflict
    }
    keyIndex += i + 1
    outpoint = scheduled[i]
    scheduled.removeFirst(i + 1)
  }
}

// All key-bearing fields remain inside the unlock session and its encrypted archive.
// Only FundingRequest and Batch are ever posted to a sponsor or operator.
public struct Household: Codable, Sendable {
  var owner: Identity
  var pet: Identity?
  var species: String
  var state: RescueState = .normal
  var managers: [Manager] = []
  var tags: [String] = []
  var funding: FundingRequest?
  var pending: Batch?
  var lastReceipt: Published?
  var invitation: ManagerInvite?
  var outgoing: TransferOffer?
  var incoming: IncomingTransfer?
  var transferReceipts: [Published.Receipt]?
  public internal(set) var queuedPost: Note?
  var reading: ReaderState?
  var roster: CircleRoster?
  var closingSeal: SealSpend?
  var affiliations: [String: JoinedCircle]?
  var acceptedEntries: Set<String>?
  let renewalCount: Int
  public var ownerName: String { owner.name }
  public var ownerDisplay: String { owner.display }
  public var ownerID: String { owner.id }
  public var petDisplay: String? { pet?.display }
  public var petName: String? { pet?.name }
  public var petID: String? { pet?.id }
  public var awaitingReceipt: Bool {
    funding != nil || pending != nil || incoming != nil || closingSeal != nil
  }
  public var replicated: Bool { lastReceipt?.mirrored == true }
  public var petState: RescueState { state }
  public var tagIDs: [String] { tags }
  public var currentInvite: ManagerInvite? { invitation }
  public var invitedFor: [String] {
    owner.records.filter { $0.direction == "manager" && $0.peer != petID }.compactMap(\.peer)
  }
  public var managerNames: [String] { managers.map(\.name) }
  public var petRevision: Int { pet?.revision ?? 0 }
  public var ownerRolls: Int { owner.scheduled.count }
  public var petRolls: Int { pet?.scheduled.count ?? 0 }
  public var expiresAt: Int? { funding?.holder == nil ? funding?.expires_at : nil }
  public var automaticRenewal: Bool { renewalCount > 0 }
  public var pendingTransaction: Bool {
    pending != nil || closingSeal != nil || funding?.holder?.split != nil
  }
  public var currentTags: [String] { awaitingReceipt ? [] : tags }
  public var canCancelPetApplication: Bool {
    funding != nil && funding?.holder == nil && pending == nil && owner.registration != nil
      && pet != nil
      && pet?.registration == nil
  }

  // This only rolls back unpublished local records. A returned sponsor
  // output may already exist, but no name spend has been signed at this point.
  public func cancelPetApplication() throws -> Self {
    guard canCancelPetApplication, let pet else { throw IdentityError.conflict }
    var next = self
    next.owner.records.removeAll { $0.direction == "manager" && $0.peer == pet.id }
    next.pet = nil
    next.managers = []
    next.tags = []
    next.state = .normal
    next.funding = nil
    return next
  }

  public func startingPet(handle: String, display: String, species: String, publish: Bool) throws
    -> Household
  {
    guard publish else { throw IdentityError.noConsent }
    guard !isOrganization, pet == nil, !awaitingReceipt, owner.registration != nil else {
      throw IdentityError.conflict
    }
    guard !species.trimmingCharacters(in: .whitespaces).isEmpty, species.unicodeScalars.count <= 48
    else {
      throw IdentityError.invalid("Enter a species.")
    }
    var next = self
    next.species = species.precomposedStringWithCanonicalMapping
    var animal = try Identity(handle: handle, display: display, pet: true)
    guard animal.name != owner.name else { throw IdentityError.conflict }
    let link = try animal.link(peer: owner.id, epoch: owner.epoch, direction: "subject")
    try animal.select(link)
    try next.owner.select(
      owner.link(peer: animal.id, epoch: animal.epoch, direction: "manager", accepting: link.id))
    next.managers = [
      Manager(
        name: owner.name, actor: owner.id, inbox: try owner.inboxKey, statementID: try link.id)
    ]
    next.tags = [Data(try LabHash.random(16)).url64]
    next.pet = animal
    try next.refreshCard()
    let recipient = try FundingRequest.Recipient(
      name: animal.name, actor: animal.id, pubkey: animal.l1(0).pub.hex)
    next.funding = FundingRequest(
      operation: try LabHash.random().hex, expires_at: Int(Date().timeIntervalSince1970) + 900,
      network: LabHash.network, genesis: LabHash.genesis, budget: NameKey.budget,
      recipients: [recipient])
    return next
  }

  public init(
    handle: String, display: String, petHandle: String? = nil, petDisplay: String = "",
    species: String = "dog",
    publish: Bool, authorizeRenewals: Bool = false, organization: Bool = false
  ) throws {
    guard publish else { throw IdentityError.noConsent }
    renewalCount = authorizeRenewals ? 8 : 0
    guard !organization || petHandle == nil else { throw LabError.denied }
    owner = try Identity(handle: handle, display: display, pet: false, organization: organization)
    if organization {
      let initial = try CircleRoster()
      roster = initial
      try owner.organizationCard()
      try owner.setRoster(initial)
    } else {
      try owner.personCard()
    }
    self.species = species.precomposedStringWithCanonicalMapping
    if let petHandle {
      guard !species.trimmingCharacters(in: .whitespaces).isEmpty,
        species.unicodeScalars.count <= 48
      else {
        throw IdentityError.invalid("Enter a species.")
      }
      var animal = try Identity(handle: petHandle, display: petDisplay, pet: true)
      guard animal.name != owner.name else { throw IdentityError.conflict }
      let link = try animal.link(peer: owner.id, epoch: owner.epoch, direction: "subject")
      try animal.select(link)
      try owner.select(
        owner.link(peer: animal.id, epoch: animal.epoch, direction: "manager", accepting: link.id))
      managers = [
        Manager(
          name: owner.name, actor: owner.id, inbox: try owner.inboxKey, statementID: try link.id)
      ]
      tags = [Data(try LabHash.random(16)).url64]
      pet = animal
      try refreshCard()
    }
    let targets = try ([owner] + [pet].compactMap { $0 }).map { person in
      FundingRequest.Recipient(
        name: person.name, actor: person.id, pubkey: try person.l1(0).pub.hex)
    }
    funding = FundingRequest(
      operation: try LabHash.random().hex, expires_at: Int(Date().timeIntervalSince1970) + 900,
      network: LabHash.network, genesis: LabHash.genesis, budget: NameKey.budget,
      recipients: targets)
    if organization {
      let sealKeys = try (0..<CircleRoster.capacity).map { try owner.sealKey($0).pub.hex }
      funding?.seal_keys = sealKeys
    }
  }

  mutating func refreshCard(destination: String? = nil) throws {
    guard var animal = pet, !managers.isEmpty else { throw IdentityError.missing }
    let contacts: Wire = .list(managers.map(\.route))
    let tagHashes = try tags.map { tag in
      Wire.text(LabHash.sha(Array(try Data(canonical: tag, length: 16))).hex)
    }
    let card: Wire = [
      "pet_actor": .text(animal.id), "epoch": .number(animal.epoch),
      "sequence": .number(animal.revision + 1),
      "display": .text(animal.display), "species": .text(species), "state": .text(state.rawValue),
      "manager_refs": .list(managers.map { .text($0.statementID) }),
      "contact_ref": .text(try contacts.id()),
    ]
    var body: Wire = [
      "type": "staya-lab-rescue/1", "card": card, "routes": contacts,
      "instances": .list(tagHashes),
    ]
    if let destination { body = try body.adding(["handover_program": .text(destination)]) }
    try animal.profile(section: Section.rescue, body: body)
    pet = animal
  }

  mutating func funded(_ reply: FundingReply) throws {
    guard let request = funding, request.operation == reply.operation,
      reply.network == LabHash.network,
      reply.genesis == LabHash.genesis,
      Set(reply.funding.keys) == Set(request.recipients.map(\.name))
    else { throw LabError.wrongSource }
    if let choice = request.holder {
      guard let split = choice.split else { throw IdentityError.invalid("DEPOSIT_REQUIRED") }
      for (index, item) in request.recipients.enumerated() {
        guard let coin = reply.funding[item.name], coin.txid == split.txid,
          coin.vout == UInt32(index),
          coin.value == NameKey.budget
        else { throw LabError.wrongSource }
      }
      for (index, coin) in (reply.seals ?? []).enumerated() {
        guard coin.txid == split.txid, coin.vout == UInt32(index + request.recipients.count) else {
          throw LabError.wrongSource
        }
      }
    }
    var updated = self
    if isOrganization {
      guard let seals = reply.seals, let funding = reply.funding[owner.name],
        seals.count == CircleRoster.capacity,
        Set(seals.map(\.vout) + [funding.vout]).count == CircleRoster.capacity + 1
      else { throw LabError.wrongSource }
      for (i, item) in seals.enumerated() {
        guard item.value == CircleRoster.amount, item.txid == funding.txid,
          try item.program == owner.sealKey(i).program.hex
        else { throw LabError.wrongSource }
      }
      updated.roster?.seals = seals
    } else if reply.seals != nil {
      throw LabError.wrongSource
    }
    var changes = [try updated.owner.issue(reply.funding[owner.name], renew: renewalCount)]
    if let pet {
      changes.append(try updated.pet!.issue(reply.funding[pet.name], renew: renewalCount))
    }
    updated.pending = Batch(operation: reply.operation, changes: changes)
    updated.funding = nil
    self = updated
  }

  mutating func enqueue(ownerChanged: Bool, petChanged: Bool) throws {
    guard !awaitingReceipt, queuedPost == nil, ownerChanged || petChanged else {
      throw IdentityError.conflict
    }
    var updated = self
    var changes = [Change]()
    if ownerChanged { changes.append(try updated.owner.issue(nil, renew: renewalCount)) }
    if petChanged {
      updated.outgoing = nil
      try updated.refreshCard()
      guard updated.pet != nil else { throw IdentityError.missing }
      changes.append(try updated.pet!.issue(nil, renew: renewalCount))
    }
    updated.pending = Batch(operation: try LabHash.random().hex, changes: changes)
    self = updated
  }

  mutating func confirmed(_ reply: Published) throws {
    guard let pending, pending.operation == reply.operation,
      pending.changes.count == reply.names.count
    else { throw LabError.wrongSource }
    if let transferReceipts {
      guard transferReceipts == reply.names else { throw LabError.wrongSource }
      pet = nil
      managers = []
      tags = []
      invitation = nil
      outgoing = nil
      self.transferReceipts = nil
      state = .normal
      self.pending = nil
      lastReceipt = reply
      return
    }
    for (request, receipt) in zip(pending.changes, reply.names) {
      let subject = receipt.name == owner.name ? owner : pet
      guard request.publication.name == receipt.name, subject?.name == receipt.name,
        subject?.registration?.txid == receipt.registration,
        subject?.outpoint?.txid == receipt.txid
      else { throw LabError.wrongSource }
    }
    self.pending = nil
    lastReceipt = reply
  }

  public func changingStatus(_ status: RescueState) throws -> Household {
    guard status != state else { return self }
    var new = self
    new.state = status
    try new.enqueue(ownerChanged: false, petChanged: true)
    return new
  }

  public func renew() throws -> Household {
    var next = self
    try next.enqueue(ownerChanged: true, petChanged: pet != nil)
    return next
  }

  public func addTag() throws -> Household {
    guard tags.count < 8 else { throw IdentityError.invalid("Eight tags are already active.") }
    var next = self
    next.tags.append(Data(try LabHash.random(16)).url64)
    try next.enqueue(ownerChanged: false, petChanged: true)
    return next
  }

  public func retireTag(_ id: String) throws -> Household {
    guard tags.contains(id) else { throw IdentityError.missing }
    var next = self
    next.tags.removeAll { $0 == id }
    try next.enqueue(ownerChanged: false, petChanged: true)
    return next
  }
}

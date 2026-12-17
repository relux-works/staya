import Foundation

public enum PublicRelation: String, CaseIterable, Sendable, Identifiable {
  case memberOf = "member-of"
  case sameController = "same-controller"
  public var id: String { rawValue }
  public var title: String { self == .memberOf ? "Membership" : "Shared control" }
}

public struct LinkObservation: Sendable {
  public enum State: String, Sendable {
    case none, declared, peerOnly, reciprocal, entryLinked
  }
  public let status: State
  public let kind: PublicRelation
  public let peerActor, peerName: String
  public let height: Int
  let peerEpoch: Int
  let account, sourceTx: String
  let validUntil: Int
}

public struct LocalDeclaration: Sendable, Identifiable {
  public let kind: PublicRelation
  public let id, peer: String
}

private struct LinkProof: Decodable, Sendable {
  struct Side: Decodable, Sendable {
    let summary: ObservedSubject
    let publication: Publication
    let statement: String?

    func verified(_ name: String, site: Site, chain: RegtestHeaders, section: String) async throws {
      let who = summary
      guard who.name == name, who.name == publication.name, who.source == site.rawValue,
        who.block == chain.tip, who.height == chain.height, who.reference == walletReference,
        who.epoch == 1,
        let profile = publication.records.first(where: { $0.section == section })?.body,
        profile["name"]?.string == name, profile["actor_id"]?.string == who.actor,
        publication.manifest["payload"]?["seq"]?.integer == who.revision
      else { throw LabError.wrongSource }
      try publication.check(actor: who.actor, epoch: who.epoch)
      let tx = try await WalletNetwork().inclusion(who.txid, site: site)
      try chain.name(
        tx, publicData: publication, txid: who.txid, registration: who.txid == who.registration)
    }

    func selected(_ kind: PublicRelation, toward other: Side) throws -> SignedRecord? {
      let matches = publication.records.filter {
        $0.peer == other.summary.actor
          && $0.envelope["payload"]?["subject"]?["relation"]?.string == kind.rawValue
      }
      guard let item = matches.first else {
        guard statement == nil else { throw LabError.signature }
        return nil
      }
      let p = try item.statement
      let subject = try p.field("subject")
      var exact: Wire = [
        "relation": .text(kind.rawValue), "peer_actor_id": .text(other.summary.actor),
        "peer_controller_epoch": .number(other.summary.epoch),
      ]
      if kind == .memberOf, let entry = subject["member_entry_id"]?.string {
        _ = try parseHex(entry, count: 32)
        exact = try exact.adding(["member_entry_id": .text(entry), "roles": ["member"]])
      }
      guard matches.count == 1, try item.id == statement, p["type"] == "seallink-statement/2",
        p["statement_kind"] == "identity-link", subject == exact, p["seal"] == nil,
        item.body == nil,
        let begin = p["not_before"]?.integer, let end = p["not_after"]?.integer,
        begin <= summary.height, summary.height < end
      else { throw LabError.signature }
      return item
    }
  }
  let observation: ChainObservation
  let person, other: Side
}

extension Household {
  // These are the local wallet's statements only. Never infer a matching
  // counterparty, live eligibility or access from this list.
  public var publicLinks: [LocalDeclaration] {
    owner.records.compactMap { record in
      guard let p = try? record.statement, let subject = p["subject"],
        let raw = subject["relation"]?.string,
        let kind = PublicRelation(rawValue: raw), let actor = record.peer,
        subject["member_entry_id"] == nil, let id = try? record.id
      else { return nil }
      return LocalDeclaration(kind: kind, id: id, peer: actor)
    }
  }

  public func inspectLink(_ kind: PublicRelation, handle: String, via site: Site) async throws
    -> LinkObservation
  {
    let type: ActorName = kind == .memberOf && !isOrganization ? .organization : .person
    guard !awaitingReceipt, !isOrganization || kind == .memberOf,
      let target = type.registered(handle),
      target != ownerName
    else { throw LabError.denied }
    let left = isOrganization ? target : ownerName
    let right = isOrganization ? ownerName : target
    let request = ["person": left, "other": right, "relation": kind.rawValue]
    let pair: LinkProof = try await WalletNetwork().call(
      "links", site: site, body: JSONEncoder().encode(request))
    try pair.observation.check(LabHash.network, LabHash.genesis)
    let chain = try await RegtestHeaders.pair(
      height: pair.observation.height, block: pair.observation.block_hash)
    try await pair.person.verified(left, site: site, chain: chain, section: Section.person)
    try await pair.other.verified(
      right, site: site, chain: chain, section: kind == .memberOf ? Section.circle : Section.person)
    let local = isOrganization ? pair.other.summary : pair.person.summary
    let peer = isOrganization ? pair.person.summary : pair.other.summary
    guard local.actor == ownerID, local.registration == owner.registration?.txid,
      local.epoch == owner.epoch, peer.actor != ownerID
    else { throw LabError.wrongSource }
    let mine = try pair.person.selected(kind, toward: pair.other)
    let status: LinkObservation.State
    if kind == .memberOf {
      guard pair.other.statement == nil else { throw LabError.denied }
      if let mine {
        status = try mine.statement["subject"]?["member_entry_id"] == nil ? .declared : .entryLinked
      } else {
        status = .none
      }
    } else {
      let theirs = try pair.other.selected(kind, toward: pair.person)
      switch (mine, theirs) {
      case (.none, .none): status = .none
      case (.some, .none): status = .declared
      case (.none, .some): status = .peerOnly
      case (.some, .some): status = .reciprocal
      }
    }
    try pair.observation.check(LabHash.network, LabHash.genesis)
    return LinkObservation(
      status: status, kind: kind, peerActor: peer.actor, peerName: peer.name,
      height: chain.height, peerEpoch: peer.epoch, account: local.actor, sourceTx: local.txid,
      validUntil: pair.observation.valid_until)
  }

  public func declaring(_ checked: LinkObservation, consent: Bool) throws -> Self {
    guard consent else { throw IdentityError.noConsent }
    guard !isOrganization, checked.account == ownerID, checked.peerActor != ownerID else {
      throw LabError.denied
    }
    guard !awaitingReceipt, owner.outpoint?.txid == checked.sourceTx,
      checked.status == .none || checked.status == .peerOnly,
      checked.validUntil > Int(Date().timeIntervalSince1970),
      !owner.records.contains(where: {
        $0.peer == checked.peerActor
          && $0.envelope["payload"]?["subject"]?["relation"]?.string == checked.kind.rawValue
      }),
      owner.records.count < 32
    else { throw IdentityError.conflict }
    var next = self
    let fields: Wire = [
      "relation": .text(checked.kind.rawValue), "peer_actor_id": .text(checked.peerActor),
      "peer_controller_epoch": .number(checked.peerEpoch),
    ]
    try next.owner.select(owner.statement(kind: "identity-link", subject: fields))
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }

  public func removingLink(_ claim: LocalDeclaration, consent: Bool) throws -> Self {
    guard consent else { throw IdentityError.noConsent }
    guard !isOrganization, !awaitingReceipt, publicLinks.contains(where: { $0.id == claim.id }),
      let i = owner.records.firstIndex(where: { (try? $0.id) == claim.id })
    else { throw IdentityError.conflict }
    var next = self
    next.owner.records.remove(at: i)
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }
}

import Foundation

public enum DisclosureKind: String, Codable, Sendable, CaseIterable {
  case care = "care-sheet"
  case payee
  var scope: String { self == .care ? Section.care : Section.payee }

  func check(_ fields: [String: String]) throws {
    guard !fields.isEmpty,
      fields.values.allSatisfy({
        !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          && $0.unicodeScalars.count <= 512
      })
    else { throw LabError.denied }
    switch self {
    case .care:
      guard Set(fields.keys).isSubset(of: ["routine", "allergies", "emergency"]) else {
        throw LabError.denied
      }
    case .payee:
      guard Set(fields.keys) == ["beneficiary", "method", "currency", "reference"],
        fields["method"] == "local-demo",
        fields["currency"] == "AMD" || fields["currency"] == "GEL",
        let label = fields["reference"], label.wholeMatch(of: /DEMO-[A-Z0-9-]{1,32}/) != nil
      else { throw LabError.denied }
    }
  }
}

public struct DirectDraft: Sendable {
  public let kind: DisclosureKind
  public let handle: String
  public let purpose: String
  public var fields: [String: String]
  public init(kind: DisclosureKind, handle: String, purpose: String, fields: [String: String]) {
    self.kind = kind
    self.handle = handle
    self.purpose = purpose.precomposedStringWithCanonicalMapping
    self.fields = fields.mapValues(\.precomposedStringWithCanonicalMapping)
  }
}

// Every value that the client displays is part of the committed body. Each
// revision names one intended recipient and one registered inbox key.
public struct Extract: Codable, Sendable {
  let type: String
  let subject, name, registration: String
  let epoch: Int
  let recipient, recipient_name, recipient_registration, key_sha256: String
  let recipient_epoch: Int
  public let section: DisclosureKind
  public let revision: Int
  public let purpose: String
  public var fields: [String: String]
  public var audience: String { recipient_name }
  public var actor: String { subject }
  public var sender: String { name }

  func check() throws {
    guard type == "staya-lab-private-extract/1",
      (1...128).contains(purpose.unicodeScalars.count),
      !purpose.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      recipient_name.wholeMatch(of: /id\/staya-u-[a-z0-9][a-z0-9-]{0,23}/) != nil,
      recipient_epoch > 0, epoch > 0, revision > 0
    else { throw LabError.denied }
    for digest in [subject, registration, recipient, recipient_registration, key_sha256] {
      _ = try parseHex(digest, count: 32)
    }
    try section.check(fields)
    _ = try Wire.decode(self).bytes()
  }

  static func digest(_ key: String) throws -> String {
    LabHash.sha(Array(try Data(canonical: key, length: 65))).hex
  }

  func audienceKey(at site: Site, block: String) async throws -> String {
    let current = try await WalletNetwork().manager(
      String(recipient_name.dropFirst("id/staya-u-".count)), from: site)
    guard current.block == block else { throw IdentityError.unavailable("TIP_CHANGED") }
    guard current.actor == recipient, current.epoch == recipient_epoch,
      current.registration == recipient_registration,
      let inbox = current.profile["inbox_key"]?.string,
      try Self.digest(inbox) == key_sha256
    else { throw IdentityError.conflict }
    return inbox
  }
}

struct PrivateOpening: Codable, Sendable {
  var body: Extract
  var salt: String

  func commitment() throws -> String {
    let canonical = try Wire.decode(body).bytes()
    return LabHash.tag("seallink-clause/1", try parseHex(salt, count: 32) + canonical).hex
  }
}

// This nested object uses the exact Staya draft.2 direct-presentation schema.
// proof_ref identifies the signed statement regardless of subsequent path refresh.
struct Presentation: Codable, Sendable, Equatable {
  let subject: String
  var recipient: String
  let section: DisclosureKind
  let revision: Int
  let purpose, commitment, proof_ref: String

  init(_ opening: PrivateOpening, _ statement: Wire) throws {
    let body = opening.body
    subject = body.subject
    recipient = body.recipient
    section = body.section
    revision = body.revision
    purpose = body.purpose
    commitment = try opening.commitment()
    proof_ref = try statement.id()
  }
}

public enum SectionStatus: String, Sendable {
  case current, superseded, withdrawn, differentController, differentRecipient
}

public struct DirectDocument: Codable, Sendable {
  static let mediaType = "staya-direct-presentation/1"
  static let limit = 2_097_152
  var presentation: Presentation
  var opening: PrivateOpening
  var evidence: SectionEvidence
  public var extract: Extract { opening.body }
  public var fields: [String: String] { extract.fields }
  public var subject: String { extract.actor }
  public var recipient: String { extract.recipient }
  public var revision: Int { extract.revision }
  public var id: String { presentation.proof_ref }

  func verify() throws {
    try evidence.verify(extract.section)
    guard let statement = evidence.statement, let p = statement["payload"],
      evidence.subject.actor == subject, evidence.subject.epoch == extract.epoch,
      evidence.subject.name == extract.name, evidence.subject.registration == extract.registration,
      p["seq"]?.integer == revision, opening.salt != evidence.cert.entry?["salt"]?.string,
      p["body_sha256"]?.string == presentation.commitment,
      try Presentation(opening, statement) == presentation
    else { throw LabError.signature }
    try extract.check()
  }

  // This result is a new observation. Never cache it as an enduring payment
  // instruction. The encrypted snapshot remains readable after withdrawal.
  public func status(site: Site) async throws -> SectionStatus {
    try verify()
    let active = try await WalletNetwork().sectionEvidence(
      extract.section, name: extract.name, site: site)
    guard active.subject.actor == subject, active.subject.epoch == extract.epoch,
      active.subject.registration == extract.registration
    else { return .differentController }
    guard active.subject.revision >= evidence.subject.revision else { throw LabError.stale }
    guard let live = active.statement else { return .withdrawn }
    guard live == evidence.statement else { return .superseded }
    do {
      _ = try await extract.audienceKey(at: site, block: active.subject.block)
    } catch IdentityError.conflict { return .differentRecipient }
    return .current
  }
}

extension Household {
  private func subject(_ kind: DisclosureKind) -> Identity? { kind == .care ? pet : owner }

  public func section(_ kind: DisclosureKind) -> Extract? {
    subject(kind)?.openings?[kind.rawValue]?.body
  }

  public func commitSection(_ draft: DirectDraft, consent: Bool, site: Site = .am) async throws
    -> Self
  {
    guard consent else { throw IdentityError.noConsent }
    guard !isOrganization, !awaitingReceipt, var issuer = subject(draft.kind),
      let first = issuer.registration
    else {
      throw IdentityError.conflict
    }
    try draft.kind.check(draft.fields)
    let audience = try await WalletNetwork().manager(draft.handle, from: site)
    guard let inbox = audience.profile["inbox_key"]?.string, audience.actor != ownerID,
      draft.kind != .payee || draft.fields["beneficiary"] == owner.display
    else { throw LabError.denied }
    let body = try Extract(
      type: "staya-lab-private-extract/1", subject: issuer.id, name: issuer.name,
      registration: first.txid, epoch: issuer.epoch, recipient: audience.actor,
      recipient_name: audience.name,
      recipient_registration: audience.registration, key_sha256: Extract.digest(inbox),
      recipient_epoch: audience.epoch,
      section: draft.kind, revision: issuer.revision + 1, purpose: draft.purpose,
      fields: draft.fields)
    try body.check()
    let opening = try PrivateOpening(body: body, salt: LabHash.random().hex)
    let record = try issuer.statement(
      kind: "profile-section",
      subject: ["section_kind": .text(draft.kind.scope), "visibility": "private"],
      commitment: opening.commitment())
    guard record.salt != opening.salt else { throw LabError.unexpected }
    try issuer.select(record)
    var archive = issuer.openings ?? [:]
    archive[draft.kind.rawValue] = opening
    issuer.openings = archive
    return try publish(issuer, kind: draft.kind)
  }

  private func publish(_ issuer: Identity, kind: DisclosureKind) throws -> Self {
    var result = self
    if kind == .care { result.pet = issuer } else { result.owner = issuer }
    try result.enqueue(ownerChanged: kind == .payee, petChanged: kind == .care)
    return result
  }

  public func withdrawSection(_ kind: DisclosureKind) throws -> Self {
    guard !awaitingReceipt, var issuer = subject(kind), issuer.openings?[kind.rawValue] != nil
    else {
      throw IdentityError.conflict
    }
    issuer.openings?.removeValue(forKey: kind.rawValue)
    issuer.records.removeAll { $0.section == kind.scope }
    return try publish(issuer, kind: kind)
  }

  public func exportSection(_ kind: DisclosureKind, consent: Bool, site: Site = .am) async throws
    -> Data
  {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, let issuer = subject(kind),
      let opening = issuer.openings?[kind.rawValue],
      let local = issuer.records.first(where: { $0.section == kind.scope })
    else { throw IdentityError.conflict }
    let current = try await WalletNetwork().sectionEvidence(kind, name: issuer.name, site: site)
    guard current.statement == local.envelope, current.subject.actor == issuer.id,
      current.subject.epoch == issuer.epoch,
      current.subject.registration == issuer.registration?.txid,
      current.subject.revision >= issuer.revision
    else { throw IdentityError.conflict }
    let document = try DirectDocument(
      presentation: Presentation(opening, local.envelope), opening: opening, evidence: current)
    try document.verify()
    let target = try await opening.body.audienceKey(at: site, block: current.subject.block)
    let sealed = try ReportEnvelope.sealData(
      Data(Wire.decode(document).bytes()), to: target,
      recipient: opening.body.recipient, type: DirectDocument.mediaType)
    guard sealed.utf8.count <= DirectDocument.limit else { throw LabError.malformed }
    return Data(sealed.utf8)
  }

  public func openSection(_ encrypted: Data) throws -> DirectDocument {
    guard encrypted.count <= DirectDocument.limit,
      let compact = String(data: encrypted, encoding: .utf8)
    else { throw LabError.malformed }
    let plain = try ReportEnvelope.openData(
      compact, with: owner, type: DirectDocument.mediaType, limit: DirectDocument.limit)
    let doc = try JSONDecoder().decode(DirectDocument.self, from: plain)
    guard try Data(Wire.decode(doc).bytes()) == plain, doc.recipient == owner.id,
      doc.extract.recipient_epoch == owner.epoch, doc.extract.recipient_name == owner.name,
      doc.extract.recipient_registration == owner.registration?.txid,
      try doc.extract.key_sha256 == Extract.digest(owner.inboxKey)
    else { throw LabError.denied }
    try doc.verify()
    return doc
  }
}

import Foundation

struct RelayInfo: Decodable, Sendable {
  let pubkey, service: String?
  let supported_nips: [Int]
  enum CodingKeys: String, CodingKey {
    case pubkey
    case service = "self"
    case supported_nips
  }
  func check(_ site: Site) throws {
    guard service == site.archiveKey, Set([1, 11, 42]).isSubset(of: supported_nips)
    else { throw LabError.wrongSource }
  }
}

struct WriterClaim: Sendable {
  let name, actor, registration, txid, binding: String
}

extension Note {
  public var taggedActor: String? { (try? writerClaim())?.actor }
  public var authorLabel: String {
    if pubkey == Self.writer { return "Shared test author" }
    guard let claim = try? writerClaim() else { return "Unverified" }
    return claim.name + " · " + String(claim.actor.prefix(12))
  }

  func writerClaim() throws -> WriterClaim? {
    guard pubkey != Self.writer else { return nil }
    let markers = tags.filter { $0.first == "staya-actor" }
    guard markers.count == 1, let values = markers.first, values.count == 8,
      values[1] == "1", values[6] == "1",
      values[2].wholeMatch(of: /id\/staya-u-[a-z0-9][a-z0-9-]{0,23}/) != nil,
      hasTag("staya-audience", "public"), hasTag("staya-scope", Site.ge.scope),
      tags.filter({ $0.first == "staya-request" }).count == 1,
      !tags.contains(where: { $0.first == "staya-pet" })
    else { throw LabError.denied }
    for v in [values[3], values[4], values[5], values[7]] { _ = try parseHex(v, count: 32) }
    for (key, value) in [("staya-mirror", Site.am.scope), ("staya-retain", "archive")] {
      if tags.contains(where: { $0.first == key }) && !hasTag(key, value) { throw LabError.denied }
    }
    return WriterClaim(
      name: values[2], actor: values[3], registration: values[4], txid: values[5],
      binding: values[7])
  }
}

struct PublicationEvidence: Decodable, Sendable {
  struct Packet: Decodable, Sendable {
    let name, registration, txid: String
    let publication: Publication
  }
  let event: Note
  let receipt: Wire
  let witness: Note
  let packet: Packet

  func check(_ expected: Note) throws {
    let type = "staya-lab-publication/1"
    try event.verify()
    try witness.verify()
    guard event == expected, let claim = try event.writerClaim(),
      let height = receipt["height"]?.integer, height > 0, let hash = receipt["block_hash"]?.string,
      packet.name == claim.name, packet.registration == claim.registration,
      packet.txid == claim.txid,
      packet.publication.name == claim.name,
      witness.pubkey == Site.ge.archiveKey, witness.kind == 1, witness.content == type,
      try witness.tags == [["staya-publication", "1", receipt.id()]]
    else { throw LabError.signature }
    _ = try parseHex(hash, count: 32)
    let stamp: Wire = [
      "type": .text(type), "network": .text(LabHash.network), "genesis": .text(LabHash.genesis),
      "publisher": "ge", "scope": .text(Site.ge.scope), "revision": 3,
      "event_id": .text(expected.id),
      "event_sha256": .text(LabHash.sha(Array(try archiveBytes(expected))).hex),
      "height": .number(height), "block_hash": .text(hash),
    ]
    guard receipt == stamp else { throw LabError.signature }
    try packet.publication.check(actor: claim.actor, epoch: 1)
    let matches = try packet.publication.records.filter { try $0.id == claim.binding }
    guard matches.count == 1, let record = matches.first, record.body == nil,
      try record.statement["transport"] == "nostr", try record.statement["purpose"] == "signing",
      try record.statement["type"] == "seallink-transport-binding/2",
      try record.statement["endpoint"]?.string == Site.ge.relay,
      try record.statement["key_alg"] == "bip340",
      try record.statement["key_data"]?.string == expected.pubkey,
      let start = try record.statement["not_before"]?.integer,
      let end = try record.statement["not_after"]?.integer,
      start <= height, height < end
    else { throw LabError.denied }
  }
}

extension Household {
  private var binding: SignedRecord? {
    owner.records.first { $0.envelope["payload"]?["transport"] == "nostr" }
  }
  public var postKey: String? { binding?.envelope["payload"]?["key_data"]?.string }

  // The transport has a distinct secret for each opt-in revision. No signing
  // material is sent in the manifest, public tags, receipt or archive.
  private func writerSeed(_ seq: Int) throws -> [UInt8] {
    try LabHash.derive(owner.seed, "nostr/ge/\(seq)")
  }

  public func setPosting(enabled: Bool, consent: Bool) throws -> Self {
    guard !isOrganization else { throw LabError.denied }
    guard consent else { throw IdentityError.noConsent }
    guard owner.outpoint != nil, !awaitingReceipt, queuedPost == nil, enabled || binding != nil
    else { throw IdentityError.conflict }
    var next = self
    next.owner.records.removeAll { $0.envelope["payload"]?["transport"] == "nostr" }
    if enabled {
      let seq = owner.revision + 1
      let publicKey = try NameKey(writerSeed(seq)).pub.dropFirst().hex
      let record = try owner.roleSign(
        "seallink-transport-binding/2",
        fields: [
          "transport": "nostr", "purpose": "signing", "endpoint": .text(Site.ge.relay),
          "key_alg": "bip340", "key_data": .text(publicKey), "seq": .number(seq),
          "not_before": 0, "not_after": .number((1 << 53) - 1),
        ])
      try next.owner.select(SignedRecord(envelope: record, salt: LabHash.random().hex, body: nil))
    }
    try next.enqueue(ownerChanged: true, petChanged: false)
    return next
  }

  func postSign(kind: Int, tags: [[String]], content: String) throws -> Note {
    guard let record = binding, let seq = try record.statement["seq"]?.integer, let key = postKey,
      try record.statement["endpoint"]?.string == Site.ge.relay,
      kind == 1 || kind == 22242
    else { throw LabError.denied }
    return try Note.signed(
      kind: kind, tags: tags, content: content, now: Int(Date().timeIntervalSince1970),
      seed: writerSeed(seq), identity: key)
  }

  public func queuePost(_ text: String, to site: Site, mirror: Bool, archive: Bool, consent: Bool)
    throws -> Self
  {
    guard consent else { throw IdentityError.noConsent }
    guard !awaitingReceipt, queuedPost == nil, site == .ge, let record = binding,
      let original = owner.registration, let current = owner.outpoint, owner.epoch == 1,
      text.utf8.count <= 4096, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw LabError.denied }
    var tags = try [
      ["staya-scope", "1", site.scope], ["staya-audience", "1", "public"],
      ["staya-request", "1", UUID().uuidString],
      ["staya-actor", "1", ownerName, ownerID, original.txid, current.txid, "1", record.id],
    ]
    if mirror { tags.append(["staya-mirror", "1", Site.am.scope]) }
    if archive { tags.append(["staya-retain", "1", "archive"]) }
    var next = self
    next.queuedPost = try postSign(kind: 1, tags: tags, content: text)
    next.reading?.draft = ""
    return next
  }
}

extension LabClient {
  func negotiate(_ site: Site) async throws {
    struct Capabilities: Decodable, Sendable {
      let network, genesis, version, proof_source: String
      let operations: [String]
    }
    let c: Capabilities = try await get(site, "capabilities")
    guard c.version == "0.1.0-draft.2", c.network == LabHash.network, c.genesis == LabHash.genesis,
      c.proof_source == "fixture+namecoin-regtest", c.operations.contains("bootstrap"),
      c.operations.contains("streams_scope")
    else { throw LabError.wrongSource }
  }

  func relayInfo(_ site: Site) async throws {
    guard let url = URL(string: "http://127.0.0.1:\(site.port+1)/") else {
      throw LabError.malformed
    }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
    request.setValue("application/nostr+json", forHTTPHeaderField: "Accept")
    let (data, reply) = try await LoopbackTransport.http.data(for: request)
    guard let http = reply as? HTTPURLResponse, http.url == url, http.statusCode == 200,
      http.mimeType == "application/nostr+json"
    else { throw LabError.wrongSource }
    try JSONDecoder().decode(RelayInfo.self, from: data).check(site)
  }

  func publicationProof(_ id: String, via site: Site) async throws -> PublicationEvidence? {
    _ = try parseHex(id, count: 32)
    do {
      let evidence: PublicationEvidence = try await WalletNetwork().call(
        "admissions/" + id, site: site)
      guard id == evidence.event.id else { throw LabError.signature }
      return evidence
    } catch IdentityError.invalid("PROOF_UNAVAILABLE") { return nil }
  }

  func requirePublication(_ note: Note, via site: Site, chain: RegtestHeaders? = nil) async throws {
    if note.pubkey != Note.writer {
      guard let proof = try await publicationProof(note.id, via: site) else {
        throw IdentityError.missing
      }
      try proof.check(note)
      if let chain {
        let tx = try await WalletNetwork().inclusion(proof.packet.txid, site: site)
        guard let height = proof.receipt["height"]?.integer, tx.height <= height,
          try chain.block(height) == proof.receipt["block_hash"]?.string
        else { throw LightError.tip }
        try chain.name(
          tx, publicData: proof.packet.publication, txid: proof.packet.txid,
          registration: proof.packet.txid == proof.packet.registration)
      }
    }
  }

  func submitPersonal(_ note: Note, wallet: Household) async throws {
    guard !wallet.awaitingReceipt, let claim = try note.writerClaim(),
      wallet.ownerID == claim.actor,
      wallet.postKey == note.pubkey, wallet.ownerName == claim.name,
      wallet.owner.registration?.txid == claim.registration,
      wallet.owner.outpoint?.txid == claim.txid
    else { throw LabError.denied }
    try Item(event: note, origin_scope: Site.ge.scope).validate(for: .ge)
    try await negotiate(.ge)
    let book: Directory = try await get(.ge, "bootstrap")
    try book.observation.check(book.network, book.genesis)
    guard book.entries.count == 1, let assignment = book.entries.first?.assignment,
      assignment.scope == Site.ge.scope, assignment.operator == Site.ge.identity,
      assignment.community == Site.ge.community,
      assignment.revision == Site.ge.assignmentRevision,
      assignment.relay == "wss://ge.example/relay", assignment.posting == "registered",
      assignment.policy_sha256 == Site.ge.policyDigest
    else { throw LabError.wrongSource }
    try await sendNote(note, to: .ge, proof: wallet)
    try await requirePublication(note, via: .ge)
  }
}

extension WalletNetwork {
  // Explicitly forget only the pending local intent after reconciliation.
  // An accepted event is public and cannot be retracted by this action.
  public func clearPost(_ home: Household, vault: WalletFile, file: URL) async throws -> Household {
    guard let note = home.queuedPost else { throw IdentityError.conflict }
    if let accepted = try await LabClient().publicationProof(note.id, via: .ge) {
      try accepted.check(note)
    }
    var next = home
    next.queuedPost = nil
    try vault.save(next, to: file)
    return next
  }

  // Persist before the socket opens. For a dropped reply, require the exact
  // original signed event or a definitive absence before retransmission.
  public func flushPost(_ home: Household, vault: WalletFile, file: URL) async throws -> Household {
    guard let note = home.queuedPost, !home.awaitingReceipt else { throw IdentityError.conflict }
    try vault.save(home, to: file)
    let feed = LabClient()
    guard let intent = try note.writerClaim(), intent.actor == home.ownerID,
      intent.name == home.ownerName, intent.registration == home.owner.registration?.txid,
      note.pubkey == home.postKey
    else { throw LabError.denied }
    if let accepted = try await feed.publicationProof(note.id, via: .ge) {
      try accepted.check(note)
    } else {
      try await feed.submitPersonal(note, wallet: home)
    }
    var next = home
    next.queuedPost = nil
    try vault.save(next, to: file)
    return next
  }
}

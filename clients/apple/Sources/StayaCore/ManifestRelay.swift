import Foundation

extension Identity {
  func discoverySeed(_ seq: Int) throws -> [UInt8] {
    try LabHash.derive(seed, "seallink-manifest/nostr/\(seq)")
  }

  func discoveryAuthor(_ seq: Int) throws -> String {
    try NameKey(discoverySeed(seq)).pub.dropFirst().hex
  }
}

extension Household {
  public var manifestRevision: Int { owner.revision }
  public var discoversManifest: Bool { owner.discover == true }
  public func setDiscovery(enabled: Bool, consent: Bool) throws -> Self {
    guard consent else { throw IdentityError.noConsent }
    guard !isOrganization, !awaitingReceipt, queuedPost == nil, owner.registration != nil,
      enabled != discoversManifest
    else { throw IdentityError.conflict }
    var copy = self
    copy.owner.discover = enabled ? true : nil
    try copy.enqueue(ownerChanged: true, petChanged: false)
    return copy
  }

  func discoverySignature(kind: Int, tags: [[String]], content: String, at time: Int) throws -> Note
  {
    guard discoversManifest, !awaitingReceipt, !isOrganization, kind == 22242 || kind == 30079
    else {
      throw LabError.denied
    }
    return try Note.signed(
      kind: kind, tags: tags, content: content, now: time,
      seed: owner.discoverySeed(owner.revision), identity: owner.discoveryAuthor(owner.revision))
  }

  func manifestEvent(_ publication: Publication) throws -> Note {
    guard publication.name == ownerName,
      try publication.nostr == owner.discoveryAuthor(owner.revision),
      publication.manifest["payload"]?["seq"]?.integer == owner.revision
    else { throw LabError.stale }
    try publication.check(actor: ownerID, epoch: owner.epoch)
    return try discoverySignature(
      kind: 30079, tags: [["d", "seallink-manifest"], ["staya-name", "1", ownerName]],
      content: String(decoding: publication.manifest.bytes(), as: UTF8.self),
      at: Int(Date().timeIntervalSince1970))
  }
}

public struct RetrievedManifest: Sendable {
  public let address, actor, author, transaction: String
  public let revision, height: Int
  public let bytes: Data
}

// The lookup returns no manifest bytes. Verify the Namecoin output before
// trusting any key for discovery. A Nostr key is never a SealLink issuer.
struct ManifestSelection: Decodable, Sendable {
  let subject: ObservedSubject
  let value: Wire
  let proof: ControllerStep
  let observation: ChainObservation

  func checked(_ site: Site, name: String) async throws -> String {
    try observation.check(LabHash.network, LabHash.genesis)
    guard subject.source == site.rawValue, subject.reference == walletReference,
      subject.name == name,
      subject.epoch == 1, subject.height == observation.height,
      subject.block == observation.block_hash,
      let author = value["nostr"]?.string, let address = value["m"]?["h"]?.string
    else { throw LabError.wrongSource }
    _ = try parseHex(author, count: 32)
    _ = try parseHex(address, count: 32)
    try proof.genesis(actor: subject.actor)
    let expected: Wire = [
      "link": ["v": 2, "c": "r", "ctrl": .text(try proof.payload.id())],
      "m": ["h": .text(address), "s": .number(subject.revision)],
      "nostr": .text(author),
    ]
    guard expected == value else { throw LabError.signature }
    let chain = try await RegtestHeaders.pair(height: subject.height, block: subject.block)
    let path = try await WalletNetwork().inclusion(subject.txid, site: site)
    let tx = try chain.transaction(path, txid: subject.txid)
    try tx.checkName(name, value: value.bytes(), registration: subject.registration == subject.txid)
    return author
  }

  func accept(_ event: Note, author: String) throws -> RetrievedManifest {
    try event.verify()
    guard event.kind == 30079, event.pubkey == author,
      event.tags == [["d", "seallink-manifest"], ["staya-name", "1", subject.name]],
      event.content.utf8.count <= 65536
    else { throw LabError.denied }
    let bytes = Data(event.content.utf8)
    let source = try JSONDecoder().decode(Wire.self, from: bytes)
    let address = try source.id()
    guard try source.bytes() == Array(bytes), value["m"]?["h"]?.string == address,
      let role = proof.roles["manifest"]?.string,
      let root = source["payload"]?["sets"]?["certs"]?["root_sha256"]?.string
    else { throw LabError.signature }
    _ = try parseHex(root, count: 32)
    let seq = Wire.number(subject.revision)
    let expected: Wire = [
      "type": "seallink-manifest/2", "network": .text(LabHash.network),
      "genesis": .text(LabHash.genesis),
      "actor_id": .text(subject.actor), "controller_epoch": .number(subject.epoch),
      "seq": seq, "role_policy_sha256": .text(role),
      "sets": ["certs": ["root_sha256": .text(root), "seq": seq]],
    ]
    guard subject.revision > 0, source["payload"] == expected else { throw LabError.signature }
    try MLSigner.verify(source, expected: role)
    return RetrievedManifest(
      address: address, actor: subject.actor, author: author,
      transaction: subject.txid, revision: subject.revision, height: subject.height, bytes: bytes)
  }
}

extension LabClient {
  public func publishManifest(_ wallet: Household, to site: Site) async throws {
    guard wallet.discoversManifest else { throw LabError.denied }
    let handle = try ActorName.person.requireHandle(wallet.ownerName)
    let state = try await WalletNetwork().manager(handle, from: site)
    guard state.actor == wallet.ownerID, state.txid == wallet.owner.outpoint?.txid else {
      throw LabError.stale
    }
    try await sendNote(wallet.manifestEvent(state.publication), to: site, proof: wallet)
  }

  public func readManifest(_ name: String, via site: Site) async throws -> RetrievedManifest {
    guard ActorName.person.handle(name) != nil else { throw LabError.denied }
    let path = "discovery/" + name
    let start: ManifestSelection = try await WalletNetwork().call(path, site: site)
    let author = try await start.checked(site, name: name)
    let note = try await manifestCandidate(author: author, via: site)
    let result = try start.accept(note, author: author)
    let end: ManifestSelection = try await WalletNetwork().call(path, site: site)
    guard end.subject.txid == start.subject.txid, end.subject.block == start.subject.block,
      end.subject.actor == start.subject.actor, end.value == start.value
    else { throw LabError.stale }
    return result
  }

  func manifestCandidate(author: String, via site: Site) async throws -> Note {
    _ = try parseHex(author, count: 32)
    try await relayInfo(site)
    let session = LoopbackTransport.session(timeout: 8)
    let ws = session.webSocketTask(with: URL(string: site.relay)!)
    ws.maximumMessageSize = 131072
    ws.resume()
    let deadline = Task {
      try await Task.sleep(for: .seconds(12))
      ws.cancel(with: .goingAway, reason: nil)
    }
    defer {
      deadline.cancel()
      ws.cancel(with: .normalClosure, reason: nil)
      session.invalidateAndCancel()
    }
    let challenge = try await receive(ws)
    guard challenge.count == 2, challenge.first as? String == "AUTH" else {
      throw LabError.wrongSource
    }
    let filter: [String: Any] = [
      "kinds": [30079], "#d": ["seallink-manifest"], "authors": [author], "limit": 1,
    ]
    let query = try JSONSerialization.data(withJSONObject: ["REQ", "manifest", filter] as [Any])
    try await ws.send(.string(String(decoding: query, as: UTF8.self)))
    let result = try await receive(ws)
    guard result.count >= 2, result[1] as? String == "manifest" else { throw LabError.wrongSource }
    if result[0] as? String == "EOSE" { throw IdentityError.missing }
    guard result.count == 3, result[0] as? String == "EVENT" else { throw LabError.malformed }
    let data = try JSONSerialization.data(withJSONObject: result[2], options: [.fragmentsAllowed])
    return try JSONDecoder().decode(Note.self, from: data)
  }
}

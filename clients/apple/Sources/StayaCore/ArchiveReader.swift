import Foundation

public enum ArchiveError: Error, Equatable, Sendable, LocalizedError {
  case noHead
  case gaps([Int])
  case invalid(Int)
  case changed
  public var errorDescription: String? {
    switch self {
    case .noHead: return "No signed archive head is available here."
    case .gaps(let seq): return "Missing segments • " + seq.map(String.init).joined(separator: ", ")
    case .invalid(let seq): return "Segment \(seq) conflicts with the selected archive."
    case .changed: return "The archive head or block changed. Check the same origin again."
    }
  }
}

extension Site {
  // These are the two public fixture identities and assignment digests.
  var archiveKey: String {
    self == .ge
      ? "b507021d56b9f4c5a4036b30542e4ac15ef9ad27381ab2acf66ef774af86c60d"
      : "5da905e9c8927d1dab9ef1cf7baaca40b379f49dc2b6fbab3f03088bfcb2512d"
  }
  var assignmentPin: String {
    self == .ge
      ? "259e31731973529810549631d29fe5b20ca3a29e8b7695a6598ac09cf333c315"
      : "5586bc598b20edebde65e05a1755ca12952665d408d3d01699850786b2a68d58"
  }
}

// Fixed ASCII keys and integers. Preserve escapes for newlines in Nostr notes.
func archiveBytes<T: Encodable>(_ value: T) throws -> Data {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return try encoder.encode(value)
}

private func digest(_ data: Data) -> String { LabHash.sha(Array(data)).hex }

private func bytesOfIDs(_ ids: [String]) throws -> [[UInt8]] {
  try ids.sorted().map { try parseHex($0, count: 32) }
}

// Recursive power-of-two split, independent of the publisher's bottom-up tree.
func archiveRoot(_ ids: [String]) throws -> String {
  guard !ids.isEmpty, Set(ids).count == ids.count else { throw LabError.malformed }
  func tree(_ values: ArraySlice<[UInt8]>) -> [UInt8] {
    if values.count == 1 { return LabHash.sha([0] + values[values.startIndex]) }
    var n = 1
    while n * 2 < values.count { n *= 2 }
    return LabHash.sha([1] + tree(values.prefix(n)) + tree(values.dropFirst(n)))
  }
  return tree(try bytesOfIDs(ids)[...]).hex
}

struct ArchiveObject: Codable, Sendable, Equatable {
  let path, sha256: String
  let bytes: Int
}

struct ArchiveReceipt: Codable, Sendable, Equatable {
  let network, genesis, root, txid, block_hash: String
  let height, position: Int
}

struct ArchiveEntry: Codable, Sendable, Equatable {
  let seq: Int
  let root, announcement_id: String
  let receipt: ArchiveReceipt
  let locators: [String: ArchiveObject]

  func verify(_ pack: ArchivePack, origin: Site, previous: String?) throws {
    let desc = pack.descriptor
    let notice = pack.announcement
    guard !pack.events.isEmpty, pack.events.count <= 4096, desc.event_count == pack.events.count,
      desc.type == "staya-public-archive/1", desc.network == LabHash.network,
      desc.genesis == LabHash.genesis,
      desc.scope == origin.scope, desc.seq == seq,
      desc.previous_announcement_id == previous, notice.kind == 1,
      notice.pubkey == origin.archiveKey,
      notice.id == announcement_id, pack.txid == receipt.txid, pack.block_hash == receipt.block_hash
    else { throw LabError.signature }
    try notice.verify()
    var body = Data()
    var ids = [String]()
    for note in pack.events {
      guard note.pubkey == Note.writer || note.hasTag("staya-retain", "archive") else {
        throw LabError.denied
      }
      guard ids.last.map({ $0 < note.id }) ?? true else { throw LabError.signature }
      let scopes = note.tags.filter { $0.first == "staya-scope" }
      guard scopes.count == 1, scopes[0].count == 3 else { throw LabError.denied }
      try Item(event: note, origin_scope: scopes[0][2]).validate(for: origin)
      ids.append(note.id)
      body.append(try archiveBytes(note))
      body.append(10)
    }
    let descriptor = try archiveBytes(desc)
    guard body.count <= 8 * 1024 * 1024, body.count == desc.archive_bytes,
      digest(body) == desc.archive_sha256,
      notice.tags == [["staya-archive", "1", digest(descriptor)]],
      try archiveRoot(ids) == desc.data_root, try archiveRoot(ids + [announcement_id]) == root
    else { throw LabError.signature }
    let pieces = try [
      "descriptor": descriptor, "data": body, "receipt": archiveBytes(receipt),
      "announcement": archiveBytes(notice),
    ]
    guard pieces.count == locators.count else { throw LabError.signature }
    for (role, blob) in pieces {
      guard
        locators[role]
          == ArchiveObject(
            path: "lab/content/\(root)/\(role)", sha256: digest(blob), bytes: blob.count)
      else { throw LabError.signature }
    }
  }
}

struct ArchiveDescriptor: Codable, Sendable {
  let type, network, genesis, scope, archive_sha256, data_root: String
  let previous_announcement_id: String?
  let seq, event_count, archive_bytes: Int
}

struct ArchivePack: Codable, Sendable {
  let descriptor: ArchiveDescriptor
  let announcement: Note
  let events: [Note]
  let txid, block_hash: String
}

struct ArchiveHead: Codable, Sendable, Equatable {
  let type, network, genesis, publisher, scope, `operator`, assignment_sha256, retention,
    set_sha256: String
  let count: Int
  let entries: [ArchiveEntry]
}

struct SignedIndex: Codable, Sendable, Equatable {
  let payload: ArchiveHead
  let signature: Note

  func verify(_ site: Site, height: Int) throws {
    let p = payload
    guard p.type == "staya-lab-archive-head/1", p.network == LabHash.network,
      p.genesis == LabHash.genesis,
      p.publisher == site.rawValue, p.scope == site.scope, p.operator == site.identity,
      p.assignment_sha256 == site.assignmentPin, p.retention == "local-until-removed",
      (1...256).contains(p.entries.count), Set(p.entries.map(\.root)).count == p.entries.count,
      Set(p.entries.map(\.announcement_id)).count == p.entries.count, p.count > 0,
      p.count <= p.entries.count * 4096,
      signature.pubkey == site.archiveKey, signature.kind == 1, signature.content == p.type,
      try signature.tags == [["staya-archive-head", "1", digest(archiveBytes(p))]]
    else { throw LabError.signature }
    try signature.verify()
    for (i, entry) in p.entries.enumerated() {
      let r = entry.receipt
      guard entry.seq == i + 1, r.root == entry.root, r.height > 0, r.height <= height,
        r.position >= 0,
        r.network == LabHash.network, r.genesis == LabHash.genesis
      else { throw LabError.signature }
      for hash in [entry.root, entry.announcement_id, r.block_hash, r.txid] {
        _ = try parseHex(hash, count: 32)
      }
    }
  }
}

struct ReadIndex: Decodable, Sendable {
  let origin: String
  let observation: ChainObservation
  let directory: SignedIndex
}

public struct PublicArchive: Sendable {
  public let publisher, via: Site
  public let block, digest, head: String
  public let height: Int
  public let events: [Note]
  let entries: [ArchiveEntry]
  public var segments: Int { entries.count }
  public var ndjson: Data {
    get throws {
      var bytes = Data()
      for note in events {
        bytes.append(try archiveBytes(note))
        bytes.append(10)
      }
      return bytes
    }
  }

  func compare(to prior: Self) throws {
    guard publisher == prior.publisher, entries.starts(with: prior.entries),
      entries.count > prior.entries.count || (digest == prior.digest && head == prior.head)
    else { throw LabError.stale }
  }
}

public struct ArchiveReader: Sendable {
  public init() {}

  func read(_ path: String, via: Site) async throws -> Data? {
    guard let url = URL(string: "http://127.0.0.1:\(via.port)/staya/v1/" + path) else {
      throw LabError.malformed
    }
    let (body, res) = try await LoopbackTransport.http.data(from: url)
    guard let http = res as? HTTPURLResponse, http.url == url,
      http.value(forHTTPHeaderField: "X-Staya-Lab") == "synthetic"
    else { throw LabError.wrongSource }
    if http.statusCode == 404 { return nil }
    guard http.statusCode == 200, body.count <= 9 * 1024 * 1024 else { throw LabError.unexpected }
    return body
  }

  func index(_ publisher: Site, via: Site) async throws -> ReadIndex {
    guard let data = try await read("lab/directories/" + publisher.rawValue, via: via) else {
      throw ArchiveError.noHead
    }
    let value = try JSONDecoder().decode(ReadIndex.self, from: data)
    guard value.origin == via.rawValue else { throw LabError.wrongSource }
    try value.observation.check(value.directory.payload.network, value.directory.payload.genesis)
    try value.directory.verify(publisher, height: value.observation.height)
    return value
  }

  public func restore(_ publisher: Site, via: Site, prior: PublicArchive? = nil) async throws
    -> PublicArchive
  {
    let start = try await index(publisher, via: via)
    let payload = start.directory.payload
    let chain = try await RegtestHeaders.pair(
      height: start.observation.height, block: start.observation.block_hash)
    var notes = [String: Note]()
    var gaps = [Int]()
    var previous: String?
    for row in payload.entries {
      defer { previous = row.announcement_id }
      do {
        guard let data = try await read("archives/" + row.root, via: via) else {
          gaps.append(row.seq)
          continue
        }
        let pack = try JSONDecoder().decode(ArchivePack.self, from: data)
        guard try archiveBytes(pack) == data else { throw LabError.malformed }
        try row.verify(pack, origin: publisher, previous: previous)
        let proof = try await WalletNetwork().inclusion(row.receipt.txid, site: via)
        try chain.archive(proof, entry: row)
        for note in pack.events {
          if notes[note.id] == nil {
            try await LabClient().requirePublication(note, via: via, chain: chain)
          }
          if let old = notes[note.id], old.sig <= note.sig { continue }
          notes[note.id] = note
        }
      } catch let error as URLError { throw error } catch { throw ArchiveError.invalid(row.seq) }
    }
    guard gaps.isEmpty else { throw ArchiveError.gaps(gaps) }
    let end = try await index(publisher, via: via)
    guard start.directory == end.directory,
      start.observation.block_hash == end.observation.block_hash,
      start.observation.height == end.observation.height
    else { throw ArchiveError.changed }
    let ids = notes.keys.sorted()
    guard notes.count == payload.count,
      try LabHash.sha(bytesOfIDs(ids).flatMap { $0 }).hex == payload.set_sha256
    else { throw LabError.signature }
    let result = PublicArchive(
      publisher: publisher, via: via, block: start.observation.block_hash,
      digest: payload.set_sha256, head: start.directory.signature.id,
      height: start.observation.height,
      events: ids.compactMap { notes[$0] }, entries: payload.entries)
    if let prior { try result.compare(to: prior) }
    return result
  }
}

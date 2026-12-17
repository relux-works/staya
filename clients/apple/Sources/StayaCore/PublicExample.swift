import Foundation

// Generated in an empty isolated lab for the signed development build only.
// Do not accept production evidence or use these bytes for live authorization.
struct FieldPacket: Codable, Sendable {
  static let kind = "staya-regtest-public-example/1"
  struct Room: Codable, Sendable {
    let source: Site
    let directory: SignedIndex
    let pack: ArchivePack
    var proof: TransactionProof
  }
  let type, block: String
  let height: Int
  var pages: [Data]
  let initial, current: Passport
  let first: TransactionProof
  var next: TransactionProof
  var rooms: [Room]
}

public struct PublicExample: Sendable {
  public struct Room: Identifiable, Sendable {
    public let site: Site
    public let height: Int
    public let root, txid: String
    public let notes: [Note]
    public var id: Site { site }
  }

  public let name, display, species, status: String
  public let block, registration, update, manifest: String
  public let registered, updated, height, auxiliary: Int
  public let rooms: [Room]
  public static let maxBytes = 4_194_304

  public static func check(_ data: Data) throws -> Self {
    guard data.count <= maxBytes else { throw LightError.encoding }
    let sample = try JSONDecoder().decode(FieldPacket.self, from: data)
    guard sample.type == FieldPacket.kind, try archiveBytes(sample) == data,
      sample.rooms.map(\.source) == [.ge, .am]
    else { throw LightError.encoding }
    let chain = try RegtestHeaders(pages: sample.pages, height: sample.height, block: sample.block)
    let start = sample.initial
    let latest = sample.current
    let ref = try Collar(
      registration: start.subject.registration, index: 0, actor: start.actorID, instance: nil)
    try start.verify(ticket: ref, site: .ge)
    try latest.verify(ticket: ref, site: .am)
    guard start.subject.txid == ref.registration, start.subject.name == latest.subject.name,
      start.revision == 1, latest.revision == 2, sample.first.height <= start.height,
      start.height < sample.next.height, latest.height == chain.height,
      try chain.block(start.height) == start.blockHash, latest.blockHash == chain.tip
    else { throw LightError.tip }
    try chain.name(
      sample.first, publicData: start.publication, txid: ref.registration, registration: true)
    try chain.name(
      sample.next, publicData: latest.publication, txid: latest.subject.txid, registration: false)
    let successor = try chain.transaction(sample.next, txid: latest.subject.txid)
    let previous =
      try Array(parseHex(ref.registration, count: 32).reversed()) + UInt32(0).littleBytes
    guard successor.firstInput == previous else { throw LightError.link }
    let rooms = try sample.rooms.map { room in
      try room.directory.verify(room.source, height: chain.height)
      let index = room.directory.payload
      guard index.entries.count == 1, let entry = index.entries.first,
        room.pack.events.count == index.count,
        room.pack.events.allSatisfy({ $0.pubkey == Note.writer })
      else { throw LabError.denied }
      try entry.verify(room.pack, origin: room.source, previous: nil)
      let bytes = try room.pack.events.flatMap { try parseHex($0.id, count: 32) }
      guard LabHash.sha(bytes).hex == index.set_sha256 else { throw LabError.signature }
      try chain.archive(room.proof, entry: entry)
      return Room(
        site: room.source, height: room.proof.height, root: entry.root, txid: room.proof.txid,
        notes: room.pack.events)
    }
    return try Self(
      name: latest.subject.name, display: latest.display, species: latest.species,
      status: latest.status, block: chain.tip, registration: ref.registration,
      update: sample.next.txid,
      manifest: latest.publication.manifest.id(), registered: sample.first.height,
      updated: sample.next.height,
      height: chain.height, auxiliary: chain.auxiliary, rooms: rooms)
  }
}

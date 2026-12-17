import Foundation

// Restricted nc28.0 regtest verifier. Every non-genesis header has the
// same target and therefore the same work. No mainnet retarget or fork choice.
struct RegtestHeaders: Sendable {
  struct Link: Sendable {
    let hash, root: [UInt8]
    let time: UInt32
  }
  static let limit = 8192
  static let pageLimit = 2_000_000
  private static let target: [UInt8] = [0x7f, 0xff, 0xff] + Array(repeating: 0, count: 29)
  private(set) var pages = [Data]()
  private var links = [Link]()
  private(set) var auxiliary = 0
  var height: Int { links.count - 1 }
  var tip: String { links.last?.hash.reversed().hex ?? "" }
  var locator: [UInt8] { links.last?.hash ?? [] }

  init() throws {
    let first = try parseHex(LabHash.genesis, count: 32)
    links = [Link(hash: Array(first.reversed()), root: [], time: 1_296_688_602)]
  }

  init(pages: [Data], height: Int, block: String) throws {
    try self.init()
    guard (1...Self.limit).contains(height), (1...5).contains(pages.count) else {
      throw LightError.tip
    }
    for page in pages { _ = try append(page) }
    guard self.height == height, tip == block else { throw LightError.tip }
  }

  func block(_ height: Int) throws -> String {
    guard links.indices.contains(height) else { throw LightError.tip }
    return links[height].hash.reversed().hex
  }

  mutating func append(_ page: Data) throws -> Int {
    guard page.count <= Self.pageLimit, pages.count < 5 else { throw LightError.encoding }
    var list = BlockCursor(Array(page))
    let count = try list.size(upTo: 2000)
    guard count > 0, height + count <= Self.limit else { throw LightError.tip }
    for _ in 0..<count {
      let base = try list.read(80)
      let hash = doubleHash(base)
      var header = BlockCursor(base)
      let version = try header.word()
      guard version >> 16 == 1, version & 0xff >= 4, try header.read(32) == locator else {
        throw LightError.link
      }
      let root = try header.read(32)
      let time = try header.word()
      let recent = links.suffix(11).map(\.time).sorted()
      guard time > recent[recent.count / 2] else { throw LightError.time }
      guard try header.word() == 0x207f_ffff else { throw LightError.work }
      if version & 0x100 != 0 {
        try Self.checkAux(&list, child: hash)
        auxiliary += 1
      } else {
        try Self.work(hash)
      }
      guard try list.byte() == 0 else { throw LightError.encoding }
      links.append(Link(hash: hash, root: root, time: time))
    }
    guard list.remaining == 0 else { throw LightError.encoding }
    pages.append(page)
    return count
  }

  private static func work(_ little: [UInt8]) throws {
    guard !target.lexicographicallyPrecedes(little.reversed()) else { throw LightError.work }
  }

  // Serialized CAuxPow at nc28.0. Accept the canonical regtest values
  // for the historical, unused hashBlock and coinbase index fields only.
  private static func checkAux(_ cursor: inout BlockCursor, child: [UInt8]) throws {
    let coinbase = try cursor.transaction(parent: true)
    guard try cursor.read(32).allSatisfy({ $0 == 0 }) else { throw LightError.auxiliary }
    var root = coinbase.hash
    for _ in 0..<(try cursor.size(upTo: 32)) {
      root = merkleParent(root, sibling: try cursor.read(32), index: 0)
    }
    guard try cursor.word() == 0 else { throw LightError.auxiliary }
    let depth = try cursor.size(upTo: 30)
    let branch = try (0..<depth).map { _ in try cursor.read(32) }
    let slot = try cursor.word()
    let parent = try cursor.read(80)
    var header = BlockCursor(parent)
    let version = try header.word()
    guard version & 0x100 == 0, version >> 16 != 1, Array(parent[36..<68]) == root else {
      throw LightError.auxiliary
    }
    try work(doubleHash(parent))
    var merged = child
    for (i, sibling) in branch.enumerated() {
      merged = merkleParent(merged, sibling: sibling, index: Int(slot) >> i)
    }
    let script = Data(coinbase.firstScript)
    let magic = Data([0xfa, 0xbe, 0x6d, 0x6d])
    guard let match = script.range(of: Data(merged.reversed())),
      script.count - match.upperBound >= 8
    else { throw LightError.auxiliary }
    if let tag = script.range(of: magic) {
      guard tag.upperBound == match.lowerBound,
        script.range(of: magic, in: tag.upperBound..<script.endIndex) == nil
      else { throw LightError.auxiliary }
    } else if match.lowerBound > 20 {
      throw LightError.auxiliary
    }
    var trailer = BlockCursor(Array(script[match.upperBound...]))
    let width = try trailer.word()
    let nonce = try trailer.word()
    guard width == (UInt32(1) << depth), slot == expectedSlot(nonce: nonce, width: width) else {
      throw LightError.auxiliary
    }
  }

  // Namecoin Core CAuxPow::getExpectedIndex with chain ID 1.
  static func expectedSlot(nonce: UInt32, width: UInt32) -> UInt32 {
    let a = nonce &* 1_103_515_245 &+ 12_345 &+ 1
    return (a &* 1_103_515_245 &+ 12_345) & (width &- 1)
  }

  func transaction(_ proof: TransactionProof, txid: String, minDepth: Int = 1) throws
    -> ProvenTransaction
  {
    guard proof.type == "staya-lab-inclusion/1", proof.network == LabHash.network,
      proof.genesis == LabHash.genesis,
      proof.height > 0, proof.height <= height, try block(proof.height) == proof.block_hash
    else { throw LightError.tip }
    guard minDepth > 0, height - proof.height + 1 >= minDepth else { throw LightError.depth }
    guard proof.txid == txid, (1...400_000).contains(proof.raw.count) else {
      throw LightError.transaction
    }
    var cursor = BlockCursor(Array(proof.raw))
    let tx = try cursor.transaction()
    guard cursor.remaining == 0, tx.hash.reversed().hex == txid else {
      throw LightError.transaction
    }
    var index = proof.position
    var width = proof.total
    guard (2...65536).contains(width), index > 0, index < width, proof.siblings.count <= 16 else {
      throw LightError.path
    }
    var digest = tx.hash
    for hex in proof.siblings {
      guard width > 1 else { throw LightError.path }
      let other = Array(try parseHex(hex, count: 32).reversed())
      let duplicate = (index ^ 1) >= width
      guard (digest == other) == duplicate else { throw LightError.path }
      digest = merkleParent(digest, sibling: other, index: index)
      index >>= 1
      width = (width + 1) / 2
    }
    guard width == 1, index == 0, digest == links[proof.height].root else { throw LightError.path }
    return tx
  }

  func archive(_ proof: TransactionProof, entry: ArchiveEntry) throws {
    let r = entry.receipt
    guard proof.height == r.height, proof.position == r.position, proof.block_hash == r.block_hash,
      entry.root == r.root
    else { throw LightError.path }
    let tx = try transaction(proof, txid: r.txid)
    let returns = tx.outputs.filter { $0.script.first == 0x6a }
    let expected = try parseHex("6a26534c53430101" + entry.root, count: 40)
    guard returns.count == 1, returns[0].value == 0, returns[0].script == expected else {
      throw LightError.output
    }
  }

  func name(_ proof: TransactionProof, publicData: Publication, txid: String, registration: Bool)
    throws
  {
    let tx = try transaction(proof, txid: txid)
    try tx.checkName(
      publicData.name, value: publicData.nameValue().bytes(), registration: registration)
  }
}

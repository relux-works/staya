import Foundation

// SPEC-03 §3.1 and SL-IDEN-017. The roster and mask seed stay in the issuer's
// vault. A proof reveals exactly one entry and a fixed number of sibling hashes.
struct MembershipTree {
  static let depth = 34
  let paths: [String: Wire]
  let root: String
  static func digest(_ entry: Wire) throws -> [UInt8] {
    guard entry["type"] == "seallink-member-entry/2" else { throw LabError.malformed }
    return LabHash.tag("seallink-member-entry/2", try entry.bytes())
  }
  static func node(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
    LabHash.tag("seallink-merkle-node/1", left + right)
  }
  init(_ entries: [Wire], seed: [UInt8]) throws {
    guard seed.count == 32, entries.count <= CircleRoster.capacity else { throw LabError.denied }
    func empty(_ level: Int, _ index: UInt64) -> [UInt8] {
      LabHash.tag("seallink-set-mask/1", seed + [UInt8(level)] + index.bigEndian.littleBytes)
    }
    let values = try entries.map { (try $0.id(), try Self.digest($0)) }.sorted {
      $0.1.lexicographicallyPrecedes($1.1)
    }
    var slots = [String: UInt64]()
    var leaves = [UInt64: [UInt8]]()
    for (id, digest) in values {
      guard slots[id] == nil else { throw IdentityError.conflict }
      var counter: UInt32 = 0
      while true {
        let h = LabHash.tag("seallink-set-slot/1", seed + digest + counter.bigEndian.littleBytes)
        let position =
          h.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) } & ((1 << Self.depth) - 1)
        if leaves[position] == nil {
          slots[id] = position
          leaves[position] = LabHash.tag("seallink-merkle-leaf/1", digest)
          break
        }
        guard counter < UInt32.max else { throw IdentityError.conflict }
        counter += 1
      }
    }
    var layers = [leaves]
    for i in 0..<Self.depth {
      let current = layers[i]
      var next = [UInt64: [UInt8]]()
      for slot in current.keys {
        let pair = slot & ~UInt64(1)
        if next[pair >> 1] != nil { continue }
        next[pair >> 1] = Self.node(
          current[pair] ?? empty(i, pair), current[pair + 1] ?? empty(i, pair + 1))
      }
      layers.append(next)
    }
    root = (layers[Self.depth][0] ?? empty(Self.depth, 0)).hex
    var built = [String: Wire]()
    for (id, digest) in values {
      guard var slot = slots[id] else { throw LabError.unexpected }
      var steps = [Wire]()
      for i in 0..<Self.depth {
        let sibling = slot ^ 1
        let hash = layers[i][sibling] ?? empty(i, sibling)
        steps.append(["hash": .text(hash.hex), "side": slot & 1 == 0 ? "R" : "L"])
        slot >>= 1
      }
      built[id] = ["leaf_digest": .text(digest.hex), "root": .text(root), "steps": .list(steps)]
    }
    paths = built
  }
  static func check(_ entry: Wire, path: Wire, root: String) throws {
    let digest = try digest(entry)
    guard path["leaf_digest"]?.string == digest.hex, path["root"]?.string == root,
      let steps = path["steps"]?.values, steps.count == depth
    else { throw LabError.signature }
    var result = LabHash.tag("seallink-merkle-leaf/1", digest)
    for step in steps {
      guard let raw = step["hash"]?.string else { throw LabError.signature }
      let sibling = try parseHex(raw, count: 32)
      switch step["side"]?.string {
      case "L": result = node(sibling, result)
      case "R": result = node(result, sibling)
      default: throw LabError.signature
      }
    }
    guard result.hex == root else { throw LabError.signature }
  }
}

struct CircleRoster: Codable, Sendable {
  static let capacity = 8
  static let amount = 1_000_000
  var mask: Data
  var seals = [Outpoint]()
  var records = [CircleRecord]()
  init() throws { mask = try Data(LabHash.random()) }

  var tree: MembershipTree {
    get throws {
      try MembershipTree(records.filter { $0.selected }.map(\.ticket.entry), seed: Array(mask))
    }
  }
  mutating func refresh() throws {
    mask = try Data(LabHash.random())
    for i in records.indices { records[i].selected = records[i].status == .issued }
  }
}

extension Identity {
  func sealKey(_ i: Int) throws -> NameKey {
    guard (0..<CircleRoster.capacity).contains(i) else { throw IdentityError.conflict }
    return try NameKey(LabHash.derive(seed, "roster-seal/\(i)"))
  }
  mutating func organizationCard() throws {
    try profile(
      section: Section.circle,
      body: [
        "type": "staya-lab-circle/1", "actor_id": .text(id),
        "name": .text(name), "display": .text(display), "admission": "invitation", "role": "member",
      ])
  }
  mutating func setRoster(_ roster: CircleRoster) throws {
    let root = try roster.tree.root
    membersHead = try common.adding([
      "type": "seallink-set-head/2", "set_kind": "members",
      "seq": .number(revision + 1), "merkle_root": .text(root),
    ])
  }
}

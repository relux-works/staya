import Foundation

public enum LightError: Error, Equatable, Sendable, LocalizedError {
  case encoding, link, work, auxiliary, time, tip, transaction, path, output, depth, peer
  public var errorDescription: String? {
    switch self {
    case .encoding: "The block evidence is malformed or exceeds the lab limits."
    case .link, .time, .work, .auxiliary: "The Namecoin header chain did not verify."
    case .tip: "The two local nodes and the requested block must agree. Try again."
    case .transaction, .path, .output:
      "The expected transaction or its contents could not be verified."
    case .depth: "Wait for another confirmation."
    case .peer: "Both local Namecoin peers must be reachable."
    }
  }
}

func doubleHash(_ bytes: [UInt8]) -> [UInt8] { LabHash.sha(LabHash.sha(bytes)) }

struct BlockCursor {
  let raw: [UInt8]
  private(set) var index = 0
  init(_ bytes: [UInt8]) { raw = bytes }
  var remaining: Int { raw.count - index }

  mutating func read(_ n: Int) throws -> [UInt8] {
    guard n >= 0, n <= remaining else { throw LightError.encoding }
    defer { index += n }
    return Array(raw[index..<(index + n)])
  }

  mutating func byte() throws -> UInt8 {
    guard remaining > 0 else { throw LightError.encoding }
    defer { index += 1 }
    return raw[index]
  }

  mutating func little(_ n: Int) throws -> UInt64 {
    guard (1...8).contains(n) else { throw LightError.encoding }
    var result: UInt64 = 0
    for i in 0..<n { result |= UInt64(try byte()) << (8 * i) }
    return result
  }

  mutating func word() throws -> UInt32 { UInt32(try little(4)) }

  mutating func size(upTo limit: Int) throws -> Int {
    let prefix = try byte()
    let n: UInt64
    switch prefix {
    case 0xfd:
      n = try little(2)
      guard n >= 253 else { throw LightError.encoding }
    case 0xfe:
      n = try little(4)
      guard n > 65535 else { throw LightError.encoding }
    case 0xff: throw LightError.encoding
    default: n = UInt64(prefix)
    }
    guard n <= UInt64(limit) else { throw LightError.encoding }
    return Int(n)
  }

  mutating func vector(_ max: Int) throws -> [UInt8] {
    let n = try size(upTo: max)
    return try read(n)
  }

  mutating func push() throws -> [UInt8] {
    let prefix = try byte()
    let n: Int
    switch prefix {
    case 1...75: n = Int(prefix)
    case 0x4c:
      n = Int(try byte())
      guard n >= 76 else { throw LightError.output }
    case 0x4d:
      n = Int(try little(2))
      guard (256...520).contains(n) else { throw LightError.output }
    default: throw LightError.output
    }
    return try read(n)
  }

  // Only the non-witness serialization enters a Bitcoin or Namecoin txid.
  // A parent coinbase embedded in nc28.0 regtest AuxPoW can have no outputs.
  mutating func transaction(parent: Bool = false) throws -> ProvenTransaction {
    let start = index
    let version = try word()
    guard remaining > 0 else { throw LightError.encoding }
    let witness = raw[index] == 0
    if witness {
      guard try read(2) == [0, 1] else { throw LightError.encoding }
    }
    let vinStart = index
    let inputs = try size(upTo: 1024)
    guard inputs >= 1, !parent || inputs == 1 else { throw LightError.transaction }
    var firstScript = [UInt8]()
    var firstInput = [UInt8]()
    for n in 0..<inputs {
      let hash = try read(32)
      let out = try word()
      let script = try vector(10000)
      _ = try word()
      if n == 0 {
        if parent {
          guard hash.allSatisfy({ $0 == 0 }), out == UInt32.max, (2...100).contains(script.count)
          else {
            throw LightError.auxiliary
          }
        }
        firstScript = script
        firstInput = hash + out.littleBytes
      }
    }
    let outputs = try size(upTo: 1024)
    guard outputs > 0 || parent else { throw LightError.transaction }
    var scripts = [ProvenTransaction.Output]()
    for _ in 0..<outputs {
      let amount = try little(8)
      scripts.append(.init(value: amount, script: try vector(10000)))
    }
    let bodyEnd = index
    if witness {
      var hasWitness = false
      for _ in 0..<inputs {
        let fields = try size(upTo: 256)
        if fields > 0 { hasWitness = true }
        for _ in 0..<fields { _ = try vector(65536) }
      }
      guard hasWitness else { throw LightError.transaction }
    }
    let lock = try read(4)
    let stripped = Array(raw[start..<start + 4]) + Array(raw[vinStart..<bodyEnd]) + lock
    return ProvenTransaction(
      hash: doubleHash(stripped), version: version, inputs: inputs, firstInput: firstInput,
      firstScript: firstScript, outputs: scripts)
  }
}

struct ProvenTransaction {
  struct Output {
    let value: UInt64
    let script: [UInt8]
  }
  let hash: [UInt8]
  let version: UInt32
  let inputs: Int
  let firstInput: [UInt8]
  let firstScript: [UInt8]
  let outputs: [Output]

  func checkName(_ name: String, value: [UInt8], registration: Bool) throws {
    guard version == 0x7100, inputs == 1, outputs.count == 1, outputs[0].value >= 1_000_000 else {
      throw LightError.output
    }
    var cursor = BlockCursor(outputs[0].script)
    guard try cursor.byte() == (registration ? 0x52 : 0x53),
      try cursor.push() == Array(name.utf8)
    else { throw LightError.output }
    if registration, try cursor.push().count != 20 { throw LightError.output }
    guard try cursor.push() == value,
      try cursor.read(2) == (registration ? [0x6d, 0x6d] : [0x6d, 0x75]),
      try cursor.read(2) == [0, 20], cursor.remaining == 20
    else { throw LightError.output }
  }
}

// Little-endian internal digests. The HTTP proof converts displayed hashes
// exactly once. Auxiliary and transaction branches use different leaf rules.
func merkleParent(_ hash: [UInt8], sibling: [UInt8], index: Int) -> [UInt8] {
  doubleHash(index & 1 == 0 ? hash + sibling : sibling + hash)
}

struct TransactionProof: Codable, Sendable {
  let type, network, genesis, txid, block_hash: String
  let height, total: Int
  var position: Int
  var siblings: [String]
  var raw: Data
}

extension WalletNetwork {
  func inclusion(_ txid: String, site: Site) async throws -> TransactionProof {
    _ = try parseHex(txid, count: 32)
    return try await call("inclusion/" + txid, site: site)
  }
}

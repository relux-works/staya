import CLabCrypto
import Foundation

extension FixedWidthInteger {
  var littleBytes: [UInt8] {
    Swift.withUnsafeBytes(of: self.littleEndian) { Array($0) }
  }
}

// HASH160 for the witness program and NAME_NEW. The only input to RIPEMD-160
// here is a 32-byte SHA-256 result. Constants follow the SealLink reference.
enum Hash160 {
  private static let r1 = [
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2,
    14, 11, 8, 3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12, 1, 9, 11, 10, 0, 8, 12, 4, 13,
    3, 7, 15, 14, 5, 6, 2, 4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13,
  ]
  private static let r2 = [
    5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12, 6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12,
    4, 9, 1, 2, 15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13, 8, 6, 4, 1, 3, 11, 15, 0, 5,
    12, 2, 13, 9, 7, 10, 14, 12, 15, 10, 4, 1, 5, 8, 7, 6, 2, 13, 14, 0, 3, 9, 11,
  ]
  private static let s1 = [
    11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8, 7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9,
    11, 7, 13, 12, 11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5, 11, 12, 14, 15, 14, 15,
    9, 8, 9, 14, 5, 6, 8, 6, 5, 12, 9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6,
  ]
  private static let s2 = [
    8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6, 9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7,
    6, 15, 13, 11, 9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5, 15, 5, 8, 11, 14, 14, 6,
    14, 6, 9, 12, 9, 12, 5, 15, 8, 8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11,
  ]

  private static let k1: [UInt32] = [0, 0x5a82_7999, 0x6ed9_eba1, 0x8f1b_bcdc, 0xa953_fd4e]
  private static let k2: [UInt32] = [0x50a2_8be6, 0x5c4d_d124, 0x6d70_3ef3, 0x7a6d_76e9, 0]

  static func of(_ bytes: [UInt8]) -> [UInt8] {
    let hash = LabHash.sha(bytes)
    var x = [UInt32](repeating: 0, count: 16)
    for (idx, b) in hash.enumerated() { x[idx / 4] |= UInt32(b) << (8 * (idx % 4)) }
    x[8] = 0x80
    x[14] = 256
    let initWords: [UInt32] = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476, 0xc3d2_e1f0]
    func rotate(_ v: UInt32, _ n: Int) -> UInt32 { (v << n) | (v >> (32 - n)) }
    func run(_ right: Bool) -> [UInt32] {
      var (a, b, c, d, e) = (initWords[0], initWords[1], initWords[2], initWords[3], initWords[4])
      for j in 0..<80 {
        let round = j / 16
        let f: UInt32
        switch right ? 4 - round : round {
        case 0: f = b ^ c ^ d
        case 1: f = (b & c) | (~b & d)
        case 2: f = (b | ~c) ^ d
        case 3: f = (b & d) | (c & ~d)
        default: f = b ^ (c | ~d)
        }
        let t = a &+ f &+ x[right ? r2[j] : r1[j]] &+ (right ? k2[round] : k1[round])
        (a, b, c, d, e) = (e, rotate(t, right ? s2[j] : s1[j]) &+ e, b, rotate(c, 10), d)
      }
      return [a, b, c, d, e]
    }
    let l = run(false)
    let r = run(true)
    var output = [UInt8]()
    for i in 0..<5 {
      let word = initWords[(i + 1) % 5] &+ l[(i + 2) % 5] &+ r[(i + 3) % 5]
      output += word.littleBytes
    }
    return output
  }
}

struct Outpoint: Codable, Equatable, Sendable {
  let txid: String
  let vout: UInt32
  let value: Int
  let program: String

  func encoded() throws -> [UInt8] {
    try Array(parseHex(txid, count: 32).reversed()) + vout.littleBytes
  }
}

struct NameSpend: Codable, Sendable {
  let raw: String
  let outpoint: Outpoint
}

// Deliberately closed transaction templates for the private regtest only.
// A name spend has one successor. The separate registration split can
// create only the holder's exact name funding and membership outputs.
struct NameKey {
  static let fee = 200_000
  static let budget = 20_000_000
  private let seed: [UInt8]
  let pub: [UInt8]
  var program: [UInt8] { [0, 20] + Hash160.of(pub) }

  init(_ seed: [UInt8]) throws {
    guard seed.count == 32 else { throw LabError.malformed }
    self.seed = seed
    var pk = [UInt8](repeating: 0, count: 33)
    guard staya_l1(seed, nil, &pk, nil) == 33 else { throw LabError.signature }
    pub = pk
  }

  func commit(name: String, salt: [UInt8], funding: Outpoint) throws -> NameSpend {
    guard salt.count == 20, funding.value == Self.budget else { throw LabError.denied }
    let commitment = Hash160.of(salt + Array(name.utf8))
    return try spend(funding, nameScript: [0x51, 20] + commitment + [0x6d], successor: self)
  }

  func reveal(name: String, salt: [UInt8], value: Wire, commit: Outpoint) throws -> NameSpend {
    guard salt.count == 20, commit.value == Self.budget - Self.fee else { throw LabError.denied }
    let first = try [UInt8(0x52)] + Self.push(Array(name.utf8)) + Self.push(salt)
    return try spend(
      commit, nameScript: first + Self.push(value.bytes()) + [0x6d, 0x6d], successor: self)
  }

  func update(name: String, value: Wire, from: Outpoint, to: NameKey) throws -> NameSpend {
    try update(name: name, value: value, from: from, destination: to.program.hex)
  }

  func closeMemberSeal(_ coin: Outpoint, returnTo: NameKey) throws -> NameSpend {
    guard coin.value == CircleRoster.amount, program != returnTo.program else {
      throw LabError.denied
    }
    return try sign(
      Template(prior: coin, script: [], destination: returnTo.program, returnSeal: true))
  }

  func registrationSplit(_ coin: Outpoint, programs: [[UInt8]], names: Int) throws -> HolderSplit {
    let tx = try Template(prior: coin, programs: programs, names: names)
    let signed = try sign(tx)
    return HolderSplit(source: coin, raw: signed.raw, txid: signed.outpoint.txid)
  }

  func update(name: String, value: Wire, from: Outpoint, destination: String) throws -> NameSpend {
    guard destination != program.hex else { throw LabError.denied }
    return try sign(
      Template.update(name: name, value: value, prior: from, destination: destination))
  }

  // SegWit signatures do not enter the txid. The recipient can commit to
  // the exact new outpoint without possessing the incumbent's spending key.
  static func preview(name: String, value: Wire, from: Outpoint, destination: String) throws
    -> Outpoint
  {
    try Template.update(name: name, value: value, prior: from, destination: destination).result
  }

  private static func push(_ input: [UInt8]) throws -> [UInt8] {
    guard (1...520).contains(input.count) else { throw LabError.malformed }
    if input.count < 76 { return [UInt8(input.count)] + input }
    if input.count < 256 { return [0x4c, UInt8(input.count)] + input }
    return [0x4d] + UInt16(input.count).littleBytes + input
  }

  private static func vector(_ input: [UInt8]) -> [UInt8] {
    let count = input.count
    return (count < 253 ? [UInt8(count)] : [0xfd] + UInt16(count).littleBytes) + input
  }

  private func spend(_ prev: Outpoint, nameScript: [UInt8], successor: NameKey) throws -> NameSpend
  {
    try sign(Template(prior: prev, script: nameScript, destination: successor.program))
  }

  private struct Template {
    let version: [UInt8]
    let sequence = UInt32(0xffff_fffd).littleBytes
    let zero = UInt32(0).littleBytes
    let prior: Outpoint
    let output: [UInt8]
    let body: [UInt8]
    let result: Outpoint

    init(prior: Outpoint, programs: [[UInt8]], names: Int) throws {
      let slots = programs.count - names
      guard (1...2).contains(names), slots == 0 || (names == 1 && slots == CircleRoster.capacity),
        Set(programs).count == programs.count,
        prior.value == names * budget + slots * CircleRoster.amount + fee
      else { throw LabError.denied }
      var serialized = [UInt8]()
      for (i, addr) in programs.enumerated() {
        guard addr.count == 22, addr.starts(with: [0, 20]), addr.hex != prior.program else {
          throw LabError.denied
        }
        let amount = i < names ? budget : CircleRoster.amount
        serialized += UInt64(amount).littleBytes + NameKey.vector(addr)
      }
      self.prior = prior
      version = UInt32(2).littleBytes
      output = serialized
      var wire = try [UInt8(1)] + prior.encoded()
      wire += [0] + sequence
      wire += [UInt8(programs.count)] + serialized
      body = wire
      let id = doubleHash(version + body + zero).reversed().hex
      result = Outpoint(txid: id, vout: 0, value: budget, program: programs[0].hex)
    }

    init(prior: Outpoint, script: [UInt8], destination: [UInt8], returnSeal: Bool = false) throws {
      version = UInt32(returnSeal ? 2 : 0x7100).littleBytes
      guard
        returnSeal
          ? (script.isEmpty && prior.value == CircleRoster.amount)
          : (1_000_000 + fee...budget).contains(prior.value),
        destination.count == 22, destination.starts(with: [0, 20])
      else { throw LabError.denied }
      self.prior = prior
      let amount = prior.value - fee
      output = UInt64(amount).littleBytes + NameKey.vector(script + destination)
      body = try [UInt8(1)] + prior.encoded() + [0] + sequence + [1] + output
      let id = LabHash.sha(LabHash.sha(version + body + zero)).reversed().hex
      result = Outpoint(txid: id, vout: 0, value: amount, program: destination.hex)
    }
    static func update(name: String, value: Wire, prior: Outpoint, destination: String) throws
      -> Self
    {
      guard prior.program != destination else { throw LabError.denied }
      let script =
        try [UInt8(0x53)] + NameKey.push(Array(name.utf8)) + NameKey.push(value.bytes()) + [
          0x6d, 0x75,
        ]
      return try Template(
        prior: prior, script: script, destination: parseHex(destination, count: 22))
    }
  }

  private func sign(_ tx: Template) throws -> NameSpend {
    let prev = tx.prior
    guard prev.program == program.hex else { throw IdentityError.invalid("Wrong output owner.") }
    func doubleSHA(_ bytes: [UInt8]) -> [UInt8] { LabHash.sha(LabHash.sha(bytes)) }
    let outpoint = try prev.encoded()
    let script = Self.vector([0x76, 0xa9, 0x14] + Hash160.of(pub) + [0x88, 0xac])
    var preimage = tx.version + doubleSHA(outpoint) + doubleSHA(tx.sequence)
    preimage += outpoint + script + UInt64(prev.value).littleBytes
    preimage += tx.sequence + doubleSHA(tx.output) + tx.zero + UInt32(1).littleBytes
    var sig = [UInt8](repeating: 0, count: 72)
    var pk = [UInt8](repeating: 0, count: 33)
    let length = staya_l1(seed, doubleSHA(preimage), &pk, &sig)
    guard (8...72).contains(length), pk == pub else { throw LabError.signature }
    let witness = [UInt8(2)] + Self.vector(Array(sig.prefix(Int(length))) + [1]) + Self.vector(pk)
    let raw = tx.version + [0, 1] + tx.body + witness + tx.zero
    return NameSpend(raw: raw.hex, outpoint: tx.result)
  }
}

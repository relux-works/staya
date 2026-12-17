import Foundation

struct HolderPayment: Codable, Sendable {
  var split: HolderSplit?
}

struct HolderSplit: Codable, Sendable {
  let source: Outpoint
  var raw: String
  let txid: String
}

public struct RegistrationDeposit: Equatable, Sendable {
  public let address: String
  public let satoshis: Int
  let program: String
  public var coins: String {
    String(satoshis / 100_000_000) + "." + String(format: "%08d", satoshis % 100_000_000)
  }

  // BIP 173, witness v0 P2WPKH. The network prefix is intentionally fixed.
  static func encode(_ script: [UInt8]) throws -> String {
    guard script.count == 22, script.starts(with: [0, 20]) else { throw LabError.denied }
    let hrp = Array("ncrt".utf8)
    let alphabet = Array("qpzry9x8gf2tvdw0s3jn54khce6mua7l")
    var data = [UInt8(0)]
    var buffer: UInt16 = 0
    var bits = 0
    for b in script.dropFirst(2) {
      buffer = (buffer << 8) | UInt16(b)
      bits += 8
      while bits >= 5 {
        bits -= 5
        data.append(UInt8((buffer >> bits) & 31))
      }
    }
    guard bits == 0 else { throw LabError.denied }
    let generator: [UInt32] = [0x3b6a_57b2, 0x2650_8e6d, 0x1ea1_19fa, 0x3d42_33dd, 0x2a14_62b3]
    var check: UInt32 = 1
    let prefix = hrp.map { $0 >> 5 } + [0] + hrp.map { $0 & 31 }
    for b in prefix + data + Array(repeating: 0, count: 6) {
      let top = check >> 25
      check = ((check & 0x1ff_ffff) << 5) ^ UInt32(b)
      for i in 0..<5 where ((top >> i) & 1) == 1 { check ^= generator[i] }
    }
    check ^= 1
    for i in (0..<6).reversed() { data.append(UInt8((check >> (5 * i)) & 31)) }
    return "ncrt1" + String(data.map { alphabet[Int($0)] })
  }
}

private struct HolderPlan {
  let deposit: RegistrationDeposit
  let key: NameKey
  let programs: [[UInt8]]
  let names: Int

  init(_ h: Household) throws {
    guard let request = h.funding, request.holder != nil, request.holder?.split == nil,
      request.network == LabHash.network, request.genesis == LabHash.genesis,
      request.budget == NameKey.budget
    else { throw IdentityError.conflict }
    _ = try parseHex(request.operation, count: 32)
    let identities = ([h.owner] + (h.pet.map { [$0] } ?? [])).filter { $0.registration == nil }
    guard (1...2).contains(identities.count), identities.count == request.recipients.count else {
      throw IdentityError.conflict
    }
    var outputs = [[UInt8]]()
    for (identity, recipient) in zip(identities, request.recipients) {
      let author = try identity.l1(0)
      guard recipient.name == identity.name, recipient.actor == identity.id,
        recipient.pubkey == author.pub.hex
      else { throw LabError.wrongSource }
      outputs.append(author.program)
    }
    let slots = h.isOrganization ? CircleRoster.capacity : 0
    guard (request.seal_keys?.count ?? 0) == slots else { throw LabError.denied }
    for (index, expected) in (request.seal_keys ?? []).enumerated() {
      let seal = try h.owner.sealKey(index)
      guard seal.pub.hex == expected else { throw LabError.wrongSource }
      outputs.append(seal.program)
    }
    key = try NameKey(LabHash.derive(h.owner.seed, "deposit/" + request.operation))
    names = identities.count
    programs = outputs
    let amount = names * NameKey.budget + slots * CircleRoster.amount + NameKey.fee
    deposit = try RegistrationDeposit(
      address: RegistrationDeposit.encode(key.program), satoshis: amount, program: key.program.hex)
  }
}

extension Household {
  /// Choose payment before sharing a request with any sponsor.
  public func payingFromWallet() throws -> Self {
    guard funding != nil, funding?.holder == nil, pending == nil else {
      throw IdentityError.conflict
    }
    var copy = self
    copy.funding?.holder = HolderPayment()
    _ = try HolderPlan(copy)
    return copy
  }
  public var deposit: RegistrationDeposit? { try? HolderPlan(self).deposit }
}

private struct DepositLookup: Encodable {
  let network = LabHash.network
  let genesis = LabHash.genesis
  let txid, program: String
  let value: Int
}

private struct DepositReceipt: Decodable, Sendable {
  let observation: ChainObservation
  let transaction: TransactionProof
  let output: Outpoint
}

extension WalletNetwork {
  /// Verify incoming coins and prepare exactly one holder-signed transaction.
  /// resume() persists it before it is submitted or any chain effect occurs.
  public func preparePayment(_ h: Household, txid: String) async throws -> Household {
    let plan = try HolderPlan(h)
    _ = try parseHex(txid, count: 32)
    let query = DepositLookup(
      txid: txid, program: plan.deposit.program, value: plan.deposit.satoshis)
    let receipt: DepositReceipt = try await call("deposit", body: JSONEncoder().encode(query))
    let view = receipt.observation
    try view.check(LabHash.network, LabHash.genesis)
    let chain = try await RegtestHeaders.pair(height: view.height, block: view.block_hash)
    let source = try chain.transaction(receipt.transaction, txid: txid)
    let output = receipt.output
    let matches = source.outputs.indices.filter { source.outputs[$0].script == plan.key.program }
    guard output.txid == txid, output.program == plan.deposit.program,
      output.value == plan.deposit.satoshis,
      matches == [Int(output.vout)], source.outputs[Int(output.vout)].value == UInt64(output.value)
    else { throw IdentityError.invalid("DEPOSIT_MISMATCH") }
    let split = try plan.key.registrationSplit(output, programs: plan.programs, names: plan.names)
    var result = h
    result.funding?.holder?.split = split
    return result
  }
}

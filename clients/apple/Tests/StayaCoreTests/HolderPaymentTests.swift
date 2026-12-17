import Foundation
import Testing

@testable import StayaCore

// The generator key's version-zero address is independently derived by
// Namecoin Core nc28.0. The wallet supports regtest addresses only.
@Test func holderAddress() throws {
  let program = try parseHex("0014751e76e8199196d454941c45d1b3a323f1433bd6", count: 22)
  #expect(try RegistrationDeposit.encode(program) == "ncrt1qw508d6qejxtdg4y5r3zarvary0c5xw7kwsfjw6")
  #expect(throws: LabError.denied) {
    try RegistrationDeposit.encode([1, 20] + Array(program.dropFirst(2)))
  }
  #expect(throws: LabError.denied) { try RegistrationDeposit.encode(Array(program.dropLast())) }
  let h = try Household(handle: "staya/coin", display: "Coin", publish: true)
  #expect(h.deposit == nil)
  let privatePayment = try h.payingFromWallet()
  let plan = try #require(privatePayment.deposit)
  #expect(plan.address.hasPrefix("ncrt1q") && plan.satoshis == 20_200_000)
  #expect(try privatePayment.owner.l1(0).program.hex != plan.program)
  #expect(throws: IdentityError.conflict) { try privatePayment.payingFromWallet() }
}

#if os(macOS)
  import SQLite3
  // Use the faucet only to place a prior coin at the holder's address.
  // No code below imports or reads a wallet key. Commands cannot select a
  // node outside the isolated two-peer test tree.
  private struct Faucet {
    let root: URL
    let executable: URL
    init() throws {
      let env = ProcessInfo.processInfo.environment
      guard let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity."),
        env["STAYA_LAB_BASE"] == "35760", let bin = env["NAMECOIN_BIN"]
      else { throw LabError.denied }
      root = URL(fileURLWithPath: state)
      executable = URL(fileURLWithPath: bin).appendingPathComponent("namecoin-cli")
    }

    func rpc(_ args: [String], site: Site = .ge) throws -> String {
      let p = Process()
      p.executableURL = executable
      p.currentDirectoryURL = root
      p.arguments =
        [
          "-regtest", "-datadir=" + root.appendingPathComponent(site.rawValue + "/node").path,
          "-rpcconnect=127.0.0.1", "-rpcport=\(site.port+2)",
        ] + args
      let pipe = Pipe()
      p.standardOutput = pipe
      try p.run()
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      p.waitUntilExit()
      guard p.terminationStatus == 0 else { throw LabError.unexpected }
      return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func block() async throws {
      let address = try rpc(["getnewaddress"])
      _ = try rpc(["generatetoaddress", "1", address])
      let tip = try rpc(["getbestblockhash"])
      for _ in 0..<100 {
        if try rpc(["getbestblockhash"], site: .am) == tip { return }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw LightError.tip
    }

    func unspent(_ txid: String, _ vout: UInt32) throws -> Bool {
      let row = try rpc(["gettxout", txid, String(vout), "true"])
      return row.contains("confirmations")
    }

    func fundingCounts() throws -> [Int] {
      let path = root.appendingPathComponent("ge/enrollment.sqlite").path
      var db: OpaquePointer?
      let open = sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil)
      defer { sqlite3_close(db) }
      guard open == SQLITE_OK else { throw LabError.unexpected }
      var statement: OpaquePointer?
      defer { sqlite3_finalize(statement) }
      let query =
        "SELECT count(*) FILTER (WHERE phase='fund'),count(*) FILTER (WHERE phase='holder-fund') FROM requests"
      guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK,
        sqlite3_step(statement) == SQLITE_ROW
      else { throw LabError.unexpected }
      return [Int(sqlite3_column_int64(statement, 0)), Int(sqlite3_column_int64(statement, 1))]
    }
  }

  // Register a person with a pet, and an independent eight-seal organization
  // from a single exact deposit in each case. The holder signs the split.
  // Replay must keep the same output IDs even after the first spend.
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["STAYA_WALLET"] == "1"),
    arguments: [false, true])
  func holderPaid(organization: Bool) async throws {
    let faucet = try Faucet()
    let suffix = UUID().uuidString.prefix(6).lowercased()
    let person = "staya/fund-" + suffix
    let api = WalletNetwork()
    let home = try Household(
      handle: person, display: "Local", petHandle: organization ? nil : "staya/pup-" + suffix,
      petDisplay: "Pup", publish: true, authorizeRenewals: true, organization: organization
    ).payingFromWallet()
    let dir = isolatedFile("own-pay")
    defer { try? FileManager.default.removeItem(at: dir) }
    let pass = UUID().uuidString
    let key = try WalletFile(passphrase: pass)
    try key.save(home, to: dir)
    let recipient = try #require(home.deposit)
    let initial = try faucet.fundingCounts()
    #expect(recipient.satoshis == (organization ? 28_200_000 : 40_200_000))
    let details = try faucet.rpc(["validateaddress", recipient.address])
    #expect(details.contains(recipient.program))
    let before = try faucet.rpc(["getbestblockhash"])
    await #expect(throws: IdentityError.invalid("DEPOSIT_REQUIRED")) {
      _ = try await api.resume(home, vault: key, file: dir, refreshExpired: true)
    }
    #expect(try faucet.rpc(["getbestblockhash"]) == before)

    // The wrong recipient, a short deposit and a mempool-only payment cannot
    // turn the encrypted request into a signed spend. Retry remains possible.
    let amount = organization ? "0.282" : "0.402"
    let other = try faucet.rpc(["getnewaddress"])
    let foreign = try faucet.rpc(["sendtoaddress", other, amount])
    let short = try faucet.rpc(["sendtoaddress", recipient.address, "0.19"])
    let source = try faucet.rpc(["sendtoaddress", recipient.address, amount])
    await #expect(throws: IdentityError.invalid("DEPOSIT_UNCONFIRMED")) {
      _ = try await api.preparePayment(home, txid: source)
    }
    try await faucet.block()
    let originalTip = try faucet.rpc(["getbestblockhash"])
    for id in [short, foreign] {
      await #expect(throws: IdentityError.invalid("DEPOSIT_MISMATCH")) {
        _ = try await api.preparePayment(home, txid: id)
      }
    }
    #expect(try faucet.rpc(["getbestblockhash"]) == originalTip)
    #expect(try faucet.fundingCounts() == initial)
    #expect(try key.saved(at: dir).deposit == recipient)
    let plan = try await api.preparePayment(home, txid: source)
    let request = try #require(plan.funding)
    let split = try #require(request.holder?.split)
    #expect(split.source.txid == source)
    #expect(try faucet.unspent(source, split.source.vout))
    try key.save(plan, to: dir)
    let (restoredKey, reopened) = try WalletFile.open(Data(contentsOf: dir), passphrase: pass)
    #expect(reopened.funding?.holder?.split?.raw == split.raw)
    var tampered = request
    tampered.holder?.split?.raw.replaceSubrange(
      split.raw.index(split.raw.endIndex, offsetBy: -8)..<split.raw.endIndex, with: "01000000")
    let changed = tampered
    await #expect(throws: IdentityError.invalid("WRONG_TEMPLATE")) {
      _ = try await api.fund(changed)
    }
    #expect(try faucet.unspent(source, split.source.vout))

    let bound = try await api.fund(request)
    #expect(bound.funding.values.allSatisfy { $0.txid == split.txid })
    #expect(try !faucet.unspent(source, split.source.vout))
    let repeated = try await api.fund(request)
    #expect(bound.funding == repeated.funding && bound.seals == repeated.seals)
    // A different operation cannot use an already consumed deposit.
    await #expect(throws: IdentityError.invalid("DEPOSIT_SPENT")) {
      _ = try await api.preparePayment(home, txid: source)
    }
    var switched = request
    switched.holder = nil
    let prohibited = switched
    await #expect(throws: IdentityError.invalid("OPERATION_CONFLICT")) {
      _ = try await api.fund(prohibited)
    }
    let enrolled = try await api.resume(reopened, vault: restoredKey, file: dir)
    #expect(try faucet.fundingCounts() == [initial[0], initial[1] + 1])
    #expect(enrolled.replicated && enrolled.deposit == nil && !enrolled.awaitingReceipt)
    #expect(enrolled.ownerRolls == 8)
    if organization {
      let seals = try #require(bound.seals)
      #expect(Set(seals.map(\.vout)).count == 8 && enrolled.membersAvailable == 8)
      for coin in seals {
        #expect(coin.txid == split.txid && coin.value == 1_000_000)
        #expect(try faucet.unspent(coin.txid, coin.vout))
      }
      // Exercise proof validation and withdrawal of one holder-funded
      // seal. The other seven outputs and the sponsor allocation must survive.
      let applicant = "staya/join-" + suffix
      let userKey = try WalletFile(passphrase: UUID().uuidString)
      let file = isolatedFile("own-member")
      defer { try? FileManager.default.removeItem(at: file) }
      let candidate = try Household(
        handle: applicant, display: "Member", publish: true, authorizeRenewals: true
      ).payingFromWallet()
      let target = try #require(candidate.deposit)
      #expect(target.satoshis == 20_200_000)
      let topup = try faucet.rpc(["sendtoaddress", target.address, "0.202"])
      try await faucet.block()
      let user = try await api.resume(
        api.preparePayment(candidate, txid: topup), vault: userKey, file: file)
      let refreshed = try await enrolled.applying(api.leases(for: enrolled))
      let club = try await api.resume(refreshed.invitingMember(applicant), vault: key, file: dir)
      let letter = try await user.openMembership(club.membershipFile(applicant))
      let accepted = try await api.resume(
        user.acceptMembership(letter, consent: true, publishLink: true), vault: userKey, file: file)
      let approved = try await api.resume(club.confirmMember(applicant), vault: key, file: dir)
      let proof = try await accepted.openMembership(approved.membershipFile(applicant))
      #expect(try await accepted.checkMembership(proof, via: .am).roles == ["member"])
      _ = try await api.resume(
        approved.revokeMember(applicant, consent: true), vault: key, file: dir)
      await #expect(throws: IdentityError.invalid("SEAL_SPENT")) {
        _ = try await accepted.checkMembership(proof, via: .ge)
      }
      for (index, coin) in seals.enumerated() {
        #expect(try faucet.unspent(coin.txid, coin.vout) == (index != 0))
      }
      #expect(try faucet.fundingCounts() == [initial[0], initial[1] + 2])
    } else {
      let observed = try await api.passport(enrolled.collar(instance: nil), site: .am)
      #expect(observed.managers.map(\.name) == [person])
      #expect(enrolled.petRolls == 8 && bound.seals == nil)
    }
    print(
      "Holder split confirmed", organization ? "circle" : "household", recipient.satoshis,
      bound.funding.count, bound.seals?.count ?? 0)
  }
#endif

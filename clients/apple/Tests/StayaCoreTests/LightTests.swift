#if os(macOS)
  import Foundation
  import Testing
  @testable import StayaCore

  // Two real Namecoin P2P connections independently deliver the selected headers.
  // No name history or RPC claim counts as proof of inclusion on the reader.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"))
  func verifyRegtestBlocks() async throws {
    let api = WalletNetwork()
    let suffix = String(UUID().uuidString.prefix(7)).lowercased()
    var home = try Household(
      handle: "light-" + suffix, display: "Light", petHandle: "box-" + suffix,
      petDisplay: "Box", publish: true)
    try home.funded(try await api.fund(#require(home.funding)))
    try home.confirmed(try await api.send(#require(home.pending)))
    let collar = try home.collar(instance: home.tagIDs[0])
    let start = try await api.passport(collar, site: .ge)
    home = try home.changingStatus(.lost)
    try home.confirmed(try await api.send(#require(home.pending)))
    let current = try await api.passport(collar, site: .am)
    try isolatedLab(["anchor", "ge"])
    let index = try await ArchiveReader().index(.ge, via: .ge)
    let row = try #require(index.directory.payload.entries.last)
    let height = index.observation.height
    let tip = index.observation.block_hash
    let branch = try await RegtestHeaders.pair(height: height, block: tip)
    #expect(branch.height == height && branch.tip == tip)
    #expect(branch.auxiliary == height)
    let a = try await api.inclusion(start.subject.txid, site: .am)
    let b = try await api.inclusion(current.subject.txid, site: .ge)
    let c = try await api.inclusion(row.receipt.txid, site: .am)
    try branch.name(a, publicData: start.publication, txid: start.subject.txid, registration: true)
    try branch.name(
      b, publicData: current.publication, txid: current.subject.txid, registration: false)
    try branch.archive(c, entry: row)
    #expect(a.height < b.height && b.height < c.height)
    #expect(a.txid == collar.registration)
    print("Regtest P2P verified", branch.height, "headers, first and current name, SLSC", c.height)

    // Exact output binding prevents another revision or a registration being
    // used as the current update. A shallow proof cannot silently pass.
    #expect(throws: LightError.output) {
      try branch.name(b, publicData: start.publication, txid: b.txid, registration: false)
    }
    #expect(throws: LightError.output) {
      try branch.name(a, publicData: start.publication, txid: a.txid, registration: false)
    }
    #expect(throws: LightError.depth) {
      _ = try branch.transaction(c, txid: c.txid, minDepth: height - c.height + 2)
    }
    var damaged = c
    damaged.raw[0] ^= 1
    #expect(throws: LightError.transaction) { try branch.archive(damaged, entry: row) }
    damaged = c
    damaged.siblings[0] = String(repeating: "00", count: 32)
    #expect(throws: LightError.path) { try branch.archive(damaged, entry: row) }
    damaged = c
    damaged.position = 0
    #expect(throws: LightError.path) { try branch.archive(damaged, entry: row) }
    damaged = c
    damaged.siblings.append(tip)
    #expect(throws: LightError.path) { try branch.archive(damaged, entry: row) }

    // The known tip, header count, actual AuxPoW parent, chain link and
    // regtest target must all agree. A truncated page never verifies a prefix.
    let pages = branch.pages
    #expect(throws: LightError.tip) {
      _ = try RegtestHeaders(pages: pages, height: height, block: LabHash.genesis)
    }
    #expect(throws: LightError.tip) {
      _ = try RegtestHeaders(pages: pages, height: height + 1, block: tip)
    }
    let offset = pages[0][0] < 253 ? 1 : 3
    var wrong = pages
    wrong[0][offset + 4] ^= 1
    #expect(throws: LightError.link) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    wrong = pages
    wrong[0][offset + 72] ^= 1
    #expect(throws: LightError.work) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    wrong = pages
    wrong[0][offset + 80 + 42 + 2] ^= 1
    #expect(throws: LightError.auxiliary) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    wrong = pages
    wrong[0].removeLast()
    #expect(throws: LightError.encoding) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    // These real nc28 regtest headers have a single coinbase and no
    // auxiliary siblings. Retain every commitment but change the parent
    // nonce to a concrete value whose PoW misses the regtest target.
    let pos = offset + 214
    try #require(pages[0].count >= pos + 81 && pages[0][pos + 80] == 0)
    var parent = Array(pages[0][pos..<(pos + 80)])
    let nonce = try #require(
      (0...255).first { candidate in
        parent[79] = UInt8(candidate)
        return doubleHash(parent)[31] >= 0x80
      })
    wrong = pages
    wrong[0][pos + 79] = UInt8(nonce)
    #expect(throws: LightError.work) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    wrong = pages
    wrong[0].replaceSubrange((offset + 68)..<(offset + 72), with: [0, 0, 0, 0])
    #expect(throws: LightError.time) {
      _ = try RegtestHeaders(pages: wrong, height: height, block: tip)
    }
    // Both real peers are ahead of the purported historical tip. A live
    // comparison must not accept an older valid prefix.
    let old = try branch.block(height - 1)
    await #expect(throws: LightError.tip) {
      _ = try await RegtestHeaders.pair(height: height - 1, block: old)
    }
    // An unknown transaction has no inclusion proof. A malformed ID is
    // rejected on the client before constructing the route.
    await #expect(throws: IdentityError.invalid("PROOF_UNAVAILABLE")) {
      _ = try await api.inclusion(String(repeating: "00", count: 32), site: .ge)
    }
    await #expect(throws: LabError.malformed) {
      _ = try await api.inclusion("invalid", site: .ge)
    }
  }

  // Reject noncanonical lengths, a CompactSize overrun at the page limit,
  // a nonminimal push and an oversized offline file.
  @Test func boundedRegtestReader() throws {
    for bytes: [UInt8] in [
      [0xfd, 252, 0], [0xfe, 255, 255, 0, 0], [0xff], [0xfd, 253], [0xfd, 209, 7],
    ] {
      var cursor = BlockCursor(bytes)
      #expect(throws: LightError.encoding) { _ = try cursor.size(upTo: 2000) }
    }
    var edge = BlockCursor([0xfd, 208, 7])
    #expect(try edge.size(upTo: 2000) == 2000)
    var header = BlockCursor([0x4c, 1, 2])
    #expect(throws: LightError.output) { _ = try header.push() }
    let bytes = Data(repeating: 0, count: PublicExample.maxBytes + 1)
    #expect(throws: LightError.encoding) { _ = try PublicExample.check(bytes) }
  }
#endif

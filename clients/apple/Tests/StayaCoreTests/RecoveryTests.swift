#if os(macOS)
  import Foundation
  import Testing
  @testable import StayaCore

  func isolatedSite(_ site: Site, _ action: String) throws {
    _ = try isolatedLab([action, site.rawValue])
  }

  @discardableResult
  func isolatedLab(_ arguments: [String], status: Int32 = 0) throws -> String {
    let env = ProcessInfo.processInfo.environment
    guard env["STAYA_LAB_BASE"] == "35760", let engine = env["STAYA_LAB_PYTHON"],
      let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity.")
    else { throw LabError.denied }
    let process = Process()
    process.currentDirectoryURL =
      URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../../../network").standardizedFileURL
    process.executableURL = URL(fileURLWithPath: engine)
    process.arguments = ["-I", "-B", "lab.py"] + arguments
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == status else { throw LabError.unexpected }
    return String(decoding: data, as: UTF8.self)
  }

  // The operator is paused before new proofs exist. Rebuild its index from a
  // collar and confirmed names. Then stop the original service and verify again.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"))
  func emptyPeerRecovery() async throws {
    let service = WalletNetwork()
    let sid = UUID().uuidString.prefix(7).lowercased()
    let f = isolatedFile("recovery")
    defer { try? FileManager.default.removeItem(at: f) }
    let password = UUID().uuidString
    let vault = try WalletFile(passphrase: password)
    var h = try Household(
      handle: "joy-" + sid, display: "Joy", petHandle: "kai-" + sid,
      petDisplay: "Kai", species: "turtle", publish: true, authorizeRenewals: true)
    try isolatedSite(.am, "pause")
    defer { try? isolatedSite(.am, "resume") }
    let grant = try await service.fund(#require(h.funding))
    try h.funded(grant)
    try vault.save(h, to: f)
    let request = try #require(h.pending)
    let committed = try await service.send(request)
    #expect(!committed.mirrored)
    // No local receipt was saved. Recover the encrypted pending request and
    // deliver exactly those bytes again without generating another signature.
    let (reopened, restored) = try WalletFile.open(Data(contentsOf: f), passphrase: password)
    h = try await service.resume(restored, vault: reopened, file: f)
    #expect(h.lastReceipt?.names.map(\.txid) == committed.names.map(\.txid))
    let tag = try h.collar(instance: h.tagIDs[0])
    let home = try await service.passport(tag, site: .ge)
    try isolatedSite(.am, "resume")
    await #expect(throws: IdentityError.unavailable("CONTROLLER_PROOF_UNAVAILABLE")) {
      try await service.passport(tag, site: .am)
    }
    let fresh = try await service.recover(tag, site: .am)
    #expect(fresh.blockHash == home.blockHash)
    #expect(fresh.managers.map(\.actor) == [h.ownerID])
    try isolatedSite(.ge, "pause")
    defer { try? isolatedSite(.ge, "resume") }
    let copy = try await service.passport(tag, site: .am)
    #expect(copy.actorID == h.petID)
    #expect(copy.display == "Kai")
    #expect(copy.species == "turtle")
    #expect(copy.revision == home.revision)
    // Use the HTTP document as data only. No UI rendering or browser automation.
    let address = try #require(URL(string: tag.url(.am)))
    let (data, response) = try await URLSession.shared.data(from: address)
    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    let html = String(decoding: data, as: UTF8.self)
    #expect(html.contains("Kai") && html.contains("Joy"))
    #expect(!html.contains("geolocation"))
    // An altered subject must fail on the same outpoint.
    let altered = try Collar(
      registration: tag.registration, index: tag.index, actor: h.ownerID, instance: tag.instance)
    await #expect(throws: IdentityError.invalid("REGISTRATION_MISMATCH")) {
      try await service.passport(altered, site: .am)
    }
    print("Cold peer restored the signed public profile", tag.url(.am))
  }
#endif

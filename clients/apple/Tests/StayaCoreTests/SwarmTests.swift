#if os(macOS)
  import Foundation
  import Testing
  @testable import StayaCore

  // A BEP 19 range is a slice of the exact file signed by the publisher.
  // Multipart, out-of-bounds and empty ranges never return the entire file.
  private func ranges(_ url: URL, expected data: Data) async throws {
    func get(_ range: String? = nil, method: String = "GET") async throws -> (Data, HTTPURLResponse)
    {
      var request = URLRequest(url: url)
      request.httpMethod = method
      request.setValue(range, forHTTPHeaderField: "Range")
      let (part, raw) = try await LoopbackTransport.http.data(for: request)
      let response = try #require(raw as? HTTPURLResponse)
      #expect(response.url == url)
      #expect(response.value(forHTTPHeaderField: "X-Staya-Lab") == "synthetic")
      return (part, response)
    }
    let (empty, meta) = try await get(method: "HEAD")
    #expect(empty.isEmpty && meta.statusCode == 200)
    #expect(meta.value(forHTTPHeaderField: "Content-Length") == String(data.count))
    #expect(meta.value(forHTTPHeaderField: "Accept-Ranges") == "bytes")
    let count = data.count
    for (value, lower, upper) in [
      ("bytes=0-0", 0, 1), ("bytes=7-15", 7, 16),
      ("bytes=-1", count - 1, count), ("bytes=1-", 1, count),
      ("bytes=\(count - 1)-\(count + 7)", count - 1, count),
    ] {
      let (slice, reply) = try await get(value)
      #expect(reply.statusCode == 206)
      #expect(
        reply.value(forHTTPHeaderField: "Content-Range") == "bytes \(lower)-\(upper - 1)/\(count)")
      #expect(slice == data[lower..<upper])
    }
    for bad in ["bytes=1-0", "bytes=\(count)-", "bytes=-0", "bytes=-", "bytes=0-0,2-3"] {
      let (body, reply) = try await get(bad)
      #expect(reply.statusCode == 416 && body.isEmpty)
      #expect(reply.value(forHTTPHeaderField: "Content-Range") == "bytes */\(count)")
    }
    let (head, reply) = try await get("bytes=0-2", method: "HEAD")
    #expect(head.isEmpty && reply.statusCode == 200)
    #expect(reply.value(forHTTPHeaderField: "Content-Length") == String(count))
  }

  // Both types of public objects are range-readable from the replica. Explicit
  // access to the same bytes suffices even with the origin HTTP and relay down.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"))
  func webSeedEndpoints() async throws {
    let service = WalletNetwork()
    let suffix = String(UUID().uuidString.prefix(7)).lowercased()
    var h = try Household(handle: "seed-" + suffix, display: "Seed", publish: true)
    try h.funded(try await service.fund(#require(h.funding)))
    let pending = try #require(h.pending)
    try h.confirmed(try await service.send(pending))
    let manifest = try #require(pending.changes.first).publication.manifest
    let digest = try manifest.id()
    let reader = ArchiveReader()
    // Make the optional archive cross a BEP 52 piece boundary.
    if ProcessInfo.processInfo.environment["STAYA_SWARM"] == "1" {
      for n in 1...4 {
        let note = try Note.draft(
          "Piece \(n) \(suffix) " + String(repeating: "s", count: 4_000), to: .ge)
        try await LabClient().publish(note, to: .ge)
      }
    }
    try isolatedLab(["anchor", "ge"])
    try isolatedLab(["replicate", "ge"])
    try isolatedSite(.ge, "pause")
    defer { try? isolatedSite(.ge, "resume") }
    let archive = try await reader.restore(.ge, via: .am)
    let row = try #require(archive.entries.last)
    let locator = try #require(row.locators["data"])
    for (path, hash) in [(locator.path, locator.sha256), ("objects/" + digest, digest)] {
      let result = try await reader.read(path, via: .am)
      let bytes = try #require(result)
      #expect(LabHash.sha(Array(bytes)).hex == hash)
      let url = try #require(URL(string: "http://127.0.0.1:\(Site.am.port)/staya/v1/" + path))
      try await ranges(url, expected: bytes)
      let extra = try #require(URL(string: url.absoluteString + "?source=other"))
      let (_, raw) = try await LoopbackTransport.http.data(from: extra)
      #expect((raw as? HTTPURLResponse)?.statusCode == 400)
    }
    guard ProcessInfo.processInfo.environment["STAYA_SWARM"] == "1" else { return }
    #expect(locator.bytes > 16_384)
    try transfers([], sha256: locator.sha256, selection: row.root, file: "data")
    try transfers(
      ["--manifest", h.ownerName], sha256: digest,
      selection: #require(h.lastReceipt?.names.first?.txid), file: digest)
  }

  private struct Report: Decodable {
    let magnet, infohash_v2, sha256, selected_by, verified_by: String
    let cache_seed: Bool
    let bytes, cache_peer_bytes, webseed_bytes, peer_bytes, peer_uploaded: Int
  }

  // With the optional native library, both the verified GET and the fresh
  // WebSeed file really upload to a tracker-free consumer over TCP. Mutate
  // only this disposable cache and require refusal before any new seeding.
  private func transfers(_ args: [String], sha256: String, selection: String, file: String) throws {
    let env = ProcessInfo.processInfo.environment
    guard env["STAYA_LAB_BASE"] == "35760", let engine = env["STAYA_LAB_PYTHON"],
      let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity.")
    else { throw LabError.denied }
    func invoke(status: Int32 = 0) throws -> Data {
      let process = Process()
      process.currentDirectoryURL =
        URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("../../../../network").standardizedFileURL
      process.executableURL = URL(fileURLWithPath: engine)
      process.arguments = ["-I", "-B", "swarm.py", "ge", "--via", "am"] + args
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      try process.run()
      let result = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      try #require(process.terminationStatus == status, "\(String(decoding: result,as: UTF8.self))")
      return result
    }
    let report = try JSONDecoder().decode(Report.self, from: invoke())
    #expect(report.selected_by == selection && report.verified_by == "ge")
    #expect(report.cache_seed && report.sha256 == sha256)
    #expect(report.magnet == "magnet:?xt=urn:btmh:1220" + report.infohash_v2)
    #expect(report.infohash_v2 != sha256 && report.infohash_v2.count == 64)
    #expect(report.bytes > 0 && report.cache_peer_bytes == report.bytes)
    #expect(report.webseed_bytes == report.bytes && report.peer_bytes == report.bytes)
    #expect(report.peer_uploaded >= report.bytes)
    let folder = URL(fileURLWithPath: state).appendingPathComponent("ge/swarm/" + sha256)
    let cached = folder.appendingPathComponent(file)
    let original = try Data(contentsOf: cached)
    #expect(LabHash.sha(Array(original)).hex == sha256)
    let meta = folder.appendingPathComponent("public.torrent")
    let originalInfo = try Data(contentsOf: meta)
    #expect(originalInfo.range(of: Data("url-list".utf8)) == nil)
    #expect(originalInfo.range(of: Data("127.0.0.1".utf8)) == nil)
    var corrupted = original
    corrupted[0] ^= 1
    try corrupted.write(to: cached, options: .atomic)
    defer { try? original.write(to: cached, options: .atomic) }
    let error = try invoke(status: 1)
    #expect(String(decoding: error, as: UTF8.self) == "Transfer refused: CONTENT_MISMATCH\n")
    #expect(try Data(contentsOf: cached) == corrupted)
    #expect(try Data(contentsOf: meta) == originalInfo)
    print("Verified offline-origin transfer", file == "data" ? "archive" : "manifest", report.bytes)
  }
#endif

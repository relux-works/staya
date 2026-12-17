#if os(macOS)
  import Foundation
  import Testing
  @testable import StayaCore

  // Exercise live SLSC commitments on two nodes. Importing public packs never
  // publishes their contents into the receiving operator's own room.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_RECOVERY"] == "1"))
  func independentArchive() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity."),
      env["STAYA_LAB_BASE"] == "35760"
    else { throw LabError.denied }
    let root = URL(fileURLWithPath: state)
    let reader = ArchiveReader()
    let live = LabClient()
    _ = try isolatedLab(["anchor", "ge"])
    let first = try await reader.restore(.ge, via: .ge)
    let newNote = try Note.draft("Archived locally\nsecond line 🐾", to: .ge)
    try await live.publish(newNote, to: .ge)
    _ = try isolatedLab(["anchor", "ge"])
    let last = try Note.draft("Third public point", to: .ge)
    try await live.publish(last, to: .ge)
    _ = try isolatedLab(["anchor", "ge"])
    let source = try await reader.restore(.ge, via: .ge, prior: first)
    let copy = try isolatedLab(["replicate", "ge"])
    #expect(copy.contains(source.digest))
    let again = try isolatedLab(["replicate", "ge"])
    #expect(again.contains("\"inserted\":0"))
    let peer = try await reader.restore(.ge, via: .am)
    #expect(peer.events == source.events)
    #expect(peer.digest == source.digest && peer.head == source.head)
    #expect(peer.height == source.height && peer.block == source.block)
    #expect(Set(peer.events.map(\.id)) == Set(first.events.map(\.id) + [newNote.id, last.id]))
    #expect(!((try await live.load(.am)).items.contains { $0.event.id == newNote.id }))
    #expect(throws: LabError.stale) { try first.compare(to: source) }
    // Every typed locator supplies exactly the committed octets. Verify
    // them through the remote store, independently of full-pack decoding.
    let lastRow = try #require(peer.entries.last)
    for (kind, info) in lastRow.locators {
      let fetched = try await reader.read(info.path, via: .am)
      let bytes = try #require(fetched)
      #expect(bytes.count == info.bytes && LabHash.sha(Array(bytes)).hex == info.sha256)
      if kind == "data" { #expect(bytes.last == 10) }
    }
    let data = try await reader.read("archives/" + lastRow.root, via: .am)
    let valid = try JSONDecoder().decode(ArchivePack.self, from: #require(data))
    let parent = peer.entries[peer.entries.count - 2].announcement_id
    try lastRow.verify(valid, origin: .ge, previous: parent)
    // A known pack under a different parent, another confirmation block
    // or a copied announcement with changed text must not validate.
    #expect(throws: LabError.signature) { try lastRow.verify(valid, origin: .ge, previous: nil) }
    let badReceipt = ArchivePack(
      descriptor: valid.descriptor, announcement: valid.announcement,
      events: valid.events, txid: valid.txid, block_hash: String(repeating: "0", count: 64))
    #expect(throws: LabError.signature) {
      try lastRow.verify(badReceipt, origin: .ge, previous: parent)
    }
    let a = valid.announcement
    let modified = Note(
      id: a.id, pubkey: a.pubkey, created_at: a.created_at, kind: a.kind,
      tags: a.tags, content: a.content + "!", sig: a.sig)
    let badSignature = ArchivePack(
      descriptor: valid.descriptor, announcement: modified,
      events: valid.events, txid: valid.txid, block_hash: valid.block_hash)
    #expect(throws: LabError.signature) {
      try lastRow.verify(badSignature, origin: .ge, previous: parent)
    }
    // The public index remains available after both services restart. Later
    // live posts are not part of the previous signed head.
    let tail = try Note.draft("Unanchored tail", to: .ge)
    try await live.publish(tail, to: .ge)
    try isolatedLab(["down"])
    try isolatedLab(["up"])
    try isolatedSite(.ge, "pause")
    defer { try? isolatedSite(.ge, "resume") }
    let offline = try await reader.restore(.ge, via: .am, prior: source)
    #expect(offline.digest == peer.digest && !offline.events.contains(tail))
    let report = try isolatedLab(["rebuild", "ge", "--via", "am"])
    #expect(report.contains(peer.digest))
    let export = root.appendingPathComponent("am/rebuild/ge/\(peer.head).ndjson")
    let file = try Data(contentsOf: export)
    #expect(try peer.ndjson == file)
    let ids = try file.split(separator: 10).map { try JSONDecoder().decode(Note.self, from: $0).id }
    #expect(ids == peer.events.map(\.id))
    // Remove just the middle pack from the test stores. A cumulative later
    // snapshot cannot justify silently hiding the gap. Keep the old export.
    let i = source.entries.count - 2
    let gap = source.entries[i]
    let sequence = gap.seq
    let files = [
      root.appendingPathComponent("ge/archives/\(String(format:"%08d",sequence)).json"),
      root.appendingPathComponent("ge/roots/\(gap.root).json"),
      root.appendingPathComponent("am/replicas/ge/roots/\(gap.root).json"),
    ]
    let saved = try files.map { try Data(contentsOf: $0) }
    defer { for (f, data) in zip(files, saved) { try? data.write(to: f, options: .atomic) } }
    for f in files { try FileManager.default.removeItem(at: f) }
    await #expect(throws: ArchiveError.gaps([sequence])) {
      try await reader.restore(.ge, via: .am)
    }
    let missing = try isolatedLab(["rebuild", "ge", "--via", "am"], status: 2)
    #expect(missing.contains("\"missing\":[\(sequence)]") && missing.contains("ARCHIVE_GAP"))
    #expect(try Data(contentsOf: export) == file)
    // A different retained pack cannot stand in for the missing root.
    let bad = try Data(
      contentsOf: root.appendingPathComponent(
        "am/replicas/ge/roots/\(source.entries[i-1].root).json"))
    try bad.write(to: files[2], options: .atomic)
    await #expect(throws: ArchiveError.invalid(sequence)) {
      try await reader.restore(.ge, via: .am)
    }
    for (f, data) in zip(files, saved) { try data.write(to: f, options: .atomic) }
    let after = try await reader.restore(.ge, via: .am, prior: source)
    #expect(after.digest == peer.digest && after.events == peer.events)
  }
#endif

#if os(macOS) && STAYA_FIELD_EXAMPLE
  import Foundation
  import Testing
  @testable import StayaCore

  // Generate only on a dedicated empty lab. The device must be able to
  // verify the public inputs, including registration and update, entirely
  // offline. No wallet, collar serial or personal Nostr author enters the file.
  @Test func publicFieldExample() async throws {
    let env = ProcessInfo.processInfo.environment
    guard let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity.verify."),
      env["STAYA_LAB_BASE"] == "35760"
    else { throw LabError.denied }
    let file = URL(fileURLWithPath: state).deletingLastPathComponent().appendingPathComponent(
      "StayaSample.json")
    let api = WalletNetwork()
    var h = try Household(
      handle: "staya/ivan", display: "Ivan", petHandle: "staya/rex", petDisplay: "Rex",
      publish: true)
    try h.funded(try await api.fund(#require(h.funding)))
    try h.confirmed(try await api.send(#require(h.pending)))
    let ref = try h.collar(instance: nil)
    let before = try await api.passport(ref, site: .ge)
    h = try h.changingStatus(.returned)
    try h.confirmed(try await api.send(#require(h.pending)))
    for site in Site.allCases { try isolatedLab(["anchor", site.rawValue]) }
    let after = try await api.passport(ref, site: .am)
    let headers = try await RegtestHeaders.pair(height: after.height, block: after.blockHash)
    let reader = ArchiveReader()
    var rooms = [FieldPacket.Room]()
    for site in Site.allCases {
      let index = try await reader.index(site, via: site)
      let entry = try #require(index.directory.payload.entries.first)
      let body = try await reader.read("archives/" + entry.root, via: site)
      let pack = try JSONDecoder().decode(ArchivePack.self, from: #require(body))
      let proof = try await api.inclusion(entry.receipt.txid, site: site)
      rooms.append(.init(source: site, directory: index.directory, pack: pack, proof: proof))
    }
    let first = try await api.inclusion(ref.registration, site: .ge)
    let next = try await api.inclusion(after.subject.txid, site: .am)
    let example = FieldPacket(
      type: FieldPacket.kind, block: after.blockHash, height: after.height,
      pages: headers.pages, initial: before, current: after, first: first, next: next, rooms: rooms)
    let bytes = try archiveBytes(example)
    for secret in [h.owner.seed, h.owner.recovery, h.owner.inbox, try #require(h.pet).seed] {
      #expect(bytes.range(of: Data(secret.base64EncodedString().utf8)) == nil)
      #expect(bytes.range(of: Data(secret.hex.utf8)) == nil)
    }
    try isolatedLab(["down"])
    let opened = try PublicExample.check(bytes)
    #expect(opened.name == h.petName && opened.display == "Rex" && opened.status == "returned")
    #expect(opened.height == after.height && opened.rooms.map(\.site) == [.ge, .am])
    #expect(opened.rooms.allSatisfy { !$0.notes.isEmpty })
    #expect(opened.registered < opened.updated && opened.updated <= opened.height)
    // Substituting one authentic proof for another, damaging a branch or adding
    // extra data must fail before publishing a partial screen.
    var mixed = example
    mixed.rooms[0].proof = mixed.rooms[1].proof
    #expect(throws: LightError.path) { try PublicExample.check(archiveBytes(mixed)) }
    mixed = example
    mixed.next.siblings[0] = String(repeating: "00", count: 32)
    #expect(throws: LightError.path) { try PublicExample.check(archiveBytes(mixed)) }
    mixed = example
    mixed.pages[0][16] ^= 0x10
    #expect(throws: LightError.link) { try PublicExample.check(archiveBytes(mixed)) }
    #expect(throws: LightError.encoding) { try PublicExample.check(bytes + Data([10])) }
    try bytes.write(to: file, options: .withoutOverwriting)
    print(
      "Offline public record", opened.height, opened.name, opened.registered, opened.updated,
      opened.rooms.map { $0.notes.count }, bytes.count, LabHash.sha(Array(bytes)).hex)
  }
#endif

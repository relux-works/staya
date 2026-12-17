import Foundation
import Testing

@testable import StayaCore

// Two authentic envelopes with the wrong locator or bytes must never be
// confused with a selected manifest. A discovery key cannot write to Walks.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_POSTING"] == "1"))
func registeredManifestOverNostr() async throws {
  let label = "staya/hint-" + UUID().uuidString.prefix(7).lowercased()
  let wallet = WalletNetwork()
  let relay = LabClient()
  let file = isolatedFile("manifest-key")
  defer { try? FileManager.default.removeItem(at: file) }
  let vault = try WalletFile(passphrase: UUID().uuidString)
  func save(_ h: Household) async throws -> Household {
    try await wallet.resume(h, vault: vault, file: file)
  }
  let start = try await save(
    Household(handle: label, display: "Test", publish: true, authorizeRenewals: true))
  #expect(!start.discoversManifest)
  #expect(throws: IdentityError.noConsent) {
    _ = try start.setDiscovery(enabled: true, consent: false)
  }
  await #expect(throws: IdentityError.invalid("NO_DISCOVERY_KEY")) {
    _ = try await relay.readManifest(label, via: .am)
  }
  let owner = try await save(start.setDiscovery(enabled: true, consent: true))
  #expect(owner.postKey == nil)
  #expect(throws: LabError.denied) {
    _ = try owner.queuePost(
      "No implied scope", to: .ge, mirror: false, archive: false, consent: true)
  }
  let current = try await wallet.manager(label, from: .ge)
  let hint = try #require(current.publication.nostr)
  let envelope = try current.publication.manifest.bytes()
  #expect(envelope.count > 4096)
  await #expect(throws: IdentityError.missing) { _ = try await relay.readManifest(label, via: .am) }
  let event = try owner.manifestEvent(current.publication)
  let selected: ManifestSelection = try await wallet.call("discovery/" + label, site: .ge)
  let checked = try await selected.checked(.ge, name: label)
  #expect(try selected.accept(event, author: checked).bytes == Data(envelope))
  #expect(
    event.kind == 30079 && event.pubkey == hint && event.tags.first == ["d", "seallink-manifest"])
  // The relay checks exact canonical bytes, even under the selected key.
  let altered = try owner.discoverySignature(
    kind: 30079, tags: event.tags, content: event.content + "\n", at: event.created_at)
  await #expect(throws: LabError.rejected("restricted: invalid manifest selection")) {
    try await relay.sendNote(altered, to: .ge, proof: owner)
  }
  #expect(throws: LabError.signature) { try selected.accept(altered, author: checked) }
  // An otherwise valid locator fails on a connection authenticated by the shared demo writer.
  await #expect(throws: LabError.rejected("auth-required: authenticate the author")) {
    try await relay.sendNote(event, to: .ge, proof: nil)
  }
  let wrongTag = try owner.discoverySignature(
    kind: 30079, tags: [["d", "seallink-card"]], content: event.content, at: event.created_at)
  await #expect(throws: LabError.rejected("restricted: invalid manifest selection")) {
    try await relay.sendNote(wrongTag, to: .am, proof: owner)
  }
  #expect(throws: LabError.denied) { try selected.accept(wrongTag, author: checked) }
  for site in Site.allCases {
    try await relay.publishManifest(owner, to: site)
    let received = try await relay.readManifest(label, via: site)
    #expect(received.bytes == Data(envelope))
    #expect(try received.address == current.publication.manifest.id())
    #expect(received.author == hint && received.actor == owner.ownerID)
    let feed = try await relay.load(site)
    #expect(feed.items.allSatisfy { $0.event.kind == 1 })
  }
  // A duplicate is idempotent. A correctly signed earlier publication
  // cannot replace the latest value for an address.
  let old = try owner.discoverySignature(
    kind: 30079, tags: event.tags, content: event.content,
    at: event.created_at - 20)
  let latest = try await relay.manifestCandidate(author: hint, via: .am)
  try await relay.sendNote(latest, to: .am, proof: owner)
  await #expect(throws: LabError.rejected("restricted: superseded manifest")) {
    try await relay.sendNote(old, to: .am, proof: owner)
  }
  #expect(try await relay.manifestCandidate(author: hint, via: .am) == latest)
  #if os(macOS)
    try isolatedSite(.ge, "pause")
    do {
      defer { try? isolatedSite(.ge, "resume") }
      let peer = try await relay.readManifest(label, via: .am)
      #expect(peer.bytes == Data(envelope))
    }
  #endif
  // Rotating or retiring a hint invalidates current selection even if a
  // relay still retains the earlier publicly advertised bytes.
  let changed = try await save(owner.renew())
  let newProfile = try await wallet.manager(label, from: .ge)
  #expect(newProfile.publication.nostr != hint)
  // A correctly signed old envelope and its fresh Nostr wrapping both
  // fail against the newly mined name and manifest selection.
  let staleCandidate = try await relay.manifestCandidate(author: hint, via: .am)
  let replaced: ManifestSelection = try await wallet.call("discovery/" + label, site: .am)
  let activeAuthor = try await replaced.checked(.am, name: label)
  #expect(throws: LabError.denied) { try replaced.accept(staleCandidate, author: activeAuthor) }
  let rewrapped = try changed.discoverySignature(
    kind: 30079, tags: event.tags,
    content: event.content, at: Int(Date().timeIntervalSince1970))
  #expect(throws: LabError.signature) { try replaced.accept(rewrapped, author: activeAuthor) }
  await #expect(throws: IdentityError.missing) { _ = try await relay.readManifest(label, via: .am) }
  await #expect(throws: LabError.rejected("restricted: invalid manifest selection")) {
    try await relay.sendNote(event, to: .ge, proof: owner)
  }
  try await relay.publishManifest(changed, to: .am)
  let next = try await relay.readManifest(label, via: .am)
  #expect(next.bytes != Data(envelope))
  let retired = try await save(changed.setDiscovery(enabled: false, consent: true))
  #expect(!retired.discoversManifest)
  await #expect(throws: IdentityError.invalid("NO_DISCOVERY_KEY")) {
    _ = try await relay.readManifest(label, via: .am)
  }
  print("Channel 3", label, envelope.count, next.bytes.count, "rotation, retirement and mirror")
}

import Foundation
import Testing

@testable import StayaCore

// Public fields cannot be staged without consent. The individual SEAL keys
// and the physical output key must be distinct across the household.
@Test func consentAndSeparation() throws {
  #expect(throws: IdentityError.noConsent) {
    try Household(handle: "lee", display: "Lee", publish: false)
  }
  let account = try Household(
    handle: "lee", display: "Lee", petHandle: "toby", petDisplay: "Toby", publish: true)
  let offer = try #require(account.funding)
  #expect(Set(offer.recipients.map(\.pubkey)).count == 2)
  #expect(Set(offer.recipients.map(\.actor)).count == 2)
  let pub = try account.owner.publication()
  let encoded = try JSONEncoder().encode(pub)
  let text = String(decoding: encoded, as: UTF8.self)
  #expect(!text.contains(account.owner.seed.base64EncodedString()))
  #expect(!text.contains(account.owner.recovery.base64EncodedString()))
  #expect(!text.contains(account.owner.inbox.base64EncodedString()))
}

struct PersonReply: Decodable, Sendable {
  let actor: String
  let revision: Int
  let source: String
  let registration: String
}

// Exercise actual native signing and duplicate delivery through the isolated two-peer lab.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_WALLET"] == "1"))
func registerHousehold() async throws {
  let transport = WalletNetwork()
  let suffix = String(UUID().uuidString.prefix(8)).lowercased()
  var h = try Household(
    handle: "lee-" + suffix, display: "Lee", petHandle: "toby-" + suffix, petDisplay: "Toby",
    publish: true)
  let offer = try #require(h.funding)
  let reply = try await transport.fund(offer)
  let duplicate = try await transport.fund(offer)
  #expect(reply.funding == duplicate.funding)
  try h.funded(reply)
  let batch = try #require(h.pending)
  let published = try await transport.send(batch)
  #expect(published.mirrored)
  let retried = try await transport.send(batch)
  #expect(retried.names.map(\.txid) == published.names.map(\.txid))
  try h.confirmed(retried)
  #expect(!h.awaitingReceipt)
  let remote: PersonReply = try await transport.call("person/lee-" + suffix, site: .am)
  #expect(remote.actor == h.ownerID)
  #expect(remote.registration == h.owner.registration?.txid)
  #expect(remote.revision == 1)
  #expect(remote.source == "am")
  let tag = try h.collar(instance: h.tagIDs[0])
  let card = try await transport.passport(tag, site: .am)
  #expect(card.managers.map(\.actor) == [h.ownerID])
  #expect(card.status == "normal")
  #expect(card.epoch == 1)
  #expect(card.source == "am")
  let second = try h.addTag()
  h = second
  try h.confirmed(try await transport.send(#require(h.pending)))
  let tag2 = try h.collar(instance: h.tagIDs[1])
  h = try h.changingStatus(.lost)
  try h.confirmed(try await transport.send(#require(h.pending)))
  let lost = try await transport.passport(tag, site: .ge)
  #expect(lost.status == "lost")
  #expect(lost.actorID == card.actorID)
  h = try h.retireTag(h.tagIDs[0])
  try h.confirmed(try await transport.send(#require(h.pending)))
  await #expect(throws: IdentityError.invalid("TAG_RETIRED")) {
    try await transport.passport(tag, site: .am)
  }
  h = try h.changingStatus(.returned)
  try h.confirmed(try await transport.send(#require(h.pending)))
  let returned = try await transport.passport(tag2, site: .am)
  #expect(returned.status == "returned")
  #expect(returned.managers.map(\.actor) == [h.ownerID])
  #expect(returned.revision == 5)
  print("Public regtest collar", tag2.url(.am))
  print("Public enrollment", h.ownerName, h.petName ?? "-", remote.registration)
}

// URL and NFC wire round trips agree across origins. Reject aliases and extra data.
@Test func collarEncoding() throws {
  let first = String(repeating: "a1", count: 32)
  let actor = String(repeating: "b2", count: 32)
  let marker = Data(repeating: 3, count: 16).url64
  for instance: String? in [nil, marker] {
    let tag = try Collar(registration: first, index: 0x0302_0104, actor: actor, instance: instance)
    for site in Site.allCases {
      #expect(try Collar(ndef: tag.ndef(site)) == tag)
      #expect(try Collar(locator: tag.url(site)) == tag)
    }
    let token = String(tag.path.split(separator: "/")[4])
    let bytes = try Data(canonical: token, length: 68)
    #expect(Array(bytes[32..<36]) == [3, 2, 1, 4])
    for bad in [
      tag.path + "?x=1", tag.path + "/", tag.path + "=",
      tag.path.replacingOccurrences(of: "nmc-regtest", with: "nmc-main"),
      "https://unknown.example" + tag.path,
    ] {
      #expect(throws: LabError.malformed) { try Collar(locator: bad) }
    }
    #expect(throws: LabError.malformed) { try Collar(ndef: tag.ndef(.am).dropLast()) }
  }
}

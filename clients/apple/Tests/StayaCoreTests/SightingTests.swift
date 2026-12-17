import CryptoKit
import Foundation
import Testing

@testable import StayaCore

private func sample(_ receiver: Identity, ticket: Collar) -> Sighting {
  Sighting(
    type: "staya-sighting/1", locator: ticket.path, recipient: receiver.id,
    revision: 1, text: "Near the west gate · synthetic", sent_at: 1_700_000_000)
}

// Only the selected device can read the note, even when the delivery store is copied.
@Test func privateNote() throws {
  let x = try Identity(handle: "max", display: "Max", pet: false)
  let y = try Identity(handle: "lee", display: "Lee", pet: false)
  let tag = try Collar(
    registration: String(repeating: "00", count: 32), index: 0, actor: x.id, instance: nil)
  let plain = sample(x, ticket: tag)
  let encrypted = try ReportEnvelope.seal(plain, to: x.inboxKey)
  let opened = try ReportEnvelope.open(encrypted, with: x)
  #expect(opened.text == plain.text)
  #expect(!encrypted.contains(plain.text))
  #expect(throws: LabError.denied) { try ReportEnvelope.open(encrypted, with: y) }
  var pieces = encrypted.components(separatedBy: ".")
  pieces[4] = Data(repeating: 0, count: 16).url64
  do {
    _ = try ReportEnvelope.open(pieces.joined(separator: "."), with: x)
    Issue.record("Accepted a changed GCM tag")
  } catch CryptoKitError.authenticationFailure {}
  #expect(throws: LabError.malformed) { try ReportEnvelope.open("wrong", with: x) }
}

#if os(macOS)
  // Exercise the actual Web Crypto module under Node, independent of the browser and UI.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_WEBCRYPTO"] == "1"))
  func webCryptoToSwift() throws {
    let owner = try Identity(handle: "owner", display: "Owner", pet: false)
    let tag = try Collar(
      registration: String(repeating: "aa", count: 32), index: 0, actor: owner.id, instance: nil)
    let plain = sample(owner, ticket: tag)
    let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let process = Process()
    process.currentDirectoryURL =
      dir.appendingPathComponent("../../../../network").standardizedFileURL
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = [
      "node", "--input-type=module", "-e",
      "import {encrypt} from './finder.mjs'; process.stdout.write(await encrypt(process.argv[1],process.argv[2],JSON.parse(process.argv[3])))",
      try owner.inboxKey, owner.id,
      String(decoding: try JSONEncoder().encode(plain), as: UTF8.self),
    ]
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let jwe = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    process.waitUntilExit()
    #expect(process.terminationStatus == 0)
    let opened = try ReportEnvelope.open(jwe, with: owner)
    #expect(opened.text == plain.text)
    #expect(opened.recipient == owner.id)
  }
#endif

// Anonymous report via the alternate site, one recipient, idempotent queueing.
// The site must reject a newer revision and a returned pet before storing a new note.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_SIGHTING"] == "1"))
func reportJourney() async throws {
  let net = WalletNetwork()
  let suffix = UUID().uuidString.prefix(6).lowercased()
  let key = try WalletFile(passphrase: UUID().uuidString)
  let f = isolatedFile("found")
  defer { try? FileManager.default.removeItem(at: f) }
  let wallet = try Household(
    handle: "alex-" + suffix, display: "Alex", petHandle: "spot-" + suffix, petDisplay: "Spot",
    publish: true, authorizeRenewals: true)
  var home = try await net.resume(wallet, vault: key, file: f)
  let tag = try home.collar(instance: home.tagIDs[0])
  let card = try await net.passport(tag, site: .am)
  let manager = try #require(card.managers.first)
  let text = "Only for Alex / local test 54923"
  let initial = await net.mailbox(home)
  #expect(initial.messages.isEmpty)
  #expect(initial.unavailable.isEmpty)
  do {
    _ = try await net.report(
      text, locator: tag, card: card, recipient: manager, site: .am, consent: false)
    Issue.record("Expected explicit recipient consent")
  } catch let error as IdentityError { #expect(error == .noConsent) }
  let sealed = try net.message(text, ticket: tag, card: card, recipient: manager)
  let receipt = try await net.deliver(sealed, site: .am)
  let repeatID = try await net.deliver(sealed, site: .am)
  #expect(receipt == repeatID)
  let mailbox = await net.mailbox(home)
  #expect(mailbox.unavailable.isEmpty)
  #expect(mailbox.unreadable == 0)
  #expect(mailbox.messages.count == 1)
  #expect(mailbox.messages.first?.note.text == text)
  #expect(mailbox.messages.first?.site == .am)
  home = try await net.resume(home.changingStatus(.lost), vault: key, file: f)
  await #expect(throws: IdentityError.invalid("PROFILE_CHANGED")) {
    try await net.deliver(sealed, site: .am)
  }
  home = try await net.resume(home.changingStatus(.returned), vault: key, file: f)
  await #expect(throws: IdentityError.invalid("ALREADY_RETURNED")) {
    try await net.deliver(sealed, site: .am)
  }
  #expect(home.petState == .returned)
  print("Sighting and replay checked via AM", tag.path)
}

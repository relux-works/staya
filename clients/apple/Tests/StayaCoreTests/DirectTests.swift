import CryptoKit
import Foundation
import Testing

@testable import StayaCore

// A holder assertion is a whole extract. The care and payee vocabularies
// are disjoint and real account or unrestricted medical fields are excluded.
@Test func selectedFieldsOnly() throws {
  try DisclosureKind.care.check(["routine": "Use the shaded path"])
  try DisclosureKind.payee.check([
    "beneficiary": "Sam", "method": "local-demo", "currency": "GEL", "reference": "DEMO-1",
  ])
  for bad in [[:], ["routine": ""], ["routine": "ok", "whole_record": "no"], ["currency": "AMD"]] {
    #expect(throws: LabError.denied) { try DisclosureKind.care.check(bad) }
  }
  #expect(throws: LabError.denied) {
    try DisclosureKind.payee.check([
      "beneficiary": "Sam", "method": "local-demo", "currency": "AMD", "reference": "real",
    ])
  }
}

#if os(macOS)
  // Run the independent Python verifier only on an isolated node pair. The
  // private bytes travel through a local pipe and never enter an HTTP request.
  private func reference(_ packet: DirectDocument) throws -> String {
    let env = ProcessInfo.processInfo.environment
    guard env["STAYA_LAB_BASE"] == "35760", let engine = env["STAYA_LAB_PYTHON"],
      let state = env["STAYA_LAB_DIR"], state.contains("/.temp/identity.")
    else { throw LabError.denied }
    let run = Process()
    run.currentDirectoryURL =
      URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("../../../../tools").standardizedFileURL
    let input = Pipe()
    let output = Pipe()
    run.executableURL = URL(fileURLWithPath: engine)
    run.arguments = ["-I", "-B", "check-opening.py"]
    run.standardInput = input
    run.standardOutput = output
    try run.run()
    try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(packet))
    try input.fileHandleForWriting.close()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    run.waitUntilExit()
    guard run.terminationStatus == 0 else { throw LabError.unexpected }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func matches(_ directory: URL, _ markers: [Data]) throws -> Set<Int> {
    let walker = try #require(
      FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    )
    var result = Set<Int>()
    while let item = walker.nextObject() as? URL {
      if item.lastPathComponent == "node" {
        walker.skipDescendants()
        continue
      }
      if try item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true {
        let bytes = try Data(contentsOf: item, options: .mappedIfSafe)
        for (i, marker) in markers.enumerated() where bytes.range(of: marker) != nil {
          result.insert(i)
        }
      }
    }
    return result
  }

  // Exercise direct encrypted file delivery between wallets. The issuer and
  // recipient each consult a different operator. A modified body, a changed
  // SMT path and audience substitution must all fail before use.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_DIRECT"] == "1"))
  func careAndPayee() async throws {
    let net = WalletNetwork()
    let label = UUID().uuidString.prefix(7).lowercased()
    let alpha = "owner-" + label
    let beta = "walker-" + label
    let a = isolatedFile("owner")
    let b = isolatedFile("walker")
    let control = isolatedFile("control")
    defer { for f in [a, b, control] { try? FileManager.default.removeItem(at: f) } }
    let keyA = try WalletFile(passphrase: UUID().uuidString)
    let keyB = try WalletFile(passphrase: UUID().uuidString)
    let initial = try await net.resume(
      Household(
        handle: alpha, display: "Owner", petHandle: "dog-" + label, petDisplay: "Sable",
        publish: true, authorizeRenewals: true), vault: keyA, file: a)
    let walker = try await net.resume(
      Household(
        handle: beta, display: "Walker", publish: true,
        authorizeRenewals: true), vault: keyB, file: b)
    let owner = try initial.applying(try await net.leases(for: initial))
    let marker = "Care-marker-" + UUID().uuidString
    let request = DirectDraft(
      kind: .care, handle: beta, purpose: "One walk",
      fields: ["routine": marker, "allergies": "None declared"])
    await #expect(throws: IdentityError.noConsent) {
      try await owner.commitSection(request, consent: false)
    }
    let authorization = try await owner.commitSection(request, consent: true)
    // A public-profile submission cannot attach any private record body. Use
    // an inert placeholder and check the original outpoint is still current.
    let batch = try #require(authorization.pending)
    let original = try #require(batch.changes.first)
    let pub = original.publication
    let injected = pub.records.map { record in
      record.section == Section.care
        ? SignedRecord(
          envelope: record.envelope, salt: record.salt, body: ["invalid": "placeholder"]) : record
    }
    let altered = Publication(
      name: pub.name, controller: pub.controller, roles: pub.roles, manifest: pub.manifest,
      records: injected)
    let attempt = Batch(
      operation: batch.operation,
      changes: [
        Change(
          publication: altered, commit: nil, transaction: original.transaction,
          renewals: original.renewals)
      ])
    await #expect(throws: IdentityError.invalid("WIRE_MEMBER")) { try await net.send(attempt) }
    #expect(try await net.leases(for: owner)[pub.name]?.txid == owner.pet?.outpoint?.txid)
    let care = try await net.resume(authorization, vault: keyA, file: a)
    await #expect(throws: IdentityError.noConsent) {
      try await care.exportSection(.care, consent: false)
    }
    let encrypted = try await keyA.saved(at: a).exportSection(.care, consent: true)
    #expect(encrypted.range(of: Data(marker.utf8)) == nil)
    #expect(throws: LabError.denied) { try owner.openSection(encrypted) }
    let decoded = try walker.openSection(encrypted)
    #expect(decoded.fields == request.fields && decoded.recipient == walker.ownerID)
    #expect(decoded.subject == care.petID)
    #expect(try reference(decoded) == "ADMIT/current")
    let fresh = try await decoded.status(site: .ge)
    #expect(fresh == .current)
    var changed = decoded
    changed.opening.body.fields.removeValue(forKey: "allergies")
    #expect(throws: LabError.signature) { try changed.verify() }
    #expect(try reference(changed) == "REFUSE/WIRE_VALUE")
    changed = decoded
    changed.opening.salt = String(repeating: "0", count: 64)
    #expect(throws: LabError.signature) { try changed.verify() }
    #expect(try reference(changed) == "REFUSE/WIRE_VALUE")
    changed = decoded
    changed.evidence.cert.proof.siblings = []
    #expect(throws: LabError.signature) { try changed.verify() }
    changed = decoded
    changed.presentation.recipient = owner.ownerID
    #expect(throws: LabError.signature) { try changed.verify() }
    var parts = String(decoding: encrypted, as: UTF8.self).components(separatedBy: ".")
    parts[4] = Data(repeating: 0, count: 16).url64
    do {
      _ = try walker.openSection(Data(parts.joined(separator: ".").utf8))
      Issue.record("Accepted a changed JWE authentication tag")
    } catch CryptoKitError.authenticationFailure {}

    // A different public section changes the path and head without replacing
    // the committed private extract. The old path itself is no longer current.
    let moved = try await net.resume(care.changingStatus(.lost), vault: keyA, file: a)
    #expect(try await decoded.status(site: .am) == .current)
    #expect(try reference(decoded) == "REFUSE/MANIFEST_MISMATCH")
    let refreshed = try walker.openSection(await moved.exportSection(.care, consent: true))
    #expect(try reference(refreshed) == "ADMIT/current")
    #expect(refreshed.presentation == decoded.presentation)
    #expect(refreshed.evidence.cert.head != decoded.evidence.cert.head)
    // A proven withdrawal changes future status. The delivered copy remains
    // readable and cannot be used as a request for the replacement.
    let empty = try await net.resume(moved.withdrawSection(.care), vault: keyA, file: a)
    #expect(empty.section(.care) == nil)
    #expect(try await decoded.status(site: .ge) == .withdrawn)
    #expect(try walker.openSection(encrypted).fields["routine"] == marker)
    await #expect(throws: IdentityError.conflict) {
      try await care.exportSection(.care, consent: true)
    }
    let first = DirectDraft(
      kind: .payee, handle: alpha, purpose: "Reimbursement",
      fields: [
        "beneficiary": "Walker", "method": "local-demo", "currency": "AMD", "reference": "DEMO-1",
      ])
    let vendor = try await net.resume(
      walker.commitSection(first, consent: true), vault: keyB, file: b)
    let old = try empty.openSection(await vendor.exportSection(.payee, consent: true))
    #expect(try await old.status(site: .ge) == .current)
    #expect(try reference(old) == "ADMIT/current")
    var revision = first
    revision.fields["reference"] = "DEMO-2"
    let next = try await net.resume(
      vendor.commitSection(revision, consent: true), vault: keyB, file: b)
    #expect(try await old.status(site: .ge) == .superseded)
    await #expect(throws: IdentityError.conflict) {
      try await vendor.exportSection(.payee, consent: true)
    }
    let current = try empty.openSection(await next.exportSection(.payee, consent: true))
    #expect(current.fields["reference"] == "DEMO-2")
    #expect(current.revision > old.revision && current.opening.salt != old.opening.salt)
    #expect(try await current.status(site: .am) == .current)

    // Inspect the isolated operator files and logs, excluding full-node
    // internals. The same reader must find every seeded marker in a decoy.
    let root = try #require(ProcessInfo.processInfo.environment["STAYA_LAB_DIR"])
    let samples = [marker, decoded.opening.salt, current.opening.salt].map { Data($0.utf8) }
    try FileManager.default.createDirectory(at: control, withIntermediateDirectories: false)
    try samples.reduce(Data(), +).write(to: control.appendingPathComponent("known"))
    #expect(try matches(control, samples) == [0, 1, 2])
    #expect(try matches(URL(fileURLWithPath: root), samples).isEmpty)

    // An offline operator cannot refresh the claim. The encrypted file is
    // still a signed snapshot and an independent current check is available.
    try isolatedSite(.am, "pause")
    defer { try? isolatedSite(.am, "resume") }
    await #expect(throws: IdentityError.unavailable("CURRENT_STATUS_UNAVAILABLE")) {
      try await current.status(site: .am)
    }
    #expect(try await current.status(site: .ge) == .current)
  }
#endif

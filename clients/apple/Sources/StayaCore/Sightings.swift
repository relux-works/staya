import CLabCrypto
import CryptoKit
import Foundation

extension Identity {
  // Separate, scope-specific transport key. It cannot sign a control record.
  var readerKey: String {
    get throws { try Array(NameKey(LabHash.derive(seed, "inbox-read")).pub.dropFirst()).hex }
  }
  func httpProof(site: Site, body: Data, now: Int) throws -> Note {
    let target = "http://127.0.0.1:\(site.port)/staya/v1/lab/inbox"
    return try Note.signed(
      kind: 27235,
      tags: [["u", target], ["method", "POST"], ["payload", LabHash.sha(Array(body)).hex]],
      content: "", now: now, seed: LabHash.derive(seed, "inbox-read"), identity: readerKey)
  }
}

public struct Sighting: Codable, Sendable {
  let type: String
  let locator: String
  let recipient: String
  public let revision: Int
  public let text: String
  public let sent_at: Int
  public var petID: String { (try? Collar(locator: locator).actor) ?? "" }
}

// RFC 7516 compact JWE and RFC 7518 §4.6.2, direct ECDH-ES with absent apu and apv.
// The supported curve, encryption method and header vocabulary are fixed.
enum ReportEnvelope {
  static func key(_ secret: SharedSecret) -> SymmetricKey {
    var bytes = Data([0, 0, 0, 1])
    bytes.append(secret.withUnsafeBytes { Data($0) })
    bytes.append(contentsOf: [0, 0, 0, 7])
    bytes.append(Data("A256GCM".utf8))
    bytes.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0])
    return SymmetricKey(data: Data(SHA256.hash(data: bytes)))
  }

  static func seal(_ note: Sighting, to inbox: String) throws -> String {
    try sealData(
      JSONEncoder().encode(note), to: inbox, recipient: note.recipient, type: "staya-sighting/1")
  }

  static func sealData(_ plain: Data, to inbox: String, recipient: String, type: String) throws
    -> String
  {
    let target = try P256.KeyAgreement.PublicKey(
      x963Representation: Data(canonical: inbox, length: 65))
    let sender = P256.KeyAgreement.PrivateKey()
    let point = sender.publicKey.x963Representation
    let epk: Wire = [
      "kty": "EC", "crv": "P-256", "x": .text(Data(point[1...32]).url64),
      "y": .text(Data(point[33...64]).url64),
    ]
    let header: Wire = [
      "alg": "ECDH-ES", "enc": "A256GCM", "typ": .text(type), "kid": .text(recipient),
      "epk": epk,
    ]
    let protected = try Data(header.bytes()).url64
    let shared = try sender.sharedSecretFromKeyAgreement(with: target)
    let box = try AES.GCM.seal(
      plain, using: key(shared), authenticating: Data(protected.utf8))
    let nonce = box.nonce.withUnsafeBytes { Data($0) }
    return [protected, "", nonce.url64, box.ciphertext.url64, box.tag.url64].joined(separator: ".")
  }

  static func openData(_ envelope: String, with owner: Identity, type: String, limit: Int) throws
    -> Data
  {
    guard envelope.utf8.count <= limit else { throw LabError.malformed }
    let fields = envelope.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard fields.count == 5, fields[1].isEmpty else { throw LabError.malformed }
    let raw = try Data(canonical: fields[0], length: fields[0].utf8.count * 6 / 8)
    let header = try JSONDecoder().decode(Wire.self, from: raw)
    guard case .object(let props) = header, props.count == 5, header["alg"] == "ECDH-ES",
      header["typ"]?.string == type, header["kid"]?.string == owner.id,
      header["enc"] == "A256GCM", let epk = header["epk"], case .object(let coords) = epk,
      coords.count == 4,
      epk["kty"] == "EC", epk["crv"] == "P-256", let x = epk["x"]?.string, let y = epk["y"]?.string
    else { throw LabError.denied }
    let point = try Data([4]) + Data(canonical: x, length: 32) + Data(canonical: y, length: 32)
    let target = try P256.KeyAgreement.PublicKey(x963Representation: point)
    let shared = try P256.KeyAgreement.PrivateKey(rawRepresentation: owner.inbox)
      .sharedSecretFromKeyAgreement(with: target)
    let box = try AES.GCM.SealedBox(
      nonce: AES.GCM.Nonce(data: Data(canonical: fields[2], length: 12)),
      ciphertext: Data(canonical: fields[3], length: fields[3].utf8.count * 6 / 8),
      tag: Data(canonical: fields[4], length: 16))
    return try AES.GCM.open(box, using: key(shared), authenticating: Data(fields[0].utf8))
  }

  static func open(_ envelope: String, with owner: Identity) throws -> Sighting {
    let plain = try openData(envelope, with: owner, type: "staya-sighting/1", limit: 12288)
    let note = try JSONDecoder().decode(Sighting.self, from: plain)
    guard note.type == "staya-sighting/1", note.recipient == owner.id, !note.text.isEmpty,
      note.text.utf8.count <= 2400, note.revision > 0
    else { throw LabError.malformed }
    _ = try Collar(locator: note.locator)
    return note
  }
}

struct QueuedNote: Decodable, Sendable {
  let id, envelope: String
  let received: Int
}

public struct Letter: Sendable, Identifiable {
  public let id: String
  public let site: Site
  public let received: Int
  public let note: Sighting
}

public struct MailRead: Sendable {
  public let messages: [Letter]
  public let unavailable: [Site]
  public let unreadable: Int
}

extension WalletNetwork {
  func message(_ text: String, ticket: Collar, card: Passport, recipient: PublicManager) throws
    -> Wire
  {
    guard card.status != "returned", ticket.actor == card.actorID,
      ticket.registration == card.subject.registration,
      card.managers.contains(where: { $0.actor == recipient.actor && $0.inbox == recipient.inbox }),
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 2400
    else { throw LabError.denied }
    let clear = Sighting(
      type: "staya-sighting/1", locator: ticket.path, recipient: recipient.actor,
      revision: card.revision, text: text, sent_at: Int(Date().timeIntervalSince1970))
    return [
      "locator": .text(ticket.path), "revision": .number(card.revision),
      "recipient": .text(recipient.actor),
      "envelope": .text(try ReportEnvelope.seal(clear, to: recipient.inbox)),
    ]
  }

  func deliver(_ wire: Wire, site: Site) async throws -> String {
    let response: [String: String] = try await call(
      "sighting", site: site, body: Data(wire.bytes()))
    guard let id = response["receipt"], let body = wire["envelope"]?.string,
      LabHash.sha(Array(body.utf8)).hex == id
    else { throw LabError.unexpected }
    return id
  }

  public func report(
    _ text: String, locator: Collar, card: Passport, recipient: PublicManager,
    site: Site, consent: Bool
  ) async throws -> String {
    guard consent else { throw IdentityError.noConsent }
    try card.verify(ticket: locator, site: site)
    return try await deliver(
      message(text, ticket: locator, card: card, recipient: recipient), site: site)
  }

  func pull(_ home: Household, site: Site) async throws -> [QueuedNote] {
    struct Result: Decodable, Sendable { let items: [QueuedNote] }
    let body = try JSONEncoder().encode([
      "actor": home.ownerID, "name": home.ownerName, "nonce": LabHash.random().hex,
    ])
    let proof = try home.owner.httpProof(
      site: site, body: body, now: Int(Date().timeIntervalSince1970))
    let result: Result = try await call("inbox", site: site, body: body, proof: proof)
    return result.items
  }

  public func mailbox(_ home: Household) async -> MailRead {
    var unreadable = 0
    var failures = [Site]()
    var items = [String: Letter]()
    for site in Site.allCases {
      do {
        for entry in try await pull(home, site: site) {
          guard LabHash.sha(Array(entry.envelope.utf8)).hex == entry.id,
            let note = try? ReportEnvelope.open(entry.envelope, with: home.owner)
          else {
            unreadable += 1
            continue
          }
          items[entry.id] = Letter(id: entry.id, site: site, received: entry.received, note: note)
        }
      } catch { failures.append(site) }
    }
    return MailRead(
      messages: items.values.sorted { $0.received > $1.received }, unavailable: failures,
      unreadable: unreadable)
  }
}

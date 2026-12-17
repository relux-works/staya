import CLabCrypto
import CryptoKit
import Foundation

public enum LabError: Error, Sendable, Equatable {
  case malformed, wrongSource, stale, signature, denied
  case rejected(String)
  case unexpected
}

extension Collection where Element == UInt8 {
  var hex: String { map { String(format: "%02x", $0) }.joined() }
}

func parseHex(_ value: String, count: Int) throws -> [UInt8] {
  guard value.utf8.count == count * 2 else { throw LabError.malformed }
  let digits = try value.utf8.map { c -> UInt8 in
    switch c {
    case 48...57: return c - 48
    case 97...102: return c - 87
    default: throw LabError.malformed
    }
  }
  return stride(from: 0, to: digits.count, by: 2).map { digits[$0] * 16 + digits[$0 + 1] }
}

public struct Note: Codable, Identifiable, Sendable, Equatable {
  public let id: String
  public let pubkey: String
  public let created_at: Int
  public let kind: Int
  public let tags: [[String]]
  public let content: String
  public let sig: String

  public static let writer = "c6145940ea81e6049e1c4706197e4aa1c76f6a8bc029d950ea9cb44f4ba708b1"

  private static func digest(
    _ author: String, _ time: Int, _ kind: Int,
    _ tags: [[String]], _ content: String
  ) throws -> [UInt8] {
    let bytes = try JSONSerialization.data(
      withJSONObject: [0, author, time, kind, tags, content] as [Any],
      options: [.withoutEscapingSlashes])
    return Array(SHA256.hash(data: bytes))
  }

  public func verify() throws {
    let hash = try Self.digest(pubkey, created_at, kind, tags, content)
    let publicKey = try parseHex(pubkey, count: 32)
    let signature = try parseHex(sig, count: 64)
    guard hash.hex == id, staya_verify(publicKey, hash, signature) == 1 else {
      throw LabError.signature
    }
  }

  public func hasTag(_ name: String, _ value: String) -> Bool {
    tags.filter { $0.first == name } == [[name, "1", value]]
  }

  // Public regtest material shared by all demo clients. Never use for real accounts.
  static func signed(kind: Int, tags: [[String]], content: String, now: Int) throws -> Self {
    let demo = Array(SHA256.hash(data: Data("staya-regtest-public-v1/public-demo-writer".utf8)))
    return try signed(
      kind: kind, tags: tags, content: content, now: now, seed: demo, identity: writer)
  }

  static func signed(
    kind: Int, tags: [[String]], content: String, now: Int, seed: [UInt8], identity: String
  ) throws -> Self {
    guard seed.count == 32 else { throw LabError.malformed }
    let hash = try digest(identity, now, kind, tags, content)
    var author = [UInt8](repeating: 0, count: 32)
    var signature = [UInt8](repeating: 0, count: 64)
    guard staya_demo_sign(seed, hash, &author, &signature) == 1, author.hex == identity else {
      throw LabError.signature
    }
    let note = Self(
      id: hash.hex, pubkey: identity, created_at: now, kind: kind, tags: tags,
      content: content, sig: signature.hex)
    try note.verify()
    return note
  }

  public static func draft(
    _ content: String, to site: Site, mirror: Bool = false,
    now: Int = Int(Date().timeIntervalSince1970)
  ) throws -> Self {
    guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      content.utf8.count <= 4096, !mirror || site == .ge
    else { throw LabError.denied }
    var tags = [
      ["staya-scope", "1", site.scope], ["staya-audience", "1", "public"],
      ["staya-request", "1", UUID().uuidString],
    ]
    if mirror { tags.append(["staya-mirror", "1", Site.am.scope]) }
    return try signed(kind: 1, tags: tags, content: content, now: now)
  }
}

import CLabCrypto
import CryptoKit
import Foundation
import Security

public enum IdentityError: Error, Equatable, Sendable, LocalizedError {
  case invalid(String)
  case unavailable(String)
  case missing, conflict, corruptWallet, incorrectPassword, noConsent
  public var errorDescription: String? {
    switch self {
    case .invalid("NAME_EXPIRED"): return "Registration expired. This profile is no longer active."
    case .invalid("REGISTRATION_MISMATCH"):
      return
        "The current name belongs to a different registration. No contact is available for this tag."
    case .invalid("TAG_RETIRED"): return "The holder has retired this tag."
    case .invalid("NAME_IN_USE"):
      return "This handle is already registered. Choose a different one."
    case .invalid("NO_DISCOVERY_KEY"):
      return "This name has no active Nostr manifest key."
    case .invalid("DEPOSIT_REQUIRED"):
      return "Enter the transaction ID of the exact test deposit."
    case .invalid("DEPOSIT_UNCONFIRMED"):
      return "The deposit has no confirmation here. Check its ID and wait for a block."
    case .invalid("DEPOSIT_MISMATCH"):
      return "This transaction lacks a single matching output for the displayed address and amount."
    case .invalid("DEPOSIT_SPENT"):
      return
        "This deposit has already been spent. Check the saved registration before trying again."
    case .invalid("OFFER_EXPIRED"):
      return "The registration offer expired. Renew it before signing."
    case .invalid("HANDOVER_PENDING"):
      return "The previous holder still controls this profile. Wait for the handover to confirm."
    case .invalid(let text), .unavailable(let text): return text
    case .missing: return "The current proof is unavailable. Try the other operator."
    case .conflict: return "This name or revision is already in use."
    case .corruptWallet: return "Unable to read this Staya regtest wallet."
    case .incorrectPassword: return "The passphrase or encrypted data did not match."
    case .noConsent: return "Confirm the public fields before registration."
    }
  }
}

// These records use the closed ASCII field vocabulary of this lab. All signed
// objects use restricted UTF-8 JCS. A missing value is represented by omission.
enum Wire: Codable, Sendable, Equatable, ExpressibleByDictionaryLiteral, ExpressibleByStringLiteral,
  ExpressibleByArrayLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral
{
  case object([String: Wire])
  case list([Wire])
  case text(String)
  case number(Int)
  case boolean(Bool)

  init(dictionaryLiteral elements: (String, Wire)...) {
    self = .object(Dictionary(uniqueKeysWithValues: elements))
  }

  init(arrayLiteral elements: Wire...) { self = .list(elements) }
  init(stringLiteral value: String) { self = .text(value) }
  init(integerLiteral value: Int) { self = .number(value) }
  init(booleanLiteral value: Bool) { self = .boolean(value) }

  init(from decoder: Decoder) throws {
    let c = try decoder.singleValueContainer()
    if let n = try? c.decode(Int.self), n >= 0, n < 1 << 53 {
      self = .number(n)
    } else if let v = try? c.decode(Bool.self) {
      self = .boolean(v)
    } else if let s = try? c.decode(String.self) {
      self = .text(s)
    } else if let list = try? c.decode([Wire].self) {
      self = .list(list)
    } else {
      self = .object(try c.decode([String: Wire].self))
    }
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .text(let s): try c.encode(s)
    case .list(let l): try c.encode(l)
    case .object(let o): try c.encode(o)
    case .number(let n): try c.encode(n)
    case .boolean(let b): try c.encode(b)
    }
  }

  static func decode<T: Encodable>(_ obj: T) throws -> Self {
    try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(obj))
  }

  private static func quote(_ value: String) throws -> String {
    guard !value.unicodeScalars.contains(where: { $0.value < 32 || (127...159).contains($0.value) })
    else {
      throw IdentityError.invalid("Control characters are not supported.")
    }
    return "\""
      + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
        of: "\"", with: "\\\"") + "\""
  }

  private func canonical() throws -> String {
    switch self {
    case .object(let o):
      let keys = o.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
      return try "{"
        + keys.map { try Self.quote($0) + ":" + o[$0]!.canonical() }.joined(separator: ",") + "}"
    case .list(let l):
      return try "[" + l.map { try $0.canonical() }.joined(separator: ",") + "]"
    case .text(let s): return try Self.quote(s)
    case .number(let n):
      guard n >= 0, n < 1 << 53 else { throw LabError.malformed }
      return String(n)
    case .boolean(let b): return b ? "true" : "false"
    }
  }

  func bytes() throws -> [UInt8] { Array(try canonical().utf8) }
  func id() throws -> String { try LabHash.sha(bytes()).hex }
  subscript(_ key: String) -> Wire? {
    guard case .object(let o) = self else { return nil }
    return o[key]
  }
  var string: String? {
    if case .text(let s) = self { return s }
    return nil
  }
  var integer: Int? {
    if case .number(let n) = self { return n }
    return nil
  }
  var values: [Wire]? {
    if case .list(let v) = self { return v }
    return nil
  }
  func field(_ key: String) throws -> Wire {
    guard let v = self[key] else { throw LabError.malformed }
    return v
  }
  func adding(_ fields: [String: Wire]) throws -> Wire {
    guard case .object(let obj) = self else { throw LabError.malformed }
    return .object(obj.merging(fields) { _, new in new })
  }
}

enum LabHash {
  static let network = "namecoin:regtest"
  static let genesis = "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206"

  static func sha(_ bytes: [UInt8]) -> [UInt8] { Array(SHA256.hash(data: Data(bytes))) }
  static func tag(_ key: String, _ bytes: [UInt8]) -> [UInt8] {
    let t = sha(Array(key.utf8))
    return sha(t + t + bytes)
  }
  static func digest(_ payload: Wire) throws -> [UInt8] {
    guard let type = payload["type"]?.string else { throw LabError.malformed }
    let tag = Array(SHA512.hash(data: Data(type.utf8)))
    return Array(SHA512.hash(data: Data(try tag + tag + payload.bytes())))
  }

  static func random(_ count: Int = 32) throws -> [UInt8] {
    var bytes = [UInt8](repeating: 0, count: count)
    guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else {
      throw LabError.unexpected
    }
    return bytes
  }

  static func derive(_ key: Data, _ domain: String) throws -> [UInt8] {
    guard key.count == 32 else { throw IdentityError.corruptWallet }
    let value = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: key),
      salt: Data("staya-wallet/namecoin-regtest/1".utf8), info: Data(domain.utf8),
      outputByteCount: 32)
    return value.withUnsafeBytes { Array($0) }
  }
}

extension Data {
  var url64: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  init(canonical value: String, length: Int) throws {
    guard value.utf8.count == (length * 8 + 5) / 6 else { throw LabError.malformed }
    let s = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    let pad = String(repeating: "=", count: (4 - s.utf8.count % 4) % 4)
    guard let d = Data(base64Encoded: s + pad), d.count == length, d.url64 == value else {
      throw LabError.malformed
    }
    self = d
  }
}

struct MLSigner {
  private let seed: [UInt8]
  let policy: Wire

  init(_ seed: [UInt8]) throws {
    guard seed.count == 32 else { throw LabError.malformed }
    self.seed = seed
    var pk = [UInt8](repeating: 0, count: 1952)
    guard staya_mldsa65(seed, nil, nil, &pk, nil) == 1 else { throw LabError.signature }
    policy = ["alg": "ml-dsa-65", "m": 1, "pks": [.text(Data(pk).url64)]]
  }

  func sign(_ payload: Wire) throws -> Wire {
    let digest = try LabHash.digest(payload)
    var pk = [UInt8](repeating: 0, count: 1952)
    var sig = [UInt8](repeating: 0, count: 3309)
    let random = try LabHash.random()
    guard staya_mldsa65(seed, digest, random, &pk, &sig) == 1 else { throw LabError.signature }
    return [
      "payload": payload, "policy": policy, "sigs": [["i": 0, "sig": .text(Data(sig).url64)]],
    ]
  }

  // Strictly scoped to the native one-key ML-DSA-65 pilot. The reference
  // verifier independently applies the full wire and ledger rules.
  static func verify(_ envelope: Wire, expected: String) throws {
    let payload = try envelope.field("payload")
    let policy = try envelope.field("policy")
    guard policy["alg"] == "ml-dsa-65", policy["m"] == 1,
      policy["pks"]?.values?.count == 1, let key = policy["pks"]?.values?.first?.string,
      envelope["sigs"]?.values?.count == 1,
      let sig = envelope["sigs"]?.values?.first, sig["i"] == 0,
      let signature = sig["sig"]?.string, try policy.id() == expected
    else { throw LabError.signature }
    let pkBytes = try Array(Data(canonical: key, length: 1952))
    let sigBytes = try Array(Data(canonical: signature, length: 3309))
    guard staya_mldsa65_check(pkBytes, try LabHash.digest(payload), sigBytes) == 1 else {
      throw LabError.signature
    }
  }
}

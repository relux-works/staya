import CLabCrypto
import CryptoKit
import Foundation

/// Local regtest backup. Only an authenticated container can be decoded as a wallet.
public struct WalletFile: Sendable {
  private static let magic = Data("STAYA-NMC-REGTEST-1\n".utf8)
  private static let maximum = 8 * 1024 * 1024
  private let salt: Data
  private let key: SymmetricKey

  public init(passphrase: String) throws {
    guard passphrase.count >= 12 else {
      throw IdentityError.invalid("Use at least 12 characters for this test wallet.")
    }
    try self.init(passphrase: passphrase, salt: Data(LabHash.random(16)))
  }

  private init(passphrase: String, salt: Data) throws {
    let input = Array(passphrase.precomposedStringWithCanonicalMapping.utf8)
    guard (1...1024).contains(input.count), salt.count == 16 else {
      throw IdentityError.incorrectPassword
    }
    var output = [UInt8](repeating: 0, count: 32)
    defer {
      _ = output.withUnsafeMutableBytes { bytes in
        bytes.initializeMemory(as: UInt8.self, repeating: 0)
      }
    }
    guard staya_kdf(input, input.count, Array(salt), &output) == 1 else {
      throw LabError.unexpected
    }
    self.key = SymmetricKey(data: output)
    self.salt = salt
  }

  public func seal(_ wallet: Household) throws -> Data {
    let header = Self.magic + salt
    let plain = try JSONEncoder().encode(wallet)
    guard let encrypted = try AES.GCM.seal(plain, using: key, authenticating: header).combined,
      encrypted.count + header.count <= Self.maximum
    else { throw IdentityError.corruptWallet }
    return header + encrypted
  }

  public static func open(_ data: Data, passphrase: String) throws -> (WalletFile, Household) {
    let offset = magic.count + 16
    guard data.count > offset + 28, data.count <= maximum, data.starts(with: magic) else {
      throw IdentityError.corruptWallet
    }
    let file = try Self(passphrase: passphrase, salt: Data(data.dropFirst(magic.count).prefix(16)))
    return (file, try file.read(data))
  }

  func read(_ data: Data) throws -> Household {
    let offset = Self.magic.count + 16
    guard data.count > offset + 28, data.count <= Self.maximum, data.starts(with: Self.magic + salt)
    else {
      throw IdentityError.corruptWallet
    }
    let box = try AES.GCM.SealedBox(combined: data.dropFirst(offset))
    guard let plain = try? AES.GCM.open(box, using: key, authenticating: data.prefix(offset)) else {
      throw IdentityError.incorrectPassword
    }
    let wallet = try JSONDecoder().decode(Household.self, from: plain)
    let expected: ActorName = wallet.isOrganization ? .organization : .person
    guard expected.handle(wallet.owner.name) != nil,
      wallet.owner.seed.count == 32,
      wallet.renewalCount == 0 || wallet.renewalCount == 8
    else { throw IdentityError.corruptWallet }
    return wallet
  }

  public static func newLocation(handle: String) throws -> URL {
    guard ActorName.person.registered(handle) != nil else { throw LabError.denied }
    let label = handle.replacingOccurrences(of: "/", with: "-")
    return try directory().appendingPathComponent(label + "-" + UUID().uuidString + ".staya")
  }

  public static func directory() throws -> URL {
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory, in: .userDomainMask,
      appropriateFor: nil, create: true)
    let dir = root.appendingPathComponent(walletPath(base: Site.base), isDirectory: true)
    try FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return dir
  }

  static func walletPath(base: Int) -> String {
    switch base {
    case 36760: return "works.relux.staya.lab.offline/wallets"
    case 35760: return "works.relux.staya.lab.tests/wallets"
    default: return "works.relux.staya.lab/wallets"
    }
  }

  public static func write(_ bytes: Data, to url: URL) throws {
    guard bytes.count <= maximum, bytes.starts(with: magic) else {
      throw IdentityError.corruptWallet
    }
    #if os(iOS)
      try bytes.write(to: url, options: [.atomic, .completeFileProtection])
    #else
      try bytes.write(to: url, options: .atomic)
    #endif
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  public func save(_ wallet: Household, to url: URL) throws {
    try Self.write(seal(wallet), to: url)
  }

  public func saved(at url: URL) throws -> Household {
    try read(Data(contentsOf: url))
  }
}

extension WalletNetwork {
  // Persist the state before all network effects. On interruption the saved
  // operation can only resume the same funded outpoints or exact signed bytes.
  public func resume(_ home: Household, vault: WalletFile, file: URL, refreshExpired: Bool = false)
    async throws -> Household
  {
    var wallet = home
    try vault.save(wallet, to: file)
    if var offer = wallet.funding {
      let receipt: FundingReply
      do {
        receipt = try await fund(offer)
      } catch IdentityError.invalid("OFFER_EXPIRED") where refreshExpired && offer.holder == nil {
        // A sponsor resolves its stored fingerprint first, even after expiry.
        // Only a confirmed unused offer may be renewed. Retain its identifier.
        try await checkSponsor()
        offer.expires_at = Int(Date().timeIntervalSince1970) + 900
        wallet.funding = offer
        try vault.save(wallet, to: file)
        receipt = try await fund(offer)
      }
      if wallet.owner.registration != nil {
        let info: [String: Lease] = try await call(
          "status", body: JSONEncoder().encode(["names": [wallet.owner.name]]))
        try wallet.owner.observe(info[wallet.owner.name]?.txid)
        guard (info[wallet.owner.name]?.expires_in ?? 0) > 16 else {
          throw IdentityError.invalid("Renew the owner's name before adding a pet.")
        }
      }
      try wallet.funded(receipt)
      try vault.save(wallet, to: file)
    }
    if let batch = wallet.pending {
      try wallet.confirmed(try await send(batch))
      try vault.save(wallet, to: file)
    }
    if let spend = wallet.closingSeal {
      let reply: SealReply = try await call("seal-spend", body: JSONEncoder().encode(spend.request))
      guard reply.operation == spend.request.operation, reply.txid == spend.txid else {
        throw LabError.wrongSource
      }
      try wallet.confirmRevocation(spend)
      try vault.save(wallet, to: file)
    }
    return wallet
  }
}

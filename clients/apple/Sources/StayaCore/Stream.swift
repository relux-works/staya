import Foundation

public enum Site: String, CaseIterable, Identifiable, Sendable, Codable {
  case ge, am
  public var id: String { rawValue }
  public var title: String { self == .ge ? "Vake" : "Arabkir" }
  public var city: String { self == .ge ? "Tbilisi" : "Yerevan" }
  public var scope: String {
    self == .ge
      ? "679c915ff892c2d1a213fefc47b5e01a5f6aead92c6e2b8d360131d99c258d9e"
      : "ecab14dba181c360ec20e5883724118c17fba8dfa88d13036272ead22ca3268d"
  }
  var identity: String {
    self == .ge
      ? "fcb8fd137828e8148602124b711df0ca473db58d806c05ca4185eafc37c9a7e1"
      : "f847703b93f7e3ad0c1fc20e3b3782c8dffc30b79f3cf48dad1a3c960095f632"
  }
  static func basePort(portableBundle: Bool, override: String?) -> Int {
    if portableBundle || override == "36760" { return 36760 }
    return override == "35760" ? 35760 : 34760
  }
  static var base: Int {
    basePort(
      portableBundle: Bundle.main.bundleIdentifier == "works.relux.staya.lab.offline",
      override: ProcessInfo.processInfo.environment["STAYA_LAB_BASE"])
  }
  var port: Int { Self.base + (self == .ge ? 0 : 10) }
  var relay: String { "ws://127.0.0.1:\(port+1)" }
}

public struct ChainObservation: Decodable, Sendable {
  public let height: Int
  public let block_hash: String
  let assurance: String
  let observed_at: Int
  let valid_until: Int

  func check(_ network: String, _ genesis: String) throws {
    guard network == "namecoin:regtest",
      genesis == "0f9188f13cb7b2c71f2a335e3a4fc328bf5beb436012afca590b1a11466e2206",
      assurance == "fixture", height >= 0
    else { throw LabError.wrongSource }
    _ = try parseHex(block_hash, count: 32)
    let now = Int(Date().timeIntervalSince1970)
    guard observed_at <= now, now < valid_until, now - observed_at <= 30 else {
      throw LabError.stale
    }
  }
}

struct Directory: Decodable {
  struct Entry: Decodable {
    struct Assignment: Decodable {
      let scope, policy_sha256, room, relay, service_base, posting, community: String
      let revision: Int
      let mirror_origins: [String]
      let `operator`: String
    }
    let assignment: Assignment
  }
  let network, genesis, type: String
  let observation: ChainObservation
  let entries: [Entry]
}

public struct Item: Decodable, Sendable {
  public let event: Note
  public let origin_scope: String
  public var origin: Site { origin_scope == Site.ge.scope ? .ge : .am }

  func validate(for site: Site) throws {
    try event.verify()
    guard event.kind == 1, !event.tags.contains(where: { $0.first == "staya-pet" }),
      origin_scope == origin.scope, event.hasTag("staya-scope", origin_scope),
      event.hasTag("staya-audience", "public")
    else { throw LabError.denied }
    if event.pubkey == Note.writer {
      guard !event.tags.contains(where: { $0.first == "staya-actor" }) else {
        throw LabError.denied
      }
    } else {
      guard origin == .ge, (try event.writerClaim()) != nil else { throw LabError.denied }
    }
    if site != origin {
      guard site == .am, origin == .ge, event.hasTag("staya-mirror", site.scope) else {
        throw LabError.denied
      }
    }
  }
}

struct Page: Decodable {
  let network, genesis, type, audience, scope, policy_sha256, snapshot: String
  let revision: Int
  let `operator`: String
  let observation: ChainObservation
  let items: [Item]
  let next_cursor: String?
}

public struct PublicStream: Sendable {
  public let site: Site
  public let observation: ChainObservation
  public let items: [Item]
  let snapshot, policy: String
  let revision: Int
  let cursors: Set<String>
  let next: String?
  public var hasMore: Bool { next != nil }
}

public struct Post: Identifiable, Sendable {
  public var id: String { item.event.id }
  public let item: Item
  public let sources: [Site]

  public static func merge(
    _ streams: [PublicStream], only: Site? = nil, hidden: [Site: Set<String>] = [:]
  ) -> [Post] {
    var notes = [String: Post]()
    for stream in streams where only == nil || stream.site == only {
      for item in stream.items where hidden[stream.site]?.contains(item.event.id) != true {
        let id = item.event.id
        let sources = (notes[id]?.sources ?? []) + [stream.site]
        notes[id] = Post(item: item, sources: sources.sorted { $0.rawValue < $1.rawValue })
      }
    }
    return notes.values.sorted {
      let a = $0.item.event
      let b = $1.item.event
      return a.created_at == b.created_at ? a.id < b.id : a.created_at > b.created_at
    }
  }
}

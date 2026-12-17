import Foundation

extension Site {
  var community: String {
    self == .ge
      ? "d5a3f1af3b78f456f5330705b3050c4d9be8509206645fddc588397789c57c79"
      : "b58730e3e38298da6e02f188a95f93e8f857ea95982942ff9c524a800ee54f34"
  }
  var assignmentRevision: Int { self == .ge ? 3 : 7 }
  var policyDigest: String { "1fcb3422608b8283f0195624b777acebc9fcee7c26d81abb0bbd834f9d232f4f" }
}

extension Note {
  // A re-registered spelling must never inherit a block against another actor.
  public var viewerKey: String { taggedActor.map { "actor/" + $0 } ?? "nostr/" + pubkey }
}

public struct RoomVisit: Codable, Equatable, Sendable {
  let account, community, scope, service: String
  let site: Site
  let revision: Int
  let policy, snapshot, block, lastID: String
  let cursor: String?
  let count: Int

  init(_ stream: PublicStream, account: String) {
    self.account = account
    site = stream.site
    community = stream.site.community
    scope = stream.site.scope
    service = stream.site.identity
    revision = stream.revision
    policy = stream.policy
    snapshot = stream.snapshot
    block = stream.observation.block_hash
    cursor = stream.next
    count = stream.items.count
    lastID = stream.items.last?.event.id ?? ""
  }

  func check(_ owner: String, at expected: Site) throws {
    guard account == owner, site == expected, community == expected.community,
      scope == expected.scope,
      service == expected.identity, (0...2048).contains(count), revision > 0
    else { throw LabError.denied }
    for item in [policy, snapshot, block] { _ = try parseHex(item, count: 32) }
    if let cursor { _ = try parseHex(cursor, count: 24) }
    if count > 0 { _ = try parseHex(lastID, count: 32) }
  }
}

public struct ReaderState: Codable, Equatable, Sendable {
  let account: String
  let epoch: Int
  let registration: String?
  public var followed = Set(Site.allCases)
  public var selected: Site?
  public var hidden = [Site: Set<String>]()
  public var blocked = Set<String>()
  public var draft = ""
  public var positions = [Site: String]()
  var visits = [Site: RoomVisit]()

  public init() {
    account = "demonstration"
    epoch = 0
    registration = nil
  }

  init(_ owner: Identity) {
    account = owner.id
    epoch = owner.epoch
    registration = owner.registration?.txid
  }

  public var sources: [Site] {
    selected.map { [$0] } ?? Site.allCases.filter { followed.contains($0) }
  }

  public var partition: String { account + "/" + (registration ?? "new") + "/" + String(epoch) }

  public mutating func observe(_ stream: PublicStream) {
    visits[stream.site] = RoomVisit(stream, account: account)
  }

  public mutating func remember(_ id: String, at site: Site) {
    positions[site] = id
  }

  public func project(_ streams: [PublicStream]) -> [Post] {
    // Remove a blocked author in every scope. Keep independent local hides
    // for a permitted event copied by more than one operator.
    Post.merge(streams.filter { sources.contains($0.site) }, hidden: hidden)
      .filter { !blocked.contains($0.item.event.viewerKey) }
  }
}

extension Household {
  public var reader: ReaderState {
    let current = ReaderState(owner)
    guard let stored = reading, stored.account == ownerID, stored.epoch == owner.epoch,
      stored.registration == current.registration
    else { return current }
    return stored
  }

  public func savingReader(_ state: ReaderState) throws -> Self {
    guard state.account == owner.id, state.epoch == owner.epoch,
      state.registration == owner.registration?.txid, state.draft.utf8.count <= 4096
    else { throw LabError.denied }
    for (site, entry) in state.visits { try entry.check(owner.id, at: site) }
    for id in Array(state.positions.values) + state.hidden.values.flatMap({ $0 }) {
      _ = try parseHex(id, count: 32)
    }
    for subject in state.blocked {
      guard subject.hasPrefix("actor/") || subject.hasPrefix("nostr/") else {
        throw LabError.denied
      }
      _ = try parseHex(String(subject.dropFirst(6)), count: 32)
    }
    var next = self
    next.reading = state
    return next
  }
}

extension LabClient {
  // Reauthenticate the current first page before restoring a continuation.
  // A cursor never grants access. A changed source only loses its own page range.
  public func reopen(_ site: Site, from reader: ReaderState) async throws -> (
    stream: PublicStream, restarted: Bool
  ) {
    let visit = reader.visits[site]
    try visit?.check(reader.account, at: site)
    let current = try await load(site)
    guard let visit else { return (current, false) }
    guard visit.policy == current.policy, visit.revision == current.revision,
      visit.snapshot == current.snapshot,
      visit.block == current.observation.block_hash
    else { return (current, true) }
    var result = current
    while result.items.count < visit.count && result.hasMore {
      do { result = try await load(site, after: result) } catch LabError.stale {
        return (try await load(site), true)
      }
    }
    guard RoomVisit(result, account: reader.account) == visit else { return (current, true) }
    return (result, false)
  }
}

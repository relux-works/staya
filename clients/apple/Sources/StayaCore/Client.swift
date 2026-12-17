import Foundation

// An operator is selected explicitly. No credential, signed request or
// finder message should follow an HTTP redirect to a different service.
final class LoopbackTransport: NSObject, URLSessionTaskDelegate {
  static let http = session(timeout: 60)
  static func session(timeout: TimeInterval) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = timeout
    return URLSession(configuration: config, delegate: LoopbackTransport(), delegateQueue: nil)
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}

public struct LabClient: Sendable {
  public init() {}

  func get<T: Decodable>(_ site: Site, _ path: String) async throws -> T {
    let url = URL(string: "http://127.0.0.1:\(site.port)/staya/v1/" + path)!
    let request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
    let (data, response) = try await LoopbackTransport.http.data(for: request)
    guard let http = response as? HTTPURLResponse, http.url == url,
      http.value(forHTTPHeaderField: "X-Staya-Lab") == "synthetic"
    else {
      throw LabError.wrongSource
    }
    if http.statusCode == 409 { throw LabError.stale }
    guard http.statusCode == 200 else { throw LabError.unexpected }
    return try JSONDecoder().decode(T.self, from: data)
  }

  public func load(_ site: Site, after prior: PublicStream? = nil) async throws -> PublicStream {
    try await negotiate(site)
    let directory: Directory = try await get(site, "bootstrap")
    try directory.observation.check(directory.network, directory.genesis)
    guard directory.type == "staya-bootstrap/1", directory.entries.count == 1,
      let a = directory.entries.first?.assignment, a.scope == site.scope, a.room == "walks",
      a.operator == site.identity, a.revision == site.assignmentRevision,
      a.community == site.community,
      try Wire.object(["community": .text(a.community), "room": .text(a.room)]).id() == site.scope,
      a.posting == (site == .ge ? "registered" : "members"),
      a.service_base == "https://\(site.rawValue).example/staya/v1",
      a.relay == "wss://\(site.rawValue).example/relay",
      a.mirror_origins == (site == .ge ? [] : [Site.ge.scope]),
      a.policy_sha256 == site.policyDigest
    else {
      throw LabError.wrongSource
    }
    var path =
      "streams/\(a.scope)?revision=\(a.revision)&policy_sha256=\(a.policy_sha256)&audience=public&limit=10"
    if let prior {
      guard prior.site == site, prior.policy == a.policy_sha256, prior.revision == a.revision,
        let cursor = prior.next
      else { throw LabError.stale }
      path += "&cursor=" + cursor
    }
    let page: Page = try await get(site, path)
    try page.observation.check(page.network, page.genesis)
    guard page.type == "staya-page/1", page.audience == "public", page.scope == a.scope,
      page.policy_sha256 == a.policy_sha256, page.revision == a.revision,
      page.operator == a.operator, page.items.count <= 10,
      page.observation.block_hash == directory.observation.block_hash,
      page.observation.height == directory.observation.height
    else { throw LabError.wrongSource }
    if let prior, prior.snapshot != page.snapshot { throw LabError.stale }
    var cursors = prior?.cursors ?? []
    if let cursor = page.next_cursor {
      guard !page.items.isEmpty, cursors.insert(cursor).inserted else { throw LabError.stale }
      _ = try parseHex(cursor, count: 24)
    }
    var items = prior?.items ?? []
    var ids = Set(items.map { $0.event.id })
    var chain: RegtestHeaders?
    for item in page.items {
      try item.validate(for: site)
      if item.event.pubkey != Note.writer, chain == nil {
        chain = try await RegtestHeaders.pair(
          height: page.observation.height, block: page.observation.block_hash)
      }
      try await requirePublication(item.event, via: site, chain: chain)
      guard ids.insert(item.event.id).inserted else { throw LabError.stale }
      if let last = items.last?.event {
        guard
          last.created_at > item.event.created_at
            || (last.created_at == item.event.created_at && last.id < item.event.id)
        else {
          throw LabError.stale
        }
      }
      items.append(item)
    }
    return PublicStream(
      site: site, observation: page.observation, items: items, snapshot: page.snapshot,
      policy: a.policy_sha256, revision: a.revision, cursors: cursors, next: page.next_cursor)
  }

  public func publish(_ note: Note, to site: Site) async throws {
    guard note.pubkey == Note.writer else { throw LabError.denied }
    try Item(event: note, origin_scope: site.scope).validate(for: site)
    try await sendNote(note, to: site, proof: nil)
  }

  func sendNote(_ note: Note, to site: Site, proof signer: Household?) async throws {
    try await relayInfo(site)
    let session = LoopbackTransport.session(timeout: 8)
    let ws = session.webSocketTask(with: URL(string: site.relay)!)
    ws.maximumMessageSize = 131072
    ws.resume()
    defer {
      ws.cancel(with: .normalClosure, reason: nil)
      session.invalidateAndCancel()
    }
    // A bounded transport wait leaves the original signed intent available for reconciliation.
    let timeout = Task {
      try await Task.sleep(for: .seconds(12))
      ws.cancel(with: .goingAway, reason: nil)
    }
    defer { timeout.cancel() }
    let challenge = try await receive(ws)
    guard challenge.count == 2, challenge[0] as? String == "AUTH",
      let nonce = challenge[1] as? String
    else { throw LabError.malformed }
    _ = try parseHex(nonce, count: 32)
    let tags = [["relay", site.relay], ["challenge", nonce]]
    let proof: Note
    if let signer, note.kind == 30079 {
      proof = try signer.discoverySignature(
        kind: 22242, tags: tags, content: "", at: Int(Date().timeIntervalSince1970))
    } else if let signer {
      proof = try signer.postSign(kind: 22242, tags: tags, content: "")
    } else {
      proof = try Note.signed(
        kind: 22242, tags: tags, content: "", now: Int(Date().timeIntervalSince1970))
    }
    try await transmit("AUTH", proof, ws)
    try await transmit("EVENT", note, ws)
  }

  func receive(_ socket: URLSessionWebSocketTask) async throws -> [Any] {
    let frame = try await socket.receive()
    guard case .string(let text) = frame,
      let values = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [Any]
    else { throw LabError.malformed }
    return values
  }

  private func transmit(_ action: String, _ event: Note, _ ws: URLSessionWebSocketTask) async throws
  {
    let bytes = try JSONEncoder().encode(event)
    let body = String(decoding: bytes, as: UTF8.self)
    try await ws.send(.string("[\"\(action)\",\(body)]"))
    let reply = try await receive(ws)
    guard reply.count == 4, reply[0] as? String == "OK", reply[1] as? String == event.id,
      let ok = reply[2] as? Bool, let reason = reply[3] as? String
    else { throw LabError.malformed }
    if !ok { throw LabError.rejected(reason) }
  }
}

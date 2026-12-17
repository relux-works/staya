import Foundation
import Network

// Read-only Namecoin v1 transport on the two fixed regtest ports. No
// addresses learned from the peer, no transaction relay, no wallet RPC.
private struct RegtestPeer {
  let link: NWConnection
  let magic: [UInt8] = [0xfa, 0xbf, 0xb5, 0xda]
  let version = UInt32(70_016).littleBytes

  init(_ site: Site) throws {
    guard let number = UInt16(exactly: site.port + 3), let port = NWEndpoint.Port(rawValue: number)
    else {
      throw LightError.peer
    }
    link = NWConnection(host: .ipv4(.loopback), port: port, using: .tcp)
  }

  func send(_ label: String, _ body: [UInt8] = []) async throws {
    var bytes = magic + Array(label.utf8)
    bytes += Array(repeating: 0, count: 16 - bytes.count)
    bytes += UInt32(body.count).littleBytes
    bytes += doubleHash(body).prefix(4)
    bytes += body
    let packet = Data(bytes)
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      link.send(
        content: packet,
        completion: .contentProcessed { error in
          if error != nil { done.resume(throwing: LightError.peer) } else { done.resume() }
        })
    }
  }

  func receive(_ count: Int) async throws -> Data {
    guard count != 0 else { return Data() }
    var data = Data()
    while data.count < count {
      let length = count - data.count
      let part: Data = try await withCheckedThrowingContinuation { continuation in
        link.receive(minimumIncompleteLength: 1, maximumLength: length) { bytes, _, _, error in
          guard error == nil, let bytes, !bytes.isEmpty else {
            continuation.resume(throwing: LightError.peer)
            return
          }
          continuation.resume(returning: bytes)
        }
      }
      data.append(part)
    }
    return data
  }

  func download(height: Int, block: String) async throws -> RegtestHeaders {
    guard (1...RegtestHeaders.limit).contains(height) else { throw LightError.tip }
    let queue = DispatchQueue(label: "works.relux.staya.headers")
    link.start(queue: queue)
    let timeout = DispatchWorkItem { [link] in link.cancel() }
    queue.asyncAfter(deadline: .now() + 20, execute: timeout)
    defer {
      timeout.cancel()
      link.cancel()
    }
    var hello = version + UInt64(0).littleBytes
    hello += UInt64(Date().timeIntervalSince1970).littleBytes
    hello += Array(repeating: 0, count: 52)
    hello += try LabHash.random().prefix(8)
    hello += [0, 0, 0, 0, 0, 0]
    try await send("version", hello)
    var remote = false
    var requested = false
    var chain = try RegtestHeaders()
    var budget = 12_000_000
    for _ in 0..<40 {
      try Task.checkCancellation()
      var head = BlockCursor(Array(try await receive(24)))
      guard try head.read(4) == magic else { throw LightError.peer }
      let command = try head.read(12)
      let prefix = command.prefix { $0 != 0 }
      guard !prefix.isEmpty, command.dropFirst(prefix.count).allSatisfy({ $0 == 0 }) else {
        throw LightError.peer
      }
      let n = Int(try head.word())
      budget -= n
      guard n <= RegtestHeaders.pageLimit, budget >= 0 else { throw LightError.peer }
      let body = try await receive(n)
      guard try head.read(4) == Array(doubleHash(Array(body)).prefix(4)) else {
        throw LightError.peer
      }
      switch String(decoding: prefix, as: UTF8.self) {
      case "version":
        var peer = BlockCursor(Array(body))
        guard !remote, n >= 85, try peer.word() >= 70_001 else { throw LightError.peer }
        remote = true
        try await send("verack")
      case "verack":
        guard remote, !requested, body.isEmpty else { throw LightError.peer }
        requested = true
        try await send("getheaders", version + [1] + chain.locator + Array(repeating: 0, count: 32))
      case "ping":
        guard body.count == 8 else { throw LightError.peer }
        try await send("pong", Array(body))
      case "headers":
        guard requested else { throw LightError.peer }
        if chain.height == height {
          guard body == Data([0]), chain.tip == block else { throw LightError.tip }
          return chain
        }
        let count = try chain.append(body)
        if chain.height == height && count < 2000 {
          guard chain.tip == block else { throw LightError.tip }
          return chain
        }
        guard chain.height <= height, count == 2000 else { throw LightError.tip }
        try await send("getheaders", version + [1] + chain.locator + Array(repeating: 0, count: 32))
      default: continue
      }
    }
    throw LightError.peer
  }
}

extension RegtestHeaders {
  static func pair(height: Int, block: String) async throws -> Self {
    async let vake = RegtestPeer(.ge).download(height: height, block: block)
    async let arabkir = RegtestPeer(.am).download(height: height, block: block)
    let (left, right) = try await (vake, arabkir)
    guard left.tip == right.tip, left.height == right.height else { throw LightError.tip }
    return left
  }
}

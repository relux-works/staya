import Foundation
import Testing

@testable import StayaCore

// The network delegate refuses even a preserving redirect before the POST
// body or proof can leave the chosen endpoint. No task is resumed here.
@Test func directTransportOnly() async throws {
  let net = LoopbackTransport.http
  let guardrail = try #require(net.delegate as? LoopbackTransport)
  let source = try #require(URL(string: "http://127.0.0.1:35760/staya/v1/lab/inbox"))
  let response = try #require(
    HTTPURLResponse(url: source, statusCode: 307, httpVersion: nil, headerFields: nil))
  let task = net.dataTask(with: source)
  defer { task.cancel() }
  let other = try #require(URL(string: "https://other.example/inbox"))
  let allowed = await guardrail.urlSession(
    net, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: other))
  #expect(allowed == nil)
  #expect(net.configuration.urlCache == nil)
  #expect(net.configuration.httpCookieStorage == nil)
}

// A native signature is tied to the original content, scope and issuer.
@Test func signedContent() throws {
  let note = try Note.draft("Park / café 🐾", to: .ge, mirror: true)
  try note.verify()
  try Item(event: note, origin_scope: Site.ge.scope).validate(for: .am)
  let changed = Note(
    id: note.id, pubkey: note.pubkey, created_at: note.created_at,
    kind: 1, tags: note.tags, content: "Different", sig: note.sig)
  #expect(throws: LabError.signature) { try changed.verify() }
  #expect(throws: LabError.denied) {
    try Item(event: note, origin_scope: Site.am.scope).validate(for: .am)
  }
}

// A valid local post without mirror consent never appears in a partner's projection.
@Test func audience() throws {
  let note = try Note.draft("Vake only", to: .ge)
  try Item(event: note, origin_scope: Site.ge.scope).validate(for: .ge)
  #expect(throws: LabError.denied) {
    try Item(event: note, origin_scope: Site.ge.scope).validate(for: .am)
  }
  #expect(throws: LabError.denied) { try Note.draft(" ", to: .ge) }
}

// Only the actual lab run enables this network round trip. No UI automation is involved.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_NETWORK"] == "1"))
func localRoundTrip() async throws {
  let client = LabClient()
  let text = "Native contract / signed walk 🐾"
  let note = try Note.draft(text, to: .ge)
  try await client.publish(note, to: .ge)
  try await client.publish(note, to: .ge)
  let ge = try await client.load(.ge)
  let am = try await client.load(.am)
  #expect(ge.observation.block_hash == am.observation.block_hash)
  #expect(ge.items.filter { $0.event.id == note.id }.count == 1)
  #expect(!am.items.contains { $0.event.id == note.id })
  let all = Post.merge([ge, am])
  let shared = try #require(all.first { $0.sources.count == 2 })
  let remaining = Post.merge([ge, am], hidden: [.ge: [shared.id]])
  #expect(remaining.first { $0.id == shared.id }?.sources == [.am])
  #expect(Post.merge([ge, am], only: .ge).count == ge.items.count)
  // A distinct Armenian destination gets its own signature and delivery result.
  let partner = try Note.draft("Native contract / Arabkir only", to: .am)
  try await client.publish(partner, to: .am)
  let afterAM = try await client.load(.am)
  let afterGE = try await client.load(.ge)
  #expect(afterAM.items.contains { $0.event.id == partner.id })
  #expect(!afterGE.items.contains { $0.event.id == partner.id })
}

import Foundation
import Testing

@testable import StayaCore

// Same spelling, different encrypted actors. Neither a saved draft nor a
// per-room decision may migrate simply because a second file uses that name.
@Test func personalDraft() throws {
  let a = try Household(handle: "sam", display: "Sam", publish: true)
  let b = try Household(handle: "sam", display: "Sam", publish: true)
  let vault = try WalletFile(passphrase: UUID().uuidString)
  var local = a.reader
  let marker = "Unsent " + UUID().uuidString
  local.draft = marker
  local.followed = [.ge]
  local.selected = .am
  #expect(local.sources == [.am])
  let bytes = try vault.seal(a.savingReader(local))
  #expect(bytes.range(of: Data(marker.utf8)) == nil)
  let restored = try vault.read(bytes)
  #expect(restored.reader == local)
  #expect(b.reader.draft.isEmpty)
  #expect(throws: LabError.denied) { try b.savingReader(local) }
  local.selected = nil
  #expect(local.sources == [.ge])
  local.draft = String(repeating: "z", count: 4097)
  #expect(throws: LabError.denied) { try a.savingReader(local) }
}

// Real opaque continuations, changes at just one site, an encrypted restart,
// a hidden copy, and a viewer-wide block are independent decisions.
@Test(.enabled(if: ProcessInfo.processInfo.environment["STAYA_CONTINUITY"] == "1"))
func isolatedFeedBookmarks() async throws {
  let account = try Household(handle: "reader", display: "Reader", publish: true)
  let key = try WalletFile(passphrase: UUID().uuidString)
  let network = LabClient()
  for n in 0..<10 {
    let item = try Note.draft("Older public fixture \(n)", to: .ge, now: 1_700_000_020 + n)
    try await network.publish(item, to: .ge)
  }
  let first = try await network.load(.ge)
  #expect(first.hasMore)
  let older = try await network.load(.ge, after: first)
  let other = try await network.load(.am)
  var state = account.reader
  state.observe(first)
  state.observe(other)
  let secondCheckpoint = try #require(state.visits[.am])
  let selected = try #require(first.items.first)
  state.remember(selected.event.id, at: .ge)
  state.draft = "Keep this only for this account"
  let copy = try key.read(key.seal(account.savingReader(state))).reader
  let resumed = try await network.reopen(.ge, from: copy)
  #expect(!resumed.restarted)
  #expect(resumed.stream.next == first.next)
  #expect(copy.positions[.ge] == selected.event.id)
  #expect(copy.visits[.am] == secondCheckpoint)
  var active = copy
  active.observe(older)
  let prior = try await network.reopen(.ge, from: active)
  #expect(!prior.restarted && prior.stream.items.map(\.event.id) == older.items.map(\.event.id))
  let streams = [older, other]
  let shared = try #require(active.project(streams).first { $0.sources.count == 2 })
  active.selected = .am
  #expect(active.project(streams).allSatisfy { $0.sources == [.am] })
  active.selected = nil
  active.hidden[.ge, default: []].insert(shared.id)
  #expect(active.project(streams).first(where: { $0.id == shared.id })?.sources == [.am])
  active.blocked.insert(shared.item.event.viewerKey)
  #expect(!active.project(streams).contains { $0.id == shared.id })
  active.blocked.removeAll()
  active.followed = [.ge]
  #expect(!active.project(streams).contains { $0.id == shared.id })
  #expect(active.draft == state.draft && active.visits == priorState(older, other, account))
  let addition = try Note.draft("Only Vake moves", to: .ge)
  try await network.publish(addition, to: .ge)
  let changed = try await network.reopen(.ge, from: active)
  #expect(changed.restarted)
  #expect(changed.stream.items.contains { $0.event.id == addition.id })
  active.observe(changed.stream)
  #expect(active.visits[.am] == secondCheckpoint)
  #expect(active.positions[.ge] == selected.event.id)
  #expect(active.hidden[.ge] == [shared.id])
  #expect(active.draft == copy.draft)
  // A swapped cursor cannot be saved under a different issuing scope.
  active.visits[.ge] = secondCheckpoint
  let mismatched = active
  #expect(throws: LabError.denied) { try account.savingReader(mismatched) }
  await #expect(throws: LabError.denied) { try await network.reopen(.ge, from: mismatched) }
}

private func priorState(_ a: PublicStream, _ b: PublicStream, _ account: Household) -> [Site:
  RoomVisit]
{
  var state = account.reader
  state.observe(a)
  state.observe(b)
  return state.visits
}

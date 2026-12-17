import StayaCore
import SwiftUI

@main
struct StayaApplication: App {
  var body: some Scene {
    WindowGroup {
      LabHome()
        #if os(macOS)
          .frame(minWidth: 600, minHeight: 640)
        #endif
    }
    #if os(macOS)
      .defaultSize(width: 740, height: 860)
    #endif
  }
}

@MainActor
@Observable
final class Reader {
  let client = LabClient()
  var streams: [Site: PublicStream] = [:]
  var offline: Set<Site> = []
  var loading: Set<Site> = []
  var local: ReaderState
  var restarted = Set<Site>()
  init(_ state: ReaderState) { local = state }
  var destination: Site?
  var draft = ""
  var mirror = false
  var sending = false
  var pending: (Site, Note)?
  var message = ""

  var sources: [Site] { local.sources }

  var posts: [Post] {
    local.project(sources.compactMap { offline.contains($0) ? nil : streams[$0] })
  }

  func refresh() async {
    async let ge: Void = load(.ge)
    async let am: Void = load(.am)
    _ = await (ge, am)
  }

  func load(_ site: Site, more: Bool = false) async {
    guard local.followed.contains(site) || local.selected == site else { return }
    guard loading.insert(site).inserted else { return }
    defer { loading.remove(site) }
    do {
      let value: PublicStream
      if more {
        value = try await client.load(site, after: streams[site])
      } else {
        let result = try await client.reopen(site, from: local)
        value = result.stream
        if result.restarted { restarted.insert(site) } else { restarted.remove(site) }
      }
      streams[site] = value
      local.observe(value)
      offline.remove(site)
    } catch LabError.stale where more {
      do {
        let fresh = try await client.load(site)
        streams[site] = fresh
        local.observe(fresh)
        restarted.insert(site)
        offline.remove(site)
      } catch { offline.insert(site) }
    } catch {
      offline.insert(site)
    }
  }

  func post() async {
    guard !sending, let site = destination else { return }
    sending = true
    defer { sending = false }
    do {
      if let (savedSite, note) = pending {
        guard savedSite == site else { return }
        var page = try await client.load(site)
        while !page.items.contains(where: { $0.event.id == note.id }) && page.hasMore {
          page = try await client.load(site, after: page)
        }
        if !page.items.contains(where: { $0.event.id == note.id }) {
          try await client.publish(note, to: site)
        }
      } else {
        let note = try Note.draft(draft, to: site, mirror: mirror && site == .ge)
        pending = (site, note)
        try await client.publish(note, to: site)
      }
      message = "Accepted in \(site.title)"
      pending = nil
      draft = ""
      mirror = false
      destination = nil
      await refresh()
    } catch LabError.rejected(let reason) {
      message = reason
      pending = nil
    } catch {
      message =
        pending == nil
        ? "Check the message length."
        : "Outcome unknown. Check the original post before trying again."
    }
  }
}

struct FeedView: View {
  @Environment(WalletModel.self) private var wallet
  @State private var reader: Reader
  init(initial: ReaderState) { _reader = State(initialValue: Reader(initial)) }
  @Environment(\.scenePhase) private var phase
  private let tint = Color(red: 0.12, green: 0.45, blue: 0.31)

  var body: some View {
    @Bindable var reader = reader
    NavigationStack {
      ScrollViewReader { list in
        List {
          Section {
            HStack {
              Label("Staya", systemImage: "pawprint.fill")
                .font(.largeTitle.bold()).foregroundStyle(tint)
              Spacer()
              Text("REGTEST").font(.caption.bold().monospaced()).foregroundStyle(.secondary)
            }
            Text(
              "Local network · " + (wallet.family?.ownerName ?? "Shared test author")
                + " · Test communities"
            )
            .font(.caption).foregroundStyle(.secondary)
            Picker("Feed", selection: $reader.local.selected) {
              Text("Combined").tag(Site?.none)
              ForEach(Site.allCases) { site in Text(site.title).tag(Optional(site)) }
            }
            .pickerStyle(.segmented)
            DisclosureGroup("Rooms in the combined feed") {
              ForEach(Site.allCases) { site in
                Toggle(
                  site.title,
                  isOn: Binding(
                    get: { reader.local.followed.contains(site) },
                    set: { on in
                      if on {
                        reader.local.followed.insert(site)
                        Task { await reader.load(site) }
                      } else {
                        reader.local.followed.remove(site)
                      }
                    }))
              }
              Text("A single room can still be viewed without following it.").font(.caption)
            }
          }
          Section("Operators") {
            if reader.sources.isEmpty { Text("Select a room to include it here.") }
            ForEach(reader.sources) { site in
              HStack {
                Text(site.title).bold()
                Text(site.city).foregroundStyle(.secondary)
                Spacer()
                if reader.loading.contains(site) {
                  ProgressView().controlSize(.small)
                } else if reader.offline.contains(site) {
                  Text("Unavailable").foregroundStyle(.orange)
                } else if let stream = reader.streams[site] {
                  Text("Block \(stream.observation.height)").monospacedDigit()
                }
              }
              if reader.restarted.contains(site) {
                Text("\(site.title) changed. Reopened the current page.").font(.caption)
              }
              if let id = reader.local.positions[site] {
                if reader.posts.contains(where: { $0.id == id && $0.sources.contains(site) }) {
                  Button("Jump to saved \(site.title) note") { list.scrollTo(id, anchor: .center) }
                } else {
                  Text("Saved \(site.title) position is outside the visible page.").font(.caption)
                }
              }
            }
          }
          Section("Public notes") {
            if !reader.offline.isDisjoint(with: reader.sources) {
              Label("Incomplete feed. Refresh to reconnect.", systemImage: "wifi.exclamationmark")
                .foregroundStyle(.orange)
            }
            ForEach(reader.posts) { post in
              PostView(
                post: post,
                hide: { site in reader.local.hidden[site, default: []].insert(post.id) },
                bookmark: { site in reader.local.remember(post.id, at: site) },
                block: { reader.local.blocked.insert(post.item.event.viewerKey) }
              )
              .id(post.id)
            }
            ForEach(reader.sources) { site in
              if reader.streams[site]?.hasMore == true && !reader.offline.contains(site) {
                Button("Load older notes from \(site.title)") {
                  Task { await reader.load(site, more: true) }
                }
              }
            }
            if !reader.local.hidden.isEmpty {
              Button("Restore hidden copies") { reader.local.hidden.removeAll() }
            }
            if !reader.local.blocked.isEmpty {
              Button("Unblock hidden authors (\(reader.local.blocked.count))") {
                reader.local.blocked.removeAll()
              }
            }
          }
          if let family = wallet.family {
            SignedComposer(family: family, reader: reader)
          } else {
            Section("New public note · shared demo author") {
              Group {
                TextField("Share a test walk", text: $reader.draft, axis: .vertical)
                  .lineLimit(2...5)
                Picker("Destination", selection: $reader.destination) {
                  Text("Choose").tag(Site?.none)
                  ForEach(Site.allCases) { site in Text(site.title).tag(Optional(site)) }
                }
                if reader.destination == .ge {
                  Toggle("Allow an Arabkir mirror", isOn: $reader.mirror)
                }
              }
              .disabled(reader.sending || reader.pending != nil)
              Button(
                reader.pending == nil
                  ? "Publish to \(reader.destination?.title ?? "…")" : "Reconcile original post"
              ) {
                Task { await reader.post() }
              }
              .disabled(
                reader.sending || reader.destination == nil
                  || reader.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
              if !reader.message.isEmpty { Text(reader.message).font(.callout) }
            }
          }
        }
      }
      .toolbar {
        Button("Refresh", systemImage: "arrow.clockwise") {
          Task { await reader.refresh() }
        }
        .disabled(!reader.loading.isEmpty)
      }
      .refreshable { await reader.refresh() }
      .task { await reader.refresh() }
      .onChange(of: reader.local) { wallet.remember(reader.local) }
      .onChange(of: wallet.working) {
        if !wallet.working {
          if wallet.family?.queuedPost != nil { reader.local.draft = "" }
          wallet.remember(reader.local)
        }
      }
      .onChange(of: reader.local.selected) {
        if let site = reader.local.selected { Task { await reader.load(site) } }
      }
      .onChange(of: phase) { _, value in
        if value == .active { Task { await reader.refresh() } }
      }
    }
    .tint(tint)
  }
}

struct PostView: View {
  let post: Post
  let hide: (Site) -> Void
  let bookmark: (Site) -> Void
  let block: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(post.item.origin.title, systemImage: "leaf.fill").font(.headline)
        Spacer()
        Menu("Copies", systemImage: "ellipsis.circle") {
          ForEach(post.sources) { site in
            Button("Save my place in \(site.title)") { bookmark(site) }
            Button("Hide in \(site.title)") { hide(site) }
          }
          Button("Block this author in all rooms") { block() }
        }
      }
      Text(post.item.event.authorLabel).font(.caption.monospaced()).foregroundStyle(.secondary)
      Text(verbatim: post.item.event.content).font(.body)
      Text("Served by " + post.sources.map(\.title).joined(separator: " · "))
        .font(.caption).foregroundStyle(.secondary)
      Text("Signed · " + post.id.prefix(14)).font(.caption.monospaced()).textSelection(.enabled)
    }
    .padding(.vertical, 6)
  }
}

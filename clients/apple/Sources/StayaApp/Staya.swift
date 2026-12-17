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
  var hidden: [Site: Set<String>] = [:]
  var selected: Site?
  var destination: Site?
  var draft = ""
  var mirror = false
  var sending = false
  var pending: (Site, Note)?
  var message = ""

  var sources: [Site] { selected.map { [$0] } ?? Site.allCases }

  var posts: [Post] {
    Post.merge(sources.compactMap { offline.contains($0) ? nil : streams[$0] }, hidden: hidden)
  }

  func refresh() async {
    async let ge: Void = load(.ge)
    async let am: Void = load(.am)
    _ = await (ge, am)
  }

  func load(_ site: Site, more: Bool = false) async {
    guard loading.insert(site).inserted else { return }
    defer { loading.remove(site) }
    do {
      let value = try await client.load(site, after: more ? streams[site] : nil)
      streams[site] = value
      offline.remove(site)
    } catch LabError.stale where more {
      do {
        streams[site] = try await client.load(site)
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
  @State private var reader = Reader()
  @Environment(\.scenePhase) private var phase
  private let tint = Color(red: 0.12, green: 0.45, blue: 0.31)

  var body: some View {
    @Bindable var reader = reader
    NavigationStack {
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
          Picker("Feed", selection: $reader.selected) {
            Text("Both").tag(Site?.none)
            ForEach(Site.allCases) { site in Text(site.title).tag(Optional(site)) }
          }
          .pickerStyle(.segmented)
        }
        Section("Operators") {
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
          }
        }
        Section("Public notes") {
          if !reader.offline.isDisjoint(with: reader.sources) {
            Label("Incomplete feed. Refresh to reconnect.", systemImage: "wifi.exclamationmark")
              .foregroundStyle(.orange)
          }
          ForEach(reader.posts) { post in
            PostView(post: post) { site in
              reader.hidden[site, default: []].insert(post.id)
            }
          }
          ForEach(reader.sources) { site in
            if reader.streams[site]?.hasMore == true && !reader.offline.contains(site) {
              Button("Load older notes from \(site.title)") {
                Task { await reader.load(site, more: true) }
              }
            }
          }
          if !reader.hidden.isEmpty {
            Button("Restore hidden copies") { reader.hidden.removeAll() }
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
      .toolbar {
        Button("Refresh", systemImage: "arrow.clockwise") {
          Task { await reader.refresh() }
        }
        .disabled(!reader.loading.isEmpty)
      }
      .refreshable { await reader.refresh() }
      .task { await reader.refresh() }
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

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Label(post.item.origin.title, systemImage: "leaf.fill").font(.headline)
        Spacer()
        Menu("Copies", systemImage: "ellipsis.circle") {
          ForEach(post.sources) { site in
            Button("Hide in \(site.title)") { hide(site) }
          }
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

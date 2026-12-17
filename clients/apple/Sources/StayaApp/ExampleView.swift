import StayaCore
import SwiftUI

struct ExampleView: View {
  let file: URL
  @State private var reading: PublicExample?
  @State private var failure: String?
  @State private var attempt = 0
  @State private var selected: Site = .ge

  var body: some View {
    NavigationStack {
      List {
        Section {
          Label("Offline · Namecoin regtest", systemImage: "internaldrive")
            .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
          Text(
            "This public example travels with the app. It shows a past state on a private test chain. Live services on this device are separate."
          )
          .font(.callout)
        }
        if let record = reading {
          pet(record)
          room(record)
          confirmations(record)
        } else if let failure {
          Section {
            Label("Could not verify this sample", systemImage: "exclamationmark.triangle")
              .foregroundStyle(.orange)
            Text(failure).font(.callout)
          }
        } else {
          ProgressView("Checking the signed records and blocks…")
        }
      }
      .navigationTitle("Staya in your pocket")
      .toolbar {
        ToolbarItem(placement: .primaryAction) {
          Button("Verify again", systemImage: "arrow.clockwise") {
            attempt += 1
          }.disabled(reading == nil && failure == nil)
        }
      }
      .task(id: attempt) {
        reading = nil
        failure = nil
        do {
          let loaded = try await Self.load(file)
          guard !Task.isCancelled else { return }
          reading = loaded
        } catch {
          guard !Task.isCancelled else { return }
          failure = error.localizedDescription
        }
      }
    }
  }

  private nonisolated static func load(_ file: URL) async throws -> PublicExample {
    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
    guard let size, (1...PublicExample.maxBytes).contains(size) else { throw LightError.encoding }
    return try PublicExample.check(Data(contentsOf: file))
  }

  private func pet(_ value: PublicExample) -> some View {
    Section("Pet passport") {
      HStack(spacing: 14) {
        Image(systemName: "pawprint.fill").font(.largeTitle).foregroundStyle(.tint)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 3) {
          Text(value.display).font(.title2.bold())
          Text(value.name).font(.footnote.monospaced()).foregroundStyle(.secondary)
        }
      }.accessibilityElement(children: .combine)
      LabeledContent("Species", value: value.species.capitalized)
      LabeledContent("Last recorded status", value: value.status.capitalized)
      LabeledContent("Registered in block", value: String(value.registered))
      LabeledContent("Updated in block", value: String(value.updated))
      DisclosureGroup("Name evidence") {
        identifier("Registration transaction", value.registration)
        identifier("Update transaction", value.update)
        identifier("Signed manifest SHA-256", value.manifest)
      }
    }
  }

  private func room(_ value: PublicExample) -> some View {
    Section("Public walks") {
      Picker("Community", selection: $selected) {
        ForEach(value.rooms) { source in Text(source.site.title).tag(source.site) }
      }.pickerStyle(.segmented)
      if let feed = value.rooms.first(where: { $0.site == selected }) {
        ForEach(feed.notes) { note in
          VStack(alignment: .leading, spacing: 6) {
            Text(note.content)
            Label("Nostr signature verified", systemImage: "checkmark.seal")
              .font(.caption).foregroundStyle(.secondary)
          }.accessibilityElement(children: .combine)
        }
        DisclosureGroup("Archive in block \(feed.height)") {
          identifier("Public root", feed.root)
          identifier("Anchor transaction", feed.txid)
        }
      }
    }
  }

  private func confirmations(_ value: PublicExample) -> some View {
    Section {
      Label("Checked on this device", systemImage: "checkmark.circle.fill")
        .foregroundStyle(.tint).font(.headline)
      LabeledContent("Headers after genesis", value: String(value.height))
      LabeledContent("Merged mining proofs", value: String(value.auxiliary))
      identifier("Last included block", value.block)
    } header: {
      Text("Namecoin")
    } footer: {
      Text(
        "The signatures and four transaction paths match these blocks. A later update, expiry or revocation may exist. No live network was queried."
      )
    }
  }

  private func identifier(_ title: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
      Text(value).font(.caption.monospaced()).textSelection(.enabled)
    }
  }
}

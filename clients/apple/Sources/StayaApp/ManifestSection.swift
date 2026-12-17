import StayaCore
import SwiftUI

struct ManifestSection: View {
  let family: Household
  @Environment(WalletModel.self) private var model
  @State private var site: Site = .ge
  @State private var approval = false
  @State private var received: RetrievedManifest?

  var body: some View {
    Section("Find my public manifest over Nostr") {
      Text(
        "A separate public key in your Namecoin record lets readers find a signed manifest. It gives no right to post or access private information."
      )
      .font(.callout)
      if family.discoversManifest {
        Picker("Relay", selection: $site) {
          ForEach(Site.allCases) { Text($0.title).tag($0) }
        }.pickerStyle(.segmented)
        Button("Publish current copy", systemImage: "arrow.up.circle") {
          run(publish: true)
        }
        Button("Retrieve and verify", systemImage: "checkmark.seal") {
          run(publish: false)
        }
        if let item = received {
          LabeledContent("Verified at block", value: String(item.height))
          LabeledContent("Revision", value: String(item.revision))
          LabeledContent("Received bytes", value: String(item.bytes.count))
          Text(item.address).font(.caption.monospaced()).textSelection(.enabled)
        }
        Text(
          "Each new profile revision needs a new copy. Publish separately to each relay you want to use. Previous public copies may remain available."
        )
        .font(.caption).foregroundStyle(.secondary)
      }
      Button(family.discoversManifest ? "Remove discovery key" : "Enable discovery") {
        approval = true
      }.disabled(family.queuedPost != nil)
    }
    .onChange(of: site) { received = nil }
    .confirmationDialog(
      "Update your public name for 0.002 test NMC?", isPresented: $approval,
      titleVisibility: .visible
    ) {
      Button("Confirm name update") {
        received = nil
        model.submit { try $0.setDiscovery(enabled: !$0.discoversManifest, consent: true) }
      }
      Button("Cancel", role: .cancel) {}
    }
  }

  private func run(publish: Bool) {
    received = nil
    let target = site
    model.perform {
      let client = LabClient()
      if publish { try await client.publishManifest(family, to: target) }
      let result = try await client.readManifest(family.ownerName, via: target)
      guard result.actor == family.ownerID else { throw LabError.wrongSource }
      received = result
      model.notice = "Verified the public manifest from \(target.title)."
    }
  }
}

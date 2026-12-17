import StayaCore
import SwiftUI

struct PostingKeys: View {
  let family: Household
  @Environment(WalletModel.self) private var wallet
  @State private var action: Bool?

  var body: some View {
    Section("Nostr author · Vake") {
      Text(
        "Choose whether to link a separate signing key publicly to this registered profile. The visible author and key may be retained with previous posts."
      ).font(.caption)
      if let key = family.postKey {
        Text(key).font(.caption.monospaced()).textSelection(.enabled)
        Button("Rotate signing key") { action = true }
        Button("Disable new posts", role: .destructive) { action = false }
      } else {
        Button("Enable personal posting") { action = true }
      }
    }
    .disabled(family.queuedPost != nil)
    .confirmationDialog(
      action == true ? "Publish a new Vake signing key?" : "Withdraw your current signing key?",
      isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
      titleVisibility: .visible,
      presenting: action
    ) { enable in
      Button("Confirm name update") {
        wallet.submit { try $0.setPosting(enabled: enable, consent: true) }
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text(
        "The update spends 0.002 test NMC. Back up the updated wallet. Earlier signed messages remain public."
      )
    }
  }
}

struct SignedComposer: View {
  let family: Household
  let reader: Reader
  @Environment(WalletModel.self) private var wallet
  @State private var mirror = false
  @State private var archive = false
  @State private var confirm = false
  @State private var discard = false

  var body: some View {
    Section("Post as \(family.ownerDisplay)") {
      Text(family.ownerName).font(.caption.monospaced())
      if wallet.working { ProgressView("Waiting for the operator…") }
      if !wallet.notice.isEmpty { Text(wallet.notice).font(.callout) }
      if family.awaitingReceipt {
        Text("Finish the pending change in Wallet before publishing.")
      } else if let original = family.queuedPost {
        Text("Pending at Vake · \(original.id.prefix(12))").font(.caption)
        Text(verbatim: original.content)
        Button("Reconcile this signed post") { deliver() }
        Button("Stop retrying", role: .destructive) { discard = true }
      } else if family.isOrganization {
        Text("Circle wallets manage a separate roster. Open a personal wallet to publish in Vake.")
      } else if family.postKey == nil {
        Text("Enable a Vake author key in Wallet to post from this account.")
      } else {
        Text(
          "Vake accepts registered authors. Arabkir requires separate membership for a direct post. No automatic forwarding."
        ).font(.caption)
        TextField(
          "Public note for Vake",
          text: Binding(get: { reader.local.draft }, set: { reader.local.draft = $0 }),
          axis: .vertical
        ).lineLimit(2...6)
        Text(
          reader.local.draft.utf8.count > 4096
            ? "Draft too long to save or send."
            : "The wallet keeps drafts encrypted. Confirm delivery choices again after unlocking."
        ).font(.caption)
        Toggle("Permit a copy in the Arabkir room", isOn: $mirror)
        Toggle("Permit public archive retention and backup", isOn: $archive)
        Button("Review and sign for Vake") { confirm = true }
          .disabled(
            reader.local.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              || reader.local.draft.utf8.count > 4096)
      }
    }
    .disabled(wallet.working)
    .confirmationDialog(
      "Publish with your personal lab key?", isPresented: $confirm, titleVisibility: .visible
    ) {
      Button("Publish to Vake") { deliver() }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(
        "\(family.ownerName) · \(mirror ? "Arabkir mirror allowed" : "Vake only") · \(archive ? "Archive allowed" : "Excluded from the lab archive"). Public readers can retain a copy."
      )
    }
    .confirmationDialog(
      "Stop retrying this post?", isPresented: $discard, titleVisibility: .visible
    ) {
      Button("Check the receipt and clear the request", role: .destructive) { deliver(clear: true) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("An already accepted copy will stay public.")
    }
  }

  private func deliver(clear: Bool = false) {
    wallet.sendPost(reader.local.draft, mirror: mirror, archive: archive, clear: clear) {
      reader.local.draft = ""
      mirror = false
      archive = false
      await reader.refresh()
    }
  }
}

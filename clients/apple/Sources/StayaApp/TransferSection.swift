import StayaCore
import SwiftUI
import UniformTypeIdentifiers

struct TransferSection: View {
  let family: Household
  @Environment(WalletModel.self) private var model
  @State private var handle = ""
  @State private var reading = false
  @State private var offer: TransferOffer?
  @State private var preview: Passport?
  @State private var response: TransferResponse?
  @State private var confirm: Step?
  private enum Step { case accept, publish, cancel, discard }

  var body: some View {
    Section("Transfer pet control") {
      if let proposal = family.transferResponse {
        pending(proposal)
      } else if family.petID != nil {
        send
      } else {
        receive
      }
    }
    .fileImporter(isPresented: $reading, allowedContentTypes: [.data]) { result in
      do {
        let url = try result.get()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          n <= 1_048_576
        else { throw LabError.malformed }
        let bytes = try Data(contentsOf: url)
        if family.petID != nil {
          response = try TransferResponse(data: bytes)
        } else {
          let proposal = try TransferOffer(data: bytes)
          model.perform {
            let passport = try await proposal.checked(at: .am)
            self.offer = proposal
            self.preview = passport
          }
        }
      } catch { model.report(error) }
    }
    .confirmationDialog(
      "Confirm a change of control",
      isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
      titleVisibility: .visible, presenting: confirm
    ) { step in
      switch step {
      case .accept:
        Button("Prepare my signed acceptance") {
          guard let offer else { return }
          model.submit { try await $0.acceptTransfer(offer, consent: true) }
        }
      case .publish:
        Button("Sign with control and recovery, then transfer", role: .destructive) {
          guard let response else { return }
          model.submit { try await $0.approveTransfer(response, consent: true) }
        }
      case .cancel:
        Button("Rotate the current outputs and invalidate this offer") {
          model.submit { try $0.renew() }
          response = nil
        }
      case .discard:
        Button("Check and discard an obsolete response", role: .destructive) {
          model.submit { try await $0.releaseStaleResponse() }
          offer = nil
          preview = nil
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { step in
      switch step {
      case .accept:
        Text(
          "Your signed response authorizes a public contact link and one 0.002 test NMC profile update. Save your new encrypted backup first."
        )
      case .publish:
        Text(
          "Transfer \(family.petDisplay ?? "this profile") to @\(family.handoverOffer?.recipient ?? "")? Your old control and recovery keys will stop working. Current contacts will be replaced. Each of the three updates costs 0.002 test NMC."
        )
      case .cancel:
        Text(
          "Renew both names at 0.002 test NMC each. The recipient can then discard the obsolete response."
        )
      case .discard:
        Text("This requires a confirmed replacement output under the previous controller.")
      }
    }
  }

  @ViewBuilder private var send: some View {
    Text(
      "Control epoch \(family.petEpoch ?? 0). Transferring the digital profile preserves active collar tags and replaces the contact list. It does not determine legal ownership."
    )
    .font(.caption)
    if let offer = family.handoverOffer {
      Text("Recipient · @" + offer.recipient)
      Button("Export the request privately") {
        do { try model.dataForExport(offer.encoded, as: "Staya-transfer.staya-offer") } catch {
          model.report(error)
        }
      }
      Button("Import recipient’s acceptance") {
        response = nil
        reading = true
      }
      if let response {
        Text("Proposed · \(response.petName) → \(response.recipient)").textSelection(.enabled)
        Button("Verify and transfer control", role: .destructive) { confirm = .publish }
      }
      Button("Invalidate the offer") { confirm = .cancel }
    } else {
      TextField("New holder’s registered handle", text: $handle)
      Button("Prepare transfer request") {
        let target = handle
        model.submit { try await $0.proposeTransfer(to: target) }
      }.disabled(handle.isEmpty || !model.lastVerified)
    }
  }

  @ViewBuilder private var receive: some View {
    Button("Import a pet transfer request") {
      offer = nil
      preview = nil
      reading = true
    }
    if let offer, let preview {
      Text("\(preview.display) · \(preview.species) · epoch \(preview.epoch)")
      Text("\(offer.sender) → @\(offer.recipient)").font(.caption)
      Text(preview.actorID).font(.caption).textSelection(.enabled)
      Text(
        "You will be the only listed contact. Keep the same tags. Earlier private records are excluded."
      )
      Button("Accept with new keys") { confirm = .accept }
        .disabled("id/staya-u-" + offer.recipient != family.ownerName)
    }
  }

  @ViewBuilder private func pending(_ proposal: TransferResponse) -> some View {
    Text(proposal.petName).monospaced()
    Text(
      "Back up this wallet before sending the acceptance. Keep the request and response private. Never exchange your wallet or passphrase."
    )
    .font(.caption)
    Button("Export signed acceptance") {
      do { try model.dataForExport(proposal.encoded, as: "Staya-acceptance.staya-response") } catch
      { model.report(error) }
    }
    Button("Verify and take control") {
      model.submit { account in
        guard try await model.client.sync() else { throw IdentityError.missing }
        return try await account.completeTransfer()
      }
    }
    Button("Check for cancellation") { confirm = .discard }
  }
}

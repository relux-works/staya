import StayaCore
import SwiftUI

struct HolderPaymentSection: View {
  @Environment(WalletModel.self) private var model
  let deposit: RegistrationDeposit
  @State private var transaction = ""
  @State private var confirm = false

  var body: some View {
    Group {
      Label("Private regtest only", systemImage: "testtube.2").font(.headline)
      Text(
        "Back up this wallet. Make one transfer from a wallet on this same regtest. The amount must arrive in a single output. Pay the sending fee separately. Never send real coins."
      )
      .font(.callout)
      LabeledContent("Exact test NMC", value: deposit.coins)
      Text(deposit.address).font(.body.monospaced()).textSelection(.enabled)
      ShareLink(item: deposit.address) {
        Label("Share test address", systemImage: "square.and.arrow.up")
      }
      Text(
        "Wait for confirmation, then paste the transaction ID. The lab accepts only a matching deposit. Name availability can change. This test wallet has no general withdrawal function."
      ).font(.caption)
      TextField("Funding transaction ID", text: $transaction, axis: .vertical)
        .autocorrectionDisabled()
        .font(.callout.monospaced())
        #if os(iOS)
          .textInputAutocapitalization(.never)
        #endif
      Button("Check deposit and register") { confirm = true }
        .disabled(transaction.wholeMatch(of: /[0-9a-f]{64}/) == nil)
        .confirmationDialog(
          "Spend \(deposit.coins) test NMC to fund the selected profiles and publish them?",
          isPresented: $confirm, titleVisibility: .visible
        ) {
          Button("Sign and register") {
            let id = transaction
            model.submit { try await WalletNetwork().preparePayment($0, txid: id) }
          }
          Button("Cancel", role: .cancel) {}
        }
    }
  }
}

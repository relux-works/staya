import StayaCore
import SwiftUI

struct LinkSection: View {
  let family: Household
  @Environment(WalletModel.self) private var model
  @State private var kind: PublicRelation = .memberOf
  @State private var handle = ""
  @State private var observed: LinkObservation?
  @State private var action: Action?

  private enum Action {
    case declare(LinkObservation)
    case remove(LocalDeclaration)
  }

  var body: some View {
    Section(family.isOrganization ? "Check an applicant" : "Public identity links") {
      if !family.isOrganization {
        Picker("Relationship", selection: $kind) {
          ForEach(PublicRelation.allCases) { kind in Text(kind.title).tag(kind) }
        }.pickerStyle(.segmented)
      }
      TextField(
        family.isOrganization
          ? "Person handle" : kind == .memberOf ? "Circle handle" : "Other account handle",
        text: $handle
      )
      .autocorrectionDisabled()
      #if os(iOS)
        .textInputAutocapitalization(.never)
      #endif
      Button("Check current statements", systemImage: "checkmark.seal") {
        observed = nil
        model.perform { observed = try await family.inspectLink(kind, handle: handle, via: .am) }
      }.disabled(handle.isEmpty)
      if let view = observed {
        Text(view.peerName).font(.headline)
        Text(view.peerActor).font(.caption.monospaced()).textSelection(.enabled)
        Label(status(view), systemImage: "link").font(.callout)
        Text("Arabkir · regtest block \(view.height)").font(.caption).foregroundStyle(.secondary)
        if !family.isOrganization && (view.status == .none || view.status == .peerOnly) {
          Button(kind == .memberOf ? "Publish my declaration" : "Publish my side of this link") {
            action = .declare(view)
          }.disabled(family.queuedPost != nil)
        }
      }
      Text(
        kind == .memberOf
          ? "A declaration creates no membership. Use the invitation and issuer proof to confirm membership."
          : "Each account must sign its own statement. The link shares no keys, permissions or private data. It does not verify a person's legal identity."
      )
      .font(.caption).foregroundStyle(.secondary)
      ForEach(family.publicLinks) { link in
        VStack(alignment: .leading, spacing: 5) {
          Text("My statement · \(link.kind.title)").font(.subheadline.bold())
          Text(link.peer).font(.caption.monospaced()).textSelection(.enabled)
          Button("Withdraw my statement", role: .destructive) { action = .remove(link) }
            .disabled(family.queuedPost != nil)
        }
      }
    }
    .onChange(of: kind) { observed = nil }
    .onChange(of: handle) { observed = nil }
    .confirmationDialog(
      "Change my public profile",
      isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
      titleVisibility: .visible, presenting: action
    ) { pending in
      switch pending {
      case .declare(let step):
        Button("Link publicly to \(step.peerName)") {
          let input = handle
          observed = nil
          model.submit { account in
            let fresh = try await account.inspectLink(step.kind, handle: input, via: .am)
            guard
              fresh.peerActor == step.peerActor && fresh.peerName == step.peerName
                && fresh.status == step.status
            else { throw IdentityError.conflict }
            return try account.declaring(fresh, consent: true)
          }
        }
      case .remove(let link):
        Button("Withdraw from the current profile", role: .destructive) {
          observed = nil
          model.submit { try $0.removingLink(link, consent: true) }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text(
        "This signed name update costs 0.002 test NMC. Earlier public copies may remain available.")
    }
  }

  private func status(_ view: LinkObservation) -> String {
    switch view.status {
    case .none: return "No active declaration"
    case .declared:
      return view.kind == .memberOf ? "Declared by the person only" : "Signed on this side only"
    case .peerOnly: return "Signed by the other account only"
    case .reciprocal: return "Both accounts claim shared control"
    case .entryLinked: return "Acceptance linked to an entry. Check the issuer proof separately."
    }
  }
}

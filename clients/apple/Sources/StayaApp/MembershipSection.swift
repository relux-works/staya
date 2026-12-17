import StayaCore
import SwiftUI
import UniformTypeIdentifiers

struct MembershipSection: View {
  let family: Household
  @Environment(WalletModel.self) private var wallet
  @State private var importing = false
  @State private var handle = ""
  @State private var candidate: MembershipFile?
  @State private var publication = false
  @State private var action: Action?
  @State private var site = Site.am

  private enum Action {
    case invite(String)
    case issue(String)
    case revoke(String)
    case accept(MembershipFile)
    case verify(MembershipFile)
    case leave(MembershipFile)
  }

  var body: some View {
    Section(family.isOrganization ? "Invite-only roster" : "Local circle membership") {
      Text("The circle role is member. It provides no posting, payment, or file permissions.").font(
        .caption)
      if family.isOrganization { issuer } else { applicant }
    }
    .privacySensitive()
    .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { choice in
      do {
        let url = try choice.get()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 131072
        else { throw LabError.malformed }
        candidate = try family.openMembership(Data(contentsOf: url))
      } catch { wallet.report(error) }
    }
    .confirmationDialog(
      "Confirm circle action",
      isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
      titleVisibility: .visible, presenting: action
    ) { step in
      switch step {
      case .invite(let name):
        Button("Allocate an invitation") {
          wallet.submit { try await $0.invitingMember(name) }
          handle = ""
        }
      case .issue(let name):
        Button("Verify acceptance and issue") { wallet.submit { try await $0.confirmMember(name) } }
      case .revoke(let name):
        Button("Spend this entry’s seal", role: .destructive) {
          wallet.submit { try $0.revokeMember(name, consent: true) }
        }
      case .accept(let file):
        Button("Accept and publish my link") {
          wallet.submit { try await $0.acceptMembership(file, consent: true, publishLink: true) }
          candidate = nil
          publication = false
        }
      case .verify(let file):
        Button("Present and check my proof") {
          let chosen = site
          wallet.submit { try await $0.keepingMembership(file, via: chosen) }
          candidate = nil
        }
      case .leave(let file):
        Button("Withdraw my declaration", role: .destructive) {
          wallet.submit { try $0.leavingCircle(file.issuer) }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { step in
      switch step {
      case .invite(let name):
        Text(
          "Dedicate one of the eight prefunded outputs to @\(name). Send only the encrypted invitation."
        )
      case .issue(let name):
        Text(
          "Check @\(name)’s signed acceptance and publish a new masked root. This costs 0.002 test NMC. Refresh proofs for other members."
        )
      case .revoke(let name):
        Text(
          "End this invitation or membership for @\(name). Return 0.008 test NMC to the original circle key and pay a 0.002 fee. This slot cannot be reused."
        )
      case .accept(let file):
        Text(
          "Publish a public member-of statement for \(file.issuerName) at a cost of 0.002 test NMC. The issuer must confirm your membership separately."
        )
      case .verify(let file):
        Text(
          "Present the selected leaf, path, revocation outpoint and statement reference to \(site.title). Save the proof locally only after verification. Entry \(file.entryID.prefix(16))."
        )
      case .leave(let file):
        Text(
          "Stop your current affiliation with \(file.issuerName) by publishing a new revision. This costs 0.002 test NMC. Old public records remain visible."
        )
      }
    }
  }

  @ViewBuilder private var issuer: some View {
    Text("Unallocated seals · \(family.membersAvailable) of 8")
    TextField("Registered person’s handle", text: $handle)
    Button("Prepare invitation") { action = .invite(handle) }
      .disabled(handle.isEmpty || family.membersAvailable == 0)
    ForEach(family.invitations) { row in
      DisclosureGroup("@\(row.handle) · \(row.status.rawValue)") {
        Text(row.id).font(.caption.monospaced()).textSelection(.enabled)
        if row.status != .withdrawn {
          Button(row.status == .issued ? "Export current proof" : "Export encrypted invitation") {
            wallet.perform {
              let data = try await family.membershipFile(row.handle)
              wallet.dataForExport(data, as: "Staya-circle.staya-circle")
            }
          }
          if row.status == .invited {
            Button("Check signed acceptance") { action = .issue(row.handle) }
          }
          Button("Withdraw this entry", role: .destructive) { action = .revoke(row.handle) }
        }
      }
    }
    Text(
      "Issued is a record of the organization’s action. A live membership also requires the person’s selected statement and an unspent seal. Back up after each change."
    ).font(.caption)
  }

  @ViewBuilder private var applicant: some View {
    Picker("Proof verifier", selection: $site) {
      ForEach(Site.allCases) { s in Text(s.title).tag(s) }
    }
    Button("Import invitation or updated proof") {
      candidate = nil
      publication = false
      importing = true
    }
    if let file = candidate {
      Text(file.issuerName).font(.headline)
      Text(file.issuer).font(.caption.monospaced()).textSelection(.enabled)
      if file.included {
        Button("Check and save this proof") { action = .verify(file) }
      } else {
        Toggle("Allow the public link between my actor and this issuer", isOn: $publication)
        Button("Accept invitation") { action = .accept(file) }.disabled(!publication)
      }
    }
    ForEach(family.circles, id: \.issuer) { file in
      DisclosureGroup(file.issuerName) {
        Text(file.entryID).font(.caption.monospaced()).textSelection(.enabled)
        if file.included {
          Text("Saved proof. Recheck before relying on membership.").font(.caption)
          Button("Recheck now") {
            let chosen = site
            wallet.perform {
              let result = try await family.checkMembership(file, via: chosen)
              wallet.notice = "Confirmed member at block \(result.height) via \(chosen.title)."
            }
          }
        } else {
          Text("Declaration published. Ask the issuer to confirm and send your encrypted proof.")
            .font(.caption)
        }
        Button("Leave circle", role: .destructive) { action = .leave(file) }
      }
    }
  }
}

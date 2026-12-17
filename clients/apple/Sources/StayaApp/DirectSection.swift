import StayaCore
import SwiftUI
import UniformTypeIdentifiers

struct DirectSection: View {
  let family: Household
  @Environment(WalletModel.self) private var model
  @State private var writing = false
  @State private var chosen: DisclosureKind = .care
  @State private var audience = ""
  @State private var purpose = ""
  @State private var routine = ""
  @State private var allergies = ""
  @State private var emergency = ""
  @State private var currency = "GEL"
  @State private var reference = "DEMO-1"
  @State private var selectingFile = false
  @State private var received: DirectDocument?
  @State private var verification: SectionStatus?
  @State private var verifiedAt: Date?
  @State private var site = Site.am
  @State private var unavailable = false
  @State private var action: Action?

  private enum Action {
    case commit(DirectDraft)
    case release(Extract)
    case remove(Extract)
  }

  private var kind: DisclosureKind { family.petID == nil ? .payee : chosen }

  private var draft: DirectDraft {
    let fields =
      kind == .care
      ? ["routine": routine, "allergies": allergies, "emergency": emergency].filter {
        !$0.value.isEmpty
      }
      : [
        "beneficiary": family.ownerDisplay, "method": "local-demo", "currency": currency,
        "reference": reference,
      ]
    return DirectDraft(kind: kind, handle: audience, purpose: purpose, fields: fields)
  }

  var body: some View {
    Section("Private extracts") {
      Text(
        "Share one signed copy directly. The recipient may keep it. Only a salted commitment and the section type appear in the public profile. Use fictional details."
      )
      .font(.caption)
      Button("Open an encrypted extract", systemImage: "lock.open") {
        received = nil
        clearCheck()
        selectingFile = true
      }
      if let received { read(received) }
      if family.petID != nil {
        Picker("My section", selection: $chosen) {
          Text("Care sheet").tag(DisclosureKind.care)
          Text("Payee").tag(DisclosureKind.payee)
        }.pickerStyle(.segmented)
      } else {
        Text("My payee instructions").font(.headline)
      }
      if let saved = family.section(kind) {
        DisclosureGroup("Committed copy · revision \(saved.revision)") {
          details(saved, showFields: true)
          Button("Verify recipient and export") { action = .release(saved) }
          Button("Withdraw current copy", role: .destructive) { action = .remove(saved) }
        }
      }
      DisclosureGroup("Prepare a new copy", isExpanded: $writing) { compose }
    }
    .privacySensitive()
    .onDisappear {
      clearCheck()
      received = nil
    }
    .onChange(of: site) { clearCheck() }
    .onChange(of: kind) { clearDraft() }
    .fileImporter(isPresented: $selectingFile, allowedContentTypes: [.data]) { choice in
      model.perform {
        let source = try choice.get()
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          size <= 2_097_152
        else { throw LabError.malformed }
        let bytes = try Data(contentsOf: source)
        let document = try await Task.detached { [family] in try family.openSection(bytes) }.value
        self.received = document
      }
    }
    .confirmationDialog(
      "Confirm private disclosure",
      isPresented: Binding(
        get: { action != nil }, set: { if !$0 { action = nil } }), titleVisibility: .visible,
      presenting: action
    ) { request in
      switch request {
      case .commit(let draft):
        Button("Publish commitment") {
          clearDraft()
          model.submit { try await $0.commitSection(draft, consent: true) }
        }
      case .release(let extract):
        Button("Encrypt for this recipient") {
          model.perform {
            let data = try await family.exportSection(extract.section, consent: true)
            model.dataForExport(data, as: "Staya-private.staya-extract")
          }
        }
      case .remove(let extract):
        Button("Withdraw", role: .destructive) {
          model.submit { try $0.withdrawSection(extract.section) }
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { request in
      switch request {
      case .commit(let draft):
        Text(
          "Commit \(draft.fields.count) fields for @\(draft.handle) · \(draft.purpose)? This replaces the current section at a cost of 0.002 test NMC. Export is a separate choice."
        )
      case .release(let extract):
        Text(
          "Release the displayed fields to \(extract.audience) · revision \(extract.revision)? A recipient can keep this copy after withdrawal."
        )
      case .remove:
        Text(
          "Spend 0.002 test NMC to remove this section from the current profile? Previously delivered copies remain readable."
        )
      }
    }
  }

  @ViewBuilder private var compose: some View {
    TextField("Recipient’s registered handle", text: $audience)
    TextField("Purpose", text: $purpose)
    if kind == .care {
      TextField("Routine", text: $routine)
      TextField("Allergies", text: $allergies)
      TextField("Emergency instructions", text: $emergency)
      Text("Only nonempty fields will be signed. This is a holder’s statement.").font(.caption)
    } else {
      Text("Beneficiary · \(family.ownerDisplay) · local-demo")
      Picker("Currency", selection: $currency) {
        Text("GEL").tag("GEL")
        Text("AMD").tag("AMD")
      }
      TextField("DEMO- reference", text: $reference)
      Text(
        "Use DEMO- and up to 32 uppercase letters, digits or hyphens. No account numbers or payment processing."
      ).font(.caption)
    }
    Button("Review commitment") { action = .commit(draft) }
      .disabled(draft.fields.isEmpty || audience.isEmpty || purpose.isEmpty)
  }

  @ViewBuilder private func details(_ value: Extract, showFields: Bool) -> some View {
    Text("\(value.sender) → \(value.audience)").font(.caption).textSelection(.enabled)
    Text("\(value.purpose) · revision \(value.revision)")
    if showFields {
      ForEach(value.fields.keys.sorted(), id: \.self) { key in
        LabeledContent(key.capitalized, value: value.fields[key] ?? "")
      }
    }
    if value.section == .payee {
      Text(
        "Holder-supplied test instructions. No bank verification, payment authorization or settlement."
      ).font(.caption)
    }
  }

  @ViewBuilder private func read(_ document: DirectDocument) -> some View {
    Text("Signed copy · \(document.extract.section.rawValue)").font(.headline)
    Picker("Check using", selection: $site) {
      ForEach(Site.allCases) { site in Text(site.title).tag(site) }
    }
    Text(statusLabel).foregroundStyle(verification == .current ? Color.green : Color.secondary)
    if let verifiedAt { Text(verifiedAt, style: .time).font(.caption) }
    details(
      document.extract, showFields: document.extract.section == .care || verification == .current)
    Button("Check current selection") {
      clearCheck()
      model.perform {
        do {
          let result = try await document.status(site: site)
          verification = result
          verifiedAt = .now
        } catch {
          unavailable = true
          throw error
        }
      }
    }
    Button("Close copy") {
      received = nil
      clearCheck()
    }
  }

  private var statusLabel: String {
    if unavailable { return "Current status unavailable. Recheck before relying on the copy." }
    switch verification {
    case .none: return "Signature checked. Current status unknown."
    case .current: return "Current at last check. Check again before use."
    case .withdrawn: return "Withdrawn. This is a retained copy."
    case .superseded: return "Replaced. Request a new copy and confirm it separately."
    case .differentController: return "The subject or controller changed."
    case .differentRecipient: return "The recipient or delivery key changed."
    }
  }

  private func clearCheck() {
    verification = nil
    verifiedAt = nil
    unavailable = false
  }

  private func clearDraft() {
    audience = ""
    purpose = ""
    routine = ""
    allergies = ""
    emergency = ""
    reference = "DEMO-1"
    writing = false
  }
}

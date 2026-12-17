import StayaCore
import SwiftUI

struct WalletView: View {
  @Environment(WalletModel.self) private var model
  @State private var selected: URL?
  @State private var create = false
  @State private var password = ""
  @State private var confirmation = ""
  @State private var handle = ""
  @State private var display = ""
  @State private var petHandle = ""
  @State private var petName = ""
  @State private var species = "dog"
  @State private var newPet = true
  @State private var organization = false
  @State private var consent = false
  @State private var renew = false
  @State private var imported: URL?
  @State private var restoring = false
  @State private var accepting = false
  @State private var invite: ManagerInvite?
  @State private var manager = ""
  @State private var activeTag: String?
  @State private var action: Action?
  @State private var selection: String?
  @State private var addingPet = false
  @State private var holderPays = false

  private struct Action: Identifiable {
    let title: String
    let run: () -> Void
    var id: String { title }
  }

  var body: some View {
    @Bindable var state = model
    NavigationStack {
      Form {
        Section {
          Label("Local regtest wallet", systemImage: "lock.shield").font(.headline)
          Text(
            "Use fictional names. Every profile and management link you publish is public. No real funds."
          )
          .font(.caption).foregroundStyle(.secondary)
          if model.working { ProgressView("Checking signed records…") }
          if !model.notice.isEmpty { Text(model.notice).font(.callout).textSelection(.enabled) }
        }
        if let family = model.family {
          dashboard(family)
        } else if create {
          newAccount
        } else {
          unlock
        }
      }
      .formStyle(.grouped)
      .disabled(model.working)
      .navigationTitle("Wallet")
      .toolbar {
        if model.family != nil {
          Button("Lock", systemImage: "lock") {
            reset()
            model.lock()
          }.disabled(model.working)
        }
      }
      .onAppear { model.reloadFiles() }
      .onDisappear {
        password = ""
        confirmation = ""
      }
      .fileExporter(
        isPresented: $state.export, document: model.pendingFile, contentType: .data,
        defaultFilename: model.name
      ) { result in
        if case .failure(let e) = result { model.report(e) }
        model.pendingFile = nil
      }
      .fileImporter(isPresented: $restoring, allowedContentTypes: [.data]) { result in
        do {
          imported = try result.get()
          selected = nil
        } catch { model.report(error) }
      }
      .fileImporter(isPresented: $accepting, allowedContentTypes: [.data]) { result in
        do {
          let url = try result.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 65536
          else { throw LabError.malformed }
          invite = try ManagerInvite(data: Data(contentsOf: url))
        } catch { model.report(error) }
      }
      .confirmationDialog(
        action?.title ?? "Confirm",
        isPresented: Binding(
          get: { action != nil }, set: { if !$0 { action = nil } }), titleVisibility: .visible,
        presenting: action
      ) { task in
        Button("Confirm") { task.run() }
        Button("Cancel", role: .cancel) {}
      }
    }
  }

  private func reset() {
    selected = nil
    imported = nil
    create = false
    password = ""
    confirmation = ""
    manager = ""
    handle = ""
    display = ""
    petHandle = ""
    petName = ""
    species = "dog"
    consent = false
    renew = false
    newPet = true
    organization = false
    invite = nil
    activeTag = nil
    addingPet = false
    holderPays = false
  }

  private var unlock: some View {
    Group {
      if !model.files.isEmpty || imported != nil {
        Section("Open a wallet") {
          if let imported {
            Text("Restore as another local copy · " + imported.lastPathComponent)
            Button("Cancel restore") { self.imported = nil }
          } else {
            Picker("Encrypted file", selection: $selected) {
              Text("Choose a wallet").tag(URL?.none)
              ForEach(model.files, id: \.self) { file in
                Text(file.deletingPathExtension().lastPathComponent).tag(Optional(file))
              }
            }
          }
          SecureField("Wallet passphrase", text: $password)
          Button(imported == nil ? "Unlock" : "Restore encrypted copy") {
            if let url = imported ?? selected {
              model.unlock(url: url, password: password, importing: imported != nil)
              password = ""
            }
          }.disabled(password.isEmpty || (selected == nil && imported == nil))
        }
      }
      Section {
        Button("Register a profile", systemImage: "person.crop.circle.badge.plus") {
          reset()
          create = true
        }
        Button("Import an encrypted backup", systemImage: "square.and.arrow.down") {
          restoring = true
        }
      }
    }
  }

  private var petFields: some View {
    Group {
      TextField("Pet handle", text: $petHandle)
        .autocorrectionDisabled()
        #if os(iOS)
          .textInputAutocapitalization(.never)
        #endif
      TextField("Pet display name", text: $petName)
      TextField("Species", text: $species)
    }
  }

  private var paymentChoice: some View {
    Group {
      Toggle("Pay from my own regtest coins", isOn: $holderPays).onChange(of: holderPays) {
        consent = false
      }
      Text(
        holderPays
          ? "Transfer the exact amount to the address generated on this device. Allow 0.20 test NMC per name plus one split fee of 0.002. Only use this private test chain."
          : "The local sponsor funds 0.20 test NMC per name. The offer lasts 15 minutes."
      ).font(.callout)
    }
  }

  private var newAccount: some View {
    Group {
      Section("Public profile") {
        Toggle("Register a separate organization", isOn: $organization)
          .onChange(of: organization) { consent = false }
        TextField("Your handle", text: $handle)
          .autocorrectionDisabled()
          #if os(iOS)
            .textInputAutocapitalization(.never)
          #endif
        TextField("Your display name", text: $display)
        Text(
          "Enter staya/ivan or staya/rex for an exact public name. A bare handle keeps the legacy id/staya- prefix. Use 1–24 lowercase letters, digits or dashes after the prefix."
        ).font(.caption)
        if organization {
          Text(
            "The issuer controls an invitation-only circle. This is a separate organization from the two neighborhood operators."
          ).font(.caption)
        } else {
          Toggle("Register a pet with me", isOn: $newPet)
          if newPet { petFields }
        }
      }
      Section("Encrypted on this device") {
        SecureField("New passphrase · 12+ characters", text: $password)
        SecureField("Repeat passphrase", text: $confirmation)
        Text(
          "One control key and one separate recovery key per profile. Both live in the encrypted lab wallet. Losing the file or password can end access. Export a backup after changes."
        ).font(.caption)
      }
      Section("Vake · namecoin:regtest") {
        paymentChoice
        Text(
          "Commit and reveal cost 0.004 per name. Each later update costs 0.002 from the name output."
        ).font(.callout)
        if organization {
          Text(
            "An organization also receives eight single-entry revocation outputs of 0.01 test NMC each. All eight are funded together. Each withdrawal costs 0.002 test NMC."
          ).font(.caption)
        }
        Toggle("Pre-sign up to 8 renewals per revision", isOn: $renew)
        Text(
          "Renewals preserve the current profile and rotate its output key. Each costs 0.002 test NMC. Regtest leases expire after 30 blocks."
        ).font(.caption)
        Toggle("Publish these profiles and the selected relationship", isOn: $consent)
        Button(
          holderPays ? "Create wallet and show deposit address" : "Register on the local chain"
        ) {
          model.create(
            owner: handle, display: display, pet: newPet && !organization ? petHandle : nil,
            petName: petName,
            species: species, password: password, accepted: consent, renew: renew,
            organization: organization, holderPays: holderPays)
          password = ""
          confirmation = ""
          consent = false
        }.disabled(
          !consent || password.count < 12 || password != confirmation || handle.isEmpty
            || display.isEmpty
            || (!organization && newPet
              && (petHandle.isEmpty || petName.isEmpty || species.isEmpty))
        )
        Button("Back") { reset() }
      }
    }
  }

  @ViewBuilder private func dashboard(_ family: Household) -> some View {
    Section(family.ownerDisplay) {
      Text(family.ownerName).monospaced()
      Text(family.ownerID).font(.caption).textSelection(.enabled)
      Button("Export encrypted backup", systemImage: "square.and.arrow.up") { model.backup() }
      if family.transferResponse != nil {
        Text("Waiting for the holder's on-chain handover.").foregroundStyle(.orange)
      } else if let deposit = family.deposit {
        HolderPaymentSection(deposit: deposit).id(deposit.address)
      } else if family.awaitingReceipt {
        Text("Registration or update pending. Retry the same approved request.").foregroundStyle(
          .orange)
        if family.pendingTransaction {
          Button("Resume original operation") { model.submit { $0 } }
        } else {
          Button("Resume and renew an expired offer") { model.retryRegistration() }
          if family.canCancelPetApplication {
            Button("Discard unsigned pet request", role: .destructive) {
              action = Action(title: "Keep this account and discard the unsigned pet request?") {
                model.submit { try $0.cancelPetApplication() }
              }
            }
          }
        }
      } else {
        Button("Check the second operator", systemImage: "arrow.clockwise") { model.check() }
        ForEach(model.leases.keys.sorted(), id: \.self) { key in
          if let lease = model.leases[key] {
            Text("\(key) · \(lease.expires_in) blocks remaining").font(.caption)
          }
        }
        Text(
          family.isOrganization
            ? "Renewals remaining · circle \(family.ownerRolls)"
            : "Renewals remaining · person \(family.ownerRolls) · pet \(family.petRolls)"
        ).font(
          .caption)
        Button("Renew names and rotate scripts") {
          action = Action(title: "Spend 0.002 test NMC per name for renewal") {
            model.submit { try $0.renew() }
          }
        }
      }
    }
    if !family.awaitingReceipt {
      LinkSection(family: family).id(family.manifestRevision)
      MembershipSection(family: family).id(family.reader.partition)
    }
    if !family.isOrganization && (!family.awaitingReceipt || family.transferResponse != nil) {
      TransferSection(family: family)
        .id(family.ownerID)
    }
    if !family.isOrganization && !family.awaitingReceipt {
      PostingKeys(family: family)
      ManifestSection(family: family).id(family.manifestRevision)
      DirectSection(family: family).id(family.ownerID)
      Section("Private sighting reports") {
        Button("Read both inboxes", systemImage: "envelope") { model.checkInbox() }
        if let inbox = model.inbox {
          if !inbox.unavailable.isEmpty {
            Text("Unavailable · " + inbox.unavailable.map(\.title).joined(separator: ", "))
              .foregroundStyle(.orange)
          }
          if inbox.messages.isEmpty { Text("No readable reports at the available operators.") }
          if inbox.unreadable > 0 { Text("Some messages could not be verified.") }
          ForEach(inbox.messages) { item in
            VStack(alignment: .leading, spacing: 6) {
              Text(item.site.title + " · Unverified finder").font(.caption).foregroundStyle(
                .secondary)
              Text(verbatim: item.note.text)
              Text(
                "Pet " + String(item.note.petID.prefix(12)) + " · revision "
                  + String(item.note.revision)
              )
              .font(.caption).textSelection(.enabled)
              Text(Date(timeIntervalSince1970: Double(item.received)), style: .relative).font(
                .caption)
            }
          }
        }
      }
      if let pet = family.petName {
        Section(family.petDisplay ?? "Pet") {
          Text(pet).monospaced()
          Text("Revision \(family.petRevision) · \(family.petState.rawValue.capitalized)")
          ForEach(RescueState.allCases, id: \.self) { status in
            if status != family.petState {
              Button("Mark " + status.rawValue) {
                action = Action(title: "Publish “\(status.rawValue)” to the public card?") {
                  model.submit { try $0.changingStatus(status) }
                }
              }
            }
          }
        }
        tags(family)
        managers(family)
      } else {
        Section("Add a pet") {
          Toggle("Attach a pet profile", isOn: $addingPet)
          if addingPet {
            petFields
            paymentChoice
            Toggle("Publish pet and management link", isOn: $consent)
            Button(holderPays ? "Prepare deposit for pet" : "Register pet") {
              model.submit {
                let request = try $0.startingPet(
                  handle: petHandle, display: petName, species: species, publish: consent)
                return try holderPays ? request.payingFromWallet() : request
              }
            }.disabled(!consent || petName.isEmpty || petHandle.isEmpty)
          }
        }
      }
      Section("Invitations from other wallets") {
        Button("Import management request") { accepting = true }
        if let invite {
          Text("For @" + invite.manager)
          Text("Pet ID · " + ((try? invite.petID) ?? "invalid")).textSelection(.enabled)
          Button("Publish acceptance") {
            action = Action(title: "Publicly confirm this relationship as \(family.ownerName)?") {
              model.submit { try await $0.accepting(invite, consent: true) }
              self.invite = nil
            }
          }
        }
        ForEach(family.invitedFor, id: \.self) { actor in
          Button("Stop managing " + String(actor.prefix(12))) {
            action = Action(title: "End my link to this profile?") {
              model.submit { try $0.leaveManagement(of: actor) }
            }
          }
        }
      }
      Section {
        Text(
          "Each published change spends 0.002 test NMC per updated profile. This wallet is for regtest only."
        ).font(.caption)
      }
    }
  }

  private func managers(_ family: Household) -> some View {
    Section("Manager nominations") {
      ForEach(family.managerNames, id: \.self) { name in
        Text(name)
        if name != family.ownerName {
          Button("Remove " + name) {
            action = Action(title: "Remove this manager from the public card?") {
              model.submit { try $0.removingManager(name: name) }
            }
          }
        }
      }
      Text(
        "A second manager must approve the request in their own wallet. This link grants no editing or transfer power."
      ).font(.caption)
      TextField("Other person's handle", text: $manager)
      Button("Prepare a private invitation") {
        model.submit { try await $0.invite(handle: manager) }
      }.disabled(manager.isEmpty)
      if let invite = family.currentInvite {
        Button("Export request for @" + invite.manager) {
          do { try model.dataForExport(invite.encoded, as: "Staya-request.staya-invite") } catch {
            model.report(error)
          }
        }
        Button("Verify acceptance and publish link") {
          model.submit { try await $0.confirmInvite() }
        }
      }
    }
  }

  private func tags(_ family: Household) -> some View {
    Section("Collar tags") {
      if model.lastVerified {
        ForEach(family.currentTags, id: \.self) { id in
          if let tag = try? family.collar(instance: id) {
            DisclosureGroup("Tag " + String(id.prefix(10))) {
              DisplayTag(tag: tag)
              Button("Export NDEF record") {
                model.dataForExport(tag.ndef(.ge), as: "Staya-tag.ndef")
              }
              Button("Retire this tag", role: .destructive) {
                action = Action(title: "Retire just this tag?") {
                  model.submit { try $0.retireTag(id) }
                }
              }
            }
          }
        }
        Button("Add another active tag") { model.submit { try $0.addTag() } }
      } else {
        Text("Check the second operator before showing or exporting tags.")
      }
    }
  }
}

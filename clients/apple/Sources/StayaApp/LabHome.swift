import Foundation
import Observation
import StayaCore
import SwiftUI
import UniformTypeIdentifiers

struct LabHome: View {
  @State private var home = WalletModel()
  var body: some View {
    TabView {
      if let file = Bundle.main.url(forResource: "StayaSample", withExtension: "json") {
        ExampleView(file: file).tabItem { Label("Offline", systemImage: "checkmark.seal") }
      }
      FeedView(initial: home.family?.reader ?? ReaderState()).id(
        home.family?.reader.partition ?? "demonstration"
      ).tabItem {
        Label("Walks", systemImage: "leaf")
      }
      WalletView().tabItem { Label("Wallet", systemImage: "wallet.pass") }
      CollarView().tabItem { Label("Rescue", systemImage: "pawprint") }
      ArchiveView().tabItem { Label("Archives", systemImage: "archivebox") }
    }
    .environment(home)
    .tint(Color(red: 0.12, green: 0.45, blue: 0.31))
  }
}

struct PortableFile: FileDocument {
  static var readableContentTypes: [UTType] { [.data] }
  var data: Data
  init(_ data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws {
    guard let value = configuration.file.regularFileContents else { throw LabError.malformed }
    data = value
  }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}

@MainActor
@Observable
final class WalletModel {
  let client = WalletNetwork()
  var family: Household?
  private var vault: WalletFile?
  private var active: URL?
  var files: [URL] = []
  var working = false
  var notice = ""
  var leases = [String: Lease]()
  var lastVerified = false
  var inbox: MailRead?
  var pendingFile: PortableFile?
  var name = ""
  var export = false

  func reloadFiles() {
    do {
      files = try FileManager.default.contentsOfDirectory(
        at: WalletFile.directory(), includingPropertiesForKeys: nil
      )
      .filter { $0.pathExtension == "staya" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    } catch { notice = error.localizedDescription }
  }

  func lock() {
    guard !working else { return }
    family = nil
    vault = nil
    active = nil
    leases = [:]
    lastVerified = false
    pendingFile = nil
    inbox = nil
    notice = ""
    reloadFiles()
  }

  func report(_ e: Error) {
    if let error = e as? IdentityError {
      notice = error.localizedDescription
    } else if case LabError.rejected(let reason) = e {
      notice = reason
    } else if e is LabError {
      notice = "A signing or network binding check failed."
    } else {
      notice = "The operator or file is unavailable. Keep your encrypted backup and retry."
    }
  }

  func perform(_ action: @MainActor @escaping () async throws -> Void) {
    guard !working else { return }
    working = true
    notice = ""
    Task {
      defer { working = false }
      do { try await action() } catch {
        if let vault, let active { family = try? vault.saved(at: active) }
        report(error)
      }
    }
  }

  func create(
    owner: String, display: String, pet: String?, petName: String, species: String,
    password: String,
    accepted: Bool, renew: Bool, organization: Bool, holderPays: Bool
  ) {
    perform {
      if !holderPays { try await self.client.checkSponsor() }
      let (newVault, house) = try await Task.detached {
        let vault = try WalletFile(passphrase: password)
        let account = try Household(
          handle: owner, display: display, petHandle: pet, petDisplay: petName,
          species: species, publish: accepted, authorizeRenewals: renew, organization: organization)
        return (vault, try holderPays ? account.payingFromWallet() : account)
      }.value
      let file = try WalletFile.newLocation(handle: owner)
      try newVault.save(house, to: file)
      self.install(newVault, house, file)
      try await self.send(house)
    }
  }

  private func install(_ vault: WalletFile, _ house: Household, _ url: URL) {
    self.vault = vault
    self.family = house
    self.active = url
    self.lastVerified = false
    self.leases = [:]
  }

  func unlock(url: URL, password: String, importing: Bool) {
    perform {
      let (key, house) = try await Task.detached {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
          size <= 8 * 1024 * 1024
        else {
          throw IdentityError.corruptWallet
        }
        return try WalletFile.open(Data(contentsOf: url), passphrase: password)
      }.value
      let destination = importing ? try WalletFile.newLocation(handle: "restored") : url
      if importing { try key.save(house, to: destination) }
      self.install(key, house, destination)
      if !house.awaitingReceipt { try await self.refresh(house) }
    }
  }

  private func refresh(_ house: Household) async throws {
    lastVerified = false
    guard let vault, let active else { throw IdentityError.missing }
    let live = try await client.leases(for: house, from: .am)
    let observed = try house.applying(live)
    try vault.save(observed, to: active)
    leases = live
    family = observed
    if observed.petID != nil {
      let tag = try observed.collar(instance: nil)
      let confirmed = try await client.passport(tag, site: .am)
      guard confirmed.revision == observed.petRevision else { throw IdentityError.conflict }
      lastVerified = true
      notice = "Verified by Arabkir at block \(confirmed.height)."
    } else {
      notice = "Test name confirmed on the second node."
    }
  }

  func check() {
    guard let family else { return }
    perform {
      guard try await self.client.sync() else { throw IdentityError.missing }
      try await self.refresh(family)
    }
  }

  func checkInbox() {
    guard let family else { return }
    perform { self.inbox = await self.client.mailbox(family) }
  }

  func submit(_ transform: @escaping (Household) async throws -> Household) {
    guard let family else { return }
    guard family.queuedPost == nil else {
      notice = "Resolve the pending public note in Walks first."
      return
    }
    perform {
      var current = family
      if !family.awaitingReceipt {
        current = try family.applying(try await self.client.leases(for: family))
      }
      try await self.send(try await transform(current))
    }
  }

  func sendPost(
    _ text: String, mirror: Bool, archive: Bool, clear: Bool = false,
    completed: @escaping @MainActor () async -> Void
  ) {
    guard let family, let vault, let active else { return }
    perform {
      if clear {
        self.family = try await self.client.clearPost(family, vault: vault, file: active)
        self.notice = "Pending request cleared. Public copies can remain."
      } else {
        var next = family
        if family.queuedPost == nil {
          next = try family.applying(try await self.client.leases(for: family))
          next = try next.queuePost(text, to: .ge, mirror: mirror, archive: archive, consent: true)
        }
        self.family = try await self.client.flushPost(next, vault: vault, file: active)
        self.notice = "Verified the signed Vake receipt."
      }
      await completed()
    }
  }

  func retryRegistration() {
    guard let family, family.awaitingReceipt else { return }
    perform { try await self.send(family, refreshExpired: true) }
  }

  private func send(_ next: Household, refreshExpired: Bool = false) async throws {
    guard let vault, let active else { throw IdentityError.missing }
    lastVerified = false
    if next.deposit != nil {
      try vault.save(next, to: active)
      family = next
      notice = "Local keys saved. Back up this wallet before sending any test coins."
      return
    }
    let confirmed = try await client.resume(
      next, vault: vault, file: active, refreshExpired: refreshExpired)
    family = confirmed
    if confirmed.transferResponse != nil {
      notice =
        "Saved the proposed keys locally. Export an encrypted backup before sending the acceptance."
      return
    }
    if !confirmed.replicated {
      notice = "Published locally. Sync the second operator before issuing a tag."
      return
    }
    try await refresh(confirmed)
  }

  func backup() {
    guard let active else { return }
    do { try dataForExport(Data(contentsOf: active), as: "Staya-encrypted-backup.staya") } catch {
      report(error)
    }
  }

  func remember(_ settings: ReaderState) {
    guard !working, let active, let vault, let current = family,
      current.reader.partition == settings.partition, current.reader != settings
    else { return }
    do {
      let revised = try current.savingReader(settings)
      try vault.save(revised, to: active)
      family = revised
    } catch {
      notice = "Could not save reader changes. The draft limit is 4096 UTF-8 bytes."
    }
  }

  func dataForExport(_ bytes: Data, as name: String) {
    self.name = name
    pendingFile = PortableFile(bytes)
    export = true
  }
}

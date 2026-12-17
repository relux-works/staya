import CoreImage
import CoreImage.CIFilterBuiltins
import StayaCore
import SwiftUI

struct DisplayTag: View {
  let tag: Collar
  @State private var origin = Site.ge

  private var image: CGImage? {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(tag.url(origin).utf8)
    filter.correctionLevel = "M"
    guard let ci = filter.outputImage else { return nil }
    return CIContext().createCGImage(ci, from: ci.extent)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Picker("Viewer", selection: $origin) {
        ForEach(Site.allCases) { site in Text(site.title).tag(site) }
      }.pickerStyle(.segmented)
      if let image {
        Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
          .frame(maxWidth: 230).padding(18).background(.white).accessibilityHidden(true)
      }
      Text(tag.url(origin)).font(.caption.monospaced()).textSelection(.enabled)
      if let target = URL(string: tag.url(origin)) {
        Link("Open public viewer", destination: target)
      }
      Text("This address works on the same Mac or its simulator. Do not place it on a real animal.")
        .font(.caption)
    }
  }
}

struct CollarView: View {
  @Environment(WalletModel.self) private var model
  @State private var path = ""
  @State private var site = Site.am
  @State private var report: Passport?
  @State private var reading = false
  @State private var load = false
  @State private var error = ""

  private func resolve(repair: Bool = false) {
    let current = path
    let chosen = site
    reading = true
    report = nil
    error = ""
    Task {
      defer { reading = false }
      do {
        let tag = try Collar(locator: current)
        let client = WalletNetwork()
        let result =
          try await
          (repair ? client.recover(tag, site: chosen) : client.passport(tag, site: chosen))
        if site == chosen && current == path { report = result }
      } catch let problem as IdentityError {
        if site == chosen && current == path { self.error = problem.localizedDescription }
      } catch {
        if site == chosen && current == path {
          self.error = "Unable to verify this tag. Check the address or try the other operator."
        }
      }
    }
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Look up a collar") {
          Text("Reading a public card needs no login. It sends no sighting or coordinates.")
            .font(.caption)
          TextField("Paste a Staya Lab URL", text: $path, axis: .vertical)
            .lineLimit(2...5).autocorrectionDisabled()
            .onChange(of: path) { _, _ in
              report = nil
              error = ""
            }
          Button("Import NDEF file") { load = true }
          if let family = model.family, model.lastVerified {
            ForEach(family.currentTags, id: \.self) { id in
              Button("Use local tag " + String(id.prefix(10))) {
                path = (try? family.collar(instance: id).url(site)) ?? ""
              }
            }
          }
          Picker("Ask operator", selection: $site) {
            ForEach(Site.allCases) { s in Text(s.title).tag(s) }
          }.pickerStyle(.segmented).onChange(of: site) { _, _ in
            report = nil
            error = ""
          }
          Button("Verify through " + site.title) { resolve() }.disabled(path.isEmpty || reading)
          if reading { ProgressView() }
          if !error.isEmpty {
            Text(error).foregroundStyle(.orange)
            Button("Recover evidence from peer") { resolve(repair: true) }.disabled(reading)
          }
        }
        if let report {
          Section(report.display) {
            Text(report.species.capitalized + " · " + report.status.capitalized)
            Text("Confirmed managers").font(.headline)
            ForEach(report.managers) { person in
              Text(person.display + " · " + person.name)
            }
            if report.unconfirmed > 0 {
              Text("Some relationships are unconfirmed.").foregroundStyle(.orange)
            }
            if report.managers.isEmpty { Text("No verified contact route.") }
            Text("Revision \(report.revision) · epoch \(report.epoch) · block \(report.height)")
              .font(.caption)
            Text("Regtest · local signature and inclusion checks · operator reports name status")
              .font(
                .caption)
            Text(report.actorID).font(.caption.monospaced()).textSelection(.enabled)
            if let tag = try? Collar(locator: path), let url = URL(string: tag.url(site)) {
              Link("Open public viewer", destination: url)
            }
          }
          if !report.managers.isEmpty && report.status != "returned" {
            SightingComposer(card: report, locator: path, source: site)
              .id(report.blockHash + report.actorID + site.rawValue)
          }
        }
      }
      .formStyle(.grouped)
      .navigationTitle("Rescue")
      .fileImporter(isPresented: $load, allowedContentTypes: [.data]) { r in
        do {
          let url = try r.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512
          else { throw LabError.malformed }
          let tag = try Collar(ndef: Data(contentsOf: url))
          path = tag.url(site)
        } catch { self.error = "Unsupported lab NDEF record." }
      }
    }
  }
}

struct SightingComposer: View {
  let card: Passport
  let locator: String
  let source: Site
  @State private var recipient: String?
  @State private var content = ""
  @State private var consent = false
  @State private var sending = false
  @State private var response = ""

  var body: some View {
    Section("Contact a manager") {
      Picker("Send to", selection: $recipient) {
        Text("Choose one").tag(String?.none)
        ForEach(card.managers) { person in
          Text(person.display + " · " + person.name).tag(Optional(person.actor))
        }
      }.onChange(of: recipient) { _, _ in
        consent = false
        response = ""
      }
      TextField("Synthetic note only", text: $content, axis: .vertical).lineLimit(3...5)
        .onChange(of: content) { _, _ in
          consent = false
          response = ""
        }
      Text(
        "The operator sees your selected route and delivery time. No location or image is attached."
      ).font(.caption)
      Toggle("Send only to the selected person", isOn: $consent)
      Button("Encrypt and send") {
        guard let manager = card.managers.first(where: { $0.actor == recipient }) else { return }
        sending = true
        Task {
          defer {
            sending = false
            consent = false
          }
          do {
            _ = try await WalletNetwork().report(
              content, locator: Collar(locator: locator), card: card,
              recipient: manager, site: source, consent: consent)
            content = ""
            response = "Encrypted report queued in " + source.title
          } catch {
            response = "Delivery unconfirmed. Verify the current card before sending again."
          }
        }
      }.disabled(
        !consent || recipient == nil
          || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      if !response.isEmpty { Text(response).font(.callout) }
    }.disabled(sending)
  }
}

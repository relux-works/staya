import StayaCore
import SwiftUI

struct ArchiveView: View {
  @State private var source: Site = .ge
  @State private var provider: Site = .am
  @State private var prior: [Site: PublicArchive] = [:]
  @State private var visible: PublicArchive?
  @State private var busy = false
  @State private var problem: String?
  @State private var download: PortableFile?
  @State private var exporting = false

  var body: some View {
    NavigationStack {
      List {
        Section("Signed public history") {
          Text(
            "Rebuild a room from confirmed packs. This device verifies each anchor against headers from both local Namecoin nodes. Later posts are separate."
          )
          .font(.callout).foregroundStyle(.secondary)
          Picker("Publisher", selection: $source) {
            ForEach(Site.allCases) { Text($0.title).tag($0) }
          }
          Picker("Read from", selection: $provider) {
            ForEach(Site.allCases) { Text($0.title).tag($0) }
          }
          if busy {
            ProgressView("Checking the archive chain…")
          } else {
            Button("Rebuild and verify", systemImage: "arrow.triangle.2.circlepath") { load() }
          }
          if let problem { Text(problem).foregroundStyle(.orange) }
        }
        .disabled(busy)
        if let report = visible {
          Section("\(report.publisher.title) via \(report.via.title)") {
            LabeledContent("Confirmed packs", value: String(report.segments))
            LabeledContent("Distinct public posts", value: String(report.events.count))
            LabeledContent("Regtest height", value: String(report.height))
            DisclosureGroup("Evidence") {
              forHash("Block", report.block)
              forHash("Signed head", report.head)
              forHash("Event set SHA-256", report.digest)
            }
            Button("Export public events", systemImage: "square.and.arrow.up") {
              do {
                download = try PortableFile(report.ndjson)
                exporting = true
              } catch { problem = "Could not prepare the export." }
            }
          }
          Section("Public events in ID order") {
            ForEach(report.events) { note in
              VStack(alignment: .leading, spacing: 6) {
                Text(note.content).textSelection(.enabled)
                Text(String(note.id.prefix(16))).font(.caption.monospaced()).foregroundStyle(
                  .secondary)
              }.padding(.vertical, 3)
            }
          }
        }
      }
      .navigationTitle("Archives")
      .onChange(of: source) { reset() }
      .onChange(of: provider) { reset() }
      .fileExporter(
        isPresented: $exporting, document: download, contentType: .data,
        defaultFilename: "Staya-\(source.title).ndjson"
      ) { result in
        if case .failure = result { problem = "The export did not finish." }
        download = nil
      }
    }
  }

  private func forHash(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading) {
      Text(label).font(.caption)
      Text(value).font(.caption.monospaced()).textSelection(.enabled)
    }
  }

  private func reset() {
    problem = nil
    visible = nil
  }

  private func load() {
    reset()
    busy = true
    Task {
      defer { busy = false }
      do {
        let report = try await ArchiveReader().restore(source, via: provider, prior: prior[source])
        visible = report
        prior[source] = report
      } catch let error as ArchiveError { problem = error.localizedDescription } catch LabError
        .stale
      { problem = "History regressed or the observation expired. Check the publisher." } catch {
        problem =
          "Unable to verify a full archive. Try another source or replicate the public packs."
      }
    }
  }
}

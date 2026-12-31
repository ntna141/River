import Foundation
import Observation
import RiverDesign
import RiverLibrary
import SwiftUI

@MainActor @Observable
final class LibraryExporter {
    private(set) var progress: (done: Int, total: Int)?
    private(set) var failure: String?
    private var running: Task<Void, Never>?

    func start(_ library: Library, then share: @escaping (ExportedFiles) -> Void) {
        guard running == nil else { return }
        failure = nil
        progress = (0, 0)
        running = Task {
            do {
                let files = try await make(library)
                if Task.isCancelled {
                    files.discard()
                } else {
                    share(files)
                }
            } catch {
                if !Task.isCancelled {
                    failure = error.localizedDescription
                }
            }
            progress = nil
            running = nil
        }
    }

    func cancel() {
        running?.cancel()
    }

    private func make(_ library: Library) async throws -> ExportedFiles {
        let day = Date().formatted(.iso8601.year().month().day())
        let files = try ExportedFiles(archive: "River Library \(day).zip")
        do {
            try await LibraryExport.write(library, to: files.urls[0]) { done, total in
                await MainActor.run { self.progress = (done, total) }
            }
            return files
        } catch {
            files.discard()
            throw error
        }
    }
}

public struct ExportRow: View {
    private let library: Library
    @State private var exporter = LibraryExporter()
    @State private var sheet = ShareSheet()

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        SettingsRow("Export Library", status: status, symbol: "square.and.arrow.up") {
            if exporter.progress != nil {
                Button("Stop", systemImage: "stop.fill") { exporter.cancel() }
                    .buttonStyle(.raised)
            } else {
                Button("Export") {
                    exporter.start(library) { sheet.export($0) }
                }
                .buttonStyle(.raised)
            }
        }
        .background(ShareAnchor(sheet: sheet))
        .help("Saves every item as Markdown with its pictures and files")
        .onDisappear { exporter.cancel() }
    }

    private var status: String? {
        if let progress = exporter.progress {
            progress.total == 0 ? "Exporting…" : "\(progress.done) of \(progress.total)"
        } else if exporter.failure != nil {
            "Could not export"
        } else {
            nil
        }
    }
}

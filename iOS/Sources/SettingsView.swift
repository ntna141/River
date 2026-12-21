import PhotosUI
import RiverCore
import RiverKit
import SwiftUI

struct SettingsView: View {
    let river: River
    let importer: PhotoImporter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.importQueue) private var queue
    @State private var jobs: [ImportQueue.Job] = []
    @State private var importError: String?
    @State private var picked: [PhotosPickerItem] = []
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(LibraryLayout.storageKey) private var layout = LibraryLayout.grid

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Settings", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsRow("Appearance", "Light, dark, or match iOS.", symbol: "circle.lefthalf.filled", tint: .indigo) {
                        Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                            .frame(width: 186)
                    }
                    SettingsDivider()
                    SettingsRow("Layout", "Large cards in a list, or a denser grid.", symbol: "rectangle.grid.1x2", tint: .teal) {
                        Segments(options: LibraryLayout.allCases.map { ($0, $0.title) }, selection: $layout)
                            .frame(width: 124)
                    }
                    SettingsDivider()
                    SettingsRow("iCloud Sync", "Keeps your library in sync across devices.", symbol: "icloud", tint: .blue) {
                        SyncControl(river: river)
                    }
                    SettingsDivider()
                    SettingsRow("Search Model", "Runs semantic search on device.", symbol: "sparkles", tint: .purple) {
                        modelControl
                    }
                    SettingsDivider()
                    SettingsRow(photos.title, photos.detail, symbol: "photo.on.rectangle", tint: .orange) {
                        if importer.isRunning {
                            Button("Stop", systemImage: "stop.fill") { importer.cancel() }
                                .buttonStyle(.raised)
                        } else {
                            PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) {
                                Label("Import", systemImage: "square.and.arrow.down")
                            }
                            .buttonStyle(.raised)
                        }
                    }
                    if let queue {
                        ForEach(jobs) { job in
                            SettingsDivider()
                            SettingsRow(
                                job.url?.host() ?? job.url?.absoluteString ?? "Shared image", status(of: job),
                                symbol: job.url == nil ? "photo" : "link", tint: .blue
                            ) {
                                HStack {
                                    if job.failed {
                                        Button("Retry") { update(job, in: queue, retry: true) }
                                            .buttonStyle(.raised)
                                    }
                                    Button("Cancel", systemImage: "xmark") { update(job, in: queue, retry: false) }
                                        .labelStyle(.iconOnly)
                                        .buttonStyle(.raised)
                                }
                            }
                        }
                    }
                    if let importError {
                        Text(importError).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .task {
            guard let queue else { return }
            for await _ in await river.library.updates() {
                do { jobs = try await queue.jobs() }
                catch { importError = error.localizedDescription }
            }
        }
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            importer.start(picked.map { photo in
                {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        throw PhotoImport.Failure.unreadable
                    }
                    return data
                }
            })
            picked = []
        }
    }

    private func status(of job: ImportQueue.Job) -> String {
        switch job.status {
        case .pending: "Waiting to import"
        case .downloading: "Downloading…"
        case .processing: job.url == nil ? "Importing image…" : "Saving page…"
        case .waitingForForeground: "Waiting for River to be active"
        case .failed: job.url == nil ? "Import failed" : "Download failed"
        }
    }

    private func update(_ job: ImportQueue.Job, in queue: ImportQueue, retry: Bool) {
        Task {
            importError = nil
            do {
                if retry { try await queue.retry(job.id) }
                else { try await queue.cancel(job.id) }
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private var photos: (title: String, detail: String) {
        switch importer.state {
        case .idle:
            ("Photos", "Add pictures from your photo library.")
        case .running(let done, let total):
            ("Importing Photos", "\(done) of \(total)")
        case .finished(let imported, let skipped, let failed):
            (
                "Imported \(imported == 1 ? "1 Photo" : "\(imported) Photos")",
                [
                    skipped > 0 ? "\(skipped) already in River." : nil,
                    failed > 0 ? "\(failed) could not be read." : nil,
                ].compactMap { $0 }.joined(separator: " ")
            )
        }
    }

    @ViewBuilder private var modelControl: some View {
        switch river.model {
        case .idle, .loading:
            Chip(text: "Preparing")
        case .downloading(let fraction):
            Chip(text: "\(Int(fraction * 100))%")
        case .ready:
            Chip(text: "Ready", symbol: "checkmark")
        case .failed:
            Button("Retry", systemImage: "arrow.clockwise") {
                Task { await river.prepareModel() }
            }
            .buttonStyle(.raised)
        }
    }
}

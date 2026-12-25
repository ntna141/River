import PhotosUI
import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct SettingsView: View {
    let river: River
    let importer: PhotoImporter
    let importFiles: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.importQueue) private var queue
    @State private var jobs: [ImportQueue.Job] = []
    @State private var importError: String?
    @State private var picked: [PhotosPickerItem] = []
    @State private var isPickingFiles = false
    @State private var isShowingTips = false
    @State private var isShowingActionButton = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(LibraryLayout.storageKey) private var layout = LibraryLayout.grid

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Settings", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    SettingsGroup {
                        SettingsRow("Appearance", symbol: "circle.lefthalf.filled") {
                            Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                                .frame(width: 186)
                        }
                        SettingsRow("Layout", symbol: "rectangle.grid.1x2") {
                            Segments(options: LibraryLayout.allCases.map { ($0, $0.title) }, selection: $layout)
                                .frame(width: 124)
                        }
                    }
                    SettingsGroup("Library", note: photos.note) {
                        SettingsRow("iCloud Sync", symbol: "icloud") {
                            SyncControl(river: river)
                        }
                        SettingsRow("Photos", status: photos.status, symbol: "photo.on.rectangle") {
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
                        SettingsRow("Files", symbol: "doc") {
                            Button("Import", systemImage: "square.and.arrow.down") { isPickingFiles = true }
                                .buttonStyle(.raised)
                        }
                        RecentlyDeletedRow(library: river.library)
                    }
                    SettingsGroup("Search Models", note: modelError) {
                        SettingsRow("Text", symbol: "text.alignleft") {
                            modelControl(river.model) { Task { await river.prepareModel() } }
                        }
                        SettingsRow("Images", symbol: "photo") {
                            modelControl(river.pictureModel) { river.preparePictureModel() }
                        }
                    }
                    if let queue, !jobs.isEmpty {
                        SettingsGroup("Imports") {
                            ForEach(jobs) { job in
                                SettingsRow(
                                    job.url?.host() ?? job.url?.absoluteString ?? "Shared image", status: status(of: job),
                                    symbol: job.url == nil ? "photo" : "link"
                                ) {
                                    HStack {
                                        if job.failed {
                                            Button("Retry") { update(job, in: queue, retry: true) }
                                                .buttonStyle(.raised)
                                        }
                                        Button("Cancel", systemImage: "xmark") { update(job, in: queue, retry: false) }
                                            .buttonStyle(.icon)
                                    }
                                }
                            }
                        }
                    }
                    SettingsGroup {
                        SettingsRow("Tips", symbol: "lightbulb") {
                            Button("Open") { isShowingTips = true }
                                .buttonStyle(.raised)
                        }
                        if ActionButton.isAvailable {
                            SettingsRow("Action Button", symbol: "button.vertical.left.press") {
                                Button("Set up") { isShowingActionButton = true }
                                    .buttonStyle(.raised)
                            }
                        }
                    }
                    if let importError {
                        Text(importError).font(.footnote).foregroundStyle(.red)
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 24, trailing: 16))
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
        .task(id: importer.state) {
            guard case .finished = importer.state else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            importer.reset()
        }
        .onDisappear(perform: importer.reset)
        .fileImporter(isPresented: $isPickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { found in
            switch found {
            case .success(let files): importFiles(files)
            case .failure(let error): importError = error.localizedDescription
            }
        }
        .sheet(isPresented: $isShowingTips) { SharingTips() }
        .sheet(isPresented: $isShowingActionButton) { ActionButtonSetup() }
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

    private var photos: (status: String?, note: String?) {
        switch importer.state {
        case .idle:
            (nil, nil)
        case .running(let done, let total):
            ("\(done) of \(total)", nil)
        case .finished(let imported, let skipped, let failed):
            (
                "\(imported) imported",
                skipped + failed == 0 ? nil : [
                    skipped > 0 ? "\(skipped) already in River." : nil,
                    failed > 0 ? "\(failed) could not be read." : nil,
                ].compactMap { $0 }.joined(separator: " ")
            )
        }
    }

    private var modelError: String? {
        if case .failed(let reason) = river.model {
            return "Text model setup failed. \(reason)"
        }
        if case .failed(let reason) = river.pictureModel {
            return "Image model setup failed. \(reason)"
        }
        return nil
    }

    @ViewBuilder private func modelControl(_ state: River.ModelState, retry: @escaping () -> Void) -> some View {
        switch state {
        case .idle:
            Chip(text: "Waiting")
        case .loading:
            Chip(text: "Preparing")
        case .downloading(let fraction):
            Chip(text: "\(Int(fraction * 100))%")
        case .ready:
            Chip(text: "Ready", symbol: "checkmark")
        case .failed:
            Button("Retry", systemImage: "arrow.clockwise", action: retry)
                .buttonStyle(.raised)
        }
    }
}

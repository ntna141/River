import RiverCore
import SwiftUI

struct SettingsView: View {
    let river: River
    let importer: ScreenshotImporter
    @Environment(\.dismiss) private var dismiss
    @State private var isImporting = false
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
                    SettingsRow(
                        "Screenshots", "Import from your photo library.", symbol: "photo.on.rectangle", tint: .orange
                    ) {
                        Button(importTitle, systemImage: "square.and.arrow.down") { isImporting = true }
                            .buttonStyle(.raised)
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .sheet(isPresented: $isImporting) {
            ImportScreenshotsView(importer: importer)
                .presentationDetents([.medium])
        }
    }

    private var importTitle: String {
        if case .running(let done, let total) = importer.state, total > 0 {
            "\(done) of \(total)"
        } else {
            "Import"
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

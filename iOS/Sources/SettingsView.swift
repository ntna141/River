import RiverCore
import SwiftUI

struct SettingsView: View {
    let river: River
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system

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
                    SettingsRow("iCloud Sync", "Keeps your library in sync across devices.", symbol: "icloud", tint: .blue) {
                        syncControl
                    }
                    SettingsDivider()
                    SettingsRow("Search Model", "Runs semantic search on device.", symbol: "sparkles", tint: .purple) {
                        modelControl
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
    }

    @ViewBuilder private var syncControl: some View {
        HStack(spacing: 8) {
            switch river.sync {
            case .off:
                Chip(text: "Off")
            case .active:
                Button("Sync", systemImage: "arrow.clockwise") {
                    Task { await river.syncNow() }
                }
                .buttonStyle(.raised)
            case .syncing:
                ProgressView()
                    .controlSize(.small)
            case .failed:
                Button("Retry", systemImage: "arrow.clockwise") {
                    Task { await river.syncNow() }
                }
                .buttonStyle(.raised)
            }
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

import RiverCore
import SwiftUI
import UIKit

enum ImportRange: String, CaseIterable {
    case week, month, year, everything

    var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .everything: "All"
        }
    }

    var interval: DateInterval? {
        let now = Date.now
        let start: Date? = switch self {
        case .week: Calendar.current.date(byAdding: .day, value: -7, to: now)
        case .month: Calendar.current.date(byAdding: .month, value: -1, to: now)
        case .year: Calendar.current.date(byAdding: .year, value: -1, to: now)
        case .everything: nil
        }
        return start.map { DateInterval(start: $0, end: now) }
    }
}

struct ImportScreenshotsView: View {
    private struct Query: Hashable {
        let access: PhotoAccess
        let range: ImportRange
        let isRunning: Bool
    }

    private enum Waiting: Equatable {
        case counting
        case known(Int)
        case unknown
    }

    let importer: ScreenshotImporter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var access = PhotoScreenshots.access
    @State private var range = ImportRange.month
    @State private var waiting = Waiting.counting

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Import Screenshots", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch access {
                    case .undetermined:
                        SettingsRow(
                            "Photo Library", "River reads your screenshots to add them to your library.",
                            symbol: "photo.on.rectangle", tint: .orange
                        ) {
                            Button("Allow", systemImage: "checkmark") {
                                Task { access = await PhotoScreenshots.requestAccess() }
                            }
                            .buttonStyle(.raised)
                        }
                    case .denied:
                        SettingsRow(
                            "Photo Library", "River is not allowed to read your photos.",
                            symbol: "photo.on.rectangle", tint: .orange
                        ) {
                            settingsButton
                        }
                    case .full, .limited:
                        SettingsRow("Time Range", "How far back to look.", symbol: "calendar", tint: .orange) {
                            EmptyView()
                        }
                        Segments(options: ImportRange.allCases.map { ($0, $0.title) }, selection: $range)
                            .disabled(importer.isRunning)
                            .opacity(importer.isRunning ? 0.5 : 1)
                            .padding(.top, 12)
                        SettingsDivider()
                        SettingsRow(status.title, status.detail, symbol: "square.and.arrow.down", tint: .green) {
                            control
                        }
                        SettingsDivider()
                        SettingsRow(
                            "Import Automatically", "Adds new screenshots when you open River.",
                            symbol: "arrow.triangle.2.circlepath", tint: .blue
                        ) {
                            Toggle("Import Automatically", isOn: Bindable(importer).isAutomatic)
                                .labelsHidden()
                        }
                        if access == .limited {
                            SettingsDivider()
                            SettingsRow(
                                "Limited Access", "River only sees the photos you picked.",
                                symbol: "lock", tint: .gray
                            ) {
                                settingsButton
                            }
                        }
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .task(id: Query(access: access, range: range, isRunning: importer.isRunning)) {
            await count()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                access = PhotoScreenshots.access
            }
        }
    }

    private var settingsButton: some View {
        Button("Settings", systemImage: "gear") {
            if let settings = URL(string: UIApplication.openSettingsURLString) {
                openURL(settings)
            }
        }
        .buttonStyle(.raised)
    }

    private var status: (title: String, detail: String) {
        switch importer.state {
        case .running(let done, let total):
            ("Importing", total == 0 ? "Looking for screenshots…" : "\(done) of \(total)")
        case .finished(let imported, let skipped, let failed):
            ("Imported \(Self.screenshots(imported))", summary(skipped: skipped, failed: failed))
        case .failed(let reason):
            ("Import Failed", reason)
        case .idle:
            ("Screenshots", summary(skipped: 0, failed: 0))
        }
    }

    @ViewBuilder private var control: some View {
        if importer.isRunning {
            Button("Stop", systemImage: "stop.fill") { importer.cancel() }
                .buttonStyle(.raised)
        } else {
            Button("Import", systemImage: "square.and.arrow.down") { importer.start(taken: range.interval) }
                .buttonStyle(.raised)
                .disabled(waiting == .counting || waiting == .known(0))
        }
    }

    private static func screenshots(_ count: Int) -> String {
        count == 1 ? "1 Screenshot" : "\(count) Screenshots"
    }

    private func summary(skipped: Int, failed: Int) -> String {
        var parts: [String] = []
        if skipped > 0 {
            parts.append("\(skipped) already in River.")
        }
        if failed > 0 {
            parts.append("\(failed) could not be read.")
        }
        switch waiting {
        case .counting: parts.append("Counting…")
        case .known(0): parts.append("Nothing new to import.")
        case .known(let count): parts.append("\(count) to import.")
        case .unknown: parts.append("River could not count your screenshots.")
        }
        return parts.joined(separator: " ")
    }

    private func count() async {
        guard access == .full || access == .limited, !importer.isRunning else { return }
        waiting = .counting
        let found = try? await importer.count(taken: range.interval)
        if !Task.isCancelled {
            waiting = found.map(Waiting.known) ?? .unknown
        }
    }
}

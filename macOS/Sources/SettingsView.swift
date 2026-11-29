import RiverMacKit
import SwiftUI

@MainActor @Observable
final class SettingsRequest {
    private(set) var opens = 0

    func open() {
        opens += 1
    }
}

struct SettingsCommand: View {
    @FocusedValue(SettingsRequest.self) private var request
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button("Settings…") {
            if let request {
                request.open()
            } else {
                openSettings()
            }
        }
        .keyboardShortcut(",", modifiers: .command)
    }
}

struct SettingsView: View {
    var close: (() -> Void)?
    @AppStorage(PreferenceKey.appearance) private var appearance = Appearance.system
    @State private var permissions = Permissions()

    var body: some View {
        VStack(spacing: 0) {
            if let close {
                SheetHeader(title: "Settings", close: close)
            }
            rows
        }
        .frame(width: 520)
        .background(Palette.raised)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 0) {
            row("Appearance", "Light, dark, or match macOS.", symbol: "circle.lefthalf.filled", tint: .indigo) {
                Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                    .frame(width: 204)
            }
            line
            row("Accessibility", "Reads the text of the window you capture.", symbol: "text.alignleft", tint: .blue) {
                status(for: .accessibility)
            }
            line
            row("Screen Recording", "Takes a picture of the window you capture.", symbol: "camera.viewfinder", tint: .orange) {
                status(for: .screenRecording)
            }
            if needsReopening {
                HStack(spacing: 16) {
                    Text("Already allowed? macOS applies it after River reopens.")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                    Spacer()
                    Button("Reopen River", systemImage: "arrow.clockwise", action: relaunch)
                        .buttonStyle(.raised)
                }
                .padding(.top, 22)
            }
        }
        .padding(EdgeInsets(top: close == nil ? 24 : 10, leading: 24, bottom: 24, trailing: 24))
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: appearance) { appearance.apply() }
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var needsReopening: Bool {
        Permissions.Kind.allCases.contains { permissions.requested.contains($0) && !permissions.isGranted($0) }
    }

    private var line: some View {
        Rectangle()
            .fill(Palette.line)
            .frame(height: 1)
            .padding(.vertical, 16)
    }

    private func row(
        _ title: String, _ detail: String, symbol: String, tint: Color, @ViewBuilder control: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.gray)
            }
            .layoutPriority(1)
            Spacer()
            control()
        }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Chip(text: "Allowed", symbol: "checkmark")
        } else {
            Button("Allow") { permissions.request(kind) }.buttonStyle(.raised)
        }
    }
}

private struct IconTile: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: Control.height, height: Control.height)
            .background(tint.opacity(0.14), in: Control.shape)
            .accessibilityHidden(true)
    }
}

import RiverMacKit
import SwiftUI

struct SettingsView: View {
    @AppStorage(PreferenceKey.appearance) private var appearance = Appearance.system
    @State private var permissions = Permissions()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 32, weight: .bold))
                .kerning(-1.1)
                .padding(.bottom, 26)
            row("Appearance", "Light, dark, or match macOS.") {
                HStack(spacing: 2) {
                    ForEach(Appearance.allCases) { option in
                        Button(option.title) { appearance = option }
                            .buttonStyle(.tab(isOn: appearance == option))
                    }
                }
            }
            line
            row("Accessibility", "Reads the text of the window you capture.") {
                status(for: .accessibility)
            }
            line
            row("Screen Recording", "Takes a picture of the window you capture.") {
                status(for: .screenRecording)
            }
            if needsReopening {
                HStack(spacing: 16) {
                    Text("Already allowed? macOS applies it after River reopens.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.gray)
                    Spacer()
                    Button("Reopen River", action: relaunch)
                        .buttonStyle(.pill)
                }
                .padding(.top, 22)
            }
        }
        .padding(EdgeInsets(top: 6, leading: 28, bottom: 28, trailing: 28))
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .containerBackground(Palette.window, for: .window)
        .toolbar(removing: .title)
        .toolbarBackground(.hidden, for: .windowToolbar)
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

    private func row(_ title: String, _ detail: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .kerning(-0.2)
                Text(detail)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.gray)
            }
            .layoutPriority(1)
            Spacer()
            control()
                .font(.system(size: 13, weight: .semibold))
        }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Chip(text: "Allowed", symbol: "checkmark")
        } else {
            Button("Allow") { permissions.request(kind) }.buttonStyle(.pill)
        }
    }
}

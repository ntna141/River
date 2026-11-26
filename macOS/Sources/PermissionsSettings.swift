import RiverMacKit
import SwiftUI

struct PermissionsSettings: View {
    @State private var permissions = Permissions()

    var body: some View {
        Form {
            Section {
                row(.accessibility, title: "Accessibility", detail: "Reads the text of the window you capture.")
                row(.screenRecording, title: "Screen Recording", detail: "Takes a picture of the window you capture.")
            } footer: {
                if Permissions.Kind.allCases.contains(where: { permissions.requested.contains($0) && !permissions.isGranted($0) }) {
                    HStack {
                        Text("Already allowed? macOS applies it after River reopens.")
                        Spacer()
                        Button("Reopen River", action: relaunch)
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func row(_ kind: Permissions.Kind, title: String, detail: String) -> some View {
        LabeledContent {
            if permissions.isGranted(kind) {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Allow…") { permissions.request(kind) }
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

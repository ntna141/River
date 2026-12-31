import AppKit
import RiverDesign
import RiverHelperLink
import RiverLibrary
import RiverMacCapture
import RiverPanes
import RiverUI
import SwiftUI

@MainActor @Observable
final class SettingsRequest {
    private(set) var opens = 0
    private var isPending = false

    func open() {
        isPending = true
        opens += 1
    }

    func consume() -> Bool {
        guard isPending else { return false }
        isPending = false
        return true
    }
}

struct SettingsView: View {
    var river: River?
    var close: (() -> Void)?
    @Environment(ShortcutStore.self) private var shortcuts
    @Environment(ChromeExtension.self) private var chrome
    @Environment(CommandLineTool.self) private var commandLine
    @Environment(Updater.self) private var updates
    @Environment(\.importQueue) private var queue
    @State private var imports = ImportList()
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(PreferenceKey.librarySide) private var librarySide = PaneEdge.trailing
    @State private var permissions = Permissions()

    private static var tallest: CGFloat { max(320, (NSScreen.main?.visibleFrame.height ?? 900) - 160) }

    var body: some View {
        VStack(spacing: 0) {
            if let close {
                SheetHeader(title: "Settings", close: close, isEscapeOn: !shortcuts.isRecording)
            }
            ScrollView {
                rows
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: Self.tallest)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 520)
        .background(Palette.raised)
        .background(EscapeKey(isEnabled: close != nil && !shortcuts.isRecording) { close?() })
        .onDisappear {
            shortcuts.recording = nil
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let queue, !imports.jobs.isEmpty {
                ImportRows(imports, queue: queue)
            }
            SettingsGroup(note: river?.settingsNote) {
                SettingsRow("Appearance", symbol: "circle.lefthalf.filled") {
                    Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                        .frame(width: 204)
                }
                SettingsRow("Library Beside Notes", symbol: librarySide.sidebarSymbol) {
                    Segments(options: PaneEdge.allCases.map { ($0, $0.title) }, selection: $librarySide)
                        .frame(width: 136)
                }
                .help("The side the library opens on next to a note")
                if let river {
                    SettingsRow("iCloud Sync", symbol: "icloud") {
                        SyncControl(river: river)
                    }
                    .help("Keeps your library in sync across devices")
                    SearchModelsRow(river: river)
                    RecentlyDeletedRow(library: river.library)
                    ExportRow(library: river.library)
                    SettingsRow("Command Line", status: commandLine.failure, symbol: "terminal") {
                        Toggle("Command Line", isOn: Binding(get: { commandLine.isOn }, set: { commandLine.turn(on: $0) }))
                            .toggleStyle(.switch)
                            .labelsHidden()
                    }
                    .help("Lets AI agents search, read, edit and add to your library with the river command")
                }
                SettingsRow("Updates", status: updateStatus, symbol: "arrow.down.circle") {
                    if updates.availableVersion != nil {
                        Button("Update", action: updates.install).buttonStyle(.raised)
                    } else {
                        Button("Check for Updates", action: updates.check)
                            .buttonStyle(.raised)
                            .disabled(!updates.canCheck)
                    }
                }
            }
            SettingsGroup("Shortcuts") {
                SettingsRow("Capture Window", symbol: "viewfinder") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .capture)
                }
                .help("Global shortcut to capture the window in front")
                SettingsRow("Capture Region", symbol: "rectangle.dashed") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .region)
                }
                .help("Global shortcut to capture the part of the screen you select")
                SettingsRow("Continue in Notch", symbol: "arrow.uturn.backward") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .notch)
                }
                .help("Global shortcut to open the notch where you left it, or your last page when River is in front")
                SettingsRow("Search in Notch", symbol: "magnifyingglass") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .search)
                }
                .help("Global shortcut to search in the notch, or in River when it is in front")
                SettingsRow("New Note in Notch", symbol: "square.and.pencil") {
                    ShortcutRecorder(shortcuts: shortcuts, target: .note)
                }
                .help("Global shortcut to start a note in the notch, or in River when it is in front")
            }
            SettingsGroup(
                "Permissions", note: needsReopening ? "Already allowed? macOS applies it after River reopens." : nil
            ) {
                SettingsRow("Accessibility", symbol: "text.alignleft") {
                    status(for: .accessibility)
                }
                .help("Reads the text of the window you capture")
                SettingsRow("Screen Recording", symbol: "camera.viewfinder") {
                    status(for: .screenRecording)
                }
                .help("Takes a picture of the window you capture")
                if chrome.hasBrowser {
                    SettingsRow("Chrome Extension", symbol: "puzzlepiece.extension") {
                        if chrome.isConnected {
                            Chip(text: "Connected", symbol: "checkmark")
                        } else {
                            Button("Add to Chrome", action: chrome.add).buttonStyle(.raised)
                        }
                    }
                    .help("Reads the pages you capture in Chrome")
                }
                if needsReopening {
                    SettingsRow("Reopen River", symbol: "arrow.clockwise") {
                        Button("Reopen", action: relaunch).buttonStyle(.raised)
                    }
                }
            }
            AboutLinks()
        }
        .padding(EdgeInsets(top: close == nil ? 24 : 10, leading: 24, bottom: 24, trailing: 24))
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: appearance) { appearance.apply() }
        .task { await imports.watch(queue) }
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                await chrome.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var updateStatus: String {
        if let version = updates.availableVersion {
            "\(version) available"
        } else {
            updates.currentVersion
        }
    }

    private var needsReopening: Bool {
        Permissions.Kind.allCases.contains { permissions.requested.contains($0) && !permissions.isGranted($0) }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Chip(text: "Allowed", symbol: "checkmark")
        } else {
            Button("Allow") { permissions.request(kind) }.buttonStyle(.raised)
        }
    }
}

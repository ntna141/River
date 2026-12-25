import AppKit
import RiverCLI
import RiverMacCapture
import RiverUI
import SwiftUI

@main
enum Launch {
    static func main() {
        if ChromeHost.isLaunch(CommandLine.arguments) {
            ChromeHost.relay(to: ChromeLink.socket)
        } else if CLIRelay.isLaunch(CommandLine.arguments) {
            CLIRelay.run(
                CommandLine.arguments, isOn: UserDefaults.standard.bool(forKey: PreferenceKey.commandLine), app: Bundle.main.bundleURL
            )
        } else {
            UserDefaults.standard.register(defaults: ["NSAutoFillHeuristicControllerEnabled": false])
            RiverMacApp.main()
        }
    }
}

struct RiverMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(PreferenceKey.catchOnboarding) private var catchStage = CatchStage.intro

    var body: some Scene {
        Window("River", id: "main") {
            MainHost(appDelegate: appDelegate, catchStage: $catchStage)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    appDelegate.updates.check()
                }
                .disabled(!appDelegate.updates.canCheck)
            }
            CommandGroup(after: .newItem) {
                Button("Import Files…") {
                    appDelegate.importFiles()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(catchStage.isOpen)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    appDelegate.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(catchStage.isOpen)
            }
        }

        Settings {
            SettingsView(river: try? appDelegate.river.get())
                .environment(appDelegate.shortcuts)
                .environment(appDelegate.chrome)
                .environment(appDelegate.commandLine)
                .environment(appDelegate.updates)
                .environment(\.importQueue, appDelegate.imports)
        }
    }
}

private struct MainHost: View {
    let appDelegate: AppDelegate
    @Binding var catchStage: CatchStage
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            switch appDelegate.river {
            case .success(let river):
                LibraryView(river: river, progress: appDelegate.progress, settings: appDelegate.settings, request: appDelegate.request)
            case .failure(let error):
                ContentUnavailableView(
                    "River could not open its library", systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription)
                )
            }
        }
        .environment(appDelegate.shortcuts)
        .environment(appDelegate.chrome)
        .environment(appDelegate.commandLine)
        .environment(appDelegate.updates)
        .environment(\.importQueue, appDelegate.imports)
        .background(WindowBinder { window in
            appDelegate.registerMainWindow(window)
        })
        .onAppear {
            appDelegate.openMainWindow = { openWindow(id: "main") }
            appDelegate.setOnboarding(catchStage)
        }
        .onChange(of: catchStage) { _, stage in
            appDelegate.setOnboarding(stage)
        }
        .sheet(isPresented: showsCatchOnboarding) {
            CatchOnboarding(
                stage: $catchStage, chrome: appDelegate.chrome, trial: appDelegate.trial, shortcuts: appDelegate.shortcuts,
                comeBack: appDelegate.showWindow
            )
        }
    }

    private var showsCatchOnboarding: Binding<Bool> {
        Binding(
            get: { catchStage.isOpen },
            set: { if !$0, catchStage == .ready { catchStage = .finished } }
        )
    }
}

private struct WindowBinder: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class Probe: NSView {
        var onWindow: (NSWindow) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindow(window)
            }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onWindow = onWindow
        return probe
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Probe, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.onWindow = onWindow
        if let window = probe.window {
            onWindow(window)
        }
    }
}

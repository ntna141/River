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
                .services(of: appDelegate)
        }
    }
}

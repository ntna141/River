import RiverCore
import RiverMacKit
import SwiftUI

@main
enum Launch {
    static func main() {
        if ChromeHost.isLaunch(CommandLine.arguments) {
            ChromeHost.relay(to: ChromeLink.socket)
        } else {
            RiverMacApp.main()
        }
    }
}

struct RiverMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(PreferenceKey.catchOnboarding) private var catchStage = CatchStage.intro

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                switch appDelegate.river {
                case .success(let river):
                    LibraryView(river: river, progress: appDelegate.progress)
                case .failure(let error):
                    ContentUnavailableView(
                        "River could not open its library", systemImage: "exclamationmark.triangle",
                        description: Text(error.localizedDescription)
                    )
                }
            }
            .sheet(isPresented: showsCatchOnboarding) {
                CatchOnboarding(stage: $catchStage)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .appSettings) {
                SettingsCommand()
            }
        }

        Settings {
            SettingsView()
        }
    }

    private var showsCatchOnboarding: Binding<Bool> {
        Binding(
            get: { catchStage.isOpen },
            set: { if !$0, catchStage.isOpen { catchStage = catchStage == .ready ? .finished : .skipped } }
        )
    }
}

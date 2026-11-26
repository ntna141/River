import RiverCore
import RiverMacKit
import SwiftUI

@main
struct RiverMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(PreferenceKey.catchOnboarding) private var catchStage = CatchStage.intro

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                switch appDelegate.river {
                case .success(let river):
                    ContentView(river: river)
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

        Settings {
            PermissionsSettings()
        }
    }

    private var showsCatchOnboarding: Binding<Bool> {
        Binding(
            get: { catchStage.isOpen },
            set: { if !$0, catchStage.isOpen { catchStage = catchStage == .ready ? .finished : .skipped } }
        )
    }
}

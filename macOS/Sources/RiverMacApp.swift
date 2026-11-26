import RiverCore
import SwiftUI

@main
struct RiverMacApp: App {
    private let river = Result { try River() }

    var body: some Scene {
        WindowGroup {
            switch river {
            case .success(let river):
                ContentView(river: river)
            case .failure(let error):
                ContentUnavailableView(
                    "River could not open its library", systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription)
                )
            }
        }

        Settings {
            PermissionsSettings()
        }
    }
}

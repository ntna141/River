import RiverCore
import SwiftUI

@main
struct RiverApp: App {
    private let river = Result { try River() }

    var body: some Scene {
        WindowGroup {
            RiverRoot(river) { river in
                ContentView(river: river)
            }
        }
    }
}

import RiverCore
import SwiftUI
import UIKit

@main
struct RiverApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    private let river = Result { try River() }

    var body: some Scene {
        WindowGroup {
            RiverRoot(river) { river in
                LibraryView(river: river)
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                        ImageCache.clear()
                        EditorPool.shared.clear()
                        river.library.releaseMemory()
                    }
            }
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        nonisolated(unsafe) let finish = completionHandler
        if !River.handleBackgroundEvents(forSession: identifier, completionHandler: { finish() }) {
            completionHandler()
        }
    }
}

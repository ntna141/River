import RiverCore
import SwiftUI
import UIKit

@main
struct RiverApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @Environment(\.scenePhase) private var scenePhase
    private let river: Result<River, any Error>
    private let importer: ScreenshotImporter?

    init() {
        let river = Result { try River() }
        self.river = river
        importer = (try? river.get()).map { ScreenshotImporter(library: $0.library, reader: PhotoScreenshots.reader) }
    }

    var body: some Scene {
        WindowGroup {
            RiverRoot(river) { river in
                if let importer {
                    LibraryView(river: river, importer: importer)
                        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                            ImageCache.clear()
                            EditorPool.shared.clear()
                            river.library.releaseMemory()
                        }
                }
            }
            .preferredColorScheme(appearance.colorScheme)
            .onChange(of: scenePhase) {
                if scenePhase == .background, let importer {
                    BackgroundImport.enteredBackground(importer)
                }
            }
        }
        .backgroundTask(.appRefresh(BackgroundImport.identifier)) { [river, importer] in
            if let importer, let river = try? river.get() {
                await BackgroundImport.wake(importer, river: river)
            }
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

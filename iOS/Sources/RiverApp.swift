import BackgroundTasks
import RiverCore
import RiverKit
import RiverWebKit
import SwiftUI
import UIKit

@main
struct RiverApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RiverRoot(appDelegate.river) { river in
                LibraryView(river: river)
                    .environment(\.importQueue, appDelegate.imports)
                    .task(id: scenePhase) {
                        if scenePhase == .active {
                            await appDelegate.imports?.resume()
                        } else {
                            await appDelegate.imports?.enteredBackground()
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                        ImageCache.clear()
                        LibraryCardView.clearCaches()
                        EditorPool.shared.clear()
                        river.library.releaseMemory()
                    }
            }
            .preferredColorScheme(appearance.colorScheme)
        }
    }
}

extension EnvironmentValues {
    @Entry var importQueue: ImportQueue? = nil
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let river = Result { try River() }
    lazy var imports = try? river.map { river in
        ImportQueue(library: river.library) {
            if !(await AppDelegate.push(river)) {
                await ShareSync.schedule()
            }
        }
    }.get()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        for identifier in [ShareSync.identifier, ShareSync.imports].compactMap({ $0 }) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                self.refresh(task)
            }
        }
        application.registerForRemoteNotifications()
        return true
    }

    private func refresh(_ task: BGTask) {
        guard case .success(let river) = river else {
            task.setTaskCompleted(success: false)
            return
        }
        let work = Task {
            let processing = task is BGProcessingTask
            var success = false
            do {
                _ = try await imports?.processImages(limit: processing ? .max : 1)
                try Task.checkCancellation()
                let pushed = await Self.push(river)
                if processing && !pushed { await ShareSync.schedule() }
                success = processing || pushed
            } catch {
                await ShareSync.scheduleImports()
            }
            task.expirationHandler = nil
            task.setTaskCompleted(success: success && !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in work.cancel() }
    }

    private static func push(_ river: River) async -> Bool {
        let (results, sender) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingOldest(1))
        let upload = Task { sender.yield(await river.pushChanges()) }
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            sender.yield(false)
        }
        defer {
            upload.cancel()
            timeout.cancel()
            sender.finish()
        }
        var iterator = results.makeAsyncIterator()
        return await iterator.next() ?? false
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        nonisolated(unsafe) let finish = completionHandler
        if River.handleBackgroundEvents(forSession: identifier, completionHandler: { finish() }) { return }
        Task {
            let handled = await imports?.handleBackgroundEvents(forSession: identifier) {
                DispatchQueue.main.async { finish() }
            }
            if handled != true { finish() }
        }
    }
}

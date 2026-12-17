import BackgroundTasks
import os
import RiverCore
import UIKit

private let log = Logger(subsystem: "River", category: "BackgroundImport")

@MainActor
enum BackgroundImport {
    static let identifier = "\(Bundle.main.bundleIdentifier ?? "app.syncedvector.river").screenshots"
    private static let interval: TimeInterval = 15 * 60

    static func enteredBackground(_ importer: ScreenshotImporter) {
        finish(importer)
        schedule(importer)
    }

    static func wake(_ importer: ScreenshotImporter, river: River) async {
        schedule(importer)
        await importer.catchUpNow()
        if !Task.isCancelled {
            await river.syncNow(quietly: true)
        }
    }

    private static func schedule(_ importer: ScreenshotImporter) {
        guard importer.isAutomatic else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            log.notice("could not schedule a background import: \(String(describing: error), privacy: .public)")
        }
    }

    private static func finish(_ importer: ScreenshotImporter) {
        guard importer.isRunning else { return }
        var held = UIBackgroundTaskIdentifier.invalid
        let release = {
            guard held != .invalid else { return }
            UIApplication.shared.endBackgroundTask(held)
            held = .invalid
        }
        held = UIApplication.shared.beginBackgroundTask(withName: "Screenshot import") {
            importer.cancel()
            release()
        }
        Task {
            await importer.wait()
            release()
        }
    }
}

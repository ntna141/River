import BackgroundTasks
import Foundation
import OSLog

enum ShareSync {
    static let identifier = (Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String])?
        .first { $0.hasSuffix(".river.share-sync") }

    static func schedule() async {
        guard let identifier else { return }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        do {
            if #available(iOS 27.0, *) {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
            } else {
                try BGTaskScheduler.shared.submit(request)
            }
        } catch {
            Logger(subsystem: "River", category: "ShareSync")
                .error("Cannot schedule iCloud upload: \(error.localizedDescription, privacy: .public)")
        }
    }
}

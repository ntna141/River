import BackgroundTasks
import Foundation
import OSLog

enum ShareSync {
    private static let identifiers = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
    static let identifier = identifiers?.first { $0.hasSuffix(".river.share-sync") }
    static let imports = identifiers?.first { $0.hasSuffix(".river.image-import") }

    static func schedule() async {
        guard let identifier else { return }
        await submit(BGAppRefreshTaskRequest(identifier: identifier))
    }

    static func scheduleImports() async {
        guard let imports else { return }
        await submit(BGProcessingTaskRequest(identifier: imports))
    }

    private static func submit(_ request: BGTaskRequest) async {
        do {
            if #available(iOS 27.0, *) {
                try await BGTaskScheduler.shared.submitTaskRequest(request)
            } else {
                try BGTaskScheduler.shared.submit(request)
            }
        } catch {
            Logger(subsystem: "River", category: "ShareSync")
                .error("Cannot schedule \(request.identifier, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}

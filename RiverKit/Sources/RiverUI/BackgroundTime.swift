#if os(iOS)
public import UIKit

extension UIApplication {
    public func finishInBackground(_ name: String, _ work: @escaping @MainActor () async -> Void) {
        var identifier = UIBackgroundTaskIdentifier.invalid
        var running: Task<Void, Never>?
        let end = {
            guard identifier != .invalid else { return }
            self.endBackgroundTask(identifier)
            identifier = .invalid
        }
        identifier = beginBackgroundTask(withName: name) {
            running?.cancel()
            end()
        }
        running = Task {
            await work()
            end()
        }
    }
}
#endif

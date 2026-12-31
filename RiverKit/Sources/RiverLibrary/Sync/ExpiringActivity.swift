import Foundation

enum ExpiringActivity {
    typealias Perform = @Sendable (_ reason: String, _ block: @escaping @Sendable (Bool) -> Void) -> Void

    #if os(iOS)
    static let system: Perform? = { ProcessInfo.processInfo.performExpiringActivity(withReason: $0, using: $1) }
    #else
    static let system: Perform? = nil
    #endif

    static func run<T: Sendable>(
        _ reason: String, using perform: Perform? = system, _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        guard let perform else { return try await work() }
        let running = DispatchGroup()
        running.enter()
        let task = Task {
            defer { running.leave() }
            return try await work()
        }
        perform(reason) { isExpired in
            if isExpired { task.cancel() }
            running.wait()
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

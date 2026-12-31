import Foundation

func keepAwake<T>(
    _ reason: String, isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
) async rethrows -> T {
    #if os(iOS)
    let done = DispatchSemaphore(value: 0)
    ProcessInfo.processInfo.performExpiringActivity(withReason: reason) { isExpired in
        if isExpired { done.signal() } else { done.wait() }
    }
    defer { done.signal() }
    #endif
    return try await work()
}

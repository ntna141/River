import Foundation

actor DecodeGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let limit: Int
    private var active = 0
    private var urgentWaiters: [Waiter] = []
    private var backgroundWaiters: [Waiter] = []

    init(limit: Int) {
        self.limit = limit
    }

    func acquire(urgent: Bool) async -> Bool {
        if Task.isCancelled {
            return false
        }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                if active < limit {
                    active += 1
                    continuation.resume(returning: true)
                    return
                }
                let waiter = Waiter(id: id, continuation: continuation)
                if urgent {
                    urgentWaiters.append(waiter)
                } else {
                    backgroundWaiters.append(waiter)
                }
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    func release() {
        if !urgentWaiters.isEmpty {
            urgentWaiters.removeLast().continuation.resume(returning: true)
        } else if !backgroundWaiters.isEmpty {
            backgroundWaiters.removeFirst().continuation.resume(returning: true)
        } else {
            active -= 1
        }
    }

    private func cancel(_ id: UUID) {
        if let index = urgentWaiters.firstIndex(where: { $0.id == id }) {
            urgentWaiters.remove(at: index).continuation.resume(returning: false)
        } else if let index = backgroundWaiters.firstIndex(where: { $0.id == id }) {
            backgroundWaiters.remove(at: index).continuation.resume(returning: false)
        }
    }
}

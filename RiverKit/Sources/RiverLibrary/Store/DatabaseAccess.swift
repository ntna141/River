import Foundation
import GRDB
import Synchronization
#if os(iOS)
public import UIKit
#endif

public final class DatabaseAccess: Sendable {
    public static let shared = DatabaseAccess()

    private struct State {
        var foreground = true
        var tasks = Set<UUID>()
        var suspended: Bool { !foreground && tasks.isEmpty }
    }

    private let state = Mutex(State())

    var isSuspended: Bool { state.withLock { $0.suspended } }

    public func setForeground(_ foreground: Bool) {
        update { $0.foreground = foreground }
    }

    public func begin() -> @Sendable () -> Void {
        let id = UUID()
        update { $0.tasks.insert(id) }
        return { self.update { $0.tasks.remove(id) } }
    }

    private func update(_ change: (inout State) -> Void) {
        state.withLock { state in
            let suspended = state.suspended
            change(&state)
            guard state.suspended != suspended else { return }
            let name = state.suspended ? Database.suspendNotification : Database.resumeNotification
            NotificationCenter.default.post(name: name, object: nil)
        }
    }

    #if os(iOS)
    @MainActor private weak var application: UIApplication?

    @MainActor public func start(_ application: UIApplication) {
        self.application = application
        setForeground(application.applicationState != .background)
    }

    @discardableResult
    @MainActor public func run(_ name: String, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard let application else { return nil }
        var id = UIBackgroundTaskIdentifier.invalid
        var running: Task<Void, Never>?
        var finish: (@Sendable () -> Void)?
        func end() {
            guard id != .invalid else { return }
            finish?()
            application.endBackgroundTask(id)
            id = .invalid
        }
        id = application.beginBackgroundTask(withName: name) {
            running?.cancel()
            end()
        }
        guard id != .invalid else { return nil }
        finish = begin()
        let task = Task {
            defer { end() }
            if !Task.isCancelled { await work() }
        }
        running = task
        return task
    }
    #endif
}

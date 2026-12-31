import Foundation
import Synchronization
import Testing
@testable import RiverLibrary

@Suite(.timeLimit(.minutes(1))) struct ExpiringActivityTests {
    private final class Host: Sendable {
        let block = Mutex<(@Sendable (Bool) -> Void)?>(nil)
        let returned = Mutex(0)

        var perform: ExpiringActivity.Perform {
            { _, block in
                self.block.withLock { $0 = block }
                self.call(expired: false)
            }
        }

        func call(expired: Bool) {
            guard let block = block.withLock({ $0 }) else { return }
            Thread.detachNewThread {
                block(expired)
                self.returned.withLock { $0 += 1 }
            }
        }
    }

    @Test func theActivityLastsUntilTheWorkEnds() async throws {
        let host = Host()
        let (gate, opener) = AsyncStream.makeStream(of: Void.self)
        async let result = ExpiringActivity.run("test", using: host.perform) {
            for await _ in gate {}
            return 7
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(host.returned.withLock { $0 } == 0)
        opener.finish()
        #expect(try await result == 7)
        #expect(try await eventually { host.returned.withLock { $0 } == 1 })
    }

    @Test func expiryCancelsTheWorkAndWaitsForWhatIsUnderWay() async throws {
        let host = Host()
        let finished = Mutex(false)
        await #expect(throws: CancellationError.self) {
            try await ExpiringActivity.run("test", using: host.perform) {
                host.call(expired: true)
                while !Task.isCancelled { await Task.yield() }
                usleep(100_000)
                #expect(host.returned.withLock { $0 } == 0)
                finished.withLock { $0 = true }
                try Task.checkCancellation()
            }
        }
        #expect(finished.withLock { $0 })
        #expect(try await eventually { host.returned.withLock { $0 } == 2 })
    }

    @Test func cancellingTheCallerCancelsTheWork() async throws {
        let host = Host()
        let caller = Task {
            try await ExpiringActivity.run("test", using: host.perform) { try await Task.sleep(for: .seconds(50)) }
        }
        caller.cancel()
        await #expect(throws: CancellationError.self) { try await caller.value }
        #expect(try await eventually { host.returned.withLock { $0 } == 1 })
    }
}

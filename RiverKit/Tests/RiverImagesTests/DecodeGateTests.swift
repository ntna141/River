import Testing
@testable import RiverImages

@Suite(.timeLimit(.minutes(1))) struct DecodeGateTests {
    actor Log {
        private(set) var names: [String] = []

        func add(_ name: String) {
            names.append(name)
        }
    }

    @Test func urgentWorkGoesBeforeBackgroundWork() async throws {
        let gate = DecodeGate(limit: 1)
        let log = Log()
        #expect(await gate.acquire(urgent: true))
        let background = Task {
            if await gate.acquire(urgent: false) {
                await log.add("background")
                await gate.release()
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        let urgent = Task {
            if await gate.acquire(urgent: true) {
                await log.add("urgent")
                await gate.release()
            }
        }
        try await Task.sleep(for: .milliseconds(50))
        await gate.release()
        _ = await (background.value, urgent.value)
        #expect(await log.names == ["urgent", "background"])
    }

    @Test func cancelledWaitersDoNotKeepASlot() async throws {
        let gate = DecodeGate(limit: 2)
        #expect(await gate.acquire(urgent: true))
        #expect(await gate.acquire(urgent: true))
        let waiting = (0..<20).map { index in Task { await gate.acquire(urgent: index.isMultiple(of: 2)) } }
        try await Task.sleep(for: .milliseconds(50))
        for task in waiting {
            task.cancel()
        }
        for task in waiting {
            #expect(await !task.value)
        }
        await gate.release()
        await gate.release()
        #expect(await gate.acquire(urgent: false))
        #expect(await gate.acquire(urgent: false))
    }
}

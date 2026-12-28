import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite(.timeLimit(.minutes(2))) struct NotchSearchFuzzTests {
    @MainActor private final class Notch: SearchSurface {
        let bridge: NotchBridge

        init(_ bridge: NotchBridge) {
            self.bridge = bridge
            bridge.isVisible = true
            bridge.runSearch()
        }

        var request: LibraryModel.Request { bridge.search.request }
        var isLoading: Bool { bridge.isSearchingMeaning }
        var matches: [Item.ID] { bridge.matches.map(\.id) }
        var similar: [Item.ID] { bridge.similar.map(\.id) }

        func search(_ query: String) { bridge.search.query = query }

        func pick(_ name: String?, isTag: Bool) {
            guard let picked = name ?? bridge.search.picked else { return }
            bridge.search.toggle(picked, isTag: isTag)
        }

        func hold() { bridge.holdUpdates() }
        func release() { bridge.releaseUpdates() }
        func delete(_ id: Item.ID) async { _ = await bridge.delete([id]) }
    }

    @Test func theNotchAlwaysFinishesSearching() async {
        await withTaskGroup(of: Void.self) { group in
            for seed in 1...12 as ClosedRange<UInt64> {
                group.addTask {
                    do {
                        try await Self.fuzz(seed)
                    } catch {
                        Issue.record(error, "seed \(seed)")
                    }
                }
            }
        }
    }

    private static func fuzz(_ seed: UInt64) async throws {
        let stage = try await NotchStage()
        let result: Result<Void, any Error>
        do {
            result = .success(try await SearchFuzz(seed: seed, library: stage.library, surface: Notch(stage.bridge)).run())
        } catch {
            result = .failure(error)
        }
        await stage.close()
        try result.get()
    }
}

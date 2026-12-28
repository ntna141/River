import RiverLibrary
import RiverUI
import Testing

@MainActor @Suite(.timeLimit(.minutes(2))) struct SearchFuzzTests {
    @MainActor private final class Window: SearchSurface {
        let model: LibraryModel
        private var watching: Task<Void, Never>?

        init(_ library: Library) {
            model = LibraryModel(library: library)
            follow()
        }

        var request: LibraryModel.Request { model.request }
        var isLoading: Bool { model.isSearchingMeaning }
        var matches: [Item.ID] { model.entries.map(\.id) }
        var similar: [Item.ID] { model.similar.map(\.id) }

        private func follow() {
            watching?.cancel()
            watching = Task { [model] in await model.watch(model.request) }
        }

        private func change(_ body: () -> Void) {
            let old = model.request
            body()
            if model.request != old { follow() }
        }

        func search(_ query: String) {
            change { model.search(query) }
        }

        func pick(_ name: String?, isTag: Bool) {
            change { model.navigate(to: LibraryModel.Filter(tag: isTag ? name : nil, origin: isTag ? nil : name)) }
        }

        func hold() { model.holdUpdates() }
        func release() { model.releaseUpdates() }
        func delete(_ id: Item.ID) async { _ = await model.delete([id]) }
        func close() { watching?.cancel() }
    }

    @Test(arguments: 1...12) func theLibraryAlwaysFinishesSearching(seed: UInt64) async throws {
        try await withLibrary { library, directory in
            let window = Window(library)
            defer { window.close() }
            let fuzz = SearchFuzz(
                seed: seed, library: library, outside: try Library(directory: directory), surface: window
            ) { try await $0.refreshSharedChanges() }
            try await fuzz.run()
        }
    }
}

import Foundation
import RiverLibrary
import RiverUI

struct Dice: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }
}

@MainActor protocol SearchSurface: AnyObject {
    var request: LibraryModel.Request { get }
    var isLoading: Bool { get }
    var matches: [Item.ID] { get }
    var similar: [Item.ID] { get }

    func search(_ query: String)
    func pick(_ name: String?, isTag: Bool)
    func hold()
    func release()
    func delete(_ id: Item.ID) async
}

@MainActor final class SearchFuzz {
    enum Change: String, CaseIterable {
        case type, search, clear, pick, unpick, hold, release
        case add, edit, tag, untag, delete, outside, reload, burst
    }

    struct Failure: Error {
        let problem: String
        let history: [String]
    }

    private struct Meaning: Error {}

    static let loadingLimit = Duration.seconds(4)
    nonisolated private static let topics = [["boat", "ship", "river"], ["tree", "forest", "leaf"], ["bread", "oven", "flour"]]
    private static let queries = ["boat", "forest", "bread", "ship", "flour", "leaf ", "x", "nothing", "broken boat", "  "]
    private static let tags = ["work", "ideas"]

    private let library: Library
    private let outside: Library?
    private let surface: any SearchSurface
    private let refresh: (Library) async throws -> Void
    private var dice: Dice
    private var history: [String] = []
    private var typed = ""
    private var number = 0
    private var models = 0
    private var stuck: String?

    init(
        seed: UInt64, library: Library, outside: Library? = nil, surface: any SearchSurface,
        refresh: @escaping (Library) async throws -> Void = { _ in }
    ) {
        dice = Dice(state: seed)
        self.library = library
        self.outside = outside
        self.surface = surface
        self.refresh = refresh
    }

    func run(steps: Int = 40) async throws {
        for tag in Self.tags { try await library.createTag(tag) }
        for _ in 0..<12 { try await add(to: library) }
        if Bool.random(using: &dice) { try await startModel() }
        let watching = Task { await watchLoading() }
        defer { watching.cancel() }
        for step in 0..<steps {
            let change = step == 3 && models == 0 ? .reload : Change.allCases.randomElement(using: &dice)!
            history.append(change.rawValue)
            try await make(change)
            try await Task.sleep(for: .milliseconds([0, 0, 10, 60, 150, 350].randomElement(using: &dice)!))
            if Int.random(in: 0..<5, using: &dice) == 0 { try await settle() }
        }
        try await stayBusy()
        try await settle()
    }

    private func make(_ change: Change) async throws {
        switch change {
        case .type:
            if typed.isEmpty { typed = Self.queries.randomElement(using: &dice)! }
            for end in typed.indices {
                surface.search(String(typed[...end]))
                try await Task.sleep(for: .milliseconds(Int.random(in: 0...90, using: &dice)))
            }
            typed = ""
        case .search:
            surface.search(Self.queries.randomElement(using: &dice)!)
        case .clear:
            surface.search("")
        case .pick:
            let isTag = Bool.random(using: &dice)
            surface.pick(isTag ? Self.tags.randomElement(using: &dice)! : "example.com", isTag: isTag)
        case .unpick:
            surface.pick(nil, isTag: false)
        case .hold:
            surface.hold()
        case .release:
            surface.release()
        case .add:
            try await add(to: library)
        case .edit:
            if let id = try await anyItem() { try await library.setText(text(), of: id) }
        case .tag:
            if let id = try await anyItem() { try await library.tag(id, Self.tags.randomElement(using: &dice)!) }
        case .untag:
            if let id = try await anyItem() { try await library.untag(id, Self.tags.randomElement(using: &dice)!) }
        case .delete:
            if let id = try await anyItem() { await surface.delete(id) }
        case .outside:
            guard let outside else { return }
            try await add(to: outside)
            try await refresh(library)
        case .reload:
            try await startModel()
        case .burst:
            for _ in 0..<8 {
                try await add(to: library)
                try await Task.sleep(for: .milliseconds(Int.random(in: 0...40, using: &dice)))
            }
        }
    }

    private func stayBusy() async throws {
        history.append("busy")
        surface.release()
        surface.pick(nil, isTag: false)
        surface.search("")
        try await Task.sleep(for: .milliseconds(50))
        surface.search("boat")
        let clock = ContinuousClock()
        let end = clock.now + Self.loadingLimit + .seconds(1)
        while clock.now < end, stuck == nil {
            if let id = try await anyItem() { try await library.setText(text(), of: id) }
            try await Task.sleep(for: .milliseconds(Int.random(in: 20...120, using: &dice)))
        }
    }

    private func settle() async throws {
        surface.release()
        await library.flushEmbedding()
        var problem: String?
        for _ in 0..<160 {
            if let stuck { throw Failure(problem: stuck, history: history) }
            problem = try await difference()
            if problem == nil { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        if let problem { throw Failure(problem: problem, history: history) }
    }

    private func difference() async throws -> String? {
        let request = surface.request
        let place = "\"\(request.query)\" in \(request.tag ?? request.origin ?? "everything")"
        guard !surface.isLoading else { return "\(place) is still loading" }
        guard request.isSearch else {
            let items = try await library.items(limit: request.limit, tagged: request.tag, origin: request.origin).map(\.id)
            guard surface.matches == items else { return "\(place) shows \(surface.matches.count) items instead of \(items.count)" }
            return surface.similar.isEmpty ? nil : "\(place) shows similar items without a search"
        }
        let matches = try await library.searchText(request.query, limit: request.limit, tagged: request.tag, origin: request.origin).map(\.id)
        guard surface.matches == matches else { return "\(place) shows \(surface.matches.count) matches instead of \(matches.count)" }
        var similar: [Item.ID] = []
        if request.query.trimmingCharacters(in: .whitespacesAndNewlines).count >= LibraryModel.meaningMinimumLength {
            similar = try await library.searchMeaning(
                request.query, limit: request.limit, tagged: request.tag, origin: request.origin
            ).map(\.id).filter { !matches.contains($0) }
        }
        return surface.similar == similar ? nil : "\(place) shows \(surface.similar.count) similar items instead of \(similar.count)"
    }

    private func watchLoading() async {
        let clock = ContinuousClock()
        var since: (request: LibraryModel.Request, start: ContinuousClock.Instant)?
        while !Task.isCancelled {
            if !surface.isLoading {
                since = nil
            } else if let started = since, started.request == surface.request {
                if clock.now - started.start > Self.loadingLimit {
                    stuck = "\"\(surface.request.query)\" loaded for more than \(Self.loadingLimit)"
                }
            } else {
                since = (surface.request, clock.now)
            }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func text() -> String {
        number += 1
        let words = Self.topics.randomElement(using: &dice)!
        let broken = Int.random(in: 0..<10, using: &dice) == 0 ? "broken " : ""
        return "\(broken)\(words.randomElement(using: &dice)!) \(words.randomElement(using: &dice)!) \(number)"
    }

    private func add(to library: Library) async throws {
        let isLink = Int.random(in: 0..<4, using: &dice) == 0
        let tags = Set(Self.tags.filter { _ in Int.random(in: 0..<4, using: &dice) == 0 })
        let text = text()
        try await library.add(text, source: isLink ? .link(URL(string: "https://example.com/\(number)")!) : nil, tags: tags)
    }

    private func anyItem() async throws -> Item.ID? {
        try await library.items(limit: 200).randomElement(using: &dice)?.id
    }

    private func startModel() async throws {
        models += 1
        let slowness = [0, 0, 40, 200, 500].randomElement(using: &dice)!
        await library.startEmbedding(with: TextEmbedder(
            model: "fake-\(models % 2)", maxTokens: 500, minimumScore: 0.25,
            countTokens: { $0.split(whereSeparator: \.isWhitespace).count },
            embedDocuments: { texts in
                try await Task.sleep(for: .milliseconds(slowness))
                return texts.map { text in Result { try Self.vector(text) } }
            },
            embedQuery: { text in
                try await Task.sleep(for: .milliseconds(slowness))
                return try Self.vector(text)
            }
        ))
    }

    nonisolated private static func vector(_ text: String) throws -> [Float] {
        if text.contains("broken") { throw Meaning() }
        let topic = topics.firstIndex { $0.contains(where: text.contains) } ?? topics.count
        return (0...topics.count).map { $0 == topic ? 1 : 0 }
    }
}

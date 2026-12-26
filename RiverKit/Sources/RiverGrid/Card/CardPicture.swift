import CoreGraphics
import RiverImages

public struct CardPictures: Sendable {
    public let fetchImage: @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?
    public let cachedIcon: @MainActor @Sendable (_ appID: String) -> CGImage?
    public let loadIcon: (@MainActor @Sendable (_ appID: String) async -> CGImage?)?

    public init(
        fetchImage: @escaping @Sendable (_ name: String, _ maxSide: Int) async -> CGImage?,
        cachedIcon: @escaping @MainActor @Sendable (_ appID: String) -> CGImage? = { _ in nil },
        loadIcon: (@MainActor @Sendable (_ appID: String) async -> CGImage?)? = nil
    ) {
        self.fetchImage = fetchImage
        self.cachedIcon = cachedIcon
        self.loadIcon = loadIcon
    }
}

@MainActor
final class CardPicture {
    private struct Source: Equatable {
        let name: String
        let maxSide: Int
    }

    var changed: () -> Void = {}
    private(set) var image: CGImage? {
        didSet { changed() }
    }
    private var source: Source?
    private var task: Task<Void, Never>?

    func show(_ name: String, maxSide: Int, fetch: @escaping @Sendable (String, Int) async -> CGImage?) {
        let source = Source(name: name, maxSide: maxSide)
        if self.source == source, image != nil { return }
        task?.cancel()
        task = nil
        self.source = source
        image = ImageCache.image(for: name, maxSide: maxSide)
        guard image == nil else { return }
        task = Task { [weak self] in
            let made = await ImageCache.load(name, maxSide: maxSide) { await fetch(name, maxSide) }
            guard !Task.isCancelled, let self, self.source == source else { return }
            self.image = made
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        source = nil
        image = nil
    }

    func keep() {
        guard let source, let image else { return }
        ImageCache.keep(image, for: source.name, maxSide: source.maxSide)
    }
}

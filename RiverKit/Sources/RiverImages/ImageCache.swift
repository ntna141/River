import CoreGraphics

@MainActor
public enum ImageCache {
    private struct CacheKey: Hashable, Sendable {
        let key: String
        let maxSide: Int
    }

    #if os(iOS)
    private static let activeLimit = 80 * 1024 * 1024
    private static let idleLimit = 12 * 1024 * 1024
    #else
    private static let activeLimit = 40 * 1024 * 1024
    private static let idleLimit = 8 * 1024 * 1024
    #endif
    private static let cache = ImageLRU<CacheKey>(limit: activeLimit)
    private static var inflight: [CacheKey: Task<CGImage?, Never>] = [:]
    private static let gate = DecodeGate(limit: 4)

    public static func hasImage(for key: String, maxSide: Int) -> Bool {
        cache.peek(CacheKey(key: key, maxSide: maxSide)) != nil
    }

    public static func image(for key: String, maxSide: Int) -> CGImage? {
        cache.get(CacheKey(key: key, maxSide: maxSide))
    }

    public static func keep(_ image: CGImage, for key: String, maxSide: Int) {
        cache.set(image, forKey: CacheKey(key: key, maxSide: maxSide), cost: image.bytesPerRow * image.height)
    }

    public static var heldBytes: Int {
        cache.totalCost
    }

    public static func load(
        _ key: String, maxSide: Int, fetch: @escaping @Sendable () async -> CGImage?
    ) async -> CGImage? {
        await request(key, maxSide: maxSide, urgent: true, fetch: fetch)
    }

    public static func prefetch(
        _ key: String, maxSide: Int, fetch: @escaping @Sendable () async -> CGImage?
    ) async {
        _ = await request(key, maxSide: maxSide, urgent: false, fetch: fetch)
    }

    private static func request(
        _ key: String, maxSide: Int, urgent: Bool, fetch: @escaping @Sendable () async -> CGImage?
    ) async -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let cacheKey = CacheKey(key: key, maxSide: maxSide)
        if let image = urgent ? cache.get(cacheKey) : cache.peek(cacheKey) { return image }
        if let task = inflight[cacheKey] {
            return urgent ? await task.value : nil
        }

        guard await gate.acquire(urgent: urgent) else { return nil }
        if Task.isCancelled {
            await gate.release()
            return nil
        }
        if let image = cache.peek(cacheKey) {
            await gate.release()
            return image
        }
        if let task = inflight[cacheKey] {
            await gate.release()
            return urgent ? await task.value : nil
        }

        let task = Task.detached(priority: urgent ? .userInitiated : .utility) {
            await fetch()
        }
        inflight[cacheKey] = task
        let made = await task.value
        if inflight[cacheKey] == task {
            inflight[cacheKey] = nil
            if let made {
                keep(made, for: key, maxSide: maxSide)
            }
        }
        await gate.release()
        return made
    }

    public static func trimToIdle() {
        cache.trim(to: idleLimit)
    }

    public static func clear() {
        inflight.removeAll()
        cache.removeAll()
    }
}

import CoreGraphics
import Foundation
import RiverKit
import SwiftUI

@MainActor
public enum ImageCache {
    private static let activeLimit = 40 * 1024 * 1024
    private static let idleLimit = 8 * 1024 * 1024
    private static let cache = ImageLRU(limit: activeLimit)
    private static var inflight: [String: Task<CGImage?, Never>] = [:]
    private static let gate = DecodeGate(limit: 4)

    public static func image(for file: FileID, maxSide: Int) -> CGImage? {
        cache.get(key(file, maxSide: maxSide))
    }

    public static func load(file: FileID, maxSide: Int, from library: Library) async -> CGImage? {
        await load(file: file, maxSide: maxSide) { file, maxSide in
            try? await library.thumbnail(of: file, maxSide: maxSide)
        }
    }

    public static func load(
        file: FileID, maxSide: Int, fetch: @escaping @Sendable (FileID, Int) async -> CGImage?
    ) async -> CGImage? {
        let cacheKey = key(file, maxSide: maxSide)
        if let cached = cache.get(cacheKey) {
            return cached
        }
        if let existing = inflight[cacheKey] {
            return await existing.value
        }
        let task = Task<CGImage?, Never> {
            guard await gate.acquire(urgent: true) else { return nil }
            let image = await fetch(file, maxSide)
            await gate.release()
            return image
        }
        inflight[cacheKey] = task
        let made = await task.value
        if inflight[cacheKey] == task {
            inflight[cacheKey] = nil
            if let made {
                cache.set(made, forKey: cacheKey, cost: made.bytesPerRow * made.height)
            }
        }
        return made
    }

    public static func prefetch(file: FileID, maxSide: Int, from library: Library) async {
        await prefetch(file: file, maxSide: maxSide) { file, maxSide in
            try? await library.thumbnail(of: file, maxSide: maxSide)
        }
    }

    public static func prefetch(
        file: FileID, maxSide: Int, fetch: @escaping @Sendable (FileID, Int) async -> CGImage?
    ) async {
        let cacheKey = key(file, maxSide: maxSide)
        guard cache.peek(cacheKey) == nil, inflight[cacheKey] == nil else { return }
        guard await gate.acquire(urgent: false) else { return }
        if Task.isCancelled || cache.peek(cacheKey) != nil || inflight[cacheKey] != nil {
            await gate.release()
            return
        }
        let task = Task<CGImage?, Never> {
            let image = await fetch(file, maxSide)
            await gate.release()
            return image
        }
        inflight[cacheKey] = task
        let made = await task.value
        if inflight[cacheKey] == task {
            inflight[cacheKey] = nil
            if let made {
                cache.set(made, forKey: cacheKey, cost: made.bytesPerRow * made.height)
            }
        }
    }

    public static func trimToIdle() {
        cache.trim(to: idleLimit)
    }

    public static func clear() {
        for task in inflight.values {
            task.cancel()
        }
        inflight.removeAll()
        cache.removeAll()
    }

    private static func key(_ file: FileID, maxSide: Int) -> String {
        "\(file.rawValue)-\(maxSide)"
    }
}

@MainActor
private final class ImageLRU {
    private final class Node {
        let key: String
        var image: CGImage
        var cost: Int
        var prev: Node?
        var next: Node?

        init(key: String, image: CGImage, cost: Int) {
            self.key = key
            self.image = image
            self.cost = cost
        }
    }

    private let limit: Int
    private var totalCost = 0
    private var nodes: [String: Node] = [:]
    private var head: Node?
    private var tail: Node?

    init(limit: Int) {
        self.limit = limit
    }

    func peek(_ key: String) -> CGImage? {
        nodes[key]?.image
    }

    func get(_ key: String) -> CGImage? {
        guard let node = nodes[key] else { return nil }
        moveToFront(node)
        return node.image
    }

    func set(_ image: CGImage, forKey key: String, cost: Int) {
        if let existing = nodes[key] {
            totalCost -= existing.cost
            existing.image = image
            existing.cost = cost
            totalCost += cost
            moveToFront(existing)
        } else {
            let node = Node(key: key, image: image, cost: cost)
            nodes[key] = node
            insertFront(node)
            totalCost += cost
        }
        trim(to: limit)
    }

    func trim(to maxCost: Int) {
        while totalCost > maxCost, let oldest = tail {
            remove(oldest)
            nodes.removeValue(forKey: oldest.key)
            totalCost -= oldest.cost
        }
    }

    func removeAll() {
        var current = head
        while let node = current {
            let next = node.next
            node.prev = nil
            node.next = nil
            current = next
        }
        head = nil
        tail = nil
        nodes.removeAll(keepingCapacity: false)
        totalCost = 0
    }

    private func insertFront(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func moveToFront(_ node: Node) {
        guard head !== node else { return }
        remove(node)
        insertFront(node)
    }

    private func remove(_ node: Node) {
        if let prev = node.prev {
            prev.next = node.next
        } else {
            head = node.next
        }
        if let next = node.next {
            next.prev = node.prev
        } else {
            tail = node.prev
        }
        node.prev = nil
        node.next = nil
    }
}

private actor DecodeGate {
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
        if !urgent && Task.isCancelled {
            return false
        }
        if active < limit {
            active += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if !urgent && Task.isCancelled {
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
            if !urgent {
                Task { await self.cancelBackground(id) }
            }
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

    private func cancelBackground(_ id: UUID) {
        guard let index = backgroundWaiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = backgroundWaiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }
}

public struct Thumbnail: View {
    public let library: Library
    public let file: FileID
    public let maxSide: Int
    @State private var image: CGImage?

    public init(library: Library, file: FileID, maxSide: Int) {
        self.library = library
        self.file = file
        self.maxSide = maxSide
    }

    public var body: some View {
        Group {
            if let image = image ?? ImageCache.image(for: file, maxSide: maxSide) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Palette.chip
            }
        }
        .task(id: "\(file.rawValue)-\(maxSide)") {
            image = await ImageCache.load(file: file, maxSide: maxSide, from: library)
        }
    }
}

public struct FittingRow: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat) {
        self.spacing = spacing
    }

    public func makeCache(subviews: Subviews) -> [CGSize] {
        subviews.map { $0.sizeThatFits(.unspecified) }
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) -> CGSize {
        let natural = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: min(natural, proposal.width ?? natural), height: sizes.map(\.height).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache sizes: inout [CGSize]) {
        var x = bounds.minX
        var fits = true
        for (subview, size) in zip(subviews, sizes) {
            fits = fits && x + size.width <= bounds.maxX + 0.5
            let point = fits ? CGPoint(x: x, y: bounds.midY) : CGPoint(x: bounds.maxX + 10_000, y: bounds.midY)
            subview.place(at: point, anchor: .leading, proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
    }
}

@MainActor
public enum Highlight {
    public static func text(_ text: String, query: String) -> AttributedString {
        var shown = AttributedString(text)
        shown.foregroundColor = Palette.gray
        for word in query.split(whereSeparator: \.isWhitespace) where word.count > 1 {
            var from = shown.startIndex
            while from < shown.endIndex, let found = shown[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                shown[found].foregroundColor = Palette.ink
                from = found.upperBound
            }
        }
        return shown
    }
}

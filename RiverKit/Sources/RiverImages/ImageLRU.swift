import CoreGraphics

@MainActor
final class ImageLRU<Key: Hashable> {
    private final class Node {
        let key: Key
        var image: CGImage
        var cost: Int
        var prev: Node?
        var next: Node?

        init(key: Key, image: CGImage, cost: Int) {
            self.key = key
            self.image = image
            self.cost = cost
        }
    }

    private let limit: Int
    private(set) var totalCost = 0
    private var nodes: [Key: Node] = [:]
    private var head: Node?
    private var tail: Node?

    init(limit: Int) {
        self.limit = limit
    }

    func peek(_ key: Key) -> CGImage? {
        nodes[key]?.image
    }

    func get(_ key: Key) -> CGImage? {
        guard let node = nodes[key] else { return nil }
        moveToFront(node)
        return node.image
    }

    func set(_ image: CGImage, forKey key: Key, cost: Int) {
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

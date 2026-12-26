@MainActor
struct CardCache<Key: Hashable, Value> {
    let limit: Int
    let idleLimit: Int
    private var kept: [Key: Value] = [:]

    init(limit: Int, idleLimit: Int) {
        self.limit = limit
        self.idleLimit = idleLimit
    }

    mutating func value(for key: Key, make: () -> Value) -> Value {
        if let found = kept[key] { return found }
        if kept.count >= limit {
            kept.removeAll(keepingCapacity: true)
        }
        let made = make()
        kept[key] = made
        return made
    }

    mutating func trim() {
        if kept.count > idleLimit {
            clear()
        }
    }

    mutating func clear() {
        kept.removeAll(keepingCapacity: false)
    }
}

@MainActor
enum CardCaches {
    static func trim() {
        CardText.cache.trim()
        CardTags.cache.trim()
    }

    static func clear() {
        CardText.cache.clear()
        CardTags.cache.clear()
        CardBadges.cache.clear()
    }
}

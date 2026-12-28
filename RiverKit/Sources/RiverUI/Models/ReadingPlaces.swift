import Foundation
import RiverLibrary

public struct ReadingPlace: Equatable, Sendable {
    public let page: Int
    public let offset: Double

    public init(page: Int, offset: Double = 0) {
        self.page = page
        self.offset = offset
    }
}

public struct ReadingPlaces {
    public static let key = "readingPlaces"
    static let limit = 500

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func place(in id: Item.ID) -> ReadingPlace? {
        guard let stored = stored[id.rawValue], stored.count == 3, let page = Int(exactly: stored[0]), page >= 0 else { return nil }
        return ReadingPlace(page: page, offset: min(max(stored[1], 0), 1))
    }

    public func save(_ place: ReadingPlace, in id: Item.ID, at date: Date = Date()) {
        var places = stored
        places[id.rawValue] = [Double(place.page), place.offset, date.timeIntervalSince1970]
        if places.count > Self.limit {
            let oldest = places.sorted { ($0.value.last ?? 0) < ($1.value.last ?? 0) }.prefix(places.count - Self.limit)
            for (id, _) in oldest {
                places[id] = nil
            }
        }
        defaults.set(places, forKey: Self.key)
    }

    private var stored: [String: [Double]] {
        defaults.dictionary(forKey: Self.key) as? [String: [Double]] ?? [:]
    }
}

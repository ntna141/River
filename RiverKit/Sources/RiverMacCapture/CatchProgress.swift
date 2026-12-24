#if os(macOS)
import Observation
import RiverLibrary

@MainActor @Observable
public final class CatchProgress {
    public private(set) var loading: Set<Item.ID> = []

    public init() {}

    func began(_ item: Item.ID) {
        loading.insert(item)
    }

    func ended(_ item: Item.ID) {
        loading.remove(item)
    }
}
#endif

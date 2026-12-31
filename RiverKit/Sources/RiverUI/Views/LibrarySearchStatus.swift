import RiverDesign
import RiverLibrary
import SwiftUI

public struct LibrarySearchStatus: View {
    private let river: River
    private let count: Int?

    public init(river: River, count: Int?) {
        self.river = river
        self.count = count
    }

    public var body: some View {
        SearchStatus(readiness: SearchReadiness(river.model), count: count) {
            Task { await river.prepareModel() }
        }
    }
}

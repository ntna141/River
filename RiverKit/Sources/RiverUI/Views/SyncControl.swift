import RiverDesign
import RiverLibrary
import SwiftUI

public struct SyncControl: View {
    private let river: River

    public init(river: River) {
        self.river = river
    }

    public var body: some View {
        switch river.sync {
        case .off:
            Chip(text: "Off")
        case .active:
            Button("Sync", systemImage: "arrow.clockwise") {
                Task { await river.syncNow() }
            }
            .buttonStyle(.raised)
        case .syncing:
            ProgressView()
                .controlSize(.small)
        case .failed(let reason):
            Button("Retry", systemImage: "arrow.clockwise") {
                Task { await river.syncNow() }
            }
            .buttonStyle(.raised)
            .help(reason)
        }
    }
}

import RiverDesign
import RiverLibrary
import SwiftUI

extension River {
    public var settingsNote: String? {
        let notes = [syncFailure, searchModelFailure].compactMap { $0 }
        return notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    private var syncFailure: String? {
        guard case .failed(let reason) = sync else { return nil }
        return "iCloud is not syncing. \(reason)"
    }
}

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

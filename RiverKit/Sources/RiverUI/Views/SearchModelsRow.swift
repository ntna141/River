import RiverDesign
import RiverLibrary
import SwiftUI

extension River {
    public var searchModels: ModelState {
        model == .ready ? pictureModel : model
    }

    public var searchModelFailure: String? {
        if case .failed(let reason) = model {
            return "Search by meaning could not be set up. \(reason)"
        }
        if case .failed(let reason) = pictureModel {
            return "Search in images could not be set up. \(reason)"
        }
        return nil
    }
}

public struct SearchModelsRow: View {
    private let river: River

    public init(river: River) {
        self.river = river
    }

    public var body: some View {
        SettingsRow("Search Models", symbol: "text.magnifyingglass") {
            switch river.searchModels {
            case .idle:
                Chip(text: "Waiting")
            case .loading:
                Chip(text: "Preparing")
            case .downloading(let fraction):
                Chip(text: "\(Int(fraction * 100))%")
            case .ready:
                Chip(text: "Ready", symbol: "checkmark")
            case .failed:
                Button("Retry", systemImage: "arrow.clockwise", action: retry)
                    .buttonStyle(.raised)
            }
        }
        .help("Find items by meaning and by what is in their images")
    }

    private func retry() {
        if river.model == .ready {
            river.preparePictureModel()
        } else {
            Task { await river.prepareModel() }
        }
    }
}

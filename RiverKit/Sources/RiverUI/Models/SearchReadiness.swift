import RiverDesign
#if os(macOS)
import RiverHelperLink
#endif
import RiverLibrary

extension SearchReadiness {
    public init(_ model: River.ModelState) {
        self = switch model {
        case .ready: .ready
        case .idle, .loading: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }
}

#if os(macOS)
extension HelperModelStatus {
    public init(_ model: River.ModelState) {
        self = switch SearchReadiness(model) {
        case .ready: .ready
        case .preparing: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }
}

extension SearchReadiness {
    public init(_ status: HelperModelStatus) {
        self = switch status {
        case .ready: .ready
        case .preparing: .preparing
        case .downloading(let fraction): .downloading(fraction)
        case .failed: .failed
        }
    }
}
#endif

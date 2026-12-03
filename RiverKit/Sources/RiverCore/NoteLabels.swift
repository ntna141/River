import Foundation
import RiverKit

extension Item {
    public var title: String {
        if case .app(_, _, let window?, _) = source, !window.isEmpty {
            return window
        }
        return text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? "Empty note"
    }

    public var link: URL? {
        switch source {
        case .link(let url): url
        case .app(_, _, _, let url): url
        case nil: nil
        }
    }

    public var sourceName: String? {
        if let link, let scheme = link.scheme?.lowercased(), scheme == "http" || scheme == "https", let host = link.host() {
            return host
        }
        if case .app(let name, _, _, _) = source {
            return name
        }
        return nil
    }
}

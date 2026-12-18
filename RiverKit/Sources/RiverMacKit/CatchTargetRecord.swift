#if os(macOS)
import Foundation
import RiverCore
import RiverKit
import UniformTypeIdentifiers

extension CatchRecord {
    public init(target: CatchTarget, url: URL?, window: String? = nil, type: UTType = .heic) {
        let window = window ?? target.title
        self.init(
            source: .app(name: target.appName, bundleID: target.bundleID, window: window.isEmpty ? nil : window, url: url),
            type: type
        )
    }
}
#endif

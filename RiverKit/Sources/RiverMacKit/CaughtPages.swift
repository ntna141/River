#if os(macOS)
import Foundation
import OSLog
import RiverCore
import RiverKit

public actor CaughtPages {
    private struct Kept: Encodable {
        let item: Item.ID
        let page: CaughtPage
    }

    private let directory: URL
    private let library: Library
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "CaughtPages")

    public init(directory: URL, library: Library) {
        self.directory = directory
        self.library = library
    }

    public func keep(_ page: CaughtPage, for item: Item.ID) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(Kept(item: item, page: page))
            .write(to: directory.appendingPathComponent(item.rawValue + ".json"), options: .atomic)
    }

    public func forgetDeleted() async {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            do {
                _ = try await library.item(Item.ID(rawValue: file.deletingPathExtension().lastPathComponent))
            } catch LibraryError.unknownItem {
                try? FileManager.default.removeItem(at: file)
            } catch {
                logger.error("Could not check the kept pages: \(String(describing: error), privacy: .public)")
                return
            }
        }
    }
}
#endif

import Darwin
public import Foundation

public struct SharedLibrary: Sendable {
    enum Failure: LocalizedError {
        case unavailable
        case needsApp
        case conflict

        var errorDescription: String? {
            switch self {
            case .unavailable: "River cannot access its shared storage."
            case .needsApp: "Open River once to prepare the shared library."
            case .conflict: "River found both a private library and a shared library. Both are unchanged."
            }
        }
    }

    let directory: URL

    public init() throws {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "RiverAppGroup") as? String,
              group.hasPrefix("group."),
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw Failure.unavailable }
        self.init(container: container)
    }

    init(container: URL) {
        directory = container.appending(path: "River/library", directoryHint: .isDirectory)
    }

    package func prepare(migrating local: URL) throws -> URL {
        let parent = directory.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        if renamex_np(local.path, directory.path, UInt32(RENAME_EXCL)) != 0 {
            switch errno {
            case ENOENT: break
            case EEXIST: throw Failure.conflict
            default: throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        return directory
    }

    public func openForExtension() throws -> Library {
        try Library(directory: directory, access: .appExtension)
    }
}

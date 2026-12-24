#if os(macOS)
import Foundation

public enum OwnedFile {
    public enum Failure: Error {
        case taken
    }

    private static let maxBytes = 1 << 16

    static func write(_ text: String, to file: URL, permissions: Int, ifOwned isOurs: (String) -> Bool) throws {
        guard try owns(file, isOurs) != false else { throw Failure.taken }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: file.path)
    }

    static func remove(_ file: URL, ifOwned isOurs: (String) -> Bool) throws -> Bool {
        guard try owns(file, isOurs) == true else { return false }
        try FileManager.default.removeItem(at: file)
        return true
    }

    private static func owns(_ file: URL, _ isOurs: (String) -> Bool) throws -> Bool? {
        guard (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil else { return nil }
        guard let size = try file.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey]).fileSize, size < maxBytes,
              let text = try? String(contentsOf: file, encoding: .utf8)
        else { return false }
        return isOurs(text)
    }
}
#endif

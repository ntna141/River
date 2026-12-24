#if os(macOS)
import Foundation

public enum CLIScript {
    public static let location = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/river")
    private static let start = "#!/bin/sh\nexec "
    private static let end = " --cli \"$@\"\n"

    public static func install(_ executable: URL, at script: URL = location) throws {
        let quoted = "'" + executable.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try OwnedFile.write(start + quoted + end, to: script, permissions: 0o755, ifOwned: isOurs)
    }

    public static func remove(at script: URL = location) throws {
        _ = try OwnedFile.remove(script, ifOwned: isOurs)
    }

    private static func isOurs(_ text: String) -> Bool {
        text.hasPrefix(start) && text.hasSuffix(end)
    }
}
#endif

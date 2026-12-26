#if os(macOS)
import Foundation
import RiverLibrary

public struct CLIFile: Codable, Sendable {
    let name: String
    let copy: URL

    static func copies(of paths: [String], in folder: URL) throws -> [CLIFile] {
        let files = try paths.map { path in
            let file = URL(filePath: (path as NSString).expandingTildeInPath)
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw CLIFailure.failed("There is no file at \(CLIOutput.line(path)).")
            }
            return (path: path, name: file.lastPathComponent, contents: file.resolvingSymlinksInPath())
        }
        for file in files {
            try reporting(file.path) { try FileImport.check(ImportQueue.Original(file: file.contents, name: file.name)) }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return try files.enumerated().map { number, file in
            let copy = folder.appendingPathComponent("\(number)")
            try reporting(file.path) { try FileManager.default.copyItem(at: file.contents, to: copy) }
            return CLIFile(name: file.name, copy: copy)
        }
    }

    static func reason(_ error: any Error, for name: String) -> String {
        "\(CLIOutput.line(name)) was not added. \((error as? FileImport.Failure)?.errorDescription ?? "River could not read it.")"
    }

    private static func reporting(_ path: String, _ action: () throws -> Void) throws {
        do { try action() } catch { throw CLIFailure.failed(reason(error, for: path)) }
    }
}
#endif

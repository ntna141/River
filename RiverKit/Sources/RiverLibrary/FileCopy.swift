package import CoreGraphics
package import Foundation

extension FileInfo {
    package func copy(in directory: URL) throws -> URL? {
        guard case .local(let contents, _) = contents else { return nil }
        let manager = FileManager.default
        let folder = directory.appendingPathComponent(id.rawValue)
        let url = folder.appendingPathComponent(safeName)
        guard !manager.fileExists(atPath: url.path) else { return url }
        try manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let copy = folder.appendingPathComponent(UUID().uuidString)
        try manager.copyItem(at: contents, to: copy)
        try manager.setAttributes([.posixPermissions: 0o444], ofItemAtPath: copy.path)
        do {
            try manager.moveItem(at: copy, to: url)
        } catch CocoaError.fileWriteFileExists {
            try manager.removeItem(at: copy)
        }
        return url
    }

    @concurrent
    package func image(maxSide: Int) async -> CGImage? {
        guard case .local(let contents, _) = contents else { return nil }
        return Thumbnails.render(contents, crop: crop, maxSide: maxSide)
    }

    private var safeName: String {
        let name = name.components(separatedBy: .controlCharacters.union(.newlines)).joined().replacingOccurrences(of: "/", with: ":")
        return name.isEmpty || name == "." || name == ".." ? "File" : name
    }
}

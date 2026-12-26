import Foundation
import Testing
import ZIPFoundation

func zipped(_ parts: [(String, Data)], isPacked: Bool = true) throws -> Data {
    let archive = try Archive(accessMode: .create)
    for (name, contents) in parts {
        try archive.addEntry(
            with: name, type: .file, uncompressedSize: Int64(contents.count), compressionMethod: isPacked ? .deflate : .none
        ) { position, size in contents.subdata(in: Int(position)..<Int(position) + size) }
    }
    return try #require(archive.data)
}

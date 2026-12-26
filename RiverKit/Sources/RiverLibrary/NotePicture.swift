import Foundation
package import UniformTypeIdentifiers

public enum NotePicture {
    public static func address(of name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
    }

    public static func line(of name: String) -> String {
        "![](\(address(of: name)))"
    }

    package static func name(for type: UTType, besides taken: Set<String>) -> String {
        let ending = type.preferredFilenameExtension ?? "heic"
        var number = Date().milliseconds
        while taken.contains("image-\(number).\(ending)") {
            number += 1
        }
        return "image-\(number).\(ending)"
    }
}

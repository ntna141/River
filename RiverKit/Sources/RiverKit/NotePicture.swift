import Foundation

public enum NotePicture {
    public static func address(of name: String) -> String {
        name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
    }

    public static func line(of name: String) -> String {
        "![](\(address(of: name)))"
    }
}

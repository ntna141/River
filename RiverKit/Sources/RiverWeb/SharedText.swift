import Foundation
import UniformTypeIdentifiers

public struct SharedText: Equatable, Sendable {
    public let text: String

    public init?(text: String) {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        self.text = normalized
    }

    private init?(item: NSSecureCoding) {
        if let string = item as? String {
            self.init(text: string)
        } else if let attributed = item as? NSAttributedString {
            self.init(text: attributed.string)
        } else if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
            self.init(text: string)
        } else {
            return nil
        }
    }

    public nonisolated(nonsending) static func read(_ items: [NSExtensionItem]) async -> SharedText? {
        var parts: [String] = []
        let types: [UTType] = [.plainText, .text]
        for item in items {
            var foundInItem = false
            for provider in item.attachments ?? [] {
                for type in types where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                    guard !Task.isCancelled else { return nil }
                    let loaded: SharedText? = await withCheckedContinuation { continuation in
                        provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { value, _ in
                            continuation.resume(returning: value.flatMap(SharedText.init(item:)))
                        }
                    }
                    if let loaded {
                        parts.append(loaded.text)
                        foundInItem = true
                        break
                    }
                }
            }
            if !foundInItem, let content = item.attributedContentText.flatMap({ SharedText(text: $0.string) }) {
                parts.append(content.text)
            }
        }
        guard !parts.isEmpty else { return nil }
        return SharedText(text: parts.joined(separator: "\n\n"))
    }
}

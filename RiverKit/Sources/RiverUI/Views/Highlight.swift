import RiverDesign
import SwiftUI

@MainActor
public enum Highlight {
    public static func text(_ text: String, query: String) -> AttributedString {
        var shown = AttributedString(text)
        shown.foregroundColor = Palette.gray
        for word in query.split(whereSeparator: \.isWhitespace) where word.count > 1 {
            var from = shown.startIndex
            while from < shown.endIndex, let found = shown[from...].range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) {
                shown[found].foregroundColor = Palette.ink
                from = found.upperBound
            }
        }
        return shown
    }
}

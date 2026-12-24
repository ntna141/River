#if os(macOS)
import Foundation
import RiverLibrary

struct ReadableText {
    private struct Cut {
        let raw: Range<Int>
        let shown: Range<Int>
    }

    static let chartMark = "[chart"

    let text: String
    private let cuts: [Cut]

    var isShortened: Bool { !cuts.isEmpty }

    init(_ raw: String) {
        let hidden = (Self.charts(in: raw) + Self.encoded(in: raw)).sorted { $0.range.lowerBound < $1.range.lowerBound }
        var text = ""
        var length = 0
        var place = raw.startIndex
        var offset = 0
        var cuts: [Cut] = []
        for (range, replacement) in hidden where range.lowerBound >= place {
            let kept = raw[place..<range.lowerBound]
            length += kept.utf16.count
            offset += kept.utf16.count
            let size = raw[range].utf16.count
            cuts.append(Cut(raw: offset..<offset + size, shown: length..<length + replacement.utf16.count))
            text += kept + replacement
            length += replacement.utf16.count
            offset += size
            place = range.upperBound
        }
        self.text = text + raw[place...]
        self.cuts = cuts
    }

    init(unchanged raw: String) {
        text = raw
        cuts = []
    }

    func offset(ofRaw raw: Int) -> Int {
        guard let cut = cuts.last(where: { $0.raw.lowerBound <= raw }) else { return raw }
        return raw < cut.raw.upperBound ? cut.shown.lowerBound : cut.shown.upperBound + raw - cut.raw.upperBound
    }

    private static func charts(in raw: String) -> [(range: Range<String.Index>, replacement: String)] {
        Readable.drawings(in: raw).map { range in
            let words = CLIOutput.line(Readable.words(of: raw[range]))
            return (range, words.isEmpty ? "\(chartMark)]" : "\(chartMark): \(words)]")
        }
    }

    private static func encoded(in raw: String) -> [(range: Range<String.Index>, replacement: String)] {
        guard raw.contains(";base64,") else { return [] }
        return raw.matches(of: #/;base64,([A-Za-z0-9+\/=]{100,})/#).map { ($0.1.startIndex..<$0.1.endIndex, "…") }
    }
}
#endif

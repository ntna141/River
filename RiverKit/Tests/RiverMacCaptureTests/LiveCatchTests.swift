#if os(macOS)
import AppKit
import Foundation
import Gemmbeddings
import RiverLibrary
import RiverMacCapture
import Testing

private let liveModel = ProcessInfo.processInfo.environment["RIVER_LIVE_CATCH"] == nil
    ? nil : ProcessInfo.processInfo.environment["RIVER_MODEL_DIR"].map { URL(fileURLWithPath: $0) }

@Suite(
    .enabled(
        if: liveModel != nil,
        "set RIVER_LIVE_CATCH=1 and RIVER_MODEL_DIR; needs Chrome running, and Accessibility and Screen Recording for whatever runs the tests"
    ),
    .serialized, .timeLimit(.minutes(5))
)
@MainActor
struct LiveCatchTests {
    private func caught(_ address: String) async throws -> (read: String, note: String, pageText: String) {
        let chrome = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first)
        try script("""
            tell application "Google Chrome"
                set w to make new window
                set URL of active tab of w to "\(address)"
                repeat 60 times
                    delay 0.5
                    if not (loading of active tab of w) then exit repeat
                end repeat
                delay 2
            end tell
            """)
        defer { try? script(#"tell application "Google Chrome" to close front window"#) }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-live-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory: directory.appendingPathComponent("library"))
        let embedder = TextEmbedder.gemma(try await Embedder.load(from: try #require(liveModel)))
        await library.startEmbedding(with: embedder, quiet: .seconds(3600))
        let kept = directory.appendingPathComponent("caught")

        let target = try #require(WindowCapture.target(of: chrome))
        let catcher = WindowCatcher(library: library, pages: CaughtPages(directory: kept, library: library))
        guard case .caught(let id) = try await catcher.catchWindow(target) else {
            throw Missed()
        }
        let item = try await library.item(id)
        #expect(item.origin == (try #require(URL(string: address)?.host())))
        let page = try JSONDecoder().decode(Kept.self, from: Data(contentsOf: kept.appendingPathComponent(id.rawValue + ".json"))).page
        let file = try #require(try await library.files(of: id).first)
        return (PageText.text(from: page.root), item.text, try await library.text(of: file.id)[0] ?? "")
    }

    private struct Kept: Decodable {
        let page: CaughtPage
    }

    private struct Missed: Error {}

    private func script(_ source: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        try process.run()
        process.waitUntilExit()
    }

    private func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.allSatisfy(\.isNumber) }
    }

    private func holds(_ text: String, _ phrase: [String]) -> Bool {
        words(text).joined(separator: " ").contains(phrase.joined(separator: " "))
    }

    private func served(_ address: String, each pattern: String) async throws -> [String] {
        let html = String(decoding: try await URLSession.shared.data(from: try #require(URL(string: address))).0, as: UTF8.self)
        return try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
            .matches(in: html, range: NSRange(html.startIndex..., in: html))
            .map { String(html[Range($0.range(at: 1), in: html)!]) }
            .map { $0.replacingOccurrences(of: "<sup.*?</sup>", with: " ", options: .regularExpression) }
            .map { $0.replacingOccurrences(of: "<[^>]+>|&[#a-z0-9]+;", with: " ", options: .regularExpression) }
    }

    @Test func aListIsReadWholeAndSavedWithItsPictureAsWhatWasOnScreen() async throws {
        let address = "https://news.ycombinator.com/"
        let titles = try await served(address, each: #"<span class="titleline"><a[^>]*>(.*?)</a>"#).map(words)
        try #require(titles.count == 30)
        let (read, note, pageText) = try await caught(address)
        #expect(titles.filter { holds(read, $0) }.count >= 27)
        #expect(titles.suffix(5).filter { holds(read, $0) }.count >= 4)
        let all = words(read).joined(separator: " ")
        let times = titles.prefix(4).map { all.components(separatedBy: $0.joined(separator: " ")).count - 1 }
        #expect(times == [1, 1, 1, 1], "read \(read.count) characters, saved \(pageText.count)")
        #expect(note.isEmpty)
        #expect(titles.prefix(5).filter { holds(pageText, $0) }.count >= 4)
        #expect(titles.suffix(5).filter { holds(pageText, $0) }.count <= 1)
    }

    @Test func aLongArticleBecomesANoteFromItsFirstParagraphToItsLast() async throws {
        let address = "https://en.wikipedia.org/wiki/Sourdough"
        let paragraphs = try await served(address, each: "<p[^>]*>(.*?)</p>").map(words).filter { $0.count >= 40 }
        try #require(paragraphs.count >= 10)
        let (read, note, pageText) = try await caught(address)
        let runs = paragraphs.map { Array($0[10..<18]) }
        let missed = runs.filter { !holds(read, $0) }.map { $0.joined(separator: " ") }
        #expect(missed.isEmpty, "\(missed.count) of \(runs.count) paragraphs were not read: \(missed)")
        let dropped = runs.filter { !holds(note, $0) }.map { $0.joined(separator: " ") }
        #expect(dropped.isEmpty, "\(dropped.count) of \(runs.count) paragraphs not in the note: \(dropped)")
        #expect(pageText.isEmpty)
    }
}
#endif

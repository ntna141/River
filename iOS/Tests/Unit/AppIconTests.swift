import RiverLibrary
import Testing
import UIKit
@testable import RiverGrid
@testable import RiverUI

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct AppIconTests {
    private let red = UIGraphicsImageRenderer(size: CGSize(width: 28, height: 28)).image {
        UIColor.red.setFill()
        $0.fill(CGRect(x: 0, y: 0, width: 28, height: 28))
    }

    @Test func aWaitingCardShowsTheIconWhenItArrives() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-icons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory: directory)
        let app = "test.\(UUID().uuidString)"
        try await library.add("caught", source: .app(name: "Maps", bundleID: app, window: nil, url: nil))
        let stage = try PhoneGridStage(pictures: CardPictures(
            fetchImage: { _, _ in nil }, cachedIcon: { AppIcons.cachedIcon(for: $0) },
            loadIcon: { await AppIcons.loadIcon(for: $0, from: library) }
        ))
        defer { stage.close() }
        for columns in [2, 1] {
            stage.content.columns = columns
            stage.content.entries = [GridCard(
                id: "card-\(columns)", title: "Title", excerpt: "Words", image: nil, isTall: false, tags: ["Maps", "alpha"], topics: ["alpha"],
                appID: app, hasLink: false, isSnippet: false, isPinned: false
            )]
            stage.show()
            if columns == 2 {
                try await Task.sleep(for: .milliseconds(200))
                #expect(!stage.showsRed(0))
                #expect(try await library.setAppIcon(#require(red.pngData()), for: app))
            }
            for _ in 0..<100 where !stage.showsRed(0) {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(stage.showsRed(0))
        }
        #expect(AppIcons.cachedIcon(for: app) != nil)
    }
}

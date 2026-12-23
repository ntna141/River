#if os(iOS)
import RiverGrid
import UIKit

@MainActor
enum PhoneGridLooks {
    static func draw(into folder: URL, in window: UIWindowScene) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cards = GridSample.cards(0..<40, pins: 3)
        let similar = GridSample.cards(0..<12, prefix: "similar")
        for isDark in [false, true] {
            let shade = isDark ? "dark" : "light"
            func page(_ name: String, columns: Int = 2, _ fill: (inout PhoneGridContent) -> Void) async throws {
                let scene = try PhoneGridScene(in: window, size: CGSize(width: 402, height: 1300), isDark: isDark)
                defer { scene.close() }
                scene.content.columns = columns
                fill(&scene.content)
                scene.show()
                try await Task.sleep(for: .milliseconds(200))
                scene.draw()
                try save(scene, to: folder.appendingPathComponent("\(name)-\(shade).png"))
            }
            try await page("grid") { $0.entries = cards }
            try await page("list", columns: 1) { $0.entries = cards }
            try await page("tagged", columns: 1) { content in
                content.entries = Array(cards.dropFirst(10))
                content.tag = "gamma"
            }
            try await page("selected") { content in
                content.entries = Array(cards.dropFirst(20))
                content.selected = ["card-21", "card-24", "card-26"]
            }
            try await page("search") { content in
                content.entries = cards
                content.similar = similar
                content.query = "river design"
            }
            try await page("search-list", columns: 1) { content in
                content.entries = cards
                content.similar = similar
                content.query = "river design"
            }
            try await page("no-matches") { content in
                content.similar = similar
                content.query = "nothing"
            }
        }
    }

    private static func save(_ scene: PhoneGridScene, to file: URL) throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let bounds = scene.window.bounds
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
            (scene.window.overrideUserInterfaceStyle == .dark ? UIColor.black : .white).setFill()
            context.fill(bounds)
            scene.controller.view.layer.render(in: context.cgContext)
        }
        guard let data = image.pngData() else {
            throw Wrong(reason: "the grid could not be saved")
        }
        try data.write(to: file)
    }
}
#endif

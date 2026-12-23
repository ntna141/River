#if os(macOS)
import AppKit
import RiverGrid

@MainActor
enum GridLooks {
    static func draw(into folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let cards = GridSample.cards(0..<60, pins: 3)
        let similar = GridSample.cards(0..<12, prefix: "similar")
        for isDark in [false, true] {
            let shade = isDark ? "dark" : "light"
            func page(
                _ name: String, _ presentation: GridPresentation = .grid, width: CGFloat = 1100, height: CGFloat = 1300, _ fill: (inout GridContent) -> Void
            ) async throws {
                let scene = GridScene(presentation, size: NSSize(width: width, height: height), isDark: isDark)
                defer { scene.window.close() }
                scene.content.userTags = GridSample.tags
                fill(&scene.content)
                scene.show()
                try await Task.sleep(for: .milliseconds(150))
                scene.draw()
                try save(scene.controller.view, to: folder.appendingPathComponent("\(name)-\(shade).png"))
            }
            try await page("library") { content in
                content.entries = cards
                content.showsCreate = true
            }
            try await page("compact", width: 560) { content in
                content.entries = cards
                content.tag = "gamma"
            }
            try await page("selected") { content in
                content.entries = Array(cards.dropFirst(20))
                content.selected = ["card-21", "card-24", "card-30"]
            }
            try await page("search") { content in
                content.entries = cards
                content.similar = similar
                content.query = "river design"
            }
            try await page("no-matches", height: 900) { content in
                content.similar = similar
                content.query = "nothing"
            }
            try await page("row", .row(GridPresentation.notchRow), width: 1100, height: 180) { content in
                content.entries = cards
            }
        }
    }

    private static func save(_ view: NSView, to file: URL) throws {
        let width = Int(view.bounds.width * 2)
        let height = Int(view.bounds.height * 2)
        guard let layer = view.layer, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw Wrong(reason: "the grid could not be drawn") }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 2, y: -2)
        layer.render(in: context)
        guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw Wrong(reason: "the grid could not be saved")
        }
        try data.write(to: file)
    }
}
#endif

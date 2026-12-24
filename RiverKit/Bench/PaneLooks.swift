#if os(macOS)
import AppKit
import RiverPanes

@MainActor
enum PaneLooks {
    static func draw(into folder: URL) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for isDark in [false, true] {
            func page(_ name: String, width: CGFloat = 1500, hasPage: Bool = false, _ change: (PaneScene) async throws -> Void) async throws {
                let scene = PaneScene(width: width, height: 300, isDark: isDark, hasPage: hasPage)
                defer { scene.window.close() }
                try await change(scene)
                try await scene.rest()
                try save(scene.view, to: folder.appendingPathComponent("\(name)-\(isDark ? "dark" : "light").png"))
            }
            try await page("one", width: 700) { _ in }
            try await page("two", width: 1000) { try await $0.open("a") }
            try await page("three") { try await $0.open("a", "b") }
            try await page("resized") { scene in
                try await scene.open("a")
                let divider = scene.edges[1] + 5
                scene.mouse(.leftMouseDown, divider, y: 100)
                scene.mouse(.leftMouseDragged, divider - 200, y: 100)
                scene.mouse(.leftMouseUp, divider - 200, y: 100)
            }
            try await page("moving-divider") { scene in
                try await scene.open("a")
                let divider = scene.edges[1] + 5
                scene.mouse(.leftMouseDown, divider, y: 100)
                scene.mouse(.leftMouseDragged, divider + 120, y: 100)
            }
            try await page("swiped", width: 700, hasPage: true) { scene in
                scene.swipe(.began, 10)
                scene.swipe(.changed, 130)
            }
            try await page("lifted") { scene in
                try await scene.open("a", "b")
                scene.mouse(.leftMouseDown, 250)
                scene.mouse(.leftMouseDragged, 400)
                scene.draw()
                scene.mouse(.leftMouseDragged, 620)
            }
            try await page("reordered") { scene in
                try await scene.open("a", "b")
                scene.mouse(.leftMouseDown, 250)
                scene.mouse(.leftMouseDragged, 1200)
                scene.draw()
                scene.mouse(.leftMouseUp, 1200)
            }
        }
    }
}
#endif

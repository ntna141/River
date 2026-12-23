#if os(macOS)
import AppKit
import RiverGrid
import RiverImages

@MainActor
enum GridBench {
    static func run() async throws -> [String: Double] {
        let warmUp = GridScene()
        warmUp.content.entries = GridSample.cards(0..<200)
        warmUp.show()
        for step in 0..<100 {
            warmUp.scroll(to: CGFloat(step) * 60)
        }
        warmUp.window.close()
        ImageCache.clear()

        let scene = GridScene()
        let all = GridSample.cards(0..<1500, pins: 3)
        scene.content.showsCreate = true
        scene.content.userTags = GridSample.tags
        scene.content.entries = all
        scene.show()
        try await Task.sleep(for: .milliseconds(200))

        var scores: [String: Double] = [:]
        let steps = try await scroll(scene)
        scores["scroll step us"] = median(steps)
        scores["slow scroll step us"] = steps.sorted()[steps.count * 95 / 100]
        guard let cards = scene.scroll.documentView as? NSCollectionView, cards.indexPathsForVisibleItems().count >= 12 else {
            throw Wrong(reason: "the grid is missing cards after scrolling")
        }

        scene.scroll(to: 0)
        try await Task.sleep(for: .milliseconds(100))
        scores["select us"] = repeated(60) { round in
            scene.content.selected = round.isMultiple(of: 2) ? ["card-4"] : []
            scene.show()
        }
        scores["unchanged update us"] = repeated(100) { _ in scene.show() }

        let more = all + GridSample.cards(1500..<1560)
        scores["append us"] = repeated(24, onlyEven: true) { round in
            scene.content.entries = round.isMultiple(of: 2) ? more : all
            scene.show()
        }

        let found = GridSample.cards(0..<60, prefix: "found")
        scene.content.showsCreate = false
        scene.content.similar = GridSample.cards(0..<40, prefix: "similar")
        scores["search us"] = repeated(40) { round in
            scene.content.query = round.isMultiple(of: 2) ? "river" : "design"
            scene.content.entries = round.isMultiple(of: 2) ? found : all
            scene.show()
        }

        scene.content.query = ""
        scene.content.similar = []
        scene.content.entries = all
        scene.show()
        try await Task.sleep(for: .milliseconds(100))
        scores["resize step us"] = repeated(80) { round in
            scene.window.setContentSize(NSSize(width: 1090 - (round % 40), height: 780))
            scene.draw()
        }
        scene.window.close()
        return scores
    }

    private static func scroll(_ scene: GridScene) async throws -> [Double] {
        var steps: [Double] = []
        var offset: CGFloat = 0
        for round in 0..<900 {
            offset += round < 600 ? 55 : -80
            let took = ContinuousClock().measure { scene.scroll(to: offset) }
            steps.append(took.microseconds)
            if round.isMultiple(of: 8) {
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        return steps
    }

    private static func repeated(_ count: Int, onlyEven: Bool = false, _ change: (Int) -> Void) -> Double {
        var samples: [Double] = []
        for round in 0..<count {
            let took = ContinuousClock().measure { change(round) }
            if !onlyEven || round.isMultiple(of: 2) {
                samples.append(took.microseconds)
            }
        }
        return median(samples)
    }
}
#endif

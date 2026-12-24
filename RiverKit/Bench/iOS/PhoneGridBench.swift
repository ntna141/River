#if os(iOS)
import RiverGrid
import RiverImages
import UIKit

@MainActor
enum PhoneGridBench {
    static func run(in window: UIWindowScene) async throws -> [String: Double] {
        let warmUp = try PhoneGridScene(in: window)
        for columns in [2, 1] {
            warmUp.content.columns = columns
            warmUp.content.entries = GridSample.cards(0..<200)
            warmUp.show()
            for step in 0..<100 {
                warmUp.scroll(to: CGFloat(step) * 60)
            }
        }
        warmUp.close()
        ImageCache.clear()
        PhoneGridController.releaseMemory()

        let scene = try PhoneGridScene(in: window)
        defer { scene.close() }
        let all = GridSample.cards(0..<1200, pins: 3)
        var scores: [String: Double] = [:]
        for (name, columns) in [("grid", 2), ("list", 1)] {
            scene.content.columns = columns
            scene.content.entries = all
            scene.content.contextKey = name
            scene.show()
            try await Task.sleep(for: .milliseconds(200))

            let steps = try await scroll(scene)
            scores["\(name) scroll step us"] = median(steps)
            scores["\(name) slow scroll step us"] = steps.sorted()[steps.count * 95 / 100]
            guard scene.grid.indexPathsForVisibleItems.count >= 4 else {
                throw Wrong(reason: "the \(name) is missing cards after scrolling")
            }

            scene.scroll(to: 0)
            try await Task.sleep(for: .milliseconds(100))
            scores["\(name) select us"] = repeated(60) { round in
                scene.content.selected = round.isMultiple(of: 2) ? ["card-1"] : []
                scene.show()
            }

            let more = all + GridSample.cards(1200..<1260)
            scores["\(name) append us"] = repeated(24, onlyEven: true) { round in
                scene.content.entries = round.isMultiple(of: 2) ? more : all
                scene.show()
            }

            let found = GridSample.cards(0..<60, prefix: "found")
            scene.content.similar = GridSample.cards(0..<40, prefix: "similar")
            scores["\(name) search us"] = repeated(30) { round in
                scene.content.query = round.isMultiple(of: 2) ? "river" : "design"
                scene.content.contextKey = scene.content.query
                scene.content.entries = round.isMultiple(of: 2) ? found : all
                scene.show()
            }
            scene.content.query = ""
            scene.content.similar = []
        }
        scene.content.entries = all
        scene.show()
        scores["unchanged update us"] = repeated(100) { _ in scene.show() }
        scores["switch columns us"] = repeated(30) { round in
            scene.content.columns = round.isMultiple(of: 2) ? 2 : 1
            scene.show()
        }
        return scores
    }

    private static func scroll(_ scene: PhoneGridScene) async throws -> [Double] {
        var steps: [Double] = []
        var offset: CGFloat = 0
        for round in 0..<900 {
            offset += round < 600 ? 45 : -70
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

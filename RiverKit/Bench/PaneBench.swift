#if os(macOS)
import AppKit
import RiverPanes

@MainActor
enum PaneBench {
    static func run() async throws -> [String: Double] {
        let scene = PaneScene()
        var scores: [String: Double] = [:]
        var opens: [Double] = []
        var closes: [Double] = []
        for _ in 0..<4 {
            opens.append(measure(warmUp: .milliseconds(40)) { scene.panes.place(SamplePage(id: SamplePage.ID(rawValue: "a"))); scene.draw() })
            try await scene.rest()
            closes.append(measure(warmUp: .milliseconds(40)) { scene.panes.closeSides(); scene.draw() })
            try await scene.rest()
        }
        scores["open us"] = median(Array(opens.dropFirst()))
        scores["close us"] = median(Array(closes.dropFirst()))

        try await scene.open("a", "b")
        let ids = scene.panes.ids
        scores["focus us"] = median((0..<60).map { round in
            measure { scene.panes.focus(ids[round % 3]); scene.draw() }
        })
        scores["resize step us"] = median((0..<80).map { round in
            measure { scene.window.setContentSize(NSSize(width: 1500 - (round % 40), height: 800)); scene.draw() }
        })
        scene.window.setContentSize(NSSize(width: 1500, height: 800))
        try await scene.rest()

        let divider = scene.edges[1] + 5
        scene.mouse(.leftMouseDown, divider, y: 300)
        scores["divider step us"] = try await median(steps(60) { round in
            scene.mouse(.leftMouseDragged, divider + CGFloat(round % 30), y: 300)
            scene.draw()
        })
        scene.mouse(.leftMouseUp, divider, y: 300)
        try await scene.rest()

        let before = scene.edges
        let grip = scene.edges[1] / 2
        scene.mouse(.leftMouseDown, grip)
        scene.mouse(.leftMouseDragged, grip + 6)
        scene.draw()
        let built = scene.pagesBuilt
        let drags = try await steps(240) { round in
            let place = CGFloat(round < 120 ? round : 240 - round)
            scene.mouse(.leftMouseDragged, grip + 10 + place * 8)
            scene.draw()
        }
        scores["drag step us"] = median(drags)
        scores["slow drag step us"] = drags.sorted()[drags.count * 95 / 100]
        scores["pages built per drag step"] = Double(scene.pagesBuilt - built) / Double(drags.count)
        scene.mouse(.leftMouseDragged, 700)
        scene.draw()
        guard scene.edges != before else { throw Wrong(reason: "the pane did not follow the mouse") }
        scene.mouse(.leftMouseUp, 700)
        scene.window.close()

        scores["swipe step us"] = try await swipe()
        return scores
    }

    private static func swipe() async throws -> Double {
        let scene = PaneScene(hasPage: true)
        defer { scene.window.close() }
        try await scene.rest()
        scene.swipe(.began, 10)
        let before = scene.edges
        let took = try await steps(200) { round in
            scene.swipe(.changed, round < 100 ? 3 : -3)
            scene.draw()
        }
        scene.swipe(.changed, 150)
        scene.draw()
        guard scene.edges != before else { throw Wrong(reason: "the page did not follow the swipe") }
        scene.swipe(.ended)
        return median(took)
    }

    private static func measure(warmUp: Duration = .milliseconds(2), _ change: () -> Void) -> Double {
        let clock = ContinuousClock()
        let start = clock.now + warmUp
        while clock.now < start {}
        return clock.measure(change).microseconds
    }

    private static func steps(_ count: Int, _ change: (Int) -> Void) async throws -> [Double] {
        var samples: [Double] = []
        for round in 0..<count {
            samples.append(measure { change(round) })
            if round.isMultiple(of: 8) {
                try await Task.sleep(for: .milliseconds(1))
            }
        }
        return samples
    }
}
#endif

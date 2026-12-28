import XCTest

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func int(below bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}

@MainActor
final class EditorFuzzUITests: XCTestCase {
    private func launch(mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--fuzz-editor", mode]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), "Editor WebView did not appear")
        let opening = NSPredicate(format: "label CONTAINS %@", mode == "short" ? "First line of text" : "Intro paragraph")
        XCTAssertTrue(app.webViews.staticTexts.matching(opening).firstMatch.waitForExistence(timeout: 60), "The note's text did not appear")
        Thread.sleep(forTimeInterval: 1.4)
        return app
    }

    private func tap(_ app: XCUIApplication, x: CGFloat, y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }

    private func waitForKeyboard(_ app: XCUIApplication, visible: Bool, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (app.keyboards.count > 0) == visible {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return (app.keyboards.count > 0) == visible
    }

    private func dismissViaButton(_ app: XCUIApplication) {
        let hide = app.buttons["Hide keyboard"]
        if hide.waitForExistence(timeout: 5) {
            hide.tap()
            XCTAssertTrue(waitForKeyboard(app, visible: false), "Hide keyboard button did not dismiss keyboard")
            Thread.sleep(forTimeInterval: 0.45)
        }
    }

    private func dismissViaDrag(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.80))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(waitForKeyboard(app, visible: false), "Interactive drag did not dismiss keyboard")
        Thread.sleep(forTimeInterval: 0.45)
    }

    func testEditorKeyboardTapAndSmoothnessFuzz() {
        let seed = ProcessInfo.processInfo.environment["FUZZ_SEED"].flatMap(UInt64.init) ?? 42
        let steps = ProcessInfo.processInfo.environment["FUZZ_STEPS"].flatMap(Int.init) ?? 12
        var rng = SplitMix64(seed: seed)

        do {
            let shortApp = launch(mode: "short")
            tap(shortApp, x: 0.50, y: 0.72)
            XCTAssertTrue(waitForKeyboard(shortApp, visible: true), "Short note empty-area tap missed keyboard")
            XCTAssertTrue(shortApp.buttons["Hide keyboard"].waitForExistence(timeout: 5))
            dismissViaButton(shortApp)

            tap(shortApp, x: 0.50, y: 0.22)
            XCTAssertTrue(waitForKeyboard(shortApp, visible: true), "Short note title tap missed keyboard")
            dismissViaButton(shortApp)
            shortApp.terminate()
        }

        let app = launch(mode: "long")

        tap(app, x: 0.50, y: 0.80)
        XCTAssertTrue(waitForKeyboard(app, visible: true), "Initial quote tap at y=0.80 missed keyboard")
        XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.4)

        dismissViaDrag(app)
        tap(app, x: 0.03, y: 0.65)
        XCTAssertTrue(waitForKeyboard(app, visible: true), "Left margin tap after drag-dismiss missed keyboard")
        Thread.sleep(forTimeInterval: 0.4)
        dismissViaButton(app)

        tap(app, x: 0.97, y: 0.65)
        XCTAssertTrue(waitForKeyboard(app, visible: true), "Right margin tap missed keyboard")
        Thread.sleep(forTimeInterval: 0.4)
        dismissViaButton(app)

        tap(app, x: 0.50, y: 0.86)
        XCTAssertTrue(waitForKeyboard(app, visible: true), "Just-above-toolbar tap missed keyboard")
        Thread.sleep(forTimeInterval: 0.4)
        dismissViaButton(app)

        let upStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.76))
        let upEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14))
        for _ in 0..<4 {
            upStart.press(forDuration: 0.05, thenDragTo: upEnd)
            Thread.sleep(forTimeInterval: 0.15)
        }
        Thread.sleep(forTimeInterval: 0.55)
        tap(app, x: 0.50, y: 0.82)
        XCTAssertTrue(waitForKeyboard(app, visible: true), "Scrolled-bottom tap missed keyboard")
        Thread.sleep(forTimeInterval: 0.45)
        dismissViaButton(app)

        for step in 0..<steps {
            let roll = rng.unit()
            if roll < 0.25 {
                let s = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: rng.unit() < 0.5 ? 0.72 : 0.30))
                let e = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: rng.unit() < 0.5 ? 0.24 : 0.74))
                s.press(forDuration: 0.05, thenDragTo: e)
                Thread.sleep(forTimeInterval: 0.45)
            }
            let xOptions: [CGFloat] = [0.03, 0.12, 0.50, 0.82, 0.97]
            let x = xOptions[rng.int(below: xOptions.count)]
            let y = CGFloat(0.28 + rng.unit() * 0.56)
            tap(app, x: x, y: y)
            XCTAssertTrue(
                waitForKeyboard(app, visible: true),
                "seed=\(seed) step=\(step) missed keyboard at x=\(x) y=\(y)"
            )
            Thread.sleep(forTimeInterval: 0.42)
            if rng.unit() < 0.35 {
                dismissViaDrag(app)
            } else {
                dismissViaButton(app)
            }
        }

        let backButton = app.buttons["Library"]
        if backButton.waitForExistence(timeout: 1.0) {
            backButton.tap()
            Thread.sleep(forTimeInterval: 0.7)
            let secondNote = app.buttons["Second Pool Note"]
            if secondNote.waitForExistence(timeout: 2.0) {
                secondNote.tap()
                XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10))
                Thread.sleep(forTimeInterval: 1.0)
                tap(app, x: 0.50, y: 0.80)
                XCTAssertTrue(waitForKeyboard(app, visible: true), "Pooled second note tap missed keyboard")
                Thread.sleep(forTimeInterval: 0.45)
                dismissViaButton(app)
            }
        }

        app.terminate()
    }
}

import XCTest

@MainActor
final class DragSelectUITests: XCTestCase {
    private var app: XCUIApplication!
    private var cards: XCUIElementQuery { app.collectionViews.firstMatch.cells }

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sharingTipsSeen", "YES", "-libraryLayout", "2"]
        app.launch()
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func addNotes(_ count: Int) {
        for number in 1...count {
            app.buttons["Add"].tap()
            app.buttons["New note"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            app.typeText("Harbour \(number)\nquiet water")
            app.buttons["Hide keyboard"].tap()
            app.buttons["Library"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 5))
            Thread.sleep(forTimeInterval: 0.6)
        }
    }

    private func drag(from start: CGPoint, to end: CGPoint, hold: TimeInterval = 0.1) {
        let corner = app.coordinate(withNormalizedOffset: .zero)
        corner.withOffset(CGVector(dx: start.x, dy: start.y)).press(
            forDuration: 0.02, thenDragTo: corner.withOffset(CGVector(dx: end.x, dy: end.y)),
            withVelocity: 400, thenHoldForDuration: hold
        )
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func center(_ index: Int) -> CGPoint {
        let frame = cards.element(boundBy: index).frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func checkCount(_ count: Int) {
        XCTAssertTrue(app.staticTexts["\(count) selected"].waitForExistence(timeout: 3), "\(count) cards are not selected")
    }

    func testDraggingSidewaysSelectsARunOfCards() {
        addNotes(10)
        cards.element(boundBy: 0).press(forDuration: 1)
        app.buttons["Select"].tap()
        checkCount(1)
        Thread.sleep(forTimeInterval: 0.6)

        drag(from: center(0), to: center(1))
        checkCount(2)
        drag(from: center(2), to: center(3))
        checkCount(4)
        keep("four selected")
        drag(from: center(3), to: center(2))
        checkCount(2)

        let place = cards.element(boundBy: 0).frame
        drag(from: center(2), to: CGPoint(x: center(2).x, y: center(2).y - 120))
        checkCount(2)
        XCTAssertNotEqual(cards.element(boundBy: 0).frame, place, "Dragging up did not scroll")
        app.swipeDown()

        let window = app.frame
        drag(
            from: CGPoint(x: window.width * 0.25, y: window.height - 215), to: CGPoint(x: window.width * 0.8, y: window.height - 85),
            hold: 3
        )
        keep("scrolled to the end")
        let label = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' selected'")).firstMatch.label
        XCTAssertGreaterThanOrEqual(Int(label.prefix { $0.isNumber }) ?? 0, 8, label)
    }
}

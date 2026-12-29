import XCTest

@MainActor
final class ListSwipeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--fuzz-editor", "lists"]
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Pears"].firstMatch.waitForExistence(timeout: 60), "The note did not appear")
        try await Task.sleep(for: .seconds(1.2))
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func left(_ text: String) -> CGFloat {
        let found = app.webViews.staticTexts[text].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 3), "\(text) is not in the note")
        return found.frame.minX
    }

    private func swipe(_ text: String, by distance: CGFloat) {
        let start = app.webViews.staticTexts[text].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(
            forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 3)),
            withVelocity: 400, thenHoldForDuration: 0.05
        )
        Thread.sleep(forTimeInterval: 0.7)
    }

    func testSwipingAnItemChangesItsLevel() {
        let top = left("Pears")
        let nested = left("Conference")
        XCTAssertGreaterThan(nested, top + 10)

        swipe("Pears", by: 90)
        keep("indented")
        XCTAssertEqual(left("Pears"), nested, accuracy: 1)
        XCTAssertGreaterThan(left("Conference"), nested + 10)
        XCTAssertEqual(left("Apples"), top, accuracy: 1)
        XCTAssertEqual(app.keyboards.count, 0, "The swipe opened the keyboard")

        swipe("Pears", by: -90)
        keep("outdented")
        XCTAssertEqual(left("Pears"), top, accuracy: 1)
        XCTAssertEqual(left("Conference"), nested, accuracy: 1)

        swipe("Buy bread", by: 90)
        keep("checklist")
        XCTAssertEqual(left("Conference"), nested, accuracy: 1)
    }

    func testSwipingTheFirstItemStaysInTheNote() {
        let top = left("Apples")
        swipe("Apples", by: 160)
        keep("first item")
        XCTAssertEqual(left("Apples"), top, accuracy: 1)
        XCTAssertTrue(app.buttons["Library"].firstMatch.isHittable, "The note was closed")
    }

    func testSwipingWhileTyping() {
        let last = app.webViews.staticTexts["Conference"].firstMatch
        last.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 60, dy: 0)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 4))
        Thread.sleep(forTimeInterval: 0.6)
        let top = left("Pears")
        swipe("Conference", by: -90)
        XCTAssertEqual(left("Conference"), top, accuracy: 1)
        app.typeText(" ripe")
        XCTAssertTrue(app.webViews.staticTexts["Conference ripe"].firstMatch.waitForExistence(timeout: 3), "The caret moved")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        keep("typing")
    }
}

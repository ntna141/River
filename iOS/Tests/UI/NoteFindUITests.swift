import XCTest

@MainActor
final class NoteFindUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--fuzz-editor", "long"]
        app.launch()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 20), "Editor WebView did not appear")
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 10), "The toolbar did not appear")
        try await Task.sleep(for: .seconds(1.2))
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func startFinding(_ text: String) {
        app.buttons["Find in note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard is not up")
        app.textFields["Find in note"].typeText(text)
    }

    private func waitForCount(_ text: String) {
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 3), "\(text) is not shown")
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func checkIsVisible(_ line: String) {
        let found = app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", line)).firstMatch
        XCTAssertTrue(found.exists, "\(line) is not in the note")
        let bar = app.buttons["Next match"].frame
        XCTAssertGreaterThan(found.frame.minY, app.buttons["Find in note"].frame.maxY, "\(line) is above the page")
        XCTAssertLessThan(found.frame.minY, bar.minY, "\(line) is behind the find bar")
    }

    func testMatchesStayAboveTheKeyboard() {
        startFinding("section")
        waitForCount("1 of 5")
        keep("first match")
        for number in 2...5 {
            app.buttons["Next match"].tap()
            waitForCount("\(number) of 5")
            checkIsVisible("Section \(number)")
            XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard closed")
        }
        keep("last match")
        app.textFields["Find in note"].typeText("\n")
        waitForCount("1 of 5")
        checkIsVisible("Section 1")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The keyboard closed")
        app.buttons["Previous match"].tap()
        waitForCount("5 of 5")
        checkIsVisible("Section 5")
    }

    func testOptionsAndClosing() {
        startFinding("section")
        waitForCount("1 of 5")
        app.buttons["Find options"].tap()
        XCTAssertTrue(app.buttons["Match Case"].waitForExistence(timeout: 3))
        keep("options")
        app.buttons["Match Case"].tap()
        waitForCount("No matches")
        keep("no matches")
        app.buttons["Close Find"].tap()
        XCTAssertTrue(app.buttons["Bold"].waitForExistence(timeout: 3), "The formatting toolbar did not come back")
        XCTAssertFalse(app.textFields["Find in note"].exists)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "The keyboard stayed up")
        keep("closed")
    }

    func testShareOpensFromTheToolbar() {
        app.buttons["Options"].tap()
        XCTAssertTrue(app.buttons["Copy text"].waitForExistence(timeout: 3), "The share panel did not open")
        Thread.sleep(forTimeInterval: 0.5)
        keep("share panel")
        app.buttons["Copy text"].tap()
        XCTAssertTrue(app.staticTexts["Text copied"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Copy text"].exists)
        app.buttons["Options"].tap()
        app.buttons["Share…"].tap()
        let saving = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        XCTAssertTrue(saving.waitForExistence(timeout: 10), "The share sheet did not open")
        keep("share sheet")
    }

    func testFindingWhileEditing() {
        app.webViews.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Line 2'")).firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard is not up")
        startFinding("pool")
        waitForCount("No matches")
        keep("finding while editing")
    }
}

import XCTest

@MainActor
final class NoteTypingUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sharingTipsSeen", "YES"]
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

    private func startNote() {
        app.buttons["Add"].tap()
        app.buttons["New note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
    }

    private func checkIsWritten(_ text: String) {
        XCTAssertTrue(
            app.webViews.staticTexts[text].waitForExistence(timeout: 3),
            "\(text) is not in \(app.webViews.staticTexts.allElementsBoundByIndex.map(\.label))"
        )
    }

    private func leave() {
        app.buttons["Hide keyboard"].tap()
        app.buttons["Library"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.6)
    }

    func testTypingContinuesFromTheTitleIntoTheNote() {
        for round in 1...4 {
            startNote()
            app.typeText("Harbour log\nquiet water \(round)")
            checkIsWritten("Harbour log")
            checkIsWritten("quiet water \(round)")
            leave()
        }
    }

    func testANewNoteLooksTheSameWhenItIsOpenedAgain() {
        startNote()
        Thread.sleep(forTimeInterval: 0.8)
        keep("empty")
        app.typeText("Tide table\nFirst line\n- one\ntwo\n\n---\nLast line")
        checkIsWritten("Last line")
        app.buttons["Hide keyboard"].tap()
        Thread.sleep(forTimeInterval: 0.8)
        keep("new")
        app.buttons["Library"].firstMatch.tap()
        let card = app.cells.firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        card.tap()
        checkIsWritten("Last line")
        Thread.sleep(forTimeInterval: 0.8)
        keep("opened again")
        XCTAssertEqual(app.webViews.textViews.firstMatch.value as? String, "Tide table")
    }

    private func written() -> [String] {
        Thread.sleep(forTimeInterval: 0.5)
        return app.webViews.staticTexts.allElementsBoundByIndex.map(\.label)
    }

    private func tapDelete() {
        app.keyboards.firstMatch.keys["delete"].tap()
    }

    func testDeletingAnEmptyLineKeepsTheLetterBeforeIt() {
        startNote()
        app.typeText("Tide table\nwater\n")
        tapDelete()
        app.typeText("s")
        XCTAssertEqual(written(), ["Tide table", "waters"])
        app.typeText("\n\n")
        tapDelete()
        tapDelete()
        app.typeText("!")
        XCTAssertEqual(written(), ["Tide table", "waters!"])
        tapDelete()
        XCTAssertEqual(written(), ["Tide table", "waters"])
    }

    func testDeletingTheFirstLineGoesBackToTheTitle() {
        startNote()
        app.typeText("Tide\n")
        tapDelete()
        app.typeText("s")
        XCTAssertEqual(written(), ["Tides"])
    }

    private func tapSymbols(_ symbols: String) {
        let keyboard = app.keyboards.firstMatch
        if !keyboard.keys["-"].exists {
            keyboard.keys["more"].tap()
        }
        for symbol in symbols {
            keyboard.keys[String(symbol)].tap()
        }
    }

    func testDashesAndQuotesStayPlainWhereTheyMatter() {
        startNote()
        app.typeText("Tide\nsay ")
        tapSymbols("\"1\"--2")
        XCTAssertEqual(written(), ["Tide", "say “1”—2"])
        app.typeText("\n\n")
        tapSymbols("---")
        app.typeText("\n")
        XCTAssertEqual(written(), ["Tide", "say “1”—2"])
        keep("divider")
        app.typeText("```\n")
        tapSymbols("\"1\"---2")
        XCTAssertEqual(written().last, "\"1\"---2")
        keep("code")
    }
}

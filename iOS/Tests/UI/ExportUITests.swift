import XCTest

@MainActor
final class ExportUITests: XCTestCase {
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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func writeNote() {
        app.buttons["Add"].tap()
        app.buttons["New note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Harbour log\nQuiet water")
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(app.buttons["Options"].waitForExistence(timeout: 3))
    }

    private func export(_ row: String) {
        writeNote()
        app.buttons["Options"].tap()
        XCTAssertTrue(app.buttons[row].waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
        keep("panel")
        app.buttons[row].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "The share sheet did not open")
        Thread.sleep(forTimeInterval: 1.5)
        keep("sheet")
    }

    func testANoteIsExportedAsAPDF() {
        export("Export PDF…")
    }

    func testANoteIsExportedAsMarkdown() {
        export("Export Markdown…")
    }

    func testANoteIsDeletedFromItsOptions() {
        writeNote()
        app.buttons["Options"].tap()
        XCTAssertTrue(app.buttons["Delete note…"].waitForExistence(timeout: 3), "There is no delete option")
        Thread.sleep(forTimeInterval: 0.6)
        keep("options")
        app.buttons["Delete note…"].tap()
        XCTAssertTrue(app.staticTexts["Delete note?"].waitForExistence(timeout: 3), "The question did not open")
        Thread.sleep(forTimeInterval: 0.6)
        keep("question")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Delete note?"].waitForNonExistence(timeout: 3), "The question stayed open")
        app.buttons["Options"].tap()
        app.buttons["Delete note…"].tap()
        app.buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Deleted"].waitForExistence(timeout: 5), "The note was not deleted")
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 3), "The library did not come back")
        keep("deleted")
    }
}

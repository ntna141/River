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

    private func export(_ row: String) {
        app.buttons["Add"].tap()
        app.buttons["New note"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.typeText("Harbour log\nQuiet water")
        app.buttons["Hide keyboard"].tap()
        XCTAssertTrue(app.buttons["Share"].waitForExistence(timeout: 3))
        app.buttons["Share"].tap()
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
}

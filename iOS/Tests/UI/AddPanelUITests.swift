import XCTest

@MainActor
final class AddPanelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-sharingTipsSeen", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
    }

    func testThePanelOpensAboveABarThatStaysInPlace() {
        let add = app.buttons["Add"]
        let resting = add.frame
        for _ in 0..<2 {
            add.tap()
            let row = app.buttons["New link"]
            XCTAssertTrue(row.waitForExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertTrue(row.isHittable)
            XCTAssertLessThan(app.buttons["New note"].frame.maxY, resting.minY)
            XCTAssertEqual(add.frame.midY, resting.midY, accuracy: 1)
            add.tap()
            XCTAssertTrue(row.waitForNonExistence(timeout: 3))
            Thread.sleep(forTimeInterval: 0.6)
            XCTAssertEqual(add.frame.midY, resting.midY, accuracy: 1)
        }
    }

    func testPhotosAreImportedFromThePanel() {
        app.buttons["Add"].tap()
        let photos = app.buttons["Import photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertEqual(photos.frame.minY, app.buttons["Import file"].frame.maxY, accuracy: 1)
        photos.tap()
        XCTAssertTrue(photos.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 10))
    }

    func testTheLinkFieldStaysAboveTheKeyboard() {
        app.buttons["Add"].tap()
        app.buttons["New link"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.8)
        let field = app.textFields["Link"]
        let save = app.buttons["Save link"]
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThan(field.frame.maxY, save.frame.minY)
        XCTAssertLessThan(save.frame.maxY, app.keyboards.firstMatch.frame.minY)
        XCTAssertFalse(save.isEnabled)
        keep("empty")
        field.typeText("harbour")
        XCTAssertFalse(save.isEnabled)
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts["That isn't a web address."].waitForExistence(timeout: 3))
        keep("rejected")
        field.typeText(".example.org/log")
        XCTAssertTrue(save.isEnabled)
        XCTAssertFalse(app.staticTexts["That isn't a web address."].exists)
        keep("typed")
        app.buttons["Close"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }

    func testACopiedLinkIsPasted() {
        UIPasteboard.general.string = "example.org/harbour"
        app.buttons["Add"].tap()
        app.buttons["New link"].tap()
        let paste = app.buttons["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.8)
        paste.tap()
        XCTAssertTrue(paste.waitForNonExistence(timeout: 3))
        XCTAssertEqual(app.textFields["Link"].value as? String, "https://example.org/harbour")
        XCTAssertTrue(app.buttons["Save link"].isEnabled)
        keep("pasted")
    }

    private func keep(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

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

    func testTheLinkFieldStaysAboveTheKeyboard() {
        let add = app.buttons["Add"]
        add.tap()
        app.buttons["New link"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        Thread.sleep(forTimeInterval: 0.8)
        let field = app.textFields["Link"]
        XCTAssertTrue(field.isHittable)
        XCTAssertLessThan(field.frame.maxY, add.frame.minY)
        XCTAssertLessThan(add.frame.maxY, app.keyboards.firstMatch.frame.minY)
    }
}

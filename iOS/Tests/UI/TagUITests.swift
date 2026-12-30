import XCTest

@MainActor
final class TagUITests: XCTestCase {
    func testTappingATagAgainShowsTheWholeLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-sharingTipsSeen", "YES"]
        app.launch()
        let newTag = app.buttons["New tag"]
        XCTAssertTrue(newTag.waitForExistence(timeout: 10))
        newTag.tap()
        let name = "harbour\(Int.random(in: 1000...9999))"
        let field = app.textFields["New tag"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText("\(name)\n")
        let rename = app.buttons["Rename"]
        XCTAssertTrue(rename.waitForExistence(timeout: 3))
        for _ in 0..<2 {
            app.buttons["#\(name)"].tap()
            XCTAssertTrue(rename.waitForNonExistence(timeout: 3))
            app.buttons["#\(name)"].tap()
            XCTAssertTrue(rename.waitForExistence(timeout: 3))
        }
    }
}

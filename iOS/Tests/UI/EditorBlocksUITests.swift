import XCTest

@MainActor
final class EditorBlocksUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["--fuzz-editor", "blocks"]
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

    private func written() -> String {
        app.webViews.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: "\n")
    }

    private func waitForText(_ text: String, isShown: Bool = true) {
        let deadline = Date().addingTimeInterval(4)
        while written().contains(text) != isShown, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        XCTAssertEqual(written().contains(text), isShown, "\(text) in \(written())")
    }

    private func waitForKeyboard() {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "The keyboard is not up")
    }

    private func startEditing() {
        app.webViews.staticTexts["Last line of text."].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 60, dy: 0)).tap()
        waitForKeyboard()
        XCTAssertTrue(app.buttons["Hide keyboard"].waitForExistence(timeout: 2))
        Thread.sleep(forTimeInterval: 0.6)
    }

    private func choose(_ title: String) {
        app.buttons["Add"].tap()
        let row = app.buttons[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "\(title) is not in the menu")
        XCTAssertTrue(row.isHittable, "\(title) cannot be tapped")
        keep("menu for \(title)")
        row.tap()
        Thread.sleep(forTimeInterval: 0.7)
    }

    private func chooseForTable(_ title: String) {
        app.buttons["More table options"].tap()
        let row = app.buttons[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 3), "\(title) is not in the menu")
        XCTAssertTrue(row.isHittable, "\(title) cannot be tapped")
        Thread.sleep(forTimeInterval: 0.4)
        keep("menu for \(title)")
        row.tap()
        Thread.sleep(forTimeInterval: 0.7)
    }

    private func frame(of text: String) -> CGRect {
        let found = app.webViews.staticTexts[text].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 3), "\(text) is not in the note: \(written())")
        return found.frame
    }

    func testTypingInTableCells() {
        startEditing()
        choose("Table")
        app.typeText("Item")
        app.typeText("\n")
        app.typeText("Milk")
        app.typeText("\n")
        app.typeText("Bread")
        Thread.sleep(forTimeInterval: 0.5)
        keep("typed rows")
        let item = frame(of: "Item")
        let milk = frame(of: "Milk")
        let bread = frame(of: "Bread")
        XCTAssertEqual(milk.minX, item.minX, accuracy: 1)
        XCTAssertGreaterThan(milk.minY, item.minY)
        XCTAssertGreaterThan(bread.minY, milk.minY)

        app.webViews.staticTexts["Column 2"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 8, dy: 0)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("x")
        waitForText("Column 2x")
        waitForKeyboard()

        chooseForTable("Align right")
        keep("aligned right")
        XCTAssertTrue(app.buttons["Add row"].exists, "The table tools went away")
        chooseForTable("Delete column")
        waitForText("Column 2x", isShown: false)
        waitForText("Milk")

        app.webViews.staticTexts["Bread"].firstMatch
            .coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 8, dy: 0)).tap()
        Thread.sleep(forTimeInterval: 0.6)
        app.typeText("\n")
        app.typeText("\n")
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 3), "Return on an empty row did not leave the table")
        app.typeText("After")
        Thread.sleep(forTimeInterval: 0.5)
        keep("left the table")
        XCTAssertGreaterThan(frame(of: "After").minY, frame(of: "Bread").maxY)
        expectAboveToolbar("After")
    }

    private func expectAboveToolbar(_ text: String) {
        XCTAssertLessThanOrEqual(frame(of: text).maxY, app.buttons["Hide keyboard"].firstMatch.frame.minY, "\(text) is under the toolbar")
    }

    func testTypedLinesStayAboveTheToolbar() {
        startEditing()
        for number in 1...8 {
            app.typeText("\n")
            app.typeText("Line \(number)")
            Thread.sleep(forTimeInterval: 0.4)
            expectAboveToolbar("Line \(number)")
        }
        keep("many lines")
        choose("Table")
        for number in 1...5 {
            app.typeText("\n")
            Thread.sleep(forTimeInterval: 0.8)
            keep("blank row \(number)")
            app.typeText("Row \(number)")
            Thread.sleep(forTimeInterval: 0.4)
            expectAboveToolbar("Row \(number)")
        }
    }

    func testHeadingMarkersAreNotCutOff() {
        keep("resting")
        for heading in ["Second heading", "Third heading"] {
            app.webViews.staticTexts[heading].firstMatch.tap()
            waitForKeyboard()
            Thread.sleep(forTimeInterval: 0.8)
            keep("editing \(heading)")
        }
    }

    func testTheMenuInsertsATableAndTheBarFollows() {
        startEditing()
        choose("Table")
        waitForKeyboard()
        XCTAssertTrue(app.buttons["Add row"].waitForExistence(timeout: 3), "The table tools did not appear")
        XCTAssertTrue(app.buttons["Hide keyboard"].isHittable)
        app.typeText("Place")
        waitForText("Place")
        keep("table")
        app.buttons["Add row"].tap()
        app.buttons["Add column"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        keep("bigger table")
        chooseForTable("Delete table")
        XCTAssertTrue(app.buttons["Add"].waitForExistence(timeout: 3), "The usual tools did not come back")
        waitForText("Place", isShown: false)
        waitForKeyboard()
    }

    func testALineTurnsIntoAChecklistAndBack() {
        startEditing()
        app.buttons["List"].tap()
        app.buttons["Checklist"].tap()
        Thread.sleep(forTimeInterval: 0.5)
        let box = app.webViews.switches.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 3), "The line has no checkbox")
        waitForText("- ", isShown: false)
        keep("checklist")
        box.tap()
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(box.value as? String, "1", "Tapping the box did not tick it")
        app.buttons["Checklist"].tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 3), "The checkbox did not go away")
        choose("Numbered")
        waitForText("1.")
        waitForKeyboard()
    }

    func testTheSlashMenu() {
        startEditing()
        app.typeText("\n/")
        let table = app.webViews.otherElements["Table | |"].firstMatch
        XCTAssertTrue(table.waitForExistence(timeout: 3), "The slash menu did not appear")
        Thread.sleep(forTimeInterval: 0.4)
        keep("slash")
        expectMenuClearOfToolbar()
        app.typeText("ta")
        Thread.sleep(forTimeInterval: 0.4)
        keep("slash filtered")
        XCTAssertLessThan(app.webViews.otherElements["Completions"].firstMatch.frame.height, 100, "The menu kept its old height")
        expectMenuClearOfToolbar()
        table.tap()
        XCTAssertTrue(app.buttons["Add row"].waitForExistence(timeout: 3), "Choosing Table did not make one")
        waitForText("/ta", isShown: false)
        waitForKeyboard()
        keep("slash table")
    }

    private func expectMenuClearOfToolbar() {
        let menu = app.webViews.otherElements["Completions"].firstMatch.frame
        XCTAssertLessThanOrEqual(menu.maxY, app.buttons["Add"].firstMatch.frame.minY, "The menu is under the toolbar")
    }

    func testAddingBeforeEditingGoesToTheEnd() {
        choose("Table")
        XCTAssertTrue(app.buttons["Add row"].waitForExistence(timeout: 3), "The table tools did not appear")
        waitForKeyboard()
        Thread.sleep(forTimeInterval: 1)
        keep("added before editing")
        let last = app.webViews.staticTexts["Last line of text."].firstMatch
        let header = app.webViews.staticTexts["Column 1"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 3))
        XCTAssertGreaterThan(header.frame.minY, last.frame.minY)
    }

    func testChoosingAnImage() {
        startEditing()
        choose("Image")
        let photo = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info' OR label BEGINSWITH 'Photo'")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 15), "The photo picker did not open")
        Thread.sleep(forTimeInterval: 1)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.buttons["Done"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 2.5)
        keep("image")
        XCTAssertTrue(app.webViews.images.firstMatch.waitForExistence(timeout: 5), "The image is not in the note")
        waitForText("Last line of text.")
        XCTAssertLessThan(app.webViews.images.firstMatch.frame.maxY, app.buttons["Add"].firstMatch.frame.minY, "The caret is under the toolbar")
    }

    func testClosingThePhotoPickerLeavesTheNoteAlone() {
        startEditing()
        choose("Image")
        let cancel = app.buttons["Cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "The photo picker did not open")
        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 5))
        waitForText("![", isShown: false)
        Thread.sleep(forTimeInterval: 0.6)
        keep("after cancelling")
        choose("Image")
        XCTAssertTrue(cancel.waitForExistence(timeout: 15), "The photo picker did not open again")
    }
}

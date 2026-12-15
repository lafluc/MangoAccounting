//
//  InvoiceLineActionUITests.swift
//  MangoAccountingUITests
//
//  A line's actions (Move Up, Move Down, Duplicate Line, Remove) first
//  commit the field still being edited, so its text stays with its line.
//

import XCTest

final class InvoiceLineActionUITests: UITestCase {

    override var setUpLaunchArguments: [String] {
        super.setUpLaunchArguments + Self.invoiceSettingsArguments
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("New Invoice")
    }

    /// The description fields of the lines, top to bottom.
    private var descriptions: XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu OR elementType == %lu) AND label == %@",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue, "Description"
        ))
    }

    private func chooseFromLineMenu(_ item: String, line: Int) {
        // A menu button carries its name as title, and may repeat it as label.
        let menus = app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu OR elementType == %lu) AND (label == %@ OR title == %@)",
            XCUIElement.ElementType.menuButton.rawValue, XCUIElement.ElementType.popUpButton.rawValue,
            "Move or duplicate this line", "Move or duplicate this line"
        ))
        let menu = menus.element(boundBy: line)
        XCTAssertTrue(menu.waitForExistence(timeout: 5), "the menu of line \(line + 1) is missing")
        reveal(menu)
        menu.click()
        let choice = app.menuItems[item].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "'\(item)' is missing from the line's menu")
        choice.click()
    }

    func testDuplicatingALineCopiesTheTextBeingTyped() throws {
        XCTAssertTrue(descriptions.firstMatch.waitForExistence(timeout: 10), "the invoice form did not appear")
        // Typed without leaving the field: the edit is still pending.
        type("Beratung", into: descriptions.element(boundBy: 0))
        chooseFromLineMenu("Duplicate Line", line: 0)

        XCTAssertEqual(waitForCount(descriptions, toBe: 2), 2, "Duplicate Line did not add a line")
        XCTAssertEqual(descriptions.element(boundBy: 0).value as? String, "Beratung")
        XCTAssertEqual(descriptions.element(boundBy: 1).value as? String, "Beratung",
                       "the duplicate copied the line as it was before the edit")
    }

    func testMovingALineTakesTheTextBeingTypedAlong() throws {
        XCTAssertTrue(descriptions.firstMatch.waitForExistence(timeout: 10), "the invoice form did not appear")
        type("Erste", into: descriptions.element(boundBy: 0))
        app.typeKey(.tab, modifierFlags: [])
        app.buttons["Add Item"].firstMatch.click()
        XCTAssertEqual(waitForCount(descriptions, toBe: 2), 2, "Add Item did not add a line")

        type("Zweite", into: descriptions.element(boundBy: 1))
        chooseFromLineMenu("Move Up", line: 1)
        XCTAssertEqual(descriptions.element(boundBy: 0).value as? String, "Zweite",
                       "the text being typed did not move with its line")
        XCTAssertEqual(descriptions.element(boundBy: 1).value as? String, "Erste")
    }

    func testRemovingALineKeepsTheTextBeingTypedInAnother() throws {
        XCTAssertTrue(descriptions.firstMatch.waitForExistence(timeout: 10), "the invoice form did not appear")
        type("Bleibt", into: descriptions.element(boundBy: 0))
        app.typeKey(.tab, modifierFlags: [])
        app.buttons["Add Item"].firstMatch.click()
        XCTAssertEqual(waitForCount(descriptions, toBe: 2), 2, "Add Item did not add a line")

        // The second line is being edited while the first is removed.
        type("Neu", into: descriptions.element(boundBy: 1))
        app.buttons.matching(identifier: "Remove this line").element(boundBy: 0).click()
        XCTAssertEqual(waitForCount(descriptions, toBe: 1), 1, "the line was not removed")
        XCTAssertEqual(descriptions.element(boundBy: 0).value as? String, "Neu",
                       "the text being typed went into another line")
    }
}

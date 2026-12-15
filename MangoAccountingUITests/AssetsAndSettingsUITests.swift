//
//  AssetsAndSettingsUITests.swift
//

import XCTest

final class AssetsUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Assets")
    }

    func testSeededAssetIsListedAndAddIsUsable() throws {
        // Like transaction rows, an asset row is a button carrying the whole row
        // as one combined label.
        XCTAssertTrue(
            rowButton(containing: UITestCase.seededAssetName).waitForExistence(timeout: 10),
            "the seeded asset is not listed"
        )
        assertUsable(app.buttons["Add"].firstMatch, "the Add asset button")
        XCTAssertTrue(showsText("In use", timeout: 5), "the list has no In use section")
        attachScreenshot("assets-list")
    }

    func testMarkAsDisposedOpensTheDisposalSection() throws {
        let row = rowButton(containing: UITestCase.seededAssetName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.rightClick()

        let mark = contextMenuItem("Mark as Disposed")
        XCTAssertTrue(mark.waitForExistence(timeout: 5), "no Mark as Disposed item in the asset context menu")
        mark.click()

        let sheet = sheet()
        // The row reads "Book value at disposal, CHF …": label and amount in one text.
        let bookValue = sheet.staticTexts.matching(NSPredicate(
            format: "value BEGINSWITH %@ OR label BEGINSWITH %@", "Book value at disposal", "Book value at disposal"
        )).firstMatch
        XCTAssertTrue(bookValue.waitForExistence(timeout: 5), "the editor did not open with a disposal")
        attachScreenshot("asset-disposal")
        dismissSheet()
    }

    /// Two `.sheet` modifiers were stacked here, so only one of Add and Edit
    /// could ever open.
    func testAddAssetSheetOpens() throws {
        app.buttons["Add"].firstMatch.click()
        let sheet = sheet()

        assertUsable(app.buttons["Cancel"].firstMatch, "Cancel in the add-asset sheet")
        assertUsable(app.buttons["Save Asset"].firstMatch, "Save Asset")
        XCTAssertTrue(sheet.textFields.count >= 2, "the asset form is missing fields")
        XCTAssertTrue(sheet.datePickers.count >= 1, "the purchase-date picker is missing")
        // A toggle in a grouped form carries no label; its title is a text beside it.
        XCTAssertTrue(sheet.checkBoxes["asset-linear-depreciation"].exists
                      || sheet.switches["asset-linear-depreciation"].exists,
                      "the linear-depreciation toggle is missing")
        attachScreenshot("add-asset-sheet")
        dismissSheet()
    }

    func testEditAssetSheetOpensPopulated() throws {
        let row = rowButton(containing: UITestCase.seededAssetName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()

        _ = sheet()
        assertUsable(app.buttons["Update Asset"].firstMatch, "Update Asset")
        let name = field(placeholder: "Asset name (e.g., RED Komodo)")
        XCTAssertEqual(name.value as? String, UITestCase.seededAssetName,
                       "the edit sheet did not load the asset")
        // Delete Asset ends the form, below the fold: scroll to it as a user would.
        let delete = app.buttons["Delete Asset"].firstMatch
        reveal(delete)
        assertUsable(delete, "Delete Asset inside the editor")
        attachScreenshot("edit-asset-sheet")
        dismissSheet()
    }

    /// Editing a 30% degressive asset and saving must leave it 30% degressive.
    /// Assigning the matched class used to fire the picker's onChange and rewrite
    /// the rate.
    func testEditingAnAssetDoesNotRewriteItsRate() throws {
        let row = rowButton(containing: UITestCase.seededAssetName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        _ = sheet()

        app.buttons["Update Asset"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 5))

        // The row's combined label carries "Declining 30 %". Opening and
        // saving used to rewrite that to 40 % linear.
        let unchanged = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS 'Declining 30'", UITestCase.seededAssetName
        )).firstMatch
        XCTAssertTrue(unchanged.waitForExistence(timeout: 5),
                      "the asset's rate or method changed after an untouched edit")
        attachScreenshot("asset-after-roundtrip")
    }

    /// A changed purchase price is saved when Update Asset is clicked straight
    /// away, without Return or Tab.
    func testAnEditedPurchasePriceIsSavedWithoutReturnOrTab() throws {
        let row = rowButton(containing: UITestCase.seededAssetName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.click()
        _ = sheet()

        let price = field(placeholder: "0.00")
        XCTAssertTrue(price.waitForExistence(timeout: 5), "the purchase price field is missing")
        price.doubleClick()
        price.typeKey("a", modifierFlags: .command)
        price.typeText("12000")
        // No Return and no Tab.
        app.buttons["Update Asset"].firstMatch.click()
        let saveAnyway = waitForConfirmation("Save Anyway", timeout: 2)
        if saveAnyway.exists { saveAnyway.click() }
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 5), "the sheet did not close after Update Asset")

        let updated = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", UITestCase.seededAssetName, "12\u{2019}000.00")
        ).firstMatch
        XCTAssertTrue(updated.waitForExistence(timeout: 5), "the asset list does not show the price typed before Update Asset")
        attachScreenshot("price-saved-without-return")
    }

    func testDeleteAssetAsksFirst() throws {
        let row = rowButton(containing: UITestCase.seededAssetName)
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.rightClick()

        let delete = contextMenuItem("Delete Asset")
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "no Delete item in the asset context menu")
        delete.click()

        let cancel = waitForConfirmation("Cancel")
        XCTAssertTrue(cancel.exists, "deleting an asset did not ask for confirmation")
        attachScreenshot("asset-delete-confirmation")
        cancel.click()

        XCTAssertTrue(rowButton(containing: UITestCase.seededAssetName).exists,
                      "cancelling still removed the asset")
    }
}

final class SettingsUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Settings")
    }

    func testBusinessDetailFieldsAreEditable() throws {
        // A field in a grouped form carries no label (its title is a text
        // beside it), so the fields are found by their identifiers.
        let name = app.textFields["settings-name"].firstMatch
        type("Test Issuer", into: name)
        XCTAssertEqual(name.value as? String, "Test Issuer", "the name field did not accept input")
        let fields = [
            "Street": "settings-address-street", "Postal code": "settings-address-postal-code",
            "Town": "settings-address-town", "UID": "settings-uid", "IBAN": "settings-iban",
        ]
        for (label, identifier) in fields.sorted(by: { $0.key < $1.key }) {
            XCTAssertTrue(app.textFields[identifier].firstMatch.exists,
                          "the '\(label)' field is missing from Settings")
        }
        attachScreenshot("settings")
    }

    func testLanguagePickerHasAllThreeLanguages() throws {
        for language in ["English", "German", "Oberfränkisch"] {
            XCTAssertTrue(
                app.radioButtons[language].firstMatch.waitForExistence(timeout: 5),
                "the \(language) option is missing from the language picker"
            )
        }
    }

    func testAppearancePickerSwitchesTheApp() throws {
        for option in ["System", "Light", "Dark"] {
            XCTAssertTrue(
                app.radioButtons[option].firstMatch.waitForExistence(timeout: 5),
                "the \(option) appearance option is missing"
            )
        }

        app.radioButtons["Light"].firstMatch.click()
        XCTAssertEqual(app.radioButtons["Light"].firstMatch.value as? Int, 1,
                       "selecting Light did not take effect")
        attachScreenshot("settings-light")

        app.radioButtons["Dark"].firstMatch.click()
        XCTAssertEqual(app.radioButtons["Dark"].firstMatch.value as? Int, 1,
                       "selecting Dark did not take effect")
        attachScreenshot("settings-dark")
    }

    /// The tab-order editor was gated to iOS even though macOS is the only
    /// platform that uses the custom tab bar.
    func testTabOrderEditorIsReachable() throws {
        let link = app.buttons["Customize Tab Order"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 5), "the tab-order link is missing on macOS")
        link.click()
        XCTAssertTrue(
            app.staticTexts["Customize Tab Order"].firstMatch.waitForExistence(timeout: 5)
            || app.outlines.firstMatch.waitForExistence(timeout: 5),
            "the tab-order editor did not open"
        )
        XCTAssertTrue(app.buttons["Reset to Default"].firstMatch.waitForExistence(timeout: 5),
                      "the tab-order editor has no reset button")
        XCTAssertTrue(app.buttons["Move Down"].firstMatch.exists, "the tab-order editor has no move buttons")
        attachScreenshot("tab-order")
    }
}

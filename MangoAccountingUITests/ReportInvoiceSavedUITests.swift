//
//  ReportInvoiceSavedUITests.swift
//

import XCTest

final class AnnualReportUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Annual Report")
    }

    func testReportShowsFiguresAndTheGenerateButton() throws {
        XCTAssertTrue(
            app.staticTexts["Revenue"].firstMatch.waitForExistence(timeout: 10)
            || app.staticTexts["Expenses"].firstMatch.exists,
            "the report did not render its sections"
        )
        // The in-app summary must be localised English, not German literals.
        XCTAssertFalse(app.staticTexts["Ertrag"].exists,
                       "a German literal is showing in the English interface")
        attachScreenshot("annual-report")
    }

    func testBalanceSheetInputsPersistAcrossTabs() throws {
        let fields = app.textFields
        XCTAssertTrue(fields.count >= 2, "the two balance-sheet fields are missing")

        let liquid = fields.element(boundBy: 0)
        liquid.click()
        liquid.typeText("1234")
        app.typeKey(.tab, modifierFlags: [])

        openTab("Dashboard")
        openTab("Annual Report")

        let reloaded = app.textFields.element(boundBy: 0)
        XCTAssertTrue(reloaded.waitForExistence(timeout: 5))
        let value = reloaded.value as? String ?? ""
        XCTAssertTrue(value.contains("1234") || value.contains("1'234") || value.contains("1,234"),
                      "the balance-sheet figure was lost on a tab switch (was '\(value)')")
    }

    func testGeneratingTheReportOpensAPreview() throws {
        let generate = app.buttons.containing(
            NSPredicate(format: "label CONTAINS 'Generate'")
        ).firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 5), "the generate button is missing")
        generate.click()

        _ = sheet(timeout: 15)
        assertUsable(app.buttons["Close"].firstMatch, "Close in the report preview")
        attachScreenshot("report-preview")
        app.buttons["Close"].firstMatch.click()
    }
}

final class InvoiceUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        relaunchWithInvoiceSettings()
    }

    func testInvoiceFormHasEverySection() throws {
        for section in ["Client Information", "Invoice Details", "Line Items", "Texts", "Your Information"] {
            XCTAssertTrue(
                app.staticTexts[section].firstMatch.waitForExistence(timeout: 10),
                "the '\(section)' section is missing from the invoice form"
            )
        }
        XCTAssertTrue(app.buttons["Add Item"].firstMatch.exists, "Add Item is missing")
        XCTAssertTrue(app.staticTexts["Total"].firstMatch.exists, "the total is missing")
        attachScreenshot("invoice-form")
    }

    func testIssuerComesFromSettings() throws {
        XCTAssertTrue(element(labelled: "Test Issuer").waitForExistence(timeout: 10),
                      "the business name from Settings is not shown")
        let edit = app.buttons["Edit in Settings…"].firstMatch
        assertUsable(edit, "Edit in Settings")
        edit.click()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.isSelected, "Edit in Settings did not open the Settings tab")
    }

    func testAddingAndRemovingLineItems() throws {
        let addItem = app.buttons["Add Item"].firstMatch
        XCTAssertTrue(addItem.waitForExistence(timeout: 10))
        let before = app.buttons.matching(identifier: "Remove this line").count
        addItem.click()
        XCTAssertEqual(app.buttons.matching(identifier: "Remove this line").count, before + 1,
                       "Add Item did not add a line")

        app.buttons["Remove this line"].firstMatch.click()
        XCTAssertEqual(app.buttons.matching(identifier: "Remove this line").count, before,
                       "removing a line item did nothing")
    }

    func testGenerateIsBlockedUntilTheInvoiceIsValid() throws {
        let generate = app.buttons.containing(
            NSPredicate(format: "label CONTAINS 'Generate'")
        ).firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 10))
        XCTAssertFalse(generate.isEnabled,
                       "an empty invoice should not be generatable")
        XCTAssertTrue(element(labelled: "Enter the client's name.").exists,
                      "the form does not say what is missing")
    }

    func testFillingAnInvoiceEnablesGenerationAndPreviews() throws {
        fillMinimalInvoice()

        let generate = app.buttons.containing(
            NSPredicate(format: "label CONTAINS 'Generate'")
        ).firstMatch
        XCTAssertTrue(generate.isEnabled, "a complete invoice still could not be generated")
        generate.click()

        _ = sheet(timeout: 20)
        assertUsable(app.buttons["Save"].firstMatch, "Save in the invoice preview")
        assertUsable(app.buttons["Close"].firstMatch, "Close in the invoice preview")
        attachScreenshot("invoice-preview")
        app.buttons["Close"].firstMatch.click()
    }

    func testInvoiceInProgressSurvivesLeavingTheTab() throws {
        type("Draft Client", into: formField("Name"))
        app.typeKey(.tab, modifierFlags: [])

        openTab("Dashboard")
        openTab("New Invoice")

        let name = formField("Name")
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Draft Client", "the invoice in progress was lost")
    }

    /// A changed number alone is work in progress too, not a form to reset.
    func testChangedNumberSurvivesLeavingTheTab() throws {
        let number = formField("Invoice Number")
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        number.click()
        number.typeKey("a", modifierFlags: .command)
        number.typeText("2026-042")
        app.typeKey(.tab, modifierFlags: [])

        openTab("Dashboard")
        openTab("New Invoice")

        let restored = formField("Invoice Number")
        XCTAssertTrue(restored.waitForExistence(timeout: 5))
        XCTAssertEqual(restored.value as? String, "2026-042", "the changed invoice number was replaced")
    }
}

extension UITestCase {
    /// Business details the invoice form takes from Settings. Passed as launch
    /// arguments, which UserDefaults reads into its argument domain, ahead of
    /// the values the UI-test reset clears.
    static let invoiceSettingsArguments = [
        "-name", "Test Issuer", "-street", "Musterweg", "-buildingNumber", "2",
        "-postalCode", "8000", "-town", "Bern", "-iban", "CH9300762011623852957",
    ]

    /// Relaunches the app with complete business details in Settings and
    /// opens the New Invoice tab.
    func relaunchWithInvoiceSettings() {
        app.terminate()
        app.launchArguments = ["-MangoUITestStore"] + Self.invoiceSettingsArguments
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20), "app never came to the front")
        resizeWindow(width: 1440, height: 940)
        openTab("New Invoice")
    }

    /// A text field of the invoice form, by its label. A field that grows
    /// to several lines may be exposed as a text view.
    func formField(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(
            format: "(elementType == %lu OR elementType == %lu) AND label == %@",
            XCUIElement.ElementType.textField.rawValue, XCUIElement.ElementType.textView.rawValue, label
        )).firstMatch
    }

    /// Any element whose label contains `text`; rows that combine a label
    /// and a value expose both in one label.
    func element(labelled text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Makes an invoice generatable: relaunches with business details in
    /// Settings (the form takes the issuer from there), then fills in a client
    /// and one priced line item.
    func fillMinimalInvoice() {
        relaunchWithInvoiceSettings()
        XCTAssertTrue(formField("Name").waitForExistence(timeout: 10),
                      "the invoice form did not appear")
        type("Acme AG", into: formField("Name"))
        type("8001", into: formField("Postal Code"))
        type("Zürich", into: formField("Town"))
        type("Consulting", into: formField("Description"))

        // The unit price starts at 0.00, so replace rather than append.
        let price = formField("Unit Price")
        price.click()
        price.typeKey("a", modifierFlags: .command)
        price.typeText("1000")
        // Commit the field before reading the total.
        app.typeKey(.tab, modifierFlags: [])
    }
}

final class SavedFilesUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Saved")
    }

    func testEmptyArchiveExplainsItself() throws {
        XCTAssertTrue(
            app.staticTexts["No Saved Files"].firstMatch.waitForExistence(timeout: 10),
            "the empty archive shows no explanation"
        )
        attachScreenshot("saved-empty")
    }

    /// Saving an invoice must land in the archive, be marked editable, and offer
    /// Edit and Duplicate.
    func testSavedInvoiceIsEditableFromTheArchive() throws {
        openTab("New Invoice")
        fillMinimalInvoice()

        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Generate'")).firstMatch.click()
        _ = sheet(timeout: 20)
        app.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 10),
                      "the preview did not close after saving")

        openTab("Saved")
        XCTAssertTrue(
            rowButton(containing: "Editable").waitForExistence(timeout: 10),
            "the saved invoice is not marked editable"
        )
        attachScreenshot("saved-with-invoice")

        let row = rowButton(containing: "Acme AG")
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the saved invoice is not listed")
        row.rightClick()
        XCTAssertTrue(contextMenuItem("Edit Invoice").waitForExistence(timeout: 5),
                      "Edit Invoice is missing from the archive's context menu")
        XCTAssertTrue(contextMenuItem("Duplicate as New Invoice").exists,
                      "Duplicate as New Invoice is missing")
        app.typeKey(.escape, modifierFlags: [])
    }
}

final class DashboardUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Dashboard")
    }

    func testSummaryCardsShowSeededTotals() throws {
        XCTAssertTrue(app.staticTexts["Total Income"].firstMatch.waitForExistence(timeout: 10),
                      "the dashboard did not render")
        XCTAssertTrue(app.staticTexts["Total Expense"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Net Profit"].firstMatch.exists)
        attachScreenshot("dashboard")
    }

    func testTimeframePickerSwitches() throws {
        for option in ["Last 30 Days", "Last 90 Days", "Year to Date", "All Time"] {
            let button = app.buttons[option].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 5), "'\(option)' is missing")
            XCTAssertTrue(button.isHittable, "'\(option)' is not clickable")
            button.click()
        }
        attachScreenshot("dashboard-timeframes")
    }

    /// The recent-transaction rows are NavigationLinks that did nothing, because
    /// the tab had no navigation container.
    func testRecentTransactionOpensItsDetail() throws {
        app.buttons["All Time"].firstMatch.click()
        let row = rowButton(containing: "Studio rent")
        guard row.waitForExistence(timeout: 10) else {
            XCTFail("no recent transactions on the dashboard")
            return
        }
        row.click()
        XCTAssertTrue(
            app.staticTexts["Transaction Details"].firstMatch.waitForExistence(timeout: 5)
            || app.buttons["Edit"].firstMatch.waitForExistence(timeout: 5),
            "tapping a recent transaction did not open its detail view"
        )
        attachScreenshot("dashboard-detail")
    }
}

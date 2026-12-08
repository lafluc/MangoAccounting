//
//  ReportInvoiceSavedUITests.swift
//

import XCTest

final class AnnualReportUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Annual Report")
    }

    func testReportShowsFiguresChecklistAndActions() throws {
        XCTAssertTrue(
            app.buttons["Income statement"].firstMatch.waitForExistence(timeout: 10),
            "the report did not render its sections"
        )
        XCTAssertTrue(app.buttons["Balance sheet"].firstMatch.exists, "the balance-sheet section is missing")
        XCTAssertTrue(app.staticTexts["Before you file"].firstMatch.exists, "the checklist is missing")
        XCTAssertTrue(app.staticTexts["Equity reconciliation"].firstMatch.exists, "the equity reconciliation is missing")
        assertUsable(app.buttons["Export Journal…"].firstMatch, "Export Journal")
        assertUsable(app.popUpButtons["Fiscal year"].firstMatch, "the fiscal-year picker")
        // The in-app summary must be localised English, not German literals.
        XCTAssertFalse(app.staticTexts["Ertrag"].exists,
                       "a German literal is showing in the English interface")
        attachScreenshot("annual-report")
    }

    /// The button that opens the list of liquid assets on 31 December.
    private var liquidAssetsListButton: XCUIElement {
        app.buttons["balance-list-liquidAssets"].firstMatch
    }

    /// Opens the liquid-assets list and enters one line.
    private func enterLiquidAssetsLine(name: String, amount: String) {
        XCTAssertTrue(liquidAssetsListButton.waitForExistence(timeout: 5), "the liquid-assets list button is missing")
        liquidAssetsListButton.click()
        let sheet = sheet()
        let nameField = sheet.textFields["balance-line-name-0"].firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), "the list has no line to fill in")
        nameField.click()
        nameField.typeText(name)
        let amountField = sheet.textFields["balance-line-amount-0"].firstMatch
        amountField.click()
        amountField.typeText(amount)
    }

    func testBalanceSheetListsPersistAcrossTabs() throws {
        enterLiquidAssetsLine(name: "UBS", amount: "1234")
        dialogButton("Save List").click()

        openTab("Dashboard")
        openTab("Annual Report")

        // A static text carries its string as label or, on macOS, as value.
        let line = app.staticTexts.matching(NSPredicate(format: "label == 'UBS' OR value == 'UBS'")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 5), "the saved list line was lost on a tab switch")
        XCTAssertTrue(app.buttons["Edit List…"].firstMatch.exists, "a saved list does not offer to edit it")
    }

    func testAnInvalidAmountIsExplained() throws {
        enterLiquidAssetsLine(name: "Kasse", amount: "12a")
        XCTAssertTrue(
            app.staticTexts["Enter an amount, for example 12’500.00."].firstMatch.waitForExistence(timeout: 3),
            "an invalid amount is not explained"
        )
        XCTAssertFalse(dialogButton("Save List").isEnabled, "a list with an invalid amount can be saved")
        dialogButton("Cancel").click()
    }

    func testGeneratingTheReportOpensAPreview() throws {
        let generate = app.buttons.containing(
            NSPredicate(format: "label CONTAINS 'Generate'")
        ).firstMatch
        XCTAssertTrue(generate.waitForExistence(timeout: 5), "the generate button is missing")
        generate.click()

        _ = sheet(timeout: 15)
        assertUsable(dialogButton("Save to Archive"), "Save to Archive in the report preview")
        assertUsable(dialogButton("Export…"), "Export in the report preview")
        assertUsable(dialogButton("Close"), "Close in the report preview")
        attachScreenshot("report-preview")
        dialogButton("Close").click()
    }

    func testClosingTheYearAsksFirst() throws {
        let close = app.buttons["Close Year…"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the close-year button is missing")
        close.click()
        let confirm = waitForConfirmation("Close Year")
        XCTAssertTrue(confirm.exists, "closing the year was not confirmed first")
        dialogButton("Cancel").click()
        XCTAssertTrue(app.buttons["Close Year…"].firstMatch.waitForExistence(timeout: 3),
                      "cancelling still closed the year")
    }

    func testAClosedYearsListsCannotBeChanged() throws {
        XCTAssertTrue(liquidAssetsListButton.waitForExistence(timeout: 5), "the liquid-assets list button is missing")

        app.buttons["Close Year…"].firstMatch.click()
        waitForConfirmation("Close Year").click()
        // A static text carries its string as label or, on macOS, as value.
        let note = "Reopen the year to change these figures"
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", note, note))
                .firstMatch.waitForExistence(timeout: 5),
            "a closed year does not say how to change its figures"
        )
        XCTAssertFalse(liquidAssetsListButton.exists, "a closed year's list can still be edited")
        let differenceChoice = app.checkBoxes["Show the difference as private"].firstMatch
        XCTAssertFalse(differenceChoice.exists && differenceChoice.isEnabled,
                       "a closed year's private-difference choice can still change")

        // Reopening (also confirmed and logged) makes the figures editable again.
        app.buttons["Reopen Year…"].firstMatch.click()
        waitForConfirmation("Reopen").click()
        XCTAssertTrue(liquidAssetsListButton.waitForExistence(timeout: 5),
                      "reopening did not make the lists editable")
    }
}

final class InvoiceUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        relaunchWithInvoiceSettings()
    }

    func testInvoiceFormHasEverySection() throws {
        for section in ["Client information", "Invoice details", "Line items", "Texts", "Your information"] {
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
        let number = formField("Invoice number")
        XCTAssertTrue(number.waitForExistence(timeout: 10))
        number.click()
        number.typeKey("a", modifierFlags: .command)
        number.typeText("2026-042")
        app.typeKey(.tab, modifierFlags: [])

        openTab("Dashboard")
        openTab("New Invoice")

        let restored = formField("Invoice number")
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
        type("8001", into: formField("Postal code"))
        type("Zürich", into: formField("Town"))
        type("Consulting", into: formField("Description"))

        // The unit price starts at 0.00, so replace rather than append.
        let price = formField("Unit price")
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

    /// Saving an invoice must land in the archive as an open invoice and offer
    /// Record Payment, Edit and Duplicate.
    func testSavedInvoiceIsEditableFromTheArchive() throws {
        openTab("New Invoice")
        fillMinimalInvoice()

        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Generate'")).firstMatch.click()
        _ = sheet(timeout: 20)
        app.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 10),
                      "the preview did not close after saving")

        openTab("Saved")
        let row = rowButton(containing: "Acme AG")
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the saved invoice is not listed")
        XCTAssertTrue(
            rowButton(containing: "Open").exists,
            "the saved invoice is not marked as open"
        )
        attachScreenshot("saved-with-invoice")

        row.rightClick()
        XCTAssertTrue(contextMenuItem("Record Payment…").waitForExistence(timeout: 5),
                      "Record Payment is missing from the archive's context menu")
        XCTAssertTrue(contextMenuItem("Edit Invoice").waitForExistence(timeout: 5),
                      "Edit Invoice is missing from the archive's context menu")
        XCTAssertTrue(contextMenuItem("Duplicate as New Invoice").exists,
                      "Duplicate as New Invoice is missing")
        XCTAssertTrue(contextMenuItem("Cancel Invoice").exists, "Cancel Invoice is missing")
        app.typeKey(.escape, modifierFlags: [])
    }

    /// Recording a payment opens the sheet with the booking option and closes
    /// again once confirmed; the invoice then reads as paid.
    func testRecordingAPaymentMarksTheInvoicePaid() throws {
        openTab("New Invoice")
        fillMinimalInvoice()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Generate'")).firstMatch.click()
        _ = sheet(timeout: 20)
        app.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 10))

        openTab("Saved")
        let record = app.buttons["Record Payment…"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10), "Record Payment… is missing from the detail header")
        record.click()
        XCTAssertTrue(app.staticTexts["Transaction"].firstMatch.waitForExistence(timeout: 5),
                      "the payment sheet shows no booking section")
        attachScreenshot("saved-record-payment")
        app.buttons["Record Payment"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 10),
                      "the payment sheet did not close")
        XCTAssertTrue(app.staticTexts["Paid"].firstMatch.waitForExistence(timeout: 5),
                      "the invoice is not shown as paid")
    }

    func testArchiveOffersFilters() throws {
        // The filters only appear once the archive has a document.
        openTab("New Invoice")
        fillMinimalInvoice()
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Generate'")).firstMatch.click()
        _ = sheet(timeout: 20)
        app.buttons["Save"].firstMatch.click()
        XCTAssertTrue(app.sheets.firstMatch.waitForNonExistence(timeout: 10))
        openTab("Saved")
        for option in ["All", "Invoices", "Reports"] {
            XCTAssertTrue(app.radioButtons[option].firstMatch.waitForExistence(timeout: 10),
                          "the '\(option)' filter is missing")
        }
    }
}

final class DashboardUITests: UITestCase {

    override func setUpWithError() throws {
        try super.setUpWithError()
        openTab("Dashboard")
    }

    func testSummaryCardsShowSeededTotals() throws {
        // Each card is one combined accessibility element, found by identifier.
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.panel.totalIncome"].firstMatch.waitForExistence(timeout: 10),
                      "the dashboard did not render")
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.panel.totalExpense"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["dashboard.panel.result"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Open invoices"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Revenue thresholds"].firstMatch.exists)
        attachScreenshot("dashboard")
    }

    func testHidingAPanelThroughCustomizeAndShowingItAgain() throws {
        func element(_ identifier: String) -> XCUIElement {
            app.descendants(matching: .any)[identifier].firstMatch
        }
        let trend = element("dashboard.panel.resultTrend")
        XCTAssertTrue(trend.waitForExistence(timeout: 10), "the Result trend panel did not render")

        let customize = app.buttons["dashboard.customize"].firstMatch
        XCTAssertTrue(customize.waitForExistence(timeout: 5), "the Customize Dashboard button is missing")
        customize.click()

        let toggle = element("dashboard.toggle.resultTrend")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the switch for the Result trend panel is missing")
        toggle.click()
        XCTAssertTrue(trend.waitForNonExistence(timeout: 5), "the panel is still shown after it was switched off")
        // The other panels stay.
        XCTAssertTrue(element("dashboard.panel.recentTransactions").exists)

        let showAll = app.buttons["dashboard.showAll"].firstMatch
        XCTAssertTrue(showAll.waitForExistence(timeout: 5))
        showAll.click()
        XCTAssertTrue(trend.waitForExistence(timeout: 5), "Show All did not bring the panel back")
        attachScreenshot("dashboard-customize")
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

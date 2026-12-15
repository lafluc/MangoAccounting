//
//  UITestCase.swift
//  MangoAccountingUITests
//
//  Shared harness. Every test launches the app against a disposable, seeded
//  store (see UITestSupport in the app target) so runs are reproducible and the
//  user's real database is never touched.
//

import XCTest

class UITestCase: XCTestCase {

    var app: XCUIApplication!

    /// Titles the seeded store contains, for assertions.
    static let seededTitles = [
        "Coffee with client", "Train ticket", "Studio rent", "Project A milestone",
    ]
    static let seededAssetName = "RED Komodo"

    /// Switches the app onto its disposable store (`UITestSupport` in the
    /// app). Passed with a value, like every launch argument: AppKit takes
    /// the argument after a bare flag as the flag's value, so a bare flag
    /// followed by `-name "Test Issuer"` leaves "Test Issuer" over as a
    /// document to open, and a launch that opens a document opens no window.
    static let storeArguments = ["-MangoUITestStore", "YES"]

    /// Arguments of the launch in `setUp`. A class whose every test needs
    /// more, such as business details for the invoice form, overrides this
    /// instead of relaunching, which would kill the first launch while it
    /// is still opening.
    var setUpLaunchArguments: [String] { Self.storeArguments }

    /// Arguments that every launch carries. `-ApplePersistenceIgnoreState`
    /// makes AppKit skip the saved window state, so a launch opens the
    /// default window instead of restoring whatever the previous launch,
    /// killed by a relaunch or by the next test, left behind.
    static let launchArgumentsForEveryLaunch = ["-ApplePersistenceIgnoreState", "YES"]

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        launch(arguments: setUpLaunchArguments)
    }

    override func tearDownWithError() throws {
        if let app, app.state == .runningForeground {
            app.terminate()
        }
        app = nil
    }

    // MARK: - Helpers

    /// Launches the app and waits until its window is in front.
    ///
    /// Another app that takes the focus during the launch can keep this one
    /// in the background, so it is activated once more before giving up. The
    /// window keeps its default size: tests reveal what they use by scrolling,
    /// as a user would (see `reveal`).
    func launch(arguments: [String]) {
        let all = Self.launchArgumentsForEveryLaunch + arguments
        let pairs = stride(from: 0, to: all.count, by: 2).map { all[$0..<min($0 + 2, all.count)] }
        XCTAssertTrue(
            pairs.allSatisfy { $0.count == 2 && $0.first!.hasPrefix("-") && !$0.last!.hasPrefix("-") },
            "launch arguments must be -key value pairs (see storeArguments): \(all)"
        )
        app.launchArguments = all
        app.launch()
        if !app.wait(for: .runningForeground, timeout: 20) {
            app.activate()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "app never came to the front")
        XCTAssertTrue(app.windows.firstMatch.waitForExistence(timeout: 10), "the app opened no window")
    }

    func openTab(_ name: String) {
        let tab = app.buttons[name].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "tab '\(name)' is missing from the tab bar")
        tab.click()
    }

    /// Asserts a control exists and can actually be clicked, which is the failure
    /// the Save button had: present in the hierarchy but clipped out of reach.
    @discardableResult
    func assertUsable(_ element: XCUIElement, _ description: String,
                      file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("\(description) does not exist", file: file, line: line)
            return false
        }
        XCTAssertTrue(element.isHittable, "\(description) exists but is not clickable", file: file, line: line)
        return element.isHittable
    }

    /// A button inside the frontmost alert or sheet.
    ///
    /// `app.buttons[...]` searches the whole application, which can resolve to a
    /// Touch Bar element that XCUITest then refuses to click.
    func dialogButton(_ label: String) -> XCUIElement {
        let inSheet = app.sheets.firstMatch.buttons[label].firstMatch
        if inSheet.exists { return inSheet }
        let inDialog = app.dialogs.firstMatch.buttons[label].firstMatch
        if inDialog.exists { return inDialog }
        return app.windows.firstMatch.buttons[label].firstMatch
    }

    /// Waits for a confirmation alert carrying the given button.
    func waitForConfirmation(_ label: String, timeout: TimeInterval = 8) -> XCUIElement {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let button = dialogButton(label)
            if button.exists && button.isHittable { return button }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return dialogButton(label)
    }

    /// An item in the context menu that is currently open.
    ///
    /// `app.menuItems["Delete"]` is ambiguous: the menu bar has its own
    /// Edit ▸ Delete, which is disabled and off-screen, and `firstMatch` picks
    /// that one — so the click silently does nothing. The pop-up menu lives under
    /// the window, so scoping there resolves the right item.
    func contextMenuItem(_ title: String) -> XCUIElement {
        let scoped = app.windows.firstMatch.menuItems[title].firstMatch
        if scoped.waitForExistence(timeout: 3) { return scoped }
        return app.menuItems.matching(
            NSPredicate(format: "title == %@ AND enabled == YES", title)
        ).firstMatch
    }

    func sheet(timeout: TimeInterval = 5) -> XCUIElement {
        let sheet = app.sheets.firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: timeout), "no sheet opened")
        return sheet
    }

    func dismissSheet() {
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.click()
        } else {
            let close = app.buttons["Close"].firstMatch
            if close.exists && close.isHittable { close.click() }
        }
        XCTAssertTrue(
            app.sheets.firstMatch.waitForNonExistence(timeout: 5),
            "the sheet did not close"
        )
    }

    /// The frontmost sheet, or else the window.
    var frontContainer: XCUIElement {
        let sheet = app.sheets.firstMatch
        return sheet.exists ? sheet : app.windows.firstMatch
    }

    /// Scrolls until `element` lies inside the visible part of its scroll
    /// view, and returns whether it can then be clicked.
    ///
    /// XCUITest on macOS scrolls an element into view only when its centre is
    /// outside the window. An element below the visible part of a form but
    /// still inside the window, such as a field behind the invoice form's
    /// action bar, gets the click on whatever covers it.
    @discardableResult
    func reveal(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("\(element) does not exist", file: file, line: line)
            return false
        }
        let container = frontContainer
        var previous = CGRect.null
        for _ in 0..<12 {
            let frame = element.frame
            let visible = visibleArea(around: frame, in: container)
            if visible.contains(frame) && element.isHittable { return true }
            // The content no longer moves: the element is as far in as it gets.
            if frame == previous { break }
            previous = frame
            // Scroll in the scroll view's left margin, where no control (a text
            // editor with a scroll view of its own) takes the scroll instead.
            let point = container.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(
                dx: visible.minX + 8 - container.frame.minX,
                dy: visible.midY - container.frame.minY
            ))
            point.scroll(byDeltaX: 0, deltaY: max(-250, min(250, visible.midY - frame.midY)))
        }
        return element.isHittable
    }

    /// The visible part of the scroll view that shows `frame`: the largest
    /// one at that height in the container, so a text editor inside a form
    /// does not count. Its edges are left out, where a bar may cover it.
    private func visibleArea(around frame: CGRect, in container: XCUIElement) -> CGRect {
        let areas = container.scrollViews.allElementsBoundByIndex.map(\.frame).filter {
            $0.height > 120 && $0.minX <= frame.midX && frame.midX <= $0.maxX
        }
        let area = areas.max { $0.width * $0.height < $1.width * $1.height } ?? container.frame
        return area.intersection(container.frame).insetBy(dx: 0, dy: 24)
    }

    func attachScreenshot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The transaction list's rows.
    var transactionRows: XCUIElementQuery {
        app.outlines.firstMatch.outlineRows
    }

    /// A row of a selectable list (the ledger, the saved files), by its text.
    ///
    /// SwiftUI exposes each row as a *disabled* `OutlineRow` holding a cell
    /// whose one static text carries the whole row as its value, e.g.
    /// "Expense, Studio rent, Client Entertainment, CHF 9.80, December 19, 2026".
    /// Clicking that text selects the row; right-clicking it opens the row's
    /// context menu.
    func listRow(containing text: String) -> XCUIElement {
        app.outlines.firstMatch.staticTexts.matching(
            NSPredicate(format: "value CONTAINS %@ OR label CONTAINS %@", text, text)
        ).firstMatch
    }

    /// The clickable control of a row that is a button, such as an asset or
    /// a recent transaction on the dashboard: the button carries the whole row
    /// as one combined label.
    func rowButton(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// Whether the app shows a static text reading exactly `string`, waiting
    /// up to `timeout` seconds for one to appear.
    func showsText(_ string: String, timeout: TimeInterval = 0) -> Bool {
        showsText(timeout: timeout) { $0 == string }
    }

    /// Whether the app shows a static text whose string `matches`, waiting up
    /// to `timeout` seconds for one to appear. A section header carries its
    /// string as label; other text, on macOS, as value. The menu bar is not
    /// searched.
    ///
    /// This walks a snapshot of the app instead of running a query. XCTest
    /// evaluates a query inside the app, and there a predicate on `label`
    /// did not match SwiftUI section headers such as "In use" or "Client
    /// information", although the snapshot that hierarchy dumps and failure
    /// reports print carries that label.
    func showsText(timeout: TimeInterval = 0, where matches: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let snapshot = try? app.snapshot(), Self.containsText(snapshot, where: matches) {
                return true
            }
            if Date() >= deadline { return false }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    private static func containsText(_ node: XCUIElementSnapshot, where matches: (String) -> Bool) -> Bool {
        if node.elementType == .menuBar { return false }
        if node.elementType == .staticText,
           matches(node.label) || (node.value as? String).map(matches) == true {
            return true
        }
        return node.children.contains { containsText($0, where: matches) }
    }

    /// Any element with the accessibility identifier `identifier`.
    func element(identifiedBy identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// Waits until `query` matches `expected` elements, and returns the last count.
    @discardableResult
    func waitForCount(_ query: XCUIElementQuery, toBe expected: Int, timeout: TimeInterval = 5) -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        var count = query.count
        while count != expected && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.25)
            count = query.count
        }
        return count
    }

    /// A text field addressed by its placeholder, which is stable where an index
    /// into `app.textFields` is not.
    func field(placeholder: String) -> XCUIElement {
        app.textFields.matching(
            NSPredicate(format: "placeholderValue == %@", placeholder)
        ).firstMatch
    }

    func type(_ text: String, into element: XCUIElement,
              file: StaticString = #filePath, line: UInt = #line) {
        guard element.waitForExistence(timeout: 5) else {
            XCTFail("field not found", file: file, line: line)
            return
        }
        reveal(element, file: file, line: line)
        element.click()
        element.typeText(text)
    }

    /// Picks a value from a macOS pop-up button.
    func choose(_ option: String, from popUp: XCUIElement, _ description: String,
                file: StaticString = #filePath, line: UInt = #line) {
        guard popUp.waitForExistence(timeout: 5) else {
            XCTFail("\(description) is missing", file: file, line: line)
            return
        }
        reveal(popUp, file: file, line: line)
        popUp.click()
        let item = app.menuItems[option].firstMatch
        guard item.waitForExistence(timeout: 5) else {
            XCTFail("'\(option)' is not offered by \(description)", file: file, line: line)
            app.typeKey(.escape, modifierFlags: [])
            return
        }
        item.click()
    }
}

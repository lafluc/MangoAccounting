//
//  BusinessStartPickerTests.swift
//  MangoAccountingTests
//
//  The "Business started on" picker in Settings shows Swiss time in the
//  Swiss date format, and it stores the day that it shows. The binding
//  converts in Swiss time, the picker's time zone, so a day picked at its
//  first or last second is stored as that day on a Mac in any time zone.
//

import AppKit
import SwiftUI
import Testing
@testable import MangoAccounting

/// A moment in Swiss time.
private func swiss(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    FiscalCalendar.calendar.date(from: DateComponents(
        year: year, month: month, day: day, hour: hour, minute: minute, second: second
    ))!
}

private final class OffscreenWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@Suite("The business start date in Settings", .serialized)
@MainActor
struct BusinessStartPickerTests {

    private final class StoredText {
        var text: String
        init(_ text: String) { self.text = text }
    }

    /// The picker's binding over a stored text, as Settings builds it.
    private func pickerDate(_ stored: StoredText) -> Binding<Date> {
        BusinessSettingsSection.startDate(Binding(get: { stored.text }, set: { stored.text = $0 }))
    }

    @Test("a day picked at its first or last second is stored as that day in Swiss time")
    func dayBoundaries() {
        let stored = StoredText("2026-03-16")
        let date = pickerDate(stored)
        // The stored day reads as noon in Swiss time, so the picker shows that day.
        #expect(FiscalCalendar.calendar.dateComponents([.year, .month, .day, .hour], from: date.wrappedValue)
                == DateComponents(year: 2026, month: 3, day: 16, hour: 12))

        let picked: [(moment: Date, stored: String)] = [
            (swiss(2026, 3, 17, 0), "2026-03-17"),            // 16 March, 23:00 UTC
            (swiss(2026, 3, 17, 23, 59, 59), "2026-03-17"),
            (swiss(2026, 1, 1, 0), "2026-01-01"),             // 31 December 2025, 23:00 UTC
            (swiss(2025, 12, 31, 23, 59, 59), "2025-12-31"),
            (swiss(2026, 3, 29, 0, 30), "2026-03-29"),        // the night summer time starts
            (swiss(2026, 10, 25, 23, 30), "2026-10-25"),      // the day summer time ends
        ]
        for (moment, text) in picked {
            date.wrappedValue = moment
            #expect(stored.text == text)
            #expect(BusinessStart.text(of: date.wrappedValue) == text, "read back as the same day")
        }

        // Why the binding must convert in the picker's time zone: in UTC, the
        // first hour of a Swiss day still belongs to the day before.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(BusinessStart.text(of: swiss(2026, 1, 1, 0, 30), in: utc) == "2025-12-31")
    }

    // MARK: The picker on screen

    private func settle(_ view: NSView, turns: Int) {
        for _ in 0..<turns {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            view.layoutSubtreeIfNeeded()
        }
    }

    private func datePicker(in view: NSView) -> NSDatePicker? {
        if let picker = view as? NSDatePicker { return picker }
        return view.subviews.lazy.compactMap(datePicker(in:)).first
    }

    @Test("the picker shows the stored day in Swiss time and format, and stores the day picked",
          arguments: ["en", "de", "frk"])
    func pickerOnScreen(language: String) throws {
        let suite = "MangoBusinessStartPicker-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(language, forKey: AppLanguage.storageKey)
        defaults.set("2026-03-16", forKey: BusinessStart.storageKey)

        let hosting = NSHostingView(rootView:
            Form { BusinessSettingsSection() }
                .formStyle(.grouped)
                .defaultAppStorage(defaults)
                .frame(width: 680, height: 950)
        )
        hosting.frame = CGRect(x: 0, y: 0, width: 680, height: 950)
        let window = OffscreenWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 680, height: 950),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        settle(hosting, turns: 4)

        let picker = try #require(datePicker(in: hosting))
        #expect(picker.timeZone == FiscalCalendar.timeZone)
        #expect(picker.locale?.identifier == SwissFormat.uiLocale(for: language).identifier)
        #expect(FiscalCalendar.calendar.dateComponents([.year, .month, .day], from: picker.dateValue)
                == DateComponents(year: 2026, month: 3, day: 16))

        // A day picked: the control's new value, then its action, as a click sends them.
        for (moment, text) in [(swiss(2026, 4, 1, 0), "2026-04-01"), (swiss(2026, 4, 2, 23, 59, 59), "2026-04-02")] {
            picker.dateValue = moment
            _ = picker.sendAction(picker.action, to: picker.target)
            settle(hosting, turns: 2)
            #expect(defaults.string(forKey: BusinessStart.storageKey) == text, "\(language): \(text)")
        }
    }
}

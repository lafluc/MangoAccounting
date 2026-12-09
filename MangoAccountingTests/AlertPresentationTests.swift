//
//  AlertPresentationTests.swift
//  MangoAccountingTests
//
//  An alert that a confirmed action raises must appear. `appAlert` used to
//  run the action inside the confirm button, and the dismissal of the
//  confirmation then cleared the error alert that the action had just set:
//  a save confirmed with "Save Anyway" that failed showed nothing. The view
//  is hosted in an offscreen titled window, where an alert is a sheet.
//

import AppKit
import SwiftUI
import Testing
@testable import MangoAccounting

@MainActor
private final class AlertModel: ObservableObject {
    @Published var request: AlertRequest?
}

private struct AlertHost: View {
    @ObservedObject var model: AlertModel

    var body: some View {
        Text(verbatim: "Host")
            .frame(width: 320, height: 200)
            .appAlert($model.request)
    }
}

private final class AlertTestWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@Suite("Alerts", .serialized)
@MainActor
struct AlertPresentationTests {

    private func settle(_ view: NSView, milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
        view.layoutSubtreeIfNeeded()
    }

    /// Waits until `condition` holds, for at most `seconds`. In the full
    /// suite, other suites hold the main actor for seconds at a time, so an
    /// alert can appear long after it was asked for. The wait ends as soon
    /// as the condition holds, so a passing step is not slower.
    private func wait(_ view: NSView, seconds: Double = 30, until condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition(), Date() < end {
            try await settle(view, milliseconds: 50)
        }
    }

    private func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views(in:))
    }

    /// The button titled `title` on the alert shown on `window`; nil without
    /// an alert. Only the alert's own buttons: a window of another suite can
    /// show an "OK" button too.
    private func alertButton(_ title: String, on window: NSWindow) -> NSButton? {
        guard let content = window.attachedSheet?.contentView else { return nil }
        return views(in: content).compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    /// The texts of the alert shown on `window`; empty without one.
    private func alertTexts(_ window: NSWindow) -> [String] {
        guard let content = window.attachedSheet?.contentView else { return [] }
        return views(in: content).compactMap { ($0 as? NSTextField)?.stringValue }.filter { !$0.isEmpty }
    }

    @Test("an error that a confirmed action reports at once is shown")
    func errorRaisedByConfirmedAction() async throws {
        let model = AlertModel()
        let hosting = NSHostingView(rootView: AlertHost(model: model))
        hosting.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let window = AlertTestWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 320, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
        }
        try await settle(hosting, milliseconds: 200)

        var confirmed = 0
        model.request = .confirm(
            title: "Fiscal Year Closed", message: Text(verbatim: "Saving changes the closed books."),
            label: "Save Anyway", role: nil
        ) {
            confirmed += 1
            // As a failed save does: the error is set inside the action.
            model.request = .error("Could Not Save", "The disk is full.")
        }
        try await wait(hosting) { alertButton("Save Anyway", on: window) != nil }
        #expect(alertTexts(window).contains("Saving changes the closed books."))
        let confirm = try #require(alertButton("Save Anyway", on: window))

        confirm.performClick(nil)
        try await wait(hosting) { alertTexts(window).contains("The disk is full.") && alertButton("OK", on: window) != nil }
        #expect(confirmed == 1)
        #expect(model.request != nil, "the error was cleared by the dismissal of the confirmation")
        #expect(model.request?.confirm == nil)
        #expect(alertTexts(window).contains("The disk is full."), "\(alertTexts(window))")

        let ok = try #require(alertButton("OK", on: window))
        ok.performClick(nil)
        try await wait(hosting) { model.request == nil && window.attachedSheet == nil }
        #expect(model.request == nil)
        #expect(confirmed == 1)
    }

    @Test("a confirmed action that raises nothing leaves no alert, and Cancel runs nothing")
    func confirmationAlone() async throws {
        let model = AlertModel()
        let hosting = NSHostingView(rootView: AlertHost(model: model))
        hosting.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        let window = AlertTestWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 320, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        window.orderFrontRegardless()
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.orderOut(nil)
        }
        try await settle(hosting, milliseconds: 200)

        var deleted = 0
        let request = AlertRequest.confirm(title: "Delete?", message: Text(verbatim: "Gone for good."), label: "Delete") {
            deleted += 1
        }
        model.request = request
        try await wait(hosting) { alertButton("Cancel", on: window) != nil }
        #expect(alertTexts(window).contains("Gone for good."))
        try #require(alertButton("Cancel", on: window)).performClick(nil)
        try await wait(hosting) { model.request == nil && window.attachedSheet == nil }
        #expect(deleted == 0)
        #expect(model.request == nil)

        model.request = request
        try await wait(hosting) { alertButton("Delete", on: window) != nil }
        #expect(alertTexts(window).contains("Gone for good."))
        try #require(alertButton("Delete", on: window)).performClick(nil)
        try await wait(hosting) { deleted == 1 && window.attachedSheet == nil }
        #expect(deleted == 1)
        #expect(model.request == nil)
        #expect(alertTexts(window).isEmpty)
    }
}

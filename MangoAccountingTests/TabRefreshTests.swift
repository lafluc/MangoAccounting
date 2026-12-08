//
//  TabRefreshTests.swift
//  MangoAccountingTests
//
//  A tab kept alive behind another one reloads once when it is shown again,
//  and only if something changed while it was hidden; a shown tab reloads at
//  every change.
//

import Testing
@testable import MangoAccounting

@Suite("Hidden tabs: reload once when shown")
struct TabRefreshTests {

    /// Plays `events` and counts the reloads they ask for: "change" is a
    /// change while the tab is in the state of the last "show" or "hide".
    private func reloads(_ events: [String], startsActive: Bool = true) -> Int {
        var refresh = TabRefresh()
        var isActive = startsActive
        var count = 0
        for event in events {
            switch event {
            case "change":
                if refresh.changed(isActive: isActive) { count += 1 }
            case "show":
                isActive = true
                if refresh.activeChanged(to: true) { count += 1 }
            case "hide":
                isActive = false
                if refresh.activeChanged(to: false) { count += 1 }
            default:
                Issue.record("unknown event \(event)")
            }
        }
        return count
    }

    @Test("a shown tab reloads at every change")
    func shown() {
        #expect(reloads(["change", "change", "change"]) == 3)
    }

    @Test("a hidden tab does no work while hidden and reloads once when shown")
    func hidden() {
        #expect(reloads(["hide", "change", "change", "change"]) == 0)
        #expect(reloads(["hide", "change", "change", "change", "show"]) == 1)
        var refresh = TabRefresh()
        let reloadsWhileHidden = refresh.changed(isActive: false)
        #expect(!reloadsWhileHidden)
        #expect(refresh.isStale)
        let reloadsWhenShown = refresh.activeChanged(to: true)
        #expect(reloadsWhenShown)
        #expect(!refresh.isStale)
    }

    @Test("a tab hidden and shown without a change does not reload")
    func noChange() {
        #expect(reloads(["hide", "show", "hide", "show"]) == 0)
    }

    @Test("a stale tab stays stale until it is shown, and catches up only once")
    func staysStale() {
        #expect(reloads(["hide", "change", "hide", "change", "show", "show", "hide", "show"]) == 1)
        #expect(reloads(["hide", "change", "show", "change", "hide", "change", "show"]) == 3)
    }
}

@Suite("Value shown by a hidden tab")
struct ShownValueCacheTests {

    @Test("a shown tab computes every time")
    func shownComputesEveryTime() {
        let cache = ShownValueCache<Int, Int>()
        var calls = 0
        let compute = { calls += 1; return calls }
        #expect(cache.value(for: 2026, isActive: true, compute: compute) == 1)
        #expect(cache.value(for: 2026, isActive: true, compute: compute) == 2)
    }

    @Test("a hidden tab reuses the last value and does not compute")
    func hiddenReuses() {
        let cache = ShownValueCache<Int, Int>()
        var calls = 0
        let compute = { calls += 1; return calls }
        _ = cache.value(for: 2026, isActive: true, compute: compute)
        #expect(cache.value(for: 2026, isActive: false, compute: compute) == 1)
        #expect(cache.value(for: 2026, isActive: false, compute: compute) == 1)
        #expect(calls == 1)
        // Shown again: a fresh value.
        #expect(cache.value(for: 2026, isActive: true, compute: compute) == 2)
    }

    @Test("a hidden tab with nothing cached, or another key, still computes")
    func hiddenWithoutMatch() {
        let cache = ShownValueCache<Int, Int>()
        var calls = 0
        let compute = { calls += 1; return calls }
        #expect(cache.value(for: 2026, isActive: false, compute: compute) == 1)
        #expect(cache.value(for: 2025, isActive: false, compute: compute) == 2)
    }
}

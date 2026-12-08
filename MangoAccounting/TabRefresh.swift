// TabRefresh.swift
//
// A tab stays built while another tab is shown (see `ContentView.tabStack`).
// When something it shows changes elsewhere (a write to the archive, the app
// coming back to the front), a tab that is shown reloads at once. A hidden tab
// does no work: it only notes that it is stale, and reloads once when it is
// shown again, however many changes arrived in between.

/// Whether a tab that stays built behind other tabs has to reload.
struct TabRefresh: Equatable {

    /// Something the tab shows changed while the tab was hidden.
    private(set) var isStale = false

    /// Something the tab shows has changed. True when the tab should reload
    /// now, because it is shown; a hidden tab only becomes stale.
    mutating func changed(isActive: Bool) -> Bool {
        if isActive { return true }
        isStale = true
        return false
    }

    /// The tab was shown or hidden. True once, when a stale tab is shown.
    mutating func activeChanged(to isActive: Bool) -> Bool {
        guard isActive, isStale else { return false }
        isStale = false
        return true
    }
}

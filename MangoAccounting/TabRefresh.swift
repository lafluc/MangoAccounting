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

/// The value a tab last computed while it was shown, handed out again while the
/// tab is hidden. A tab that stays built behind another one still evaluates its
/// body when the data it reads changes; with this cache that evaluation reuses
/// the last result instead of repeating heavy work nobody sees. Keep it in
/// `@State`, so the same object lives as long as the view.
final class ShownValueCache<Key: Equatable, Value> {
    private var key: Key?
    private var value: Value?

    /// The cached value while hidden and computed for the same `key`;
    /// otherwise `compute()`, which also replaces the cached value.
    func value(for key: Key, isActive: Bool, compute: () -> Value) -> Value {
        if !isActive, self.key == key, let value { return value }
        let fresh = compute()
        self.key = key
        value = fresh
        return fresh
    }
}

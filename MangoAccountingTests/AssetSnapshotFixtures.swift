//
//  AssetSnapshotFixtures.swift
//  MangoAccountingTests
//
//  Extra assets for the asset screens' snapshots, on top of ScreenSnapshotTests'
//  seed: one recorded before 2.0 (no class, no first-year rule).
//
//  Each extra asset lives in a scratch child context of the fixture's store,
//  never saved, so the screens rendered after it do not show it: the annual
//  report fetches every asset in the fixture's context, unsaved ones included.
//

import CoreData
import Foundation
@testable import MangoAccounting

@MainActor
enum AssetSnapshotFixtures {

    /// Kept alive for the whole run: a managed object does not retain its
    /// context, and the editor reads the asset while it is rendered.
    private static var scratchContexts: [NSManagedObjectContext] = []

    /// A camera stored the way 1.x stored it: a 30 % rate and no class.
    static func legacyAsset(in context: NSManagedObjectContext, fixture: SnapshotFixture) -> AssetItem {
        let scratch = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        scratch.parent = context
        scratchContexts.append(scratch)
        let item = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: scratch) as! AssetItem
        item.id = UUID()
        item.name = "Sony FX3 (recorded in 1.x)"
        item.purchasePrice = 4_800
        item.originalPrice = 4_800
        item.currencyCode = "CHF"
        item.depreciationRate = 30
        item.isLinear = false
        item.purchaseDate = fixture.date(-2, 9, 12)
        return item
    }
}

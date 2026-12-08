//
//  AssetSnapshotFixtures.swift
//  MangoAccountingTests
//
//  Extra assets for the asset screens' snapshots, on top of ScreenSnapshotTests'
//  seed: one recorded before 2.0 (no class, no first-year rule).
//

import CoreData
import Foundation
@testable import MangoAccounting

@MainActor
enum AssetSnapshotFixtures {

    /// A camera stored the way 1.x stored it: a 30 % rate and no class.
    static func legacyAsset(in context: NSManagedObjectContext, fixture: SnapshotFixture) -> AssetItem {
        let item = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: context) as! AssetItem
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

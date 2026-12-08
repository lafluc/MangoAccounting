//
//  AssetSnapshotFixtures.swift
//  MangoAccountingTests
//
//  Extra assets for the asset screens' snapshots, on top of ScreenSnapshotTests'
//  seed: one recorded before 2.0 (no class, no first-year rule), a vehicle
//  whose price includes VAT, and a vehicle in use since before the private
//  share's rate changed in January 2022.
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

    /// A van with the flat private share, its price entered including VAT.
    static func vehicleWithVAT(in context: NSManagedObjectContext, fixture: SnapshotFixture) -> AssetItem {
        let scratch = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        scratch.parent = context
        scratchContexts.append(scratch)
        let item = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: scratch) as! AssetItem
        item.id = UUID()
        item.name = "VW Caddy Cargo"
        item.purchasePrice = 34_592
        item.originalPrice = 34_592
        item.currencyCode = "CHF"
        item.depreciationRate = 40
        item.isLinear = false
        item.assetClass = AssetClass.vehicle.rawValue
        item.depreciationRule = .fullYear
        item.purchaseDate = fixture.date(0, 1, 15)
        item.privateUseFlatRate = true
        item.purchasePriceIncludesVAT = true
        return item
    }

    /// A car with the flat private share, bought in March 2021 and still in
    /// use: the editor states today's rate and lists the months before 2022
    /// at the earlier one (`VehiclePrivateShareRates`).
    static func vehicleBefore2022(in context: NSManagedObjectContext) -> AssetItem {
        let scratch = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        scratch.parent = context
        scratchContexts.append(scratch)
        let item = NSEntityDescription.insertNewObject(forEntityName: "AssetItem", into: scratch) as! AssetItem
        item.id = UUID()
        item.name = "Škoda Octavia Combi"
        item.purchasePrice = 36_000
        item.originalPrice = 36_000
        item.currencyCode = "CHF"
        item.depreciationRate = 40
        item.isLinear = false
        item.assetClass = AssetClass.vehicle.rawValue
        item.depreciationRule = .fullYear
        var bought = DateComponents()
        bought.year = 2021
        bought.month = 3
        bought.day = 10
        bought.hour = 10
        item.purchaseDate = FiscalCalendar.calendar.date(from: bought)
        item.privateUseFlatRate = true
        return item
    }
}

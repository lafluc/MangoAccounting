import Foundation
import CoreData

extension AssetItem {
    @nonobjc public class func fetchRequest() -> NSFetchRequest<AssetItem> {
        return NSFetchRequest<AssetItem>(entityName: "AssetItem")
    }

    @NSManaged public var id: UUID?
    @NSManaged public var name: String?
    @NSManaged public var purchaseDate: Date?
    @NSManaged public var purchasePrice: Double
    @NSManaged public var depreciationRate: Double
    @NSManaged public var isLinear: Bool
    @NSManaged public var currencyCode: String?
    @NSManaged public var originalPrice: Double

    // MARK: Added in 2.0

    /// Raw value of `AssetClass`; nil for assets recorded before 2.0, whose class
    /// is inferred from the rate (see `effectiveClass`).
    @NSManaged public var assetClass: String?
    /// Day the asset left the business; nil while it is in use.
    @NSManaged public var disposalDate: Date?
    /// Raw value of `AssetDisposalKind` ("sale", "scrapped", "privateWithdrawal").
    @NSManaged public var disposalKind: String?
    /// Sale price, or market value for a transfer into private use, in CHF.
    @NSManaged public var disposalProceeds: Double
    /// Vehicles only: deduct the ESTV flat private share (a rate of the
    /// purchase price per month, at least a minimum per month; the rates by
    /// month are in `VehiclePrivateShareRates`).
    @NSManaged public var privateUseFlatRate: Bool
    @NSManaged public var notes: String?
    @NSManaged public var createdAt: Date?
    /// Raw value of `FirstYearDepreciationRule` this asset is depreciated
    /// under, fixed when the asset is recorded so a later change of the
    /// setting cannot rewrite years already filed. Nil for assets recorded
    /// before 2.0, which were all depreciated with the full-year rule.
    @NSManaged public var firstYearRule: String?
    /// Vehicles with the flat private share: whether `purchasePrice` includes
    /// VAT. The ESTV takes the share from the price excluding VAT, so the VAT
    /// is then taken out of the price for the share only; depreciation keeps
    /// using the price as entered. NO for every asset stored before the flag
    /// existed, so their figures stay as they were.
    @NSManaged public var purchasePriceIncludesVAT: Bool
}

extension AssetItem: Identifiable {}

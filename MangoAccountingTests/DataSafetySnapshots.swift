//
//  DataSafetySnapshots.swift
//  MangoAccountingTests
//
//  Screens that show how stored figures are protected: the year-end figures
//  of a year whose following year is closed, and the notice about the parts
//  of a 1.2 address that the conversion did not take over.
//

import SwiftUI
@testable import MangoAccounting

extension ReportSnapshots {

    /// The balance-sheet card of last year while this year is closed: the
    /// figures on 31 December are locked, because this year starts from
    /// them, and last year's opening values stay editable.
    static func followingYearClosedCard(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        let year = fixture.year - 1
        let report = AnnualReportBuilder(
            year: year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
        let editor = ReportBalanceEditor(year: year, store: stores.balance, isLocked: false, isFollowingYearClosed: true)
        return AnyView(ScrollView {
            ReportBalanceInputsCard(report: report, editor: editor).padding(24)
        })
    }
}

enum SettingsSnapshots {

    static let suiteName = "MangoSettingsSnapshots"

    /// The Business section after the conversion of a 1.2 address left a
    /// contact line and a post box out. The settings live in a suite of
    /// their own, so no other screen shows the notice.
    static func addressNotice(for fixture: SnapshotFixture) -> AnyView {
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(fixture.language, forKey: AppLanguage.storageKey)
        let legacy = "z.Hd. Frau Muster\nHauptstrasse 10, Postfach, 8000 Zürich"
        let converted = SwissAddress(parsingLegacy: "Mango Studio", address: legacy)
        let values = [
            "name": "Luc Muster", "firmName": "Mango Studio", "street": converted.street,
            "buildingNumber": converted.buildingNumber, "postalCode": converted.postalCode,
            "town": converted.town, "countryCode": converted.countryCode,
        ]
        for (key, value) in values {
            defaults.set(value, forKey: key)
        }
        defaults.set(
            UserSettings.addressPartsLeftOut(legacy: legacy, converted: converted).joined(separator: "\n"),
            forKey: UserSettings.addressPartsLeftOutKey
        )
        return AnyView(Form { BusinessSettingsSection() }.formStyle(.grouped).defaultAppStorage(defaults))
    }
}

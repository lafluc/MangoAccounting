//
//  DataSafetySnapshots.swift
//  MangoAccountingTests
//
//  Screens that show how stored figures are protected: the year-end figures
//  of a year whose following year is closed, the opening receivables of a
//  year whose previous year is closed and ends on them, and the notice about
//  the parts of a 1.2 address that the conversion did not take over.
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

    /// The balance-sheet card of this year while last year is closed without
    /// year-end figures of its own: this year starts from its opening values,
    /// and the receivables among them are locked, because last year's
    /// revenue counts them. The other opening values stay editable.
    static func previousYearClosedCard(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        let year = fixture.year
        stores.balance.set(nil, for: year - 1)
        var current = stores.balance.inputs(for: year) ?? BalanceSheetInputs()
        current.setLines([BalanceSheetLine(name: "PostFinance Geschäftskonto", amount: 12_000)], for: .liquidAssets, opening: true)
        current.setLines([
            BalanceSheetLine(name: "Velo Huber GmbH", note: "Rechnung aus Excel vom 15.12.", amount: 2_400, kind: .customer),
        ], for: .otherReceivables, opening: true)
        stores.balance.set(current, for: year)
        let editor = ReportBalanceEditor(year: year, store: stores.balance, isLocked: false, isPreviousYearClosed: true)
        return AnyView(ScrollView {
            ReportBalanceInputsCard(report: report(year, stores: stores, fixture: fixture), editor: editor).padding(24)
        })
    }

    /// The balance-sheet card of this year when its stored figures cannot be
    /// read while last year, closed without year-end figures of its own,
    /// ends on them: the card names the year to reopen before a start-over.
    static func previousYearBlocksStartOverCard(for fixture: SnapshotFixture) -> AnyView {
        let stores = stores(for: fixture)
        let year = fixture.year
        stores.balance.set(nil, for: year - 1)
        let defaults = stores.balance.defaults
        var members = Dictionary(
            uniqueKeysWithValues: (JSONObjectSlices.members(of: defaults.data(forKey: BalanceSheetStore.storageKey) ?? Data("{}".utf8)) ?? [])
                .map { ($0.key, $0.value) }
        )
        members[FiscalCalendar.yearText(year)] = Data(#"{"openingOtherReceivables":"zweitausendvierhundert"}"#.utf8)
        defaults.set(JSONObjectSlices.object(members), forKey: BalanceSheetStore.storageKey)
        let editor = ReportBalanceEditor(year: year, store: stores.balance, isLocked: false, isPreviousYearClosed: true)
        return AnyView(ScrollView {
            ReportBalanceInputsCard(report: report(year, stores: stores, fixture: fixture), editor: editor).padding(24)
        })
    }

    private static func report(_ year: Int, stores: Stores, fixture: SnapshotFixture) -> AnnualReport {
        AnnualReportBuilder(
            year: year,
            transactions: Array(fixture.transactions.values),
            assets: Array(fixture.assets.values),
            invoices: stores.documents.listDocuments(),
            balanceStore: stores.balance,
            identity: identity,
            generatedAt: fixture.date(0, 11, 22)
        ).build()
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

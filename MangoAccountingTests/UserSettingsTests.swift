//
//  UserSettingsTests.swift
//  MangoAccountingTests
//
//  The one-time split of the free-text business address into the structured
//  fields the QR-bill needs.
//

import Foundation
import Testing
@testable import MangoAccounting

@Suite("Settings address migration")
struct SettingsAddressMigrationTests {

    @Test("the legacy free-text address fills the empty structured fields once")
    func migrates() throws {
        let parsed = try #require(UserSettings.migratedAddress(
            legacy: "Musterweg 2\n8000 Zürich", name: "Luc", current: SwissAddress(), alreadyMigrated: false
        ))
        #expect(parsed.street == "Musterweg")
        #expect(parsed.buildingNumber == "2")
        #expect(parsed.postalCode == "8000")
        #expect(parsed.town == "Zürich")
        #expect(parsed.countryCode == "CH")
    }

    @Test("nothing is migrated twice, over existing fields, or from empty text")
    func leavesAlone() {
        #expect(UserSettings.migratedAddress(
            legacy: "Musterweg 2, 8000 Zürich", name: "", current: SwissAddress(), alreadyMigrated: true
        ) == nil)
        #expect(UserSettings.migratedAddress(
            legacy: "Musterweg 2, 8000 Zürich", name: "",
            current: SwissAddress(town: "Bern"), alreadyMigrated: false
        ) == nil)
        #expect(UserSettings.migratedAddress(
            legacy: "  ", name: "", current: SwissAddress(), alreadyMigrated: false
        ) == nil)
    }
}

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

@Suite("Address parts left out by the 1.2 conversion")
struct LegacyAddressNoticeTests {

    @Test("the conversion names a contact line and a post box it did not take over")
    func partsLeftOut() throws {
        let legacy = "z.Hd. Frau Muster\nHauptstrasse 10, Postfach, 8000 Zürich"
        let converted = try #require(UserSettings.migratedAddress(
            legacy: legacy, name: "Muster GmbH", current: SwissAddress(), alreadyMigrated: false
        ))
        #expect(converted.street == "Hauptstrasse")
        #expect(converted.buildingNumber == "10")
        #expect(converted.postalCode == "8000")
        #expect(converted.town == "Zürich")
        #expect(UserSettings.addressPartsLeftOut(legacy: legacy, converted: converted) == ["z.Hd. Frau Muster", "Postfach"])
    }

    @Test("a complete address leaves nothing out, so there is no notice")
    func nothingLeftOut() throws {
        let legacy = "Muster GmbH\nMusterstrasse 12a\n8000 Zürich"
        let converted = try #require(UserSettings.migratedAddress(
            legacy: legacy, name: "Muster GmbH", current: SwissAddress(), alreadyMigrated: false
        ))
        let stored = UserSettings.addressPartsLeftOut(legacy: legacy, converted: converted).joined(separator: "\n")
        #expect(UserSettings.addressNoticeParts(stored: stored).isEmpty)
    }

    @Test("the notice shows the stored parts until the address is edited")
    func noticeCondition() {
        let stored = "z.Hd. Frau Muster\nPostfach"
        #expect(UserSettings.addressNoticeParts(stored: stored) == ["z.Hd. Frau Muster", "Postfach"])
        #expect(UserSettings.addressNoticeParts(stored: "").isEmpty)

        let address = SwissAddress(street: "Hauptstrasse", buildingNumber: "10", postalCode: "8000", town: "Zürich")
        #expect(UserSettings.addressPartsLeftOut(stored: stored, afterEditing: address, to: address) == stored)
        var edited = address
        edited.street = "Hauptgasse"
        #expect(UserSettings.addressPartsLeftOut(stored: stored, afterEditing: address, to: edited).isEmpty)
    }
}

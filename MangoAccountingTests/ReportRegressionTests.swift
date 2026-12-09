//
//  ReportRegressionTests.swift
//  MangoAccountingTests
//
//  Books without a stock of goods and without private use of own goods must
//  print exactly the report they printed before those figures existed. Each
//  fingerprint below is the SHA-256 of every text of the printed report
//  (titles, table cells, notes), recorded with the build before the stock and
//  own-goods figures were added (commit 2e037c7). The one later addition for
//  every book with assets, the summary for ESTV Form 15a, Ziffern 8 m, 8 n
//  and 9 under the asset schedule, is left out of the fingerprint;
//  Form15aAssetSummaryTests cover it. The 2.0 text pass renamed labels
//  (customer receivables, unpaid supplier invoices, assets, the journal
//  note); a comparison of the old and new texts line by line showed that only
//  those labels changed, and the fingerprints were recorded again.
//

import CryptoKit
import Foundation
import Testing
@testable import MangoAccounting

@MainActor
enum ReportFingerprint {

    /// Every text the printed report shows, one block per line, followed by
    /// the threshold revenues.
    static func text(_ report: AnnualReport, includesJournal: Bool = true, rowsOnly: Bool = false) -> String {
        let builder = ReportBlockBuilder(report: report, includesJournal: includesJournal)
        var blocks = builder.build().blocks
        let assetSummary = builder.assetSummaryBlocks()
        if !assetSummary.isEmpty, let range = blocks.firstRange(of: assetSummary) {
            blocks.removeSubrange(range)
        }
        var lines: [String] = blocks.compactMap { block -> String? in
            switch block.content {
            case .row(let row, _):
                return row.cells.map { ([$0.text] + $0.details).joined(separator: " / ") }.joined(separator: " | ")
            case .title(let text), .subtitle(let text), .subheading(let text):
                return rowsOnly ? nil : text
            case .field(let label, let value, _):
                return rowsOnly ? nil : "\(label): \(value)"
            case .sectionTitle(let number, let title, let subtitle):
                return rowsOnly ? nil : "\(number) \(title) – \(subtitle)"
            case .paragraph(let paragraph):
                return rowsOnly ? nil : paragraph.text
            case .contentsEntry(let entry):
                return rowsOnly ? nil : "\(entry.number) \(entry.title)"
            case .signature(let name):
                return rowsOnly ? nil : "Signature: \(name)"
            case .spacer:
                return nil
            }
        }
        lines.append("Revenue: \(report.revenue) / \(report.previousRevenue.map { "\($0)" } ?? "–")")
        return lines.joined(separator: "\n")
    }

    static func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

@Suite("Annual report: books without stock or own-goods use print as before")
@MainActor
struct ReportRegressionTests {

    private func expectFingerprint(_ report: AnnualReport, rowsOnly: Bool = false, _ expected: String,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        let text = ReportFingerprint.text(report, rowsOnly: rowsOnly)
        let hash = ReportFingerprint.sha256(text)
        #expect(hash == expected, "fingerprint \(hash) of:\n\(text)", sourceLocation: sourceLocation)
    }

    @Test("the two-year scenario, 2025 (opening values) and 2026")
    func twoYearScenario() {
        let scenario = TwoYearScenario()
        expectFingerprint(scenario.report(2025), "afaf37972cac7fefe669f2bb654927e5abca1a3bfe5c841cd3879e5fb72a43c8")
        expectFingerprint(scenario.report(2026), "26fb85f0852e2e8023cb8d48aefdd49d358c2e041de8b66ef09344d2cb469e9c")
    }

    @Test("itemised lists with work in progress and a deposit")
    func itemisedWithWorkAndDeposit() {
        let scenario = TwoYearScenario.withWorkAndDeposit()
        expectFingerprint(scenario.report(2025), "511d4da05f51e957892f6b2fad1e6a3bd0e6627fede7dad94fcfb486d9b53c75")
        expectFingerprint(scenario.report(2026), "cc2cd979e8aafa794b57577196a84e38c1868aabc70807e1d0a6d40558020178")
    }

    @Test("a VAT-registered business: every printed figure as before")
    func vatRegisteredFigures() {
        let scenario = TwoYearScenario()
        scenario.identity.vatNumber = "CHE-123.456.788 MWST"
        scenario.identity.isVATRegistered = true
        expectFingerprint(scenario.report(2026), rowsOnly: true, "3ddd838a6a770b930ae034af2fdc3a16e5d35814625ef6dd7b7becb63c72eefd")
    }
}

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
//  Form15aAssetSummaryTests cover it.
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
        expectFingerprint(scenario.report(2025), "a185f74c85dc1718809069f4e31fc432ee20c9e99f4a0fdb6141ef25a888640b")
        expectFingerprint(scenario.report(2026), "98daa50de0e213117b521d97e709c419f18eec1695c8b6dc97d260e6a8a2fc06")
    }

    @Test("itemised lists with work in progress and a deposit")
    func itemisedWithWorkAndDeposit() {
        let scenario = TwoYearScenario.withWorkAndDeposit()
        expectFingerprint(scenario.report(2025), "75277a3b3d640bb6abba009d3d1f328bcd9a830d50d1c0aa0fa1c6988691407e")
        expectFingerprint(scenario.report(2026), "352a6f62d821a93406be60b9268206cc99b200c552f29b2b51fd7e15932553c4")
    }

    @Test("a VAT-registered business: every printed figure as before")
    func vatRegisteredFigures() {
        let scenario = TwoYearScenario()
        scenario.identity.vatNumber = "CHE-123.456.788 MWST"
        scenario.identity.isVATRegistered = true
        expectFingerprint(scenario.report(2026), rowsOnly: true, "8732301f2e203599374e08702c8b0ab7cded83a6d53cab7755f15d411f668d31")
    }
}

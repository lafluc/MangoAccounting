// TransactionKind.swift
//
// The four kinds of ledger entry. Stored as the raw value in
// `TransactionItem.type`; "Income" and "Expense" are the values every earlier
// build wrote, so existing rows map onto the first two cases unchanged.

import SwiftUI

enum TransactionKind: String, CaseIterable, Identifiable, Codable {
    case income = "Income"
    case expense = "Expense"
    /// Money or goods taken out of the business for private use (Privatentnahme).
    case privateWithdrawal = "PrivateWithdrawal"
    /// Private money put into the business (Privateinlage).
    case privateContribution = "PrivateContribution"

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .income: return "Income"
        case .expense: return "Expense"
        case .privateWithdrawal: return "Private Withdrawal"
        case .privateContribution: return "Private Contribution"
        }
    }

    /// Term used in the German annual report and exports.
    var germanLabel: String {
        switch self {
        case .income: return "Einnahme"
        case .expense: return "Ausgabe"
        case .privateWithdrawal: return "Privatentnahme"
        case .privateContribution: return "Privateinlage"
        }
    }

    var symbolName: String {
        switch self {
        case .income: return "arrow.down.circle.fill"
        case .expense: return "arrow.up.circle.fill"
        case .privateWithdrawal: return "person.crop.circle.badge.minus"
        case .privateContribution: return "person.crop.circle.badge.plus"
        }
    }

    /// Income and expenses make up the profit and loss statement; the private
    /// kinds only move equity and never appear in it.
    var isOperating: Bool {
        self == .income || self == .expense
    }

    /// Only operating entries carry a category (and kilometres for car costs).
    var usesCategory: Bool { isOperating }

    /// Whether money flows into the business account with this kind of entry.
    var isInflow: Bool {
        self == .income || self == .privateContribution
    }
}

extension TransactionItem {

    /// Typed access to `type`. Nil only for a value no build ever wrote.
    var kind: TransactionKind? {
        get { type.flatMap(TransactionKind.init(rawValue:)) }
        set { type = newValue?.rawValue }
    }
}

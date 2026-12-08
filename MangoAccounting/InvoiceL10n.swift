// InvoiceL10n.swift
//
// Every word printed on an invoice and on its QR-bill, in the language chosen
// for that invoice: German, English, French or Italian.
//
// This is a code table on purpose, not the app's string catalog: the invoice
// goes to a client, so it follows the invoice's language and never the app's
// interface language (which may be the Upper Franconian dialect).
//
// The QR-bill headings are the ones listed in the SIX Swiss Implementation
// Guidelines for the QR-bill v2.4, Annex C ("Multilingual glossary").

import Foundation

struct InvoiceL10n: Hashable {

    /// The languages an invoice can be written in.
    enum Language: String, CaseIterable, Identifiable, Codable {
        case de, en, fr, it

        var id: String { rawValue }

        /// The language's name in that language, for pickers.
        var nativeName: String {
            switch self {
            case .de: return "Deutsch"
            case .en: return "English"
            case .fr: return "Français"
            case .it: return "Italiano"
            }
        }
    }

    let language: Language

    init(_ language: Language) {
        self.language = language
    }

    /// The table for a stored language code; German for anything unknown,
    /// which is what a 1.x invoice (always German) decodes to as well.
    init(code: String) {
        self.init(Language(rawValue: code) ?? .de)
    }

    private func pick(_ de: String, _ en: String, _ fr: String, _ it: String) -> String {
        switch language {
        case .de: return de
        case .en: return en
        case .fr: return fr
        case .it: return it
        }
    }

    // MARK: - Letter

    /// "Rechnung", also the word before the number in the QR-bill message.
    var documentTitle: String { pick("Rechnung", "Invoice", "Facture", "Fattura") }

    /// "Rechnung RE-20261122".
    func title(number: String) -> String {
        let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? documentTitle : "\(documentTitle) \(trimmed)"
    }

    var invoiceDate: String { pick("Rechnungsdatum", "Invoice date", "Date de facture", "Data della fattura") }
    var serviceDate: String { pick("Leistungsdatum", "Date of service", "Date de la prestation", "Data della prestazione") }
    var servicePeriod: String { pick("Leistungszeitraum", "Service period", "Période de prestation", "Periodo di prestazione") }
    var dueDate: String { pick("Zahlbar bis", "Due date", "Échéance", "Scadenza") }
    var paymentTerm: String { pick("Zahlungsfrist", "Payment term", "Délai de paiement", "Termine di pagamento") }

    /// The payment term as printed in the date block: "30 Tage", "sofort".
    func termDays(_ days: Int) -> String {
        if days <= 0 { return pick("sofort", "immediate", "immédiat", "immediato") }
        if days == 1 { return pick("1 Tag", "1 day", "1 jour", "1 giorno") }
        return pick("\(days) Tage", "\(days) days", "\(days) jours", "\(days) giorni")
    }

    /// "01.10.2026 – 31.10.2026".
    func period(from start: Date, to end: Date) -> String {
        "\(SwissFormat.date(start)) – \(SwissFormat.date(end))"
    }

    // MARK: - Line items

    var positionHeader: String { pick("Pos.", "No.", "Pos.", "Pos.") }
    var descriptionHeader: String { pick("Beschreibung", "Description", "Désignation", "Descrizione") }
    var quantityHeader: String { pick("Menge", "Qty", "Quantité", "Quantità") }
    var unitHeader: String { pick("Einheit", "Unit", "Unité", "Unità") }
    var unitPriceHeader: String { pick("Preis", "Price", "Prix", "Prezzo") }
    var vatRateHeader: String { pick("MWST", "VAT", "TVA", "IVA") }

    /// The amount column, with its currency: "Betrag CHF".
    func amountHeader(currency: String) -> String {
        pick("Betrag \(currency)", "Amount \(currency)", "Montant \(currency)", "Importo \(currency)")
    }

    // MARK: - Totals and notes

    var subtotal: String { pick("Zwischentotal", "Subtotal", "Sous-total", "Subtotale") }

    /// "MWST 8.1 % auf 4’830.00" — rate and base already formatted.
    func vatLine(rate: String, base: String) -> String {
        pick("MWST \(rate) auf \(base)", "VAT \(rate) on \(base)", "TVA \(rate) sur \(base)", "IVA \(rate) su \(base)")
    }

    /// "Total CHF".
    func total(currency: String) -> String {
        pick("Total \(currency)", "Total \(currency)", "Total \(currency)", "Totale \(currency)")
    }

    /// Printed by an issuer who is not VAT-registered and has the note switched
    /// on. Art. 10 Abs. 2 MWSTG lists the grounds for exemption from the tax
    /// liability; Art. 27 forbids showing VAT without being registered.
    var notVATRegistered: String {
        pick(
            "Nicht MWST-pflichtig (Art. 10 Abs. 2 MWSTG).",
            "Not liable for Swiss VAT (Art. 10 para. 2 VAT Act).",
            "Non assujetti à la TVA (art. 10, al. 2, LTVA).",
            "Non assoggettato all’IVA (art. 10 cpv. 2 LIVA)."
        )
    }

    /// "Zahlbar innert 30 Tagen, bis zum 20.12.2026."
    func paymentTerms(days: Int, dueDate: Date) -> String {
        let date = SwissFormat.date(dueDate)
        if days <= 0 {
            return pick("Zahlbar sofort.", "Payable immediately.", "Payable immédiatement.", "Pagabile immediatamente.")
        }
        if days == 1 {
            return pick(
                "Zahlbar innert 1 Tag, bis zum \(date).",
                "Payable within 1 day, by \(date).",
                "Payable dans un délai d’un jour, au plus tard le \(date).",
                "Pagabile a 1 giorno, entro il \(date)."
            )
        }
        return pick(
            "Zahlbar innert \(days) Tagen, bis zum \(date).",
            "Payable within \(days) days, by \(date).",
            "Payable dans les \(days) jours, au plus tard le \(date).",
            "Pagabile a \(days) giorni, entro il \(date)."
        )
    }

    /// Label before the enterprise number: "UID" (IDE in French, IDI in Italian).
    var uidLabel: String { pick("UID", "UID", "IDE", "IDI") }

    /// Label before the VAT number ("CHE-123.456.789 MWST").
    var vatNumberLabel: String { pick("MWST-Nr.", "VAT No.", "N° TVA", "N. IVA") }

    var phoneLabel: String { pick("Tel.", "Phone", "Tél.", "Tel.") }

    /// "Seite 1 von 2".
    func page(_ number: Int, of count: Int) -> String {
        pick("Seite \(number) von \(count)", "Page \(number) of \(count)",
             "Page \(number) sur \(count)", "Pagina \(number) di \(count)")
    }

    /// Suggested text above the line items of a new invoice.
    var defaultIntroduction: String {
        pick(
            "Besten Dank für Ihren Auftrag. Nachfolgend die Abrechnung der erbrachten Leistungen.",
            "Thank you for your order. Please find below the invoice for the services provided.",
            "Merci pour votre mandat. Vous trouverez ci-dessous le décompte des prestations fournies.",
            "Grazie per il Suo incarico. Di seguito trova il conteggio delle prestazioni fornite."
        )
    }

    /// Suggested closing text of a new invoice.
    var defaultClosing: String {
        pick(
            "Vielen Dank für die gute Zusammenarbeit.",
            "Thank you for the good collaboration.",
            "Merci pour la bonne collaboration.",
            "Grazie per la buona collaborazione."
        )
    }

    /// Unstructured message of the QR-bill: "Rechnung RE-20261122".
    func qrMessage(number: String) -> String {
        title(number: number)
    }

    // MARK: - QR-bill (SIX IG v2.4, Annex C)

    var paymentPart: String { pick("Zahlteil", "Payment part", "Section paiement", "Sezione pagamento") }
    var receipt: String { pick("Empfangsschein", "Receipt", "Récépissé", "Ricevuta") }
    var accountPayableTo: String {
        pick("Konto / Zahlbar an", "Account / Payable to", "Compte / Payable à", "Conto / Pagabile a")
    }
    var reference: String { pick("Referenz", "Reference", "Référence", "Riferimento") }
    var additionalInformation: String {
        pick("Zusätzliche Informationen", "Additional information",
             "Informations supplémentaires", "Informazioni supplementari")
    }
    var payableBy: String { pick("Zahlbar durch", "Payable by", "Payable par", "Pagabile da") }
    var payableByNameAddress: String {
        pick("Zahlbar durch (Name/Adresse)", "Payable by (name/address)",
             "Payable par (nom/adresse)", "Pagabile da (nome/indirizzo)")
    }
    var currency: String { pick("Währung", "Currency", "Monnaie", "Valuta") }
    var amount: String { pick("Betrag", "Amount", "Montant", "Importo") }
    var acceptancePoint: String { pick("Annahmestelle", "Acceptance point", "Point de dépôt", "Punto di accettazione") }
    var separateBeforePayingIn: String {
        pick("Vor der Einzahlung abzutrennen", "Separate before paying in",
             "A détacher avant le versement", "Da staccare prima del versamento")
    }
}

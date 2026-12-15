# German glossary for MangoAccounting

Rules for every `de` value: informal "du" (never Sie/Ihr/Ihnen as the form of address), Swiss
spelling (`ss`, never `ß`), one German term per concept. Where the ESTV forms
(Form 15a "Vereinfachte Buchführung" and the 15b 2026 instructions) name a concept, the form's
term is used. The Oberfränkisch (`frk`) values follow the same terms in dialect spelling.

| English term (catalog key) | German term | Note |
| --- | --- | --- |
| transaction, booking | Buchung / Buchungen | Never "Eintrag" for a transaction. |
| receipt, voucher | Beleg / Belege | Never "Quittung". The legal term is "Beleg" (Art. 957a OR). |
| invoice | Rechnung / Rechnungen | Invoices the user issues. |
| cancelled invoice | Storno / storniert | |
| archive | Archiv | Archived PDFs and receipts. |
| asset, Assets (tab) | Anlage / Anlagen | Never "Inventar", never "Sachanlagen". The balance-sheet line reads "Anlagen (Anlageverzeichnis)" in the app and "Anlagen gemäss Anlageverzeichnis" in the PDF. |
| asset register | Anlageverzeichnis | |
| fiscal year | Geschäftsjahr | The ESTV form uses "Geschäftsjahr". |
| annual report | Jahresrechnung | Balance sheet, income statement and appendices. |
| balance sheet | Bilanz | |
| income statement | Erfolgsrechnung | The ESTV form's term. |
| revenue | Ertrag | In lists of totals. |
| expenses | Aufwand | |
| Car Expenses (category) | Fahrzeugaufwand | Display only; the stored name stays "Car Expenses". |
| change log | Änderungsprotokoll | Never "Änderungsverlauf". |
| customer receivables | Kundenguthaben | The ESTV form's term for open customer claims. Used everywhere (income-statement row, balance-sheet line, section and list titles, app and PDF). Never "offene Forderungen", "Forderungen aus Lieferungen und Leistungen" or "Debitorenliste". |
| other receivables | Forderungen | General term for money owed to the business. |
| unpaid supplier invoices | Unbezahlte Lieferantenrechnungen | Singular: Lieferantenrechnung. Used everywhere: app, PDF, and the column names of the data export. Never "Verbindlichkeiten aus Lieferungen und Leistungen" or "Kreditoren". |
| liabilities | Fremdkapital (Total Fremdkapital); the line Loans and other liabilities: Darlehen und übrige Verbindlichkeiten | Wording of Art. 959a OR. "Schulden" only in running text and in the title "Guthaben und Schulden", which follows ESTV Wegleitung 15b. |
| private withdrawal | Privatentnahme | |
| private share (of expenses) | Privatanteil | The ESTV form's term. |
| depreciation | Abschreibung / Abschreibungen | |
| depreciation rate | Abschreibungssatz | |
| inventory of goods and materials | Vorräte | The ESTV form's term; the compliance lane adds the strings. |
| private use of own goods | Naturalbezüge | Form 15a, Ziffer 1 b. One item: Naturalbezug. |
| revenue threshold, VAT threshold | Umsatzschwelle, MWST-Schwelle | The app's texts; the printed report keeps the ESTV wording "Umsatzgrenze der MWST-Pflicht". |
| dashboard | Übersicht | |
| settings | Einstellungen | |
| cash | Kasse / Kassenbestand | "Bank und Kasse"; "Flüssige Mittel" for liquid assets. |
| close the year | Jahr abschliessen | Swiss spelling `ss`. |
| reopen the year | Jahr wieder öffnen | |
| change-log entry | Eintrag | An entry of the change log covers assets, invoices, archive and years too, so never "Buchung". |
| tax office | Steuerverwaltung | The wording of the 15b 2026 instructions. Never "Steueramt" or "Steuerbehörde". |
| bookkeeping | Buchführung | The ESTV form's word. Never "Buchhaltung". |
| vehicle costs | Fahrzeugaufwand | Same word as the category. Never "Fahrzeugkosten". |
| archive (tab label "Saved") | Archiv | The tab label and the window title use the same word. |
| total expenses (dashboard, ledger) | Total Ausgaben | Cash basis, next to "Total Einnahmen". |
| total operating expenses (income statement) | Total Aufwand | Next to "Total Ertrag". |

## Oberfränkisch (`frk`) spellings

One spelling per word in every `frk` value. These are the spellings of version 1.2. The
`update_localizations.py --check` run flags the variants in the right-hand column.

| German word | frk spelling | Variants to avoid |
| --- | --- | --- |
| Geschäftsjahr | Gschäftsjohr | Geschäftsjahr, Gschäftsjahr, Geschäftsjohr |
| Jahr (also in compounds) | Johr (Johresanfang, Johresend) | Jahr, Jahres- |
| Jahresrechnung | Johresrechnung / Johresrechnunga | Jahresrechnung, Jahresrechnungen |
| Rechnung | Rechnung / Rechnunga (plural) | Rechnungen |
| unbezahlt, Lieferantenrechnung | unzahlt (Unzahlte Lieferantnrechnunga); Lieferantnrechnung / Lieferantnrechnunga (plural) | unbezahlt, Lieferantenrechnung |
| Buchung | Buchung / Buchunga (plural) | Buchungen |
| Datei | Datei / Datein (plural) | Dateien, Dateia |
| Anlage | Anlach / Anlagn (plural; also Anlagn for Anlagevermögen) | Anlage, Anlagen, Anlachen, Anlachn |
| Geschäft (also in compounds) | Gschäft (Gschäftsbücher, Gschäftsfahrzeug) | Geschäft |
| nicht | ned | net |
| Ware, Waren- | Waar, Waar- (Waar- und Materialaufwand) | Warn-, Waren |
| Änderung (also in compounds) | Änderung / Änderunga (plural); Änderungsprotokoll, Belegänderung | Ändrung, Ändrunga, Ändrungsprotokoll, Belegändrung, Änderungen |
| kein, keine, keiner | ka before a singular noun (Ka Beleg, ka gültiges PDF); kane before a plural noun or on its own (Kane Buchunga; wenn's kane gibt; None: Kane); kaner for keiner, by the same pattern (mit kaner Rechnung) | Kei, Kaa, Kaane, Kaaner |
| wird, wurde (singular, present) | werd (Die Änderung werd protokolliert) | wird, wärd |
| abgeschlossen (plural and after an article or "in am": abgschlossna; predicative: abgschlossn; neuter after "a": abgschlossens) | abgschlossna Gschäftsjohr, vo de abgschlossna Gschäftsjohr, im abgschlossna Gschäftsjohr | abgeschlossen, abgeschlossenen, abgschlossnen |
| von (before an article) | vo de (plural), vo der / vo da / vo dera (singular) | von, von die, vo dä |

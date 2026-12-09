# Changelog

All notable changes to MangoAccounting are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the version
numbers follow the app's version in About and in the Finder.

MangoAccounting is a bookkeeping aid for one kind of user: a Swiss sole
proprietor with simplified bookkeeping (Art. 957 Abs. 2 OR). Where an entry
below names a rule, the app is built to follow that rule as the project has
read it. The app does not give tax or legal advice, and nobody has audited it
against the law. Check the figures with your tax adviser or your tax office.

## [2.0] - 2026-12

### Swiss tax law and the annual report

- The annual report is now a paginated German PDF with the statements that
  ESTV Form 15a asks of a self-employed person with simplified bookkeeping:
  income and expenses (Erfolgsrechnung), assets and liabilities (Bilanz), and
  private withdrawals and private contributions (Privatentnahmen und
  Privateinlagen). It also prints a signature line.
- The report lists the year-end items that Form 15a and its guide ask for:
  open customer invoices (Debitoren), other receivables, suppliers' invoices
  (Kreditoren), loans and other debts. You enter them as itemised lists, line
  by line, and the app prints and exports them.
- The report checks that equity reconciles. It never shows a missing figure
  as a private withdrawal.
- Stock of goods and materials is a year-end list with opening values. The
  balance sheet shows it as an asset, and the income statement shows the change
  in stock (opening stock minus closing stock) as an expense line. The report
  warns when a stock is missing on one of the two dates.
- Goods that you take from your own business for private use (Naturalbezüge)
  are entered per year. They count as revenue and as private withdrawals, as
  Form 15a item 1b describes. They do not count towards the revenue thresholds,
  which is the project's own reading.
- VAT is not guessed. The app does not record VAT on bookings, so for a
  VAT-registered business the figures include the VAT. The report, the footnote
  in the app and the dashboard tooltip say so.
- Depreciation follows ESTV Merkblatt A 1995 (declining-balance standard
  rates; the linear rate is half). Assets have a class with its standard rate,
  and the report prints a depreciation table (Abschreibungstabelle, DBG
  Art. 28). A rate above the standard rate is flagged. You choose whether the
  year of purchase gets a full year's charge or a charge for the months owned.
- Selling, scrapping or taking an asset into private use is recorded as a
  disposal. A sale above or below the book value enters the result as a gain or
  loss, and an asset takes no depreciation charge in its year of disposal.
- The private share of a business vehicle follows ESTV Merkblatt N1: 0.9 % of
  the purchase price per month, at least CHF 150 per month, from 2022. Earlier
  months use the older 0.8 % rate (the table starts in 2007). The share is
  taken from the price without VAT, and shows as a vehicle cost reduction and
  as a private withdrawal.
- Every booking gets a voucher number (Beleg-Nr.) per fiscal year, and each
  booking records a counterparty. The app warns when a year's revenue passes
  CHF 100,000 (VAT liability, MWSTG Art. 10; commercial register entry,
  OR Art. 931) or CHF 500,000 (full bookkeeping, OR Art. 957).
- A fiscal year can be closed. A closed year refuses edits to its bookings,
  assets, year-end figures and archived documents until you reopen it. It also
  keeps the figures it starts from: the year-end figures of the year before
  stay locked, and a change to an invoice that was open on that 31 December
  asks first or is refused.
- The 10-year retention period (OR Art. 958f, DBG Art. 126) is shown per
  document and per year.

### Invoices and QR-bill

- The invoice form is rebuilt with autosave, a client directory, a structured
  address, quantities, units, unit prices and a service period. It checks
  each field as you type.
- Invoices print as Swiss business letters in German, English, French or
  Italian. The language belongs to the invoice, not to the app.
- Registered businesses can enter the VAT rate per line (8.1 %, 2.6 %, 3.8 %
  from 1 January 2024, with the earlier rates kept as a dated table). A
  business that is not registered prints no VAT, as MWSTG Art. 27 requires.
- The payment slip is a Swiss QR-bill built to the SIX Implementation
  Guidelines (version 2.3, and the 2.4 changes that apply from
  14 November 2026): structured addresses only, QR reference for a QR-IBAN,
  creditor reference (SCOR) or no reference for a normal IBAN, the code drawn
  as a vector with the Swiss cross, and the official slip layout and headings
  in the four languages. The form shows each QR-bill problem next to the field
  that causes it, and warns before text is cut off.
- Long invoices run over several pages with a continuation header and
  "Page x of y".

### Archive

- Every archived document stores a SHA-256 fingerprint, in the archive and in
  the change log, and the app checks that the file still matches both.
- Invoices have a payment status (open, overdue, paid, cancelled). You can
  record a payment, a short payment or a cancellation. Open invoices feed the
  receivables on the report and on the dashboard.
- Invoices from 1.x have no recorded status or amount. The app asks you for
  the amount and keeps the status "unknown" until you set it.
- Replaced files are kept, and invoice numbers that were issued are never
  suggested again, even after you delete the invoice.
- The saved-files list filters by type and payment status, and searches by file name and client.

### Ledger

- The ledger lists transactions by fiscal year with filters, totals, a search
  over all fiscal years, and a detail view with the
  history of every change.
- Transactions have four kinds: income, expense, private withdrawal and private
  contribution. Each has a voucher number, a counterparty and an optional
  receipt (photo or PDF). The editor validates as you type and requires an
  exchange rate for a foreign currency.
- Category lists start from Swiss standard categories (oriented on the
  KMU-Kontenrahmen) in German or English, and you can rename, reorder and add
  your own.
- A change log records every create, update and delete of a booking or an
  asset, with the old and new values and, for a receipt, the replaced file.
  You can search the log and export it as CSV.
- The journal and all records can be exported to a folder you choose
  (Export all data in the File menu), so your records stay readable without the
  app. The export names any file it could not read.

### Assets

- The asset list shows one fiscal year at a time, with assets in use and
  disposed assets in separate sections.
- The asset editor shows a live preview of the depreciation, previews a range
  of years, and checks what a change would do to earlier years. It flags a
  purchase or sale that is also booked as an expense or income.

### Dashboard

- The dashboard shows summary cards, open invoices, the revenue thresholds,
  a result trend, a monthly chart, expenses by category and recent
  transactions. You can show or hide each panel from the dashboard or in
  Settings.
- Open invoices come from the archive, and the revenue thresholds use the same
  revenue figure as the annual report.

### Design

- Native macOS forms and sheets throughout, with inline messages that say why a
  button is disabled, tooltips on icon buttons and keyboard shortcuts for the
  main actions. Menu commands (File menu) open the new-booking, new-asset and
  new-invoice sheets.
- A new tab bar, with an editor for the tab order. Hidden tabs keep their state
  and refresh when you show them.
- Amounts use the Swiss number format with the typographic apostrophe
  (1'234.50 shows as 1’234.50), both in lists and in input fields. Input fields
  accept the apostrophe, a space or no separator.
- The ledger no longer loads receipts to draw the paperclip, and hidden tabs
  no longer recompute, so large ledgers open faster.
- Installs that used 1.x keep the dark appearance they had until you change it
  in Settings.

### Languages

- English, German (informal "du", Swiss spelling) and Oberfränkisch for the
  app. One German term is used for each concept (see the glossary in
  `scripts/translations/GLOSSARY.md`).
- The annual report is always in German, because it is the statement you hand
  to the tax office. Invoices and the QR-bill use German, English, French or
  Italian, chosen per invoice.
- Dates, numbers and date pickers follow the Swiss format in every language.

### Data safety and upgrading from 1.x

- Everything you entered in 1.x opens in 2.0: bookings, assets, archived
  documents, invoice drafts, settings and the tab order. The data model change
  is additive, so macOS migrates the database in place. Before the first
  upgrade the app also copies the database next to the original.
- Bookings from 1.x receive voucher numbers by date, once. The change log
  records that migration as one entry.
- A stored value that 2.0 cannot read (for example a year-end figure) is kept
  as it is, shown as unreadable, never as zero, and written back unchanged.
  That fixes a 1.x fault in which one unreadable year made the app read every
  year as empty. For an open year, the report offers to start the year-end
  figures over; the stored value stays as a copy that Export All Data
  includes.
- A change to the archive, to a year-end figure or to whether a year is
  closed is kept only once the change log has recorded it. When the log
  cannot record it, the change is undone and the app says so.
- The free-text business address of 1.x is split into the structured fields
  that the QR-bill needs. Settings names any part that did not fit, such as a
  contact line or a post box, until you edit the address or hide the notice.
- Debug builds and automated tests use their own data container, so they can
  never touch the data of the released app. The released app keeps its bundle
  identifier, which is what keeps your data in place.
- If the database cannot be opened, the recovery screen offers to retry, to
  show the backup in Finder, to quit, or to back up the data and start fresh.
  It never deletes the database.

## [1.2] - 2026-09-30

### Added

- The app's releases are published on GitHub under a stable download link,
  with install instructions for the macOS 15 first-launch steps.

### Fixed

- The transaction Add button and the Duplicate action work again.
- Stacked alerts no longer swallow each other.
- Whole rows are clickable, and four tabs have a navigation container.
- Every screen and control is covered by UI tests.

## [1.1] - 2026-08-26

### Added

- Invoices can be edited and re-exported from the archive. Each invoice is
  saved with an editable sidecar file.
- Suggestions for previously used transaction titles.
- An adaptive light and dark palette with an appearance setting.
- Complete German and Oberfränkisch translations.
- A release build script, and hardened runtime, which notarisation requires.

### Changed

- Version numbers now change with every release. They stayed at 1.0 (build 1)
  across earlier builds.

### Fixed

- Depreciation, the pinned fiscal year and one-time rounding of money.
- The asset editor no longer corrupts the asset it opens.
- A failed database load no longer destroys the database, and a failed save
  rolls back and reports.
- A corrupt archive index no longer orphans saved documents.
- Several validation, layout and tab-order faults found by driving the app.

## [1.0] - 2026-08-26

First version: transactions with receipts, assets with depreciation, an annual
report (Erfolgsrechnung and Bilanz) as PDF, invoices with a Swiss QR payment
code, a document archive, a dashboard, and settings, in English, German and
Oberfränkisch.

[2.0]: https://github.com/lafluc/MangoAccounting/compare/v1.2...v2.0
[1.2]: https://github.com/lafluc/MangoAccounting/releases/tag/v1.2

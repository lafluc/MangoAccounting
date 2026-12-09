# Changelog

All notable changes to MangoAccounting are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the version
numbers follow the app's version in About and in the Finder.

MangoAccounting is a bookkeeping aid for one kind of user: a Swiss sole
proprietor with simplified bookkeeping (Art. 957 Abs. 2 of the Swiss Code of
Obligations). Where an entry below names a rule, the app is built to follow that
rule as the project has read it. The app does not give tax or legal advice, and
nobody has audited it against the law. Check the figures with your tax adviser
or your tax office.

## [2.0] - 2026-12

Version 2.0 rebuilds MangoAccounting around the annual report that you attach to
your tax return. It adds the figures and lists that the tax forms ask for,
invoices with a Swiss QR-bill, an archive (the Saved tab) with the payment
status of invoices, a change log, and fiscal years that you can close.
MangoAccounting is a bookkeeping aid, not tax or legal advice: check the figures
with your tax adviser or your tax office.

### Before you update

- **Back up your data first.** Quit MangoAccounting, then copy its data folder
  or make a Time Machine backup. The
  [README](https://github.com/lafluc/MangoAccounting#backing-up) says where the
  data folder is and how to open it.
- **Do not open your data with 1.x after the update.** 2.0 converts your data. A
  1.x version opens the converted data without asking, and it permanently
  removes what only 2.0 stores: the change log, the voucher numbers, the client
  or supplier of each transaction, the classes and disposals of assets, the
  payment status of invoices and the year-end lists.
- **To go back to 1.x,** quit the app, restore the backup that you made before
  the update, then install 1.x. Everything that you entered in 2.0 is lost.
  Without such a backup, you can put back the before-upgrade copy, which 2.0
  makes of the database before converting it. The before-upgrade copy holds only
  the database as it was before the update: the transactions with their
  receipts, and the assets. The
  [README](https://github.com/lafluc/MangoAccounting#going-back-to-1x) describes
  both ways.

### Abbreviations in these notes

Laws are cited the Swiss way, by article (Art.) and paragraph (Abs.): "Art. 957
Abs. 2 OR" means article 957, paragraph 2 of the OR. OR is the Swiss Code of
Obligations, MWSTG the Federal Act on Value Added Tax (VAT), MWSTV the VAT
Ordinance, and DBG the Federal Act on Direct Federal Tax. ESTV is the Swiss
Federal Tax Administration, which publishes the tax forms and the leaflets
(Merkblätter) named below.

### Annual report

- **The annual report is a German PDF made for ESTV Form 15a,** the
  questionnaire for self-employed people with simplified bookkeeping, which you
  file with your tax return. The PDF has numbered pages. It contains the income
  statement (Erfolgsrechnung), the balance sheet (Bilanz), the private
  withdrawals and private contributions (Privatentnahmen und Privateinlagen)
  with the reconciliation of equity (Eigenkapitalnachweis), the list of assets
  with the depreciation table (Anlageverzeichnis und Abschreibungstabelle), the
  customer receivables, the year-end lists, a logbook (Fahrtenbuch) when you
  recorded kilometres, and a signature line. With "Include journal", the journal
  of all transactions follows as an appendix.
- **The report preview offers Print…,** "Save to Archive", and Export… to a
  folder that you choose. Export Journal… on the Annual Report tab writes the
  journal as a CSV file, a table that spreadsheet apps such as Numbers or Excel
  open.
- **The year picker** on the Annual Report tab offers every year from the first
  to the last year with entries, including a year in between without any
  transactions: its assets still depreciate, and you can still close it.
- **Year-end figures.** On the Annual Report tab you enter the year-end figures
  for 31 December: the bank and cash balance and the year-end lists that the
  ESTV guide to Form 15a (Wegleitung 15b) asks for. You enter each list line by
  line: receivables not invoiced in the app (customer receivables, work in
  progress and other receivables), the stock of goods and materials (the stock,
  for short), unpaid supplier invoices, and loans and other liabilities.
  Invoices from the app that are still open on 31 December count as customer
  receivables by themselves. A year starts from the figures of 31 December of
  the year before; when the year before has none in the app, you enter the
  values of 1 January.
- **Stock.** The balance sheet shows the stock as an asset, and the income
  statement shows the change in stock (the stock at the start minus the stock at
  the end) as an expense. The report asks for a stock only where one is
  expected: after a stock at the start of the year or in an earlier year, or
  when you paid for goods during the year. If the business has no stock, choose
  "Enter None".
- **Equity check.** Equity is what the business owns minus what it owes. The
  report compares the equity at the end of the year, as the balance sheet shows
  it, with the equity at the start plus the result (the profit or loss) and the
  private contributions, minus the private withdrawals. A difference usually
  means that something is missing, such as a private withdrawal or a year-end
  figure. With "Show the difference as private", you can show a difference as a
  private withdrawal or contribution, but only once the bank and cash balance,
  the unpaid supplier invoices, the loans and other liabilities and, where the
  year needs them, the values of 1 January are entered. While one of them is
  missing, the report never shows the difference as private.
- **Goods taken for private use** (Naturalbezüge) are entered per year. They
  count as revenue and as private withdrawals, as Form 15a item 1 b describes.
  They do not count towards the revenue thresholds, which is the project's own
  reading. The report asks for them only after a year in which you entered some,
  and "Enter None" records that there were none.
- **Form 15a items 2 and 3.** Manage Categories opens from the button next to
  Category in the transaction form. There you can mark an expense category as
  "Goods and materials". The report then works out the cost of goods as Form 15a
  item 2 does: the stock at the start (2 a), plus the payments for goods and
  materials (2 b), plus the unpaid supplier invoices for goods at the end (2 c),
  minus the stock at the end and the unpaid supplier invoices for goods at the
  start (2 d), gives the cost of goods (2 e). Item 3, the gross profit, is the
  revenue (item 1 f) minus the cost of goods. For 2 c and 2 d, give the lines of
  unpaid supplier invoices the kind "Goods and materials". The figures appear on
  the Annual Report tab, in the PDF and in the file form-15a.csv of Export All
  Data. They only break down amounts that the income statement already contains,
  so the result does not change.
- **Form 15a items 8 m, 8 n and 9.** Below the depreciation table, the PDF sums
  the assets by the columns of the form's depreciation table (item 9: book value
  at the start, additions, disposals, depreciation and book value at the end).
  It gives the depreciation of vehicles for item 8 m (car costs) and of the
  other assets for item 8 n. Vehicles, machinery, tools, cameras and furniture
  go into their columns. IT, software and other intangible assets, assets with a
  custom rate, and assets from 1.x whose class you have not confirmed go into a
  column "nicht zugeordnet" (not assigned), which you assign on the form
  yourself. The app has no asset class for business property or fittings, so
  these columns stay empty.
- **Checks.** The report lists checks, for example for a missing stock or
  year-end figure, for a depreciation rate above the standard rate, and for an
  expense or income that may record an asset's purchase or sale a second time.
  For information, it also counts the expenses without a client or supplier and
  the expenses without a category: the ESTV guide to Form 15a asks that the
  record of each expense name its recipient and its kind.
- **Retention.** The 10-year retention period (Art. 958f OR, Art. 126 Abs. 3
  DBG) is shown per transaction, per archived document and per year.

### VAT and revenue thresholds

- **Revenue** here means the payments received in the year, plus the customer
  receivables and the work in progress at its end, minus those at its start. The
  app compares each year's figures with three thresholds and warns once one is
  reached:
  - CHF 100’000 of VAT turnover: from here, a business must register for VAT
    (Art. 10 MWSTG). The VAT turnover is the revenue from supplies in
    Switzerland and abroad, so exports and services to foreign clients count.
    It leaves out supplies exempt under Art. 21 Abs. 2 MWSTG, such as medical
    treatment, teaching or renting property, and money that is not payment for
    a supply, such as subsidies or donations (Art. 18 Abs. 2 MWSTG). Mark the
    income categories of such income as "Not VAT turnover" in Manage
    Categories; receivables in the year-end lists can carry the same mark. An
    invoice open at a year end is left out once its payment, booked in such a
    category, is linked to it: Record Payment books the payment linked, or
    links a payment that was booked by hand.
  - CHF 100’000 of revenue: from here, a sole proprietorship must be entered in
    the commercial register (Art. 931 Abs. 1 OR). Liberal professions and
    farmers are exempt unless they run their business in a commercial way.
  - CHF 500’000 of revenue: from here, the simplified bookkeeping that this app
    keeps is no longer enough for the following year (Art. 957 OR).
- The dashboard, the report and the invoice form use the same figures.
- **First year.** When a business starts, the VAT turnover expected in the next
  12 months decides whether it must register for VAT (Art. 9 Abs. 1 MWSTV). When
  you enter "Business started on" in Settings and that date is after 1 January,
  the VAT turnover of that first year is converted to a full year (Art. 9 Abs. 3
  MWSTV). The dashboard and the report show both the recorded and the converted
  figure.
- **VAT liability from 1 January.** For a business that is not registered for
  VAT, the report warns when the VAT turnover of the year before reached CHF
  100’000. The business is then liable for VAT from 1 January (Art. 14 Abs. 3
  MWSTG) and must register with the ESTV within 30 days (Art. 66 Abs. 1 MWSTG).
  In that case the invoice form also warns beside the note that the business is
  not subject to VAT.
- **Registered businesses.** For a business registered for VAT, the VAT
  threshold no longer applies: the dashboard shows the business as registered,
  without a warning, and the report and the PDF leave the VAT threshold out.
- **VAT on invoices.** A registered business can enter the VAT rate per line
  (8.1 %, 2.6 % and 3.8 % from 1 January 2024, with the earlier rates kept as a
  dated table). A business that is not registered prints no VAT, because VAT
  shown on an invoice is owed even without registration (Art. 27 MWSTG).
- **VAT is not split off.** The app records each amount as it was paid, so for a
  registered business every figure includes VAT, while Form 15a asks for the
  revenue and the cost of goods without VAT. The report, the PDF and the
  dashboard say so. As a help, the report adds up the VAT shown on the year's
  invoices from the app; it leaves out invoices in another currency or without
  stored invoice data, and says how many.

### Closed fiscal years

- On the Annual Report tab you can close a fiscal year (Close Year…) once its
  statements are final; the app records when. The year-end figures of a closed
  year are then locked until you reopen it (Reopen Year…). Figures that a closed
  year depends on are locked as well, such as the figures on 31 December of the
  year before.
- Transactions, assets and archived invoices of a closed year stay changeable,
  and the change log records every change. Before a change, the app asks for a
  confirmation or shows a warning. The editors for transactions and assets ask
  first ("Save Anyway"), and the question before a deletion names the closed
  year. The invoice editor, Record Payment and the commands that cancel an
  invoice or change its payment status warn when the change alters the customer
  receivables of a closed year.
- Two other changes are refused until you reopen the year: entering the amount
  of an invoice from 1.x that affects a closed year, and changing an asset's
  depreciation rule for the year of purchase when the change would alter a
  closed year.

### Invoices and QR-bill

- The invoice form is rebuilt, with autosave, a client directory, a structured
  address, quantities, units, unit prices and a service period. It checks each
  field as you type.
- Invoices print as Swiss business letters in German, English, French or
  Italian. The language belongs to the invoice, not to the app.
- The payment slip is a Swiss QR-bill: the payment part with a QR code, built to
  the Implementation Guidelines of SIX, the company that runs the Swiss payment
  infrastructure (version 2.3, and the changes of version 2.4 that apply from 14
  November 2026). The QR-bill uses structured addresses only. An account with a
  QR-IBAN, a special IBAN that banks issue for payments with a reference, always
  uses a QR reference: a 27-digit number that the app builds from the invoice
  number. A normal IBAN uses the international creditor reference, which starts
  with RF (the SCOR reference), or no reference. Both kinds of reference contain
  check digits, which let the bank detect a mistyped reference. The code is
  drawn as a vector with the Swiss cross, and the slip has the official layout
  and headings in the four languages.
- The form shows each QR-bill problem next to the field that causes it, and
  warns before text is cut off.
- Long invoices run over several pages, with a continuation header and "Page x
  of y".

### Archive

- The archive (the Saved tab) stores a SHA-256 checksum for every document: a
  number computed from the file's content, which changes when the file is
  changed. The checksum is kept both in the archive and in the change log. The
  Saved tab checks each file against both and marks it "Verified", "Modified",
  "No checksum" (archived before checksums were recorded) or "File missing".
- Invoices have a payment status: open, overdue, paid or cancelled. Record
  Payment records a payment; for a payment smaller than the invoice, you can
  write off the rest. Record Payment can also record the payment as an income
  transaction at the same time, or link an income transaction of the same
  amount that was booked by hand. Open invoices count as customer receivables in
  the report and on the dashboard.
- Invoices from 1.x have the status "unknown" until you set it. For an invoice
  made with 1.1 or 1.2, the app reads the total, the dates and the currency from
  the invoice data saved beside the PDF; for an older invoice, it asks you for
  the amount.
- A replaced or deleted document is kept as a copy in the change log, and an
  invoice number that was issued is never suggested again, even after you delete
  the invoice.
- The Saved tab filters by type and payment status, and searches by file name
  and client.

### Transactions

- The Transactions tab lists the transactions of the fiscal year that you pick,
  with filters, totals, a search over all years, and a detail view with the
  history of every change.
- Transactions have four kinds: income, expense, private withdrawal and private
  contribution. Each transaction gets a voucher number (Beleg-Nr.) that counts
  up within its fiscal year. A transaction can name a client or supplier and
  hold a receipt (a photo or a PDF). The editor checks each field as you type
  and asks for an exchange rate for a foreign currency.
- Category lists start from Swiss standard categories in German or English,
  based on the KMU-Kontenrahmen, the Swiss chart of accounts for small and
  medium-sized businesses. In Manage Categories you can rename, reorder and add
  categories, and mark them (see Annual report, and VAT and revenue thresholds).
- The change log records every creation, change and deletion of a transaction or
  an asset, with the old and the new values, and it keeps a copy of a replaced
  or deleted receipt. The change log also records changes to the archive, to the
  year-end figures, to the categories and to the closed years. You can search
  the change log and export it as a CSV file (Settings > Data > Change Log).
- Export All Data (in the File menu and in Settings > Data) writes every record
  to a folder that you choose: transactions, assets, receipts, the archive, the
  change log, the year-end figures and the Form 15a figures, as CSV tables and
  original files with a README. Your records thus stay readable without the app.
  The export names any file that it could not read. The app cannot import an
  export, so the export does not replace a backup.

### Assets

- The Assets tab shows one fiscal year at a time, with the assets in use and the
  disposed assets in separate sections.
- Depreciation spreads the purchase price of an asset over the years of use. It
  follows ESTV leaflet Merkblatt A 1995: its standard rates apply to the book
  value, that is, to what is left of the purchase price after the earlier
  depreciation (declining balance). If you depreciate on the purchase price
  instead (straight line, the switch "Linear depreciation" in the editor), the
  rate is half. Each asset has a class with its standard rate, and the report
  flags a rate above the standard rate. The report prints the depreciation table
  that Art. 28 Abs. 1 DBG asks for with simplified bookkeeping.
- For the year of purchase, you choose between a full year's depreciation ("Full
  year in the year of purchase") and the months that you owned the asset ("Pro
  rata by month").
- Selling, scrapping or taking an asset into private use is recorded as a
  disposal. A sale above or below the book value enters the result as a gain or
  a loss. Under the full-year rule, an asset takes no depreciation in its year
  of disposal; under the pro rata rule, the months before the month of disposal
  are charged.
- The private share of a business vehicle follows ESTV leaflet Merkblatt N1: 0.9
  % of the purchase price per month, at least CHF 150 per month, from 2022.
  Earlier months use the older rate of 0.8 % (the table starts in 2007). The
  share is taken from the price without VAT, and it shows as a reduction of the
  vehicle costs and as a private withdrawal.
- The asset editor shows the depreciation of the coming years as you type, warns
  when a change alters the figures of earlier years, and reminds you not to
  record the purchase as an expense as well.

### Dashboard

- The dashboard shows the total income, the total expenses, the result before
  depreciation, open invoices, the revenue thresholds, the trend of the result,
  income and expenses by month, expenses by category and recent transactions.
  You can show or hide each panel on the dashboard or in Settings.
- The periods "Last 30 Days", "Last 90 Days" and "Year to Date" end today, so a
  transaction dated in the future counts only under "All Time".
- Open invoices come from the archive, and the revenue thresholds use the same
  revenue as the annual report.

### Windows, menus and number fields

- MangoAccounting now has one main window. File > New Window is gone: Command-N
  now opens a new transaction, Shift-Command-N a new asset and Option-Command-N
  a new invoice. These commands also bring the window back if you closed it.
- Native macOS forms and sheets throughout, with inline messages that say why a
  button is disabled, tooltips on icon buttons, and keyboard shortcuts for the
  main actions.
- A new tab bar, with an editor for the order of the tabs. Hidden tabs keep
  their state and refresh when you show them.
- Amounts use the Swiss number format with the typographic apostrophe
  (1’234.50), in lists and in input fields. Number fields accept a decimal point
  or a decimal comma (12.50 or 12,50), and an apostrophe or a space between the
  thousands. A number that can be read two ways, such as 1.500 in an amount (1.5
  or 1’500?), is refused, and so is a number with more decimals than the field
  takes. The field then keeps the text and says why it was refused, and the
  form does not save until the text is corrected; Settings keeps the value it
  had before the typing.
- Saving now first ends the editing of the field that you are typing in. On some
  versions of macOS, a value typed without Return or Tab could otherwise be
  saved with its old value.
- The Transactions tab shows the paperclip of a receipt without loading the
  receipt, and hidden tabs no longer recompute while you work in another tab.
- Installs that used 1.x keep the dark appearance that they had until you change
  it in Settings.

### Languages

- The app is in English, German (informal "du", Swiss spelling) and
  Oberfränkisch (the Upper Franconian dialect). German uses one term for each
  concept (see the glossary in `scripts/translations/GLOSSARY.md`).
- The annual report is always in German, because it is the statement that you
  hand to the tax office. Invoices and the QR-bill use German, English, French
  or Italian, chosen per invoice.
- Amounts and dates use the Swiss format in every language: in lists, and in the
  date fields of the editors for transactions, assets, invoices and payments.

### Data safety and upgrading from 1.x

- Everything that you entered in 1.x opens in 2.0: transactions with their
  receipts, assets, the year-end figures, archived documents with the invoice
  data saved beside them, the settings and the order of the tabs. The change to
  the database only adds to it, so 2.0 converts the database in place, after it
  has copied it (see Before you update).
- Transactions from 1.x receive voucher numbers by date, once. The change log
  records this as one entry.
- Depreciation is now always the drop in book value over the year, computed from
  rounded book values. The book values of assets from 1.x stay the same, but a
  year's depreciation, and with it the result, can differ by CHF 0.01 per asset
  from a report made with 1.x. The previous-year column of a 2.0 report shows
  this difference too.
- A stored value that 2.0 cannot read, for example a year-end figure, is kept as
  it is, shown as unreadable and never as zero, and written back unchanged. This
  fixes a 1.x fault in which one unreadable year made the app read every year as
  empty. For a year that is not closed, and on which no closed year depends, the
  report offers to start the year-end figures over; the unreadable value stays
  as a copy that Export All Data includes.
- A change to the archive, to a year-end figure or to whether a year is closed
  is kept only once the change log has recorded it. When the change log cannot
  record it, the change is undone and the app says so.
- The free-text business address of 1.x is split into the structured fields that
  the QR-bill needs. Settings names any part that did not fit, such as a contact
  line or a post box, until you edit the address or hide the notice.
- If the database cannot be opened, a recovery screen explains why and offers
  "Try Again", "Show Database in Finder" and "Quit". Only when the database does
  not fit this version's data model does it also offer "Back Up My Data and
  Start Fresh", which keeps the database as a backup and starts with an empty
  one. It never deletes the database.
- Debug builds and automated tests use their own data folder, so they can never
  touch the data of the released app. The released app keeps its bundle
  identifier, the name under which macOS keeps its data folder.

### What 2.0 does not do

- The app does not split VAT off the amounts, and it does not prepare the VAT
  return.
- The app does not check the acquisition tax: buying more than CHF 10’000 of
  services in a calendar year from foreign companies that are not in the Swiss
  VAT register makes a business liable for VAT on these services, even when it
  is not registered (Art. 45 MWSTG).
- The app has no cash book. The ESTV guide to Form 15a asks that income and
  expenses be recorded every day without gaps, and that the balance be worked
  out as a check at least once a month, and every week for a cash book. If your
  business takes a lot of cash, keep a separate cash book.
- The app has no entry for goods taken from the business by employees (Form 15a
  item 1 b, second line); fill in that line on the form yourself. The app also
  does not contain the flat rates that Merkblatt N1 sets for some trades, so
  enter the value of the goods that you took yourself.
- The change log keeps a copy of every deleted or replaced receipt and archived
  PDF. There is no way yet to remove these copies, even after the 10-year
  retention period has ended.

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

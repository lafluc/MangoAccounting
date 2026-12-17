# Changelog

All notable changes to MangoAccounting are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the version
numbers follow the app's version in About and in the Finder.

MangoAccounting is a bookkeeping aid for one kind of user: a Swiss sole
proprietor with simplified bookkeeping (article 957, paragraph 2 of the Swiss
Code of Obligations). Where an entry below names a rule, the app is built to
follow that rule as the project has read it. The app does not give tax or legal
advice, and nobody has audited it against the law. Check the figures with your
tax adviser or your tax office.

## [2.0] - 2026-12-17

Version 2.0 rebuilds MangoAccounting around the annual report that you attach to
your tax return. MangoAccounting is a bookkeeping aid, not tax or legal advice:
check the figures with your tax adviser or your tax office. The README explains
[how the app works](https://github.com/lafluc/MangoAccounting#how-the-app-works)
and [what it does not do](https://github.com/lafluc/MangoAccounting#status).

### Before you update

- **Make a backup first.** Quit MangoAccounting, then copy its data folder or
  make a Time Machine backup. The README section
  [Backing up](https://github.com/lafluc/MangoAccounting#backing-up) says how.
- **Never open your data with 1.x after the update.** 2.0 converts your data
  the first time that it opens it. A 1.x version opens the converted data
  without a warning and permanently removes what only 2.0 records: the change
  log, the voucher numbers, the client or supplier of each transaction, the
  classes and disposals of assets, the payment status of invoices, and most of
  the year-end figures (what the business had and owed on 31 December).
- **To go back to 1.x,** quit the app, restore the backup that you made before
  the update, restart the Mac, then install 1.x. Everything that you entered in
  2.0 is lost. Without such a backup, use the before-upgrade copy that 2.0 made
  of the database, which holds only the transactions, receipts and assets. The
  README section [Going back to 1.x](https://github.com/lafluc/MangoAccounting#going-back-to-1x)
  gives the steps.

### Highlights

- **A rebuilt annual report:** a German PDF made for Form 15a, the questionnaire
  of the Swiss Federal Tax Administration (ESTV) for the self-employed with
  simplified bookkeeping.
- **Form 15a figures:** the cost of goods and the gross profit (items 2 and 3),
  and the depreciation (loss in value) of the assets (items 8 m, 8 n and 9).
- **Checks before you file,** which point out what is missing or doubtful, such
  as a missing year-end figure or an asset purchase that may be recorded twice.
- **Revenue thresholds:** the app warns at CHF 100’000 for value added tax
  (VAT) and the commercial register, and at CHF 500’000 for full bookkeeping.
- **Invoices in German, English, French or Italian,** with a client directory
  and a reworked QR-bill (the Swiss payment slip with a QR code).
- **Payment status of invoices:** open invoices count as customer receivables,
  the money that customers still owe you, in the report and on the dashboard.
- **Closed fiscal years:** once a year's statements are final, you can close the
  year, which locks its year-end figures.
- **A change log** of every change to transactions, assets and the archive, with
  the old and the new value and a copy of each replaced or deleted file.
- **Voucher numbers** (Beleg-Nr.) that count up within each fiscal year, and a
  field for the client or supplier of each transaction.
- **Assets:** disposals (sale, scrapping or private use), the private share of a
  business vehicle, and a choice of depreciation in the year of purchase.
- **Export All Data** writes all of your records to a folder that you can read
  without the app. The app cannot import that folder, so it is not a backup.
- **One main window** with keyboard shortcuts, and amounts and dates in the
  Swiss format (1’234.50, 31.12.2026) in every language.

### Details

#### Annual report

- The PDF now also holds the private withdrawals and contributions, the assets
  with their depreciation, the lists behind the year-end figures, a logbook
  (Fahrtenbuch) of the kilometres that you recorded and, with "Include
  journal", the journal of all transactions.
- The report preview can now print the report. Export Journal… writes the
  journal as a CSV file, a table that Numbers or Excel opens.
- You enter the year-end figures line by line on the Annual Report tab. Invoices
  from the app that are open on 31 December count as customer receivables.
- A missing stock of goods and materials or private use of own goods
  (Naturalbezüge) is flagged only in years that may have them.
- The equity check (equity: what the business owns minus what it owes) shows a
  difference when something is missing, such as a private withdrawal.
- For the cost of goods, mark the categories in which you buy goods as "Goods
  and materials" in Manage Categories, which opens from the transaction form.
- Transactions, archived files and annual reports show how long to keep them.

#### VAT and revenue thresholds

- Revenue is the payments received plus the change in customer receivables and
  in work in progress (work done but not invoiced yet). The dashboard, the
  report and the invoice form use the same figures.
- The VAT threshold counts only the VAT turnover: the income from Switzerland
  and abroad, except the income of categories that you mark "Not VAT turnover",
  such as subsidies.
- With "Business started on" in Settings, the VAT turnover of a first year that
  is not a full year is converted to a full year. The app shows both figures.
- When last year's VAT turnover reached CHF 100’000, the report and the invoice
  form warn that the business is liable for VAT from 1 January.
- A business registered for VAT chooses the VAT rate per invoice line, and the
  VAT threshold no longer applies. Without registration, invoices show no VAT.
- The app does not split VAT off the amounts, so a registered business's figures
  include VAT. The report says so and adds up the VAT on the year's invoices.

#### Closed fiscal years

- Close Year… on the Annual Report tab locks the year's year-end figures, and
  the figures that the year depends on, until you reopen the year.
- Transactions, assets, archived invoices and category marks stay changeable.
  The app asks first or warns, and the change log records each change.
- Two changes are refused while they would alter a closed year: the amount of
  an invoice from 1.x, and an asset's depreciation rule for its purchase year.

#### Invoices and archive

- The invoice form autosaves a new invoice and checks each field as you type. It
  has separate address fields, quantities, units, unit prices and a service
  period, and it shows each QR-bill problem next to the field that causes it.
- Record Payment marks an invoice as paid. It can record the payment as income,
  link it to an income transaction that you recorded by hand, and write off the
  rest of a short payment.
- The archive (the Saved tab) checks whether each file was changed since it was
  saved, and marks it "Verified", "Modified", "No checksum" or "File missing".
- Invoices from 1.x show "Status unknown" until you set their status. An
  invoice number that was issued is never suggested again.

#### Transactions, assets and the change log

- The Transactions tab now has totals, a search over all years and the history
  of each transaction.
- Transactions can now also be private withdrawals or private contributions. A
  transaction in a foreign currency now needs an exchange rate.
- New installs start with Swiss standard categories; Manage Categories adds them
  to an existing list with "Add Swiss Standard Categories".
- Each asset now stores its class, such as vehicles or furniture. For an asset
  from 1.x, the class is guessed from its rate; the report asks you to check it.
- For an asset's year of purchase, you choose a full year of depreciation or
  the months that you owned it. The asset editor previews the coming years.
- The change log also records changes to the year-end figures, the category
  marks and the closed years. You can search and export it in Settings > Data.

#### Using the app

- One main window: File > New Window is gone. Command-N opens a new transaction,
  Shift-Command-N a new asset and Option-Command-N a new invoice. These commands
  also bring the window back if you closed it.
- You can hide each panel of the dashboard.
- Number fields take 12.50 or 12,50, and 1’500 or 1 500. A number that can be
  read two ways, such as 1.500 in an amount, is refused until you correct it.
- Saving now first ends the typing in the current field, so an amount typed
  without pressing Return or Tab is no longer saved with its old value.

#### Upgrading from 1.x and data safety

- Everything that you entered in 1.x opens in 2.0. Transactions from 1.x get
  voucher numbers by date, once.
- A year's depreciation can differ by CHF 0.01 per asset from a 1.x report,
  because 2.0 works from rounded book values. The book values stay the same.
- A stored value that 2.0 cannot read is kept and shown as unreadable, not as 0.
- Changes to the archive, the year-end figures, the category marks and the
  closed years are kept only once the change log has recorded them.
- The free-text business address of 1.x is split into the fields that the
  QR-bill needs. Settings names any part that did not fit.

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

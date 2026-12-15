# MangoAccounting

MangoAccounting is a macOS bookkeeping app for a Swiss sole proprietor
(Einzelunternehmen) with simplified bookkeeping. Simplified bookkeeping means
recording only the income, the expenses and the asset position. A sole
proprietorship may keep its books this way as long as its revenue in the last
fiscal year was below CHF 500’000 (article 957, paragraph 2 of the Swiss Code
of Obligations). The app keeps your transactions, assets and invoices, and it
produces the annual report that you attach to your tax return.

Built with SwiftUI and Core Data. Needs macOS 15.5 or later. See the
[changelog](CHANGELOG.md) for what each version changed.

## Features

- **Transactions.** Income, expenses, private withdrawals and private
  contributions. Each transaction has a voucher number (Beleg-Nr.) and a field
  for the client or supplier, and it can hold a receipt (a photo or a PDF).
  Income and expenses also have a category. A transaction in a foreign currency
  also has an exchange rate. The Transactions tab has filters and a search, and
  it shows the history of every change.
- **Assets.** Equipment that the business uses for several years, such as a
  vehicle or a computer. The app spreads the purchase price of each asset over
  the years of use (depreciation) by the standard rates of the Swiss Federal Tax
  Administration (ESTV) in its leaflet Merkblatt A. The app records a sale,
  scrapping or private use as a disposal, and it works out the private share of
  a business vehicle by ESTV leaflet Merkblatt N1.
- **Annual report.** Form 15a is the ESTV questionnaire for self-employed people
  with simplified bookkeeping, which you file with your tax return. The annual
  report is a German PDF made for it: the income statement (Erfolgsrechnung),
  the balance sheet (Bilanz), the private withdrawals and contributions, the
  list of assets with their depreciation, and the year-end lists that the ESTV
  guide to the form (Wegleitung 15b) asks for: bank and cash, customer
  receivables, other receivables, stock of goods and materials, unpaid supplier
  invoices, and loans and other liabilities. The report also works out Form 15a
  items 8 m, 8 n and 9 (depreciation) and, once you mark the expense categories
  in which you buy goods, items 2 and 3 (cost of goods and gross profit). It
  lists checks that name missing or doubtful entries.
- **Closed fiscal years.** Once a year's statements are final, you can close
  the year. The year-end figures that you entered for it on the Annual Report
  tab are then locked until you reopen the year. Its transactions, assets and
  archived invoices stay changeable, but the app asks for a confirmation or
  shows a warning first, and the change log records every change.
- **Invoices.** Swiss business letters in German, English, French or Italian,
  with a QR-bill (the Swiss payment slip with a QR code) and a client
  directory. A business registered for value added tax (VAT, in German MWST)
  can show the VAT on each line.
- **Archive (the Saved tab).** Saved invoices and reports. Each one has a
  SHA-256 checksum: a number computed from the file's content, which shows
  whether the file was changed later. Invoices have a payment status, and every
  document shows the date until which you must keep it (10 years).
- **Dashboard.** Income, expenses, the result (profit or loss) before
  depreciation, open invoices, the revenue thresholds (VAT registration,
  commercial register, full bookkeeping) and charts. Each panel can be hidden.
- **Change log.** Every change to transactions, assets, the archive, the
  year-end figures, the category marks and the closed years, with the old and
  the new value (Settings > Data > Change Log).
- **Export All Data.** One command (File menu, or Settings > Data) writes every
  record to a folder that you can read without the app. The app cannot import
  such a folder, so the export does not replace a backup.

The app is available in English, German and Oberfränkisch (the Upper Franconian
dialect). The annual report is always German. Invoices use the language that you
choose for each invoice. [How the app works](#how-the-app-works) explains the
figures and the rules behind them in more detail.

## Status

MangoAccounting is a personal project that one person builds and uses. It is
written to follow the rules named in [How the app works](#how-the-app-works),
and nobody has audited it against the law.
MangoAccounting is not tax or legal advice. Check the annual report with your
tax adviser or your tax office before you file it.

The app does not do the following, so take care of these yourself:

- **VAT.** The app does not split VAT off the amounts. For a business registered
  for VAT, every figure includes VAT, while Form 15a asks for the revenue and the
  cost of goods without VAT; the report, the PDF and the dashboard say so. As a
  help, the report adds up the VAT shown on the year's invoices from the app; it
  leaves out invoices in another currency or without stored invoice data, and
  says how many. The app does not prepare the VAT return.
- **Acquisition tax.** Buying more than CHF 10’000 of services in a calendar year
  from foreign companies that are not in the Swiss VAT register makes a business
  liable for VAT on these services, even when it is not registered (the
  acquisition tax, article 45 of the Federal Act on Value Added Tax). The app
  does not check this.
- **Cash book.** The app has no cash book. The ESTV guide to Form 15a asks that
  income and expenses be recorded every day without gaps, and that the balance
  be worked out as a check at least once a month, and every week for a cash
  book. If your business takes a lot of cash, keep a separate cash book.
- **Private use of own goods.** Form 15a item 1 b asks for the goods taken from
  the business for private use on two lines: for you, your family and your
  household staff, and for the employees who work in the business. The app has
  an entry only for the first line; fill in the second line on the form
  yourself. The app also does not contain the flat rates that ESTV leaflet
  Merkblatt N1 sets for some trades, so enter the value of the goods that you
  took yourself.
- **Old copies in the change log.** The change log keeps a copy of every deleted
  or replaced receipt and archived PDF. There is no way yet to remove these
  copies, even after the 10-year retention period has ended.

The automated tests cover the calculations, the data migration and the QR-bill.
The UI tests compile but have not been run for this release.

## Privacy

MangoAccounting works only on your Mac. Its sandbox, the set of permissions that
macOS enforces for the app, allows neither network access nor iCloud. All of your
records therefore stay in the app's data folder (see
[Your data and backups](#your-data-and-backups)), and exports go only where you
save them.

## Problems and questions

Report problems and ask questions in the
[Issues](https://github.com/lafluc/MangoAccounting/issues) of this repository.
Issues are public, so leave out names, amounts and other private details.

## Download and install

Needs macOS 15.5 or later. Runs on both Apple silicon and Intel Macs.

1. Download **[MangoAccounting.zip](https://github.com/lafluc/MangoAccounting/releases/latest/download/MangoAccounting.zip)**.
   This link always gives you the newest version. Older versions are on the
   [Releases](https://github.com/lafluc/MangoAccounting/releases) page. Once
   you have used 2.0, do not install a 1.x version; first read
   [Going back to 1.x](#going-back-to-1x).
2. Open the zip, if your browser has not already unzipped it. You get
   `MangoAccounting.app`.
3. Drag `MangoAccounting.app` into your **Applications** folder.
4. Allow it to open, once. See below.

### The first time you open it: the macOS security warning

The app isn't notarised. Notarisation is a check that Apple runs for developers
who pay for its Developer Program. Without it, macOS can't confirm who made the
app, so it blocks the first launch. This block is expected, and you only allow
the app once.

1. Double-click **MangoAccounting** in Applications. A message says Apple could
   not verify the app. Click **Done**, not *Move to Trash*.
2. Open **System Settings → Privacy & Security** and scroll down to
   **Security**. A line there says MangoAccounting was blocked. Click
   **Open Anyway**.
3. Confirm with your Mac password or Touch ID, then click **Open Anyway** once
   more in the dialog that follows.

After that, MangoAccounting opens with a normal double-click.

- The **Open Anyway** button only appears for about an hour after the blocked
  attempt. If you don't see it, double-click the app again, then go back to
  Privacy & Security.
- Older guides say to right-click the app and choose *Open*. That shortcut no
  longer works on macOS 15 and later.

### Updating to a new version

1. Quit MangoAccounting.
2. Back up your data, as described in [Backing up](#backing-up).
3. Download the zip again from the same link and unzip it.
4. Drag the new `MangoAccounting.app` into Applications and choose **Replace**.
5. If macOS blocks the new copy, allow it again as described above.

Replacing the app keeps your records, because macOS keeps them outside the app,
in the app's data folder. Updating from any 1.x version to 2.0 keeps your records
as well: the first time 2.0 opens them, it copies the database and then converts
it (see [The before-upgrade copy](#the-before-upgrade-copy)). After the update,
you cannot simply go back to 1.x; see [Going back to 1.x](#going-back-to-1x).

## Your data and backups

### Where your data is

MangoAccounting keeps all of your records in one folder, its data folder:

```
~/Library/Containers/bingbangbongVibeCoding.MangoAccounting
```

The data folder holds the database with your transactions, receipts, assets and,
from 2.0, the change log. The data folder also holds the archive of saved
invoices and reports, and the settings file, which contains the year-end
figures, the category lists and the closed years as well.

Finder hides the Library folder. To open the data folder, choose
**Go > Go to Folder** in Finder, paste the path above and press Return. In 2.0
you can also open **Settings > Data** and click **Show in Finder** next to
*Database*: Finder then shows the database file, a few folders deep inside the
data folder.

### Backing up

Quit MangoAccounting before you copy the data folder, so that the database on
disk is complete. Then copy the whole folder, for example to an external disk.
Time Machine also backs up the data folder, as part of your home folder. Before
an update, quit the app and start a Time Machine backup with **Back Up Now**.

Export All Data is not a backup. Export All Data writes readable copies of all
records (tables, PDFs and receipts), but the app cannot import them again.

### The before-upgrade copy

The first time 2.0 opens a database from 1.x, it copies the database before it
converts it. The before-upgrade copy lies next to the database, in this folder:

```
~/Library/Containers/bingbangbongVibeCoding.MangoAccounting/Data/Library/Application Support/MangoAccounting
```

Its file names start with `MangoAccounting-before-upgrade-`, followed by a date
and a time. The before-upgrade copy holds the database as 1.x left it, with all
transactions, their receipts and all assets, but not the settings, the year-end
figures or the archive.

The app never deletes the before-upgrade copy, and because the receipts are
inside it, it can be large. Once 2.0 shows all of your data correctly, you may
delete it: quit the app, then move the files whose names contain
`before-upgrade` to the Trash.

### Going back to 1.x

**Do not open your data with 1.x after updating to 2.0.** A 1.x version opens
the converted data without asking, and it permanently removes what only 2.0
stores. As soon as it starts, it removes the change log, the voucher numbers,
the client or supplier of each transaction, and the classes and disposals of
assets. As soon as you work in its annual report or its archive, it also removes
the payment status of invoices and the year-end figures with their lists. Of
the year-end figures, 1.x keeps only the totals of bank and cash and of loans
and other liabilities.

To go back to 1.x anyway:

1. Quit MangoAccounting.
2. Put your data back as it was before the update, in one of two ways:
   - **From a backup made before the update.** Replace the data folder with
     your copy, or restore it from Time Machine. Then restart the Mac: macOS
     keeps the app's settings in memory, and the restart makes it read the
     restored ones.
   - **From the before-upgrade copy**, if you have no such backup. Open the
     folder of the before-upgrade copy (see above) with **Go > Go to Folder**.
     Move the files `MangoAccounting.sqlite`, `MangoAccounting.sqlite-wal` and
     `MangoAccounting.sqlite-shm`, as far as they exist, to another folder.
     Then rename the before-upgrade files by removing `-before-upgrade-` and
     the date and time: for example,
     `MangoAccounting-before-upgrade-2026-12-20-091500.sqlite` becomes
     `MangoAccounting.sqlite`, and the same for the files that end in `-wal`
     and `-shm`. The before-upgrade copy brings back only the database. The
     settings, the year-end figures and the archive stay as 2.0 left them, and
     1.x removes from them what only 2.0 stores.
3. Install the 1.x version from the
   [Releases](https://github.com/lafluc/MangoAccounting/releases) page.

Everything that you entered in 2.0 is lost.

## How the app works

This section explains how MangoAccounting works out its figures and which rules
it is meant to follow, as the project has read them. It is not tax or legal
advice (see [Status](#status)).

Laws are cited the Swiss way, by article (Art.) and paragraph (Abs.): "Art. 957
Abs. 2 OR" means article 957, paragraph 2 of the OR. OR is the Swiss Code of
Obligations, MWSTG the Federal Act on Value Added Tax, MWSTV the Value Added Tax
Ordinance, and DBG the Federal Act on Direct Federal Tax.

### Year-end figures

The year-end figures are what the business had and owed on 31 December. You
enter them on the Annual Report tab, line by line, in the year-end lists that
Wegleitung 15b asks for:

- **Bank and cash**: each bank or postal account and the cash box.
- **Receivables not invoiced in the app**: customer receivables for invoices
  that you did not write in the app, work in progress (work done but not
  invoiced yet), and other receivables, such as a deposit or a refund due.
- **Stock of goods and materials**: what is left of them on 31 December.
- **Unpaid supplier invoices**: each line is either for goods and materials or
  for anything else.
- **Loans and other liabilities**.

Invoices from the app that are still open on 31 December count as customer
receivables by themselves. A year starts from the figures of 31 December of the
year before. When the year before has no figures in the app, you enter the
values of 1 January as well.

The balance sheet lists the stock of goods and materials among what the
business owns. The income statement shows the change in stock (the stock at the
start minus the stock at the end) as an expense. Not every business keeps a
stock, so a missing stock is flagged only where one is expected: when the stock
at the start of the year or the last stock entered for an earlier year was not
zero, or when the year has payments for goods and materials. If the business
has no stock, choose **Enter None**.

The private use of own goods (Naturalbezüge) is what you, your family or your
household staff took from the business for private use during the year. You
enter it per year, at the price that you would have paid elsewhere. It counts as
revenue and as a private withdrawal, as Form 15a item 1 b asks. It does not
count towards the revenue thresholds: for VAT, goods that you take for yourself
are not supplied to anyone else, and for the commercial register and full
bookkeeping, leaving them out is the project's own reading. A missing figure is
flagged only after a year in which you entered some; **Enter None** records that
there was none.

### The equity check

Equity is what the business owns minus what it owes. The report compares the
equity at the end of the year, as the balance sheet shows it, with the equity at
the start plus the result (the profit or loss) and the private contributions,
minus the private withdrawals. A difference usually means that something is
missing, such as a private withdrawal or a year-end figure.

With **Show the difference as private**, the report shows a difference as a
private withdrawal or contribution. It does so only once the bank and cash
balance, the unpaid supplier invoices, the loans and other liabilities and,
where the year needs them, the values of 1 January are entered. While one of
them is missing, the report never shows the difference as private.

### Checks before you file

The report lists checks, for example for a missing stock or year-end figure, for
a depreciation rate above the ESTV standard rate, and for an expense or an income
that may record an asset's purchase or sale a second time. For information, it
also counts the expenses without a client or supplier: Wegleitung 15b asks that
the records of the expenses name the recipient of each expense. The recipient
can also be named in the description of the transaction.

### Form 15a figures

**Items 2 and 3.** In Manage Categories, which opens from the button next to
Category in the transaction form, you can mark an expense category as "Goods and
materials". The report then works out the cost of goods as Form 15a item 2 does:
the stock at the start (2 a), plus the payments for goods and materials (2 b),
plus the unpaid supplier invoices for goods and materials at the end (2 c),
minus the stock at the end and the unpaid supplier invoices for goods and
materials at the start (2 d), gives the cost of goods (2 e). Item 3, the gross
profit, is the revenue (item 1 f) minus the cost of goods. The figures appear on
the Annual Report tab, in the PDF and in the file form-15a.csv of Export All
Data. They only break down amounts that the income statement already contains,
so the result does not change.

**Items 8 m, 8 n and 9.** Below the depreciation table, the PDF sums the assets
by the columns of the form's depreciation table (item 9: book value at the
start, additions, disposals, depreciation and book value at the end). It gives
the depreciation of the vehicles for item 8 m (car costs) and of the other
assets for item 8 n (depreciation of the business equipment). Vehicles,
machinery, tools, cameras and furniture go into their columns. Assets of the
classes IT & Computer, Software & Intangibles and Custom Rate, and assets from
1.x whose class you have not checked, go into a column "nicht zugeordnet" (not
assigned); place them on the form yourself. The app has no asset class for
business property or fittings, so it never fills those two columns.

### Revenue thresholds and VAT

Revenue here means the payments received in the year, plus the customer
receivables and the work in progress at its end, minus those at its start. So
an invoice counts in the year in which you write it, not in the year in which
it is paid. The dashboard, the report and the invoice form use the same
figures. The app compares each year with three thresholds and warns once one is
reached:

- **CHF 100’000 of VAT turnover:** a business that reaches it is liable for VAT
  (Art. 10 MWSTG). The VAT turnover counts supplies, that is, goods and services
  that the business provides to others for payment, in Switzerland and abroad:
  exports and services to foreign clients count too. It leaves out supplies
  that are exempt under Art. 21 Abs. 2 MWSTG, such as medical treatment,
  teaching or renting property, and money that is not payment for a supply,
  such as subsidies or donations (Art. 18 Abs. 2 MWSTG).
- **CHF 100’000 of revenue:** a sole proprietorship that reaches it in a fiscal
  year must be entered in the commercial register (Art. 931 Abs. 1 OR).
  Liberal professions and farmers are exempt unless they run their business in
  a commercial way.
- **CHF 500’000 of revenue:** a sole proprietorship that reaches it in a fiscal
  year must keep full bookkeeping from the following year, instead of the
  simplified bookkeeping that this app keeps (Art. 957 OR).

To leave income out of the VAT turnover, mark its income category as "Not VAT
turnover" in Manage Categories. The income still counts for the commercial
register and full bookkeeping. Do not mark the categories of exports or of
services to foreign clients. In the list "Receivables not invoiced in the app",
a customer receivable or work in progress can carry the same mark.

An invoice from the app that is open at the end of a year counts as VAT
turnover in that year. It is left out only once its payment, recorded in a
category marked "Not VAT turnover", is linked to it. Record Payment links the
payment that it records. If you recorded the payment by hand, choose that
transaction under "Existing transaction" in Record Payment. Until you do, the
invoice counts as VAT turnover in the year at whose end it was open, and the
next year's VAT turnover is too low by its amount.

**First year.** When a business starts during a year, the VAT turnover of that
first year is converted to a full year (Art. 9 Abs. 3 MWSTV). Enter the date
under "Business started on" in Settings. The app then counts the months in
which the business was active, the month of the start by its days, and
multiplies the VAT turnover by 12 divided by these months: a start on 1 July,
for example, doubles it, and a start on 16 April counts 8.5 months (15 of the
30 days of April, then May to December). The dashboard and the report show both
the recorded and the converted figure. When the business starts, the VAT
turnover expected in its first 12 months also decides whether it is liable for
VAT from the beginning (Art. 9 Abs. 1 MWSTV); the app cannot judge that.

**VAT liability from 1 January.** For a business that is not registered for
VAT, the report warns when the VAT turnover of the year before reached CHF
100’000. The business is then liable for VAT from 1 January (Art. 14 Abs. 3
MWSTG) and must register with the ESTV in writing within 30 days (Art. 66 Abs.
1 MWSTG). The invoice form shows the same warning next to the note that the
business is not subject to VAT.

**Registered businesses.** Once you turn on **Registered for VAT (MWST)** in
Settings, the VAT threshold no longer applies: the dashboard shows the business
as registered, and the report leaves the threshold out. On an invoice, a
registered business chooses the VAT rate for each line: from 1 January 2024,
8.1 % (normal rate), 2.6 % (reduced rate) or 3.8 % (accommodation). An invoice
for a supply in an earlier period can use the rates in force then. A business
that is not registered may not show VAT on an invoice, and VAT shown anyway is
owed (Art. 27 MWSTG), so its invoices from the app show no VAT.

### Closing a fiscal year

Once a year's statements are final, you can close the year with **Close Year…**
on the Annual Report tab; the app records the date. The year-end figures of a
closed year are then locked until you reopen the year with **Reopen Year…** on
the same tab or **Reopen…** in Settings > Data. Figures that a closed year
depends on are locked as well, such as the figures of 31 December of the year
before.

Transactions, assets, archived invoices and category marks of a closed year
stay changeable, and the change log records every change. The editors for
transactions, assets and invoices ask first when a change alters a closed year,
and so does Manage Categories when a change to a category mark does (the
confirmation button is **Save Anyway**). Renaming a category that has
transactions in a closed year asks with **Rename**. The question before
deleting a transaction or an asset names the closed year that it touches, and
so does the question before deleting a category whose mark change alters one.
Record Payment and the archive's commands for the payment status warn when a
change alters the customer receivables of a closed year. Record Payment also
warns when the transaction that it records or links changes the VAT turnover of
a closed year, when it links a transaction in a closed year (“This transaction
is in a closed fiscal year…”), and when it adds a transaction to a closed year
(“This fiscal year is closed…”). It records the link and the new transaction in
the change log.

Two changes are refused until you reopen the year: entering the amount of an
invoice from 1.x that alters a closed year, and changing an asset's
depreciation rule for the year of purchase when the change would alter a
closed year.

### Invoices and the QR-bill

The payment slip is a Swiss QR-bill. It is meant to follow the Implementation
Guidelines of SIX, the company that runs the Swiss payment infrastructure, in
version 2.4, valid from 14 November 2026. The QR-bill uses structured addresses
only, with separate fields for street, building number, postal code, town and
country.

An IBAN is the international number of a bank account. A QR-IBAN is a special
IBAN that banks issue for payments with a reference. With a QR-IBAN, the
QR-bill always uses a QR reference: a 27-digit number that the app builds from
the invoice number. With a normal IBAN, you choose in Settings between the
international creditor reference, which starts with RF, and no reference. Both
kinds of reference contain check digits, which let the bank detect a mistyped
reference.

Each invoice has a payment status: open, overdue, paid or cancelled. Record
Payment marks an invoice as paid. For a payment smaller than the invoice, it can
write off the rest. It can also record the payment as an income transaction. If
you already recorded the payment by hand, Record Payment offers the income
transactions of the same amount that are not linked to an invoice and that name
the client or no one. When you choose one under "Existing transaction", the
payment is linked to that transaction, takes its date, and is not recorded
twice.

Invoices from 1.x show "Status unknown" until you set their status. For an
invoice made with 1.1 or 1.2, the app reads the total, the dates and the
currency from the invoice data saved beside the PDF. For an older invoice, it
asks you for the amount.

### Assets and depreciation

Depreciation spreads the purchase price of an asset over the years of use. It
follows ESTV leaflet Merkblatt A 1995. Its standard rates apply to the book
value, that is, to what is left of the purchase price after the earlier
depreciation (declining balance). If you depreciate on the purchase price
instead (straight line, the switch **Linear depreciation** in the asset
editor), the rate is half. Each asset has a class with its standard rate. The
asset editor and the report flag a rate above the standard rate. Such a rate is
deductible only if the asset lost more value; otherwise the tax office may add
the excess back (Art. 28 DBG). The report prints the depreciation table that
Art. 28 Abs. 1 DBG asks for with simplified bookkeeping.

For the year of purchase, you choose a first-year rule: a full year's
depreciation (**Full year in the year of purchase**) or the months from the
month of purchase (**Pro rata by month**). Settings sets the rule that a new
asset gets, and the asset editor sets it for each asset.

Selling, scrapping or taking an asset into private use is recorded as a
disposal. A sale above or below the book value enters the result as a gain or a
loss. Under the full-year rule, an asset takes no depreciation in its year of
disposal; under the pro rata rule, the months before the month of disposal are
charged.

The private share of a business vehicle follows ESTV leaflet Merkblatt N1: 0.9 %
of the purchase price without VAT per month, at least CHF 150 per month. Months
before 2022 use the earlier rate of 0.8 %, with the same minimum. The share
reduces the vehicle costs in the income statement and counts as a private
withdrawal.

### Typing numbers

Amounts use the Swiss number format with the typographic apostrophe (1’234.50),
in lists and in input fields. Number fields accept a decimal point or a decimal
comma (12.50 or 12,50), and an apostrophe or a space between the thousands. A
number that can be read two ways, such as 1.500 in an amount (1.5 or 1’500?), is
refused, and so is a number with more decimals than the field takes, or a
payment term that is not a whole number of days. The field then keeps the
text, a message says why the text was refused, and the form does not save until
you correct the text. A field in Settings keeps the value that it had before the
typing.

### Keeping records for 10 years

Books and receipts must be kept for 10 years (Art. 958f OR, Art. 126 Abs. 3
DBG). The details of a transaction, the archive and the Annual Report tab show
the date until which each record must be kept. The archive stores the checksum
of each document both in the archive and in the change log. The Saved tab
compares each file with both and marks it "Verified", "Modified", "No checksum"
(archived before checksums were recorded) or "File missing".

## For developers

Everything below is for developing the app. You don't need it to use it.

### Layout

| Path | What it holds |
|---|---|
| `MangoAccounting/` | app sources; the folder is synchronised into the Xcode target, so new files are picked up automatically |
| `TransactionItem+CoreData*.swift` | the `TransactionItem` entity, at the repository root and explicit members of the build phase |
| `MangoAccounting/MangoAccounting.xcdatamodeld/` | the Core Data model |
| `Localizable.xcstrings` | all UI strings, in English, German and Oberfränkisch |
| `MangoAccountingTests/` | unit tests |
| `MangoAccountingUITests/` | UI tests; each launch of the app gets a fresh, seeded store that is thrown away, never the data of the installed app |
| `scripts/` | maintenance scripts for the string catalog and the theme colours; `scripts/translations/` holds the German and Oberfränkisch texts and the glossary |
| `distribution/` | release build, notarisation and publishing instructions |
| `CHANGELOG.md` | what each version changed; the release notes come from it |

### Building and testing

Open `MangoAccounting.xcodeproj`. Run the tests before shipping anything:

```
xcodebuild test -project MangoAccounting.xcodeproj -scheme MangoAccounting -destination 'platform=macOS,arch=arm64'
```

This command runs the unit tests and the UI tests (`MangoAccountingUITests`).
The UI tests launch the app, move the mouse and type, so leave the Mac unlocked
and don't touch it until they finish. To run only the unit tests, add
`-only-testing:MangoAccountingTests`:

```
xcodebuild test -project MangoAccounting.xcodeproj -scheme MangoAccounting -destination 'platform=macOS,arch=arm64' -only-testing:MangoAccountingTests
```

Two generated files are maintained by script rather than by hand, so their values
stay reviewable in one place:

```
python3 scripts/update_localizations.py     # Localizable.xcstrings
python3 scripts/generate_theme_colors.py    # theme colour sets, with contrast checks
```

The colour script stops with an error rather than write a palette that misses
WCAG AA, the contrast level of the Web Content Accessibility Guidelines that the
script checks: at least 4.5:1 for text and 3:1 for chart marks.

### Things worth knowing before changing them

- **The bundle identifier is load-bearing.** The app is sandboxed, so users' data
  lives in a container keyed by it. Changing it orphans every existing install.
- **Debug builds and tests use their own data container.** The Debug
  configuration has the bundle identifier `bingbangbongVibeCoding.MangoAccounting.debug`,
  so running from Xcode never touches the data of the installed app.
- **The generated annual report PDF is deliberately German** in every app
  language. It is the statement handed to the tax authority. The in-app summary on
  the same tab *is* localised.
- **Money is `Double`,** so every total goes through `Money.roundToCents` and
  totals are summed from already-rounded rows. That is what keeps a printed
  column adding up to the total printed beneath it.
- **Fiscal years go through `FiscalCalendar`,** never `Calendar.current`: a
  1 January Zurich entry is stored as 31 December 23:00 UTC and would otherwise
  be reported in the wrong tax year on a machine set to a western time zone.
- **Invoices created from version 1.1 store their source** as a
  `*.invoice.json` sidecar beside the PDF, which is what makes them re-openable.
  Invoices archived by earlier versions have no sidecar and stay view-and-export
  only — their line items were never recorded anywhere. "Duplicate as New
  Invoice" is the way to bring one forward.

### Distribution

See [distribution/README.md](distribution/README.md).

## Licence

MangoAccounting is released under the [MIT License](LICENSE).

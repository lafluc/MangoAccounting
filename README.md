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
- **Closed fiscal years.** Once a year's report is filed, you can close the
  year. The year-end figures that you entered for it on the Annual Report tab
  are then locked until you reopen the year. Its transactions, assets and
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
choose for each invoice.

## Status

MangoAccounting is a personal project that one person builds and uses. It is
written to follow the rules named in the changelog, and its authors have not had
it audited by a tax adviser or a court. MangoAccounting is not tax or legal
advice. Check
the annual report with your tax adviser or your tax office before you file it.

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

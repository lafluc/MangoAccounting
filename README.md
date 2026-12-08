# MangoAccounting

A macOS bookkeeping app for a Swiss sole proprietor with simplified bookkeeping
(Art. 957 Abs. 2 OR). It keeps the ledger, the assets and the invoices, and it
produces the annual report that you attach to your tax return.

Built with SwiftUI and Core Data. Needs macOS 15.5 or later. See the
[changelog](CHANGELOG.md) for what each version changed.

## Features

- **Ledger.** Income, expenses, private withdrawals and private contributions,
  each with a voucher number, a counterparty, an optional receipt (photo or
  PDF) and a foreign currency with an exchange rate. Filters, search, a change
  log of every edit, and a fiscal year that you can close.
- **Assets.** Depreciation by the standard rates of ESTV Merkblatt A, with a
  depreciation table, disposals, and the private share of a business vehicle
  by ESTV Merkblatt N1.
- **Annual report.** A German PDF with the income statement, the balance sheet,
  the private withdrawals and contributions, and the year-end lists that ESTV
  Form 15a asks for (open customer invoices, other receivables, suppliers'
  invoices, debts, stock of goods), plus checks and a CSV export.
- **Invoices.** Swiss business letters in German, English, French or Italian
  with a QR-bill payment slip, VAT lines for registered businesses, and a
  client directory.
- **Archive.** Saved invoices and reports with a SHA-256 fingerprint, payment
  status, and the 10-year retention date.
- **Dashboard.** Result, open invoices, revenue thresholds and charts. Each
  panel can be hidden.
- **Export.** One command writes all records to a folder, so the data stays
  readable without the app.

The app is available in English, German and Oberfränkisch. The annual report is
always German. Invoices use the language you choose for each invoice.

## Status

MangoAccounting is a personal project that one person builds and uses. It is
written to follow the rules named in the changelog, and its authors have not had
it audited by a tax adviser or a court. It is not tax or legal advice. Check
the annual report with your tax adviser or your tax office before you file it.
The app does not record VAT on bookings, so for a VAT-registered business the
reported figures include VAT. The automated tests cover the calculations, the
data migration and the QR-bill. The UI tests compile but have not been run for
this release.

## Download and install

Needs macOS 15.5 or later. Runs on both Apple silicon and Intel Macs.

1. Download **[MangoAccounting.zip](https://github.com/lafluc/MangoAccounting/releases/latest/download/MangoAccounting.zip)**.
   This link always gives you the newest version. Older versions are on the
   [Releases](https://github.com/lafluc/MangoAccounting/releases) page.
2. Open the zip, if your browser has not already unzipped it. You get
   `MangoAccounting.app`.
3. Drag `MangoAccounting.app` into your **Applications** folder.
4. Allow it to open, once. See below.

### The first time you open it: the macOS security warning

The app isn't notarised. Notarisation is a check that Apple runs for developers
who pay for its Developer Program. Without it, macOS can't confirm who made the
app, so it blocks the first launch. This is expected, and you only allow it once.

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
2. Download the zip again from the same link and unzip it.
3. Drag the new `MangoAccounting.app` into Applications and choose **Replace**.
4. If macOS blocks the new copy, allow it again as described above.

Replacing the app keeps your records. macOS stores them outside the app, in
`~/Library/Containers/bingbangbongVibeCoding.MangoAccounting`. Upgrading from
any 1.x version keeps all of your data: 2.0 converts the database in place and
first saves a copy of it next to the original (the file name contains
`before-upgrade`). Back up that folder, or use Time Machine, if you want your
own copy before updating. Once a database has been upgraded to 2.0, an older
version of the app cannot open it.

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
| `scripts/` | maintenance scripts for the string catalog and the theme colours |
| `distribution/` | release build, notarisation and publishing instructions |
| `CHANGELOG.md` | what each version changed; the release notes come from it |

### Building and testing

Open `MangoAccounting.xcodeproj`. Run the tests before shipping anything:

```
xcodebuild test -project MangoAccounting.xcodeproj -scheme MangoAccounting -destination 'platform=macOS,arch=arm64'
```

Two generated files are maintained by script rather than by hand, so their values
stay reviewable in one place:

```
python3 scripts/update_localizations.py     # Localizable.xcstrings
python3 scripts/generate_theme_colors.py    # theme colour sets, with contrast checks
```

The colour script fails rather than writing a palette that misses WCAG AA.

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

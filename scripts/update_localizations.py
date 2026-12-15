#!/usr/bin/env python3
"""Maintain Localizable.xcstrings.

Adds or updates entries for all three shipped languages — en (source), de, and
frk (Oberfraenkisch) — and clears the `stale` marker from keys that are in use
again. Written as a script so the catalog can be regenerated rather than
hand-edited, and so the translations are reviewable in one place.

Translations come from two places: the TRANSLATIONS table below, and every
scripts/translations/*.json file, shaped as

    { "English key": { "de": "German (Swiss spelling)", "frk": "Oberfränkisch" } }

Each workstream keeps its own file; entries in the files win over the table.

Run from the repository root:

    python3 scripts/update_localizations.py          # apply to the catalog
    python3 scripts/update_localizations.py --check  # report only, write nothing

Idempotent: existing translations are only overwritten when a source supplies a
different value for the same key.

Catalog keys that no translations source lists and that no Swift source of the
app uses are removed; --check reports translations entries that no Swift source
uses, and keys that are both in a translations source and in REMOVE.

--check lists every catalog key that would still lack a de or frk translation
after applying all sources, every file entry missing one, conflicting entries
between files, and translations whose format specifiers (%@, %lld, …) differ
from the key's. It exits with status 1 if it found anything.
"""

from __future__ import annotations

import argparse
import copy
import json
import pathlib
import re
import sys

CATALOG = pathlib.Path("Localizable.xcstrings")
SOURCE_DIR = pathlib.Path("MangoAccounting")
# Swift files whose literals are never catalog keys: the invoice's own
# languages (de, en, fr, it) are picked in code, not looked up in the catalog.
NOT_CATALOG_SOURCES = {"InvoiceL10n.swift"}
TRANSLATIONS_DIR = pathlib.Path("scripts/translations")
LANGUAGES = ("de", "frk")

# frk spellings that scripts/translations/GLOSSARY.md rules out: pattern -> the
# spelling to use instead. --check flags every frk value that contains one.
FRK_VARIANTS = {
    r"Geschäftsjahre?n?|Gschäftsjahre?n?|Geschäftsjohr": "Gschäftsjohr",
    r"[Jj]ahr": "Johr",
    r"[Rr]echnungen\b": "Rechnunga",
    r"[Uu]nbezahlt|Lieferantenrechnung": "unzahlt / Lieferantnrechnung",
    r"[Bb]uchungen\b": "Buchunga",
    r"Dateien\b|Dateia\b": "Datein",
    r"Anlagen|Anlachen|Anlachn|Anlage(?!n)": "Anlagn",
    r"Geschäft": "Gschäft",
    r"\bnet\b": "ned",
    r"\bWarn-|\bWaren\b|\bWaren-": "Waar-",
    r"[Ää]ndrung": "Änderung",
    r"[Ää]nderungen\b": "Änderunga",
    r"\b[Kk](?:ei|aa|aane|aaner)\b": "ka / kane / kaner",
    r"\b[Ww]ird\b|\b[Ww]ärd\b": "werd",
    r"[Aa]bgeschlossen|[Aa]bgschlossnen\b|[Aa]bgschlossenen\b": "abgschlossna",
    r"\bvo dä\b|\b[Vv]on\b(?! – nach)": "vo de (and vo, not von)",
}

# printf-style specifiers as SwiftUI writes them into keys (%@, %lld, %.2f, %1$@).
# No space flag: "8.1 % auf" in a German sentence is text, not "% a".
FORMAT_SPECIFIER = re.compile(
    r"%(?:\d+\$)?[-+#0]*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA%]"
)

# key -> (de, frk)
TRANSLATIONS: dict[str, tuple[str, str]] = {
    # ---- Annual report (in-app labels; the generated PDF stays German) ----

    # ---- Asset classes (never extracted, so always showed in English) ----
    "IT & Computer": ("IT & Computer", "IT & Computer"),
    "Camera & Production Gear": (
        "Kamera- & Produktionsausrüstung", "Kamera- & Produktionszeich"),
    "Vehicles": ("Fahrzeuge", "Fahrzeuch"),
    "Office Furniture": ("Büromobiliar", "Büromöbl"),
    "Custom Rate": ("Eigener Satz", "Eichner Satz"),
    "Purchase price": ("Kaufpreis", "Kaufpreis"),

    # ---- Previously missing everyday strings ----
    "Uncategorized": ("Ohne Kategorie", "Ohne Kategorie"),
    "Update": ("Aktualisieren", "Aktualisiern"),
    "Duplicate": ("Duplizieren", "Dupliziern"),

    # ---- Format strings that had no translation ----
    "(%@ %@)": ("(%@ %@)", "(%@ %@)"),
    "01.01.%@ – 31.12.%@": ("01.01.%@ – 31.12.%@", "01.01.%@ – 31.12.%@"),

    # ---- Error and confirmation titles ----
    "Invoice": ("Rechnung", "Rechnung"),

    # ---- Transactions ----
    "Nothing Matches These Filters": (
        "Keine Treffer für diese Filter", "Nix gfundn mit den Filtern"),
    "No transactions in this year, type or category. "
    "Try a different fiscal year or clear the filters.": (
        "Keine Buchungen in diesem Jahr, Typ oder dieser Kategorie. "
        "Wähle ein anderes Geschäftsjahr oder setze die Filter zurück.",
        "Kane Buchunga in dem Johr, Typ oder der Kategorie. "
        "Nimm a anders Gschäftsjohr oder mach die Filter weg."),
    "Use this title and fill in its usual type, category and currency": (
        "Diesen Titel übernehmen und Typ, Kategorie und Währung wie üblich ausfüllen",
        "Den Titl nehma und Typ, Kategorie und Währung wie üblich neidou"),

    # ---- Invoices ----
    "Edit Invoice": ("Rechnung bearbeiten", "Rechnung bearbeitn"),
    "Duplicate as New Invoice": (
        "Als neue Rechnung duplizieren", "Als neue Rechnung dupliziern"),
    "PDF only": ("Nur PDF", "Nur PDF"),
    "Save Changes": ("Änderungen speichern", "Änderunga speichern"),
    "Remove this line": ("Diese Position entfernen", "Die Postn wegmacha"),
    "Reopen this invoice and change it": (
        "Diese Rechnung erneut öffnen und ändern",
        "Die Rechnung nochmal aufmacha und ändern"),
    "The PDF could not be created. Please try again.": (
        "Das PDF konnte nicht erstellt werden. Bitte versuche es erneut.",
        "Des PDF hods ned hikriecht. Probier's nochmal."),

    # ---- Database recovery ----
    "Your data could not be opened": (
        "Deine Daten konnten nicht geöffnet werden", "Deine Datn hods ned aufmachn könna"),
    "Try Again": ("Erneut versuchen", "Nochmal probiern"),
    "Back Up My Data and Start Fresh": (
        "Daten sichern und neu beginnen", "Datn sichern und neu anfanga"),
    "Your previous database was kept as a backup.": (
        "Deine bisherige Datenbank wurde als Sicherung behalten.",
        "Dei alte Datnbank is als Sicherung dablieebn."),
    "The database was created by a version of MangoAccounting that this version "
    "cannot read. Quitting and reopening sometimes clears this. Nothing has been "
    "changed on disk.": (
        "Die Datenbank wurde mit einer Version von MangoAccounting erstellt, die "
        "diese Version nicht lesen kann. Ein Neustart hilft manchmal. Auf der "
        "Festplatte wurde nichts verändert.",
        "D'Datnbank is mit ana Version vo MangoAccounting gmacht wordn, die die do "
        "ned lesn konn. A Neustart hilft manchmal. Auf der Plattn is nix verändert wordn."),
    "The database is available again.": (
        "Die Datenbank ist wieder verfügbar.", "D'Datnbank is widda do."),

    # ---- Appearance and accessibility (added with the visual refresh) ----
    "System": ("System", "System"),
    "Light": ("Hell", "Hell"),
    "Dark": ("Dunkel", "Dunkl"),
    "Tabs": ("Tabs", "Tabs"),
    "Manage categories": ("Kategorien verwalten", "Kategorien verwaltn"),
    "Remove attachment": ("Anhang entfernen", "Anhang wegmacha"),
    "Delete category": ("Kategorie löschen", "Kategorie löschn"),
    "Rename category": ("Kategorie umbenennen", "Kategorie umbenenna"),
    "Currency": ("Währung", "Währung"),

    # The generated annual report is a Swiss statutory document and stays in
    # German in every language. Stated explicitly so it reads as a decision
    # rather than an untranslated key falling back to its own text.
}

# Keys whose English originals are in use again; the German literals that had
# replaced them are gone.
REVIVE = [
    "Revenue", "Expenses",
    # Marked stale but still referenced by the source.
    "Bill Photo", "Timeframe",
]

# Keys no longer referenced anywhere in the source. Verified with a repo-wide
# search before listing here.
REMOVE = [
    # Renamed in the review pass (verified unused by a repo-wide search).
    "%@ bookings, %@ assets, %@ receipts and %@ archive files were exported.",
    "All Fiscal Years",
    "Annual Accounts",
    "Only a VAT-registered business may show VAT on an invoice. If you are not registered, VAT shown on an invoice would still be owed to the tax authority (MWSTG Art. 27), so the app leaves it off. The duty to register starts at CHF 100 000 turnover.",
    "Without input-tax deduction the price including VAT is the cost that is depreciated, so enter what you paid, including VAT. The private share is taken from the price excluding VAT: see “Price includes VAT” under Depreciation Settings.",
    # Renamed in the 2.0 wording pass (casing, one term per concept; a
    # repo-wide search verified that no source file still uses them). The
    # stored category name "Car Expenses" is data, not a catalog key:
    # CategoryDisplay shows it as "Car expenses".
    "Annual Loss", "Annual Profit", "Asset Class (ESTV)", "Asset Details",
    "Asset Name (e.g., RED Komodo)", "Client Information", "Depreciation Settings",
    "Due Date", "Expense Categories", "Fiscal Year:", "Income Categories",
    "Invoice Date", "Invoice Details", "Invoice Number", "Kilometers", "Line Items",
    "Linear Depreciation", "New Category Name", "No Bill Photo", "Other...",
    "Pick another entry from the list.", "Purchase Date", "Purchase Price",
    "Recent Transactions", "Total Expense", "Total Expenses", "Total Income",
    "Total Revenue", "Yearly Rate (%)", "Your Information", "Car Expenses",
    # Unused catalog entries that named assets "Inventar".
    "Unknown Asset", "Anlagevermogen (Inventar)",
    "Are you sure you want to delete this asset? This action cannot be undone.",
    "Purchase Price (CHF)",
    "Driver's Log",
    "Generiert durch MangoAccounting",
    "Note: Swiss ESTV generally allows 40% Degressive or 20% Linear for IT & Camera Equipment.",
    "Tap the ‘+’ button to add your first income or expense entry for this year.",
    "Tap the ‘+’ button to add your first income or expense entry.",
    "from January 1 to December 31, %@",
    "vom 1. Januar bis 31. Dezember %@",
    "Flussige Mittel (Bank/Kasse) in CHF",   # typo'd key, replaced by an English one
    "Fremdkapital (Schulden) in CHF",
    "Balance Sheet Data (Stichtag 31.12.)",
    "Erfolgsrechnung %@",                     # replaced by "Income Statement %@" in 1.2, itself unused now
    "Ertrag",                                 # in-app label, now "Revenue"
    "Aufwand",                                # in-app label, now "Expenses"
    "",                                       # empty key from a Picker("") label
]


def unit(value: str) -> dict:
    return {"stringUnit": {"state": "translated", "value": value}}


def load_translation_files(directory: pathlib.Path) -> tuple[dict[str, tuple[str, str]], list[str]]:
    """Merges every *.json in `directory`. Returns (translations, problems)."""
    merged: dict[str, tuple[str, str]] = {}
    origin: dict[str, str] = {}
    problems: list[str] = []
    if not directory.is_dir():
        return merged, problems

    for path in sorted(directory.glob("*.json")):
        try:
            data = json.loads(path.read_text(encoding="utf-8"))
        except json.JSONDecodeError as error:
            problems.append(f"{path}: not valid JSON ({error})")
            continue
        if not isinstance(data, dict):
            problems.append(f"{path}: the top level must be an object")
            continue

        for key, entry in data.items():
            if not isinstance(entry, dict):
                problems.append(f"{path.name}: {key!r} must map to an object with de and frk")
                continue
            values = [entry.get(language) for language in LANGUAGES]
            absent = [
                language for language, value in zip(LANGUAGES, values)
                if not isinstance(value, str) or not value.strip()
            ]
            if absent:
                problems.append(f"{path.name}: {key!r} has no {' or '.join(absent)} translation")
                continue
            pair = (values[0], values[1])
            if key in merged and merged[key] != pair:
                problems.append(f"{path.name}: {key!r} differs from the entry in {origin[key]}")
                continue
            merged[key] = pair
            origin[key] = path.name
    return merged, problems


def source_text(directory: pathlib.Path = SOURCE_DIR) -> str:
    """All Swift source of the app as one text, prepared for finding string literals.

    Escapes are undone (\\" and \\u{201C} become the characters), and literals
    joined with + are fused, because Xcode extracts a concatenation as one key.
    """
    text = "\n".join(path.read_text(encoding="utf-8") for path in sorted(directory.rglob("*.swift")) if path.name not in NOT_CATALOG_SOURCES)
    text = re.sub(r"\\u\{([0-9A-Fa-f]+)\}", lambda match: chr(int(match.group(1), 16)), text)
    text = text.replace('\\"', '"')
    return re.sub(r'"\s*\+\s*"', "", text)


def key_is_used(key: str, text: str) -> bool:
    """Whether a Swift literal can produce the catalog key (an interpolation matches %@, %lld, ...)."""
    if "\n" in key:
        return True  # multi-line literals are not searched, so such keys are kept
    pattern = ""
    position = 0
    for match in FORMAT_SPECIFIER.finditer(key):
        pattern += re.escape(key[position:match.start()])
        # An interpolation \(...) may hold quotes of its own; any other
        # character of the literal may not be a quote.
        pattern += "%" if match.group(0) == "%%" else r'(?:\\\([^\n]*?\)|[^"\n])*?'
        position = match.end()
    pattern += re.escape(key[position:])
    return re.search('"' + pattern + '"', text) is not None


def unused_keys(keys, text: str) -> list[str]:
    """Keys that no Swift literal of the app can produce."""
    return sorted(key for key in keys if key and not key_is_used(key, text))


def apply_translations(strings: dict, translations: dict[str, tuple[str, str]]) -> tuple[int, int]:
    """Writes de and frk for every key. Returns (added keys, changed values)."""
    added = updated = 0
    for key, (de, frk) in translations.items():
        entry = strings.setdefault(key, {})
        if not entry:
            added += 1
        entry.pop("extractionState", None)
        locs = entry.setdefault("localizations", {})
        for lang, value in (("de", de), ("frk", frk)):
            existing = locs.get(lang, {}).get("stringUnit", {}).get("value")
            if existing != value:
                if existing is not None:
                    updated += 1
                locs[lang] = unit(value)
    return added, updated


def has_translation(localization: dict | None) -> bool:
    if not localization:
        return False
    if "variations" in localization:
        return True
    value = localization.get("stringUnit", {}).get("value")
    return isinstance(value, str) and value.strip() != ""


def specifiers(text: str) -> list[str]:
    """Format specifiers in `text`, positions removed, %% ignored, sorted."""
    found = [re.sub(r"^%\d+\$", "%", match) for match in FORMAT_SPECIFIER.findall(text)]
    return sorted(spec for spec in found if spec != "%%")


def check(catalog: dict, translations: dict[str, tuple[str, str]], problems: list[str]) -> int:
    """Reports what is missing after applying every source. Writes nothing."""
    strings = copy.deepcopy(catalog["strings"])
    apply_translations(strings, translations)
    for key in REMOVE:
        strings.pop(key, None)
    text = source_text()
    unused_entries = unused_keys(translations, text)
    dropped = unused_keys([key for key in strings if key not in translations], text)
    for key in dropped:
        del strings[key]
    clashes = sorted(key for key in REMOVE if key in translations)
    spelling = [
        f"  {key!r}: {match.group(0)!r} should be {preferred!r}"
        for key, (_, frk) in sorted(translations.items())
        for pattern, preferred in FRK_VARIANTS.items()
        for match in [re.search(pattern, frk)] if match
    ]

    missing: list[str] = []
    mismatched: list[str] = []
    for key, entry in sorted(strings.items()):
        if entry.get("shouldTranslate") is False or entry.get("extractionState") == "stale":
            continue
        locs = entry.get("localizations", {})
        absent = [language for language in LANGUAGES if not has_translation(locs.get(language))]
        if absent:
            missing.append(f"  {key!r}: missing {', '.join(absent)}")
            continue
        expected = specifiers(key)
        for language in LANGUAGES:
            value = locs[language].get("stringUnit", {}).get("value")
            if isinstance(value, str) and specifiers(value) != expected:
                mismatched.append(f"  {key!r} [{language}]: {value!r} has {specifiers(value)}, key has {expected}")

    if problems:
        print(f"{len(problems)} problem(s) in {TRANSLATIONS_DIR}/:")
        for problem in problems:
            print(f"  {problem}")
    if spelling:
        print(f"{len(spelling)} frk value(s) with a spelling that GLOSSARY.md rules out:")
        print("\n".join(spelling))
    if clashes:
        print(f"{len(clashes)} key(s) are both listed in a translations source and in REMOVE (each run would add and remove them):")
        print("\n".join(f"  {key!r}" for key in clashes))
    if unused_entries:
        print(f"{len(unused_entries)} translation entr(ies) whose key no Swift source of the app uses (delete them):")
        print("\n".join(f"  {key!r}" for key in unused_entries))
    if dropped:
        print(f"note: a run would drop {len(dropped)} unused catalog key(s) that no translations source lists")
    if missing:
        print(f"{len(missing)} catalog key(s) without a de or frk translation:")
        print("\n".join(missing))
    if mismatched:
        print(f"{len(mismatched)} translation(s) whose format specifiers differ from the key:")
        print("\n".join(mismatched))
    if not (problems or missing or mismatched or clashes or unused_entries or spelling):
        print(f"ok: all {len(strings)} keys have de and frk translations")
        return 0
    return 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Maintain Localizable.xcstrings.")
    parser.add_argument("--check", action="store_true",
                        help="report missing or inconsistent translations without writing")
    args = parser.parse_args(argv)

    if not CATALOG.exists():
        print(f"error: {CATALOG} not found — run from the repository root", file=sys.stderr)
        return 1

    catalog = json.loads(CATALOG.read_text(encoding="utf-8"))
    from_files, problems = load_translation_files(TRANSLATIONS_DIR)
    # The workstream files are newer than the table and win on a clash.
    translations = {**TRANSLATIONS, **from_files}

    if args.check:
        return check(catalog, translations, problems)

    if problems:
        for problem in problems:
            print(f"error: {problem}", file=sys.stderr)
        return 1

    strings = catalog["strings"]
    added, updated = apply_translations(strings, translations)
    revived = removed = 0

    for key in REVIVE:
        entry = strings.get(key)
        if entry and entry.pop("extractionState", None):
            revived += 1

    for key in REMOVE:
        if strings.pop(key, None) is not None:
            removed += 1
    # Keys that no translations source lists and no Swift source of the app uses.
    text = source_text()
    for key in unused_keys([key for key in strings if key not in translations], text):
        del strings[key]
        removed += 1

    catalog["strings"] = dict(sorted(strings.items()))
    CATALOG.write_text(
        json.dumps(catalog, indent=2, ensure_ascii=False, sort_keys=False) + "\n",
        encoding="utf-8",
    )

    print(f"added {added}, updated {updated}, revived {revived}, removed {removed}")
    print(f"catalog now holds {len(catalog['strings'])} keys")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

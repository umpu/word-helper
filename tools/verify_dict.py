#!/usr/bin/env python3
"""Reconcile the dictionary counters: TEI source vs built SQLite.

Prints the same numbers that the probe (25-probe.md) measured and the numbers
actually stored by the app, then explains every removed item and prints
«сходится» / «расходится».

Usage:
    python3 tools/verify_dict.py
    python3 tools/verify_dict.py --tei Resources/eng-rus.tei --db Resources/dict.sqlite
"""

from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_dict  # noqa: E402


def scan_tei(tei_path: str) -> dict[str, int]:
    entries = 0
    quotes = 0
    duplicates_within_entry = 0

    for _headword, _pos, translations in build_dict.iter_entries(tei_path):
        entries += 1
        quotes += len(translations)
        duplicates_within_entry += len(translations) - len(set(translations))

    grouped_rows = 0
    grouped_translations = 0
    for _headword, _pos, translations in build_dict.parse_entries(tei_path):
        grouped_rows += 1
        grouped_translations += len(translations)

    return {
        "entries": entries,
        "quotes": quotes,
        "duplicates_within_entry": duplicates_within_entry,
        "duplicates_after_grouping": quotes - grouped_translations,
        "grouped_rows": grouped_rows,
        "grouped_translations": grouped_translations,
    }


def scan_db(db_path: str) -> tuple[int, int]:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        rows = conn.execute("SELECT COUNT(*) FROM entries").fetchone()[0]
        total = conn.execute(
            "SELECT COALESCE(SUM(json_array_length(translations_json)), 0) "
            "FROM entries"
        ).fetchone()[0]
        # Sanity check: every stored blob is a JSON array of non-empty strings.
        broken = 0
        for (blob,) in conn.execute("SELECT translations_json FROM entries"):
            try:
                values = json.loads(blob)
            except json.JSONDecodeError:
                broken += 1
                continue
            if not isinstance(values, list) or not all(
                isinstance(v, str) and v for v in values
            ):
                broken += 1
        if broken:
            raise SystemExit(f"invalid translations_json in {broken} rows")
    finally:
        conn.close()
    return rows, total


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--tei",
        default=os.path.join("Resources", "eng-rus.tei"),
        help="path to the FreeDict eng-rus TEI file",
    )
    parser.add_argument(
        "--db",
        default=os.path.join("Resources", "dict.sqlite"),
        help="path to the built SQLite dictionary",
    )
    args = parser.parse_args()

    for path, label in ((args.tei, "TEI"), (args.db, "SQLite")):
        if not os.path.exists(path):
            raise SystemExit(f"{label} file not found: {path}")

    tei = scan_tei(args.tei)
    db_rows, db_translations = scan_db(args.db)

    removed_rows = tei["entries"] - db_rows
    removed_translations = tei["quotes"] - db_translations

    print(f"source TEI : {args.tei}")
    print(f"SQLite     : {args.db}")
    print()
    print("| stage                                   | count   |")
    print("|-----------------------------------------|---------|")
    print(f"| TEI <entry>                              | {tei['entries']:7d} |")
    print(f"| TEI <quote> (cit type=trans, ru)         | {tei['quotes']:7d} |")
    print(f"| SQLite rows (headword+pos groups)        | {db_rows:7d} |")
    print(f"| SQLite SUM(json_array_length)            | {db_translations:7d} |")
    print()
    print("| difference                               | count   |")
    print("|-----------------------------------------|---------|")
    print(f"| entries merged (same headword+pos)       | {tei['entries'] - tei['grouped_rows']:7d} |")
    print(f"| duplicate translation strings            | {tei['duplicates_after_grouping']:7d} |")
    print(f"|   of which inside one entry              | {tei['duplicates_within_entry']:7d} |")
    print(f"| rows removed vs TEI entries              | {removed_rows:7d} |")
    print(f"| translations removed vs TEI quotes       | {removed_translations:7d} |")
    print()

    rows_ok = db_rows == tei["grouped_rows"]
    translations_ok = db_translations == tei["grouped_translations"]
    identity_ok = tei["quotes"] == db_translations + tei["duplicates_after_grouping"]
    rows_identity_ok = tei["entries"] == db_rows + removed_rows

    if rows_ok and translations_ok and identity_ok and rows_identity_ok:
        print(
            "вердикт: сходится — "
            f"{tei['entries']} = {db_rows} строк + {removed_rows} слияний; "
            f"{tei['quotes']} = {db_translations} переводов + "
            f"{tei['duplicates_after_grouping']} точных дублей"
        )
        return 0

    print(
        "вердикт: расходится — "
        f"rows {db_rows} vs {tei['grouped_rows']}, "
        f"translations {db_translations} vs {tei['grouped_translations']}"
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Reconcile the dictionary counters: WikDict source vs built SQLite.

Prints the probe numbers (25-wikdict-probe.md) for the source and the numbers
actually stored by the app, explains every removed item and prints
«сходится» / «расходится».

Usage:
    python3 tools/verify_dict.py
    python3 tools/verify_dict.py --src Resources/en-ru.sqlite3 --db Resources/dict.sqlite
"""

from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_dict_wikdict as builder  # noqa: E402


def scan_source(src_path: str) -> dict[str, int]:
    conn = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True)
    try:
        lemmas = conn.execute(
            "SELECT COUNT(DISTINCT written_rep) FROM translation "
            "WHERE trans_list IS NOT NULL AND trans_list <> ''"
        ).fetchone()[0]
        source_rows = conn.execute(
            "SELECT COUNT(*) FROM translation "
            "WHERE trans_list IS NOT NULL AND trans_list <> ''"
        ).fetchone()[0]
        source_tokens = conn.execute(
            "SELECT COALESCE(SUM("
            "length(trans_list) - length(replace(trans_list, '|', '')) + 1"
            "), 0) FROM translation "
            "WHERE trans_list IS NOT NULL AND trans_list <> ''"
        ).fetchone()[0]
    finally:
        conn.close()

    # Re-run the builder's pipeline in memory to attribute every loss.
    grouped: dict[tuple[str, str, str], list[str]] = {}
    raw_kept = 0
    for headword, pos, sense, translations in builder.iter_source_rows(src_path):
        if not headword:
            continue
        raw_kept += len(translations)
        key = (headword, pos, sense)
        bucket = grouped.setdefault(key, [])
        seen = set(bucket)
        for value in translations:
            if value not in seen:
                bucket.append(value)
                seen.add(value)

    grouped_rows = sum(1 for v in grouped.values() if v)
    grouped_translations = sum(len(v) for v in grouped.values() if v)
    return {
        "lemmas": lemmas,
        "source_rows": source_rows,
        "source_tokens": source_tokens,
        "raw_kept": raw_kept,
        "grouped_rows": grouped_rows,
        "grouped_translations": grouped_translations,
    }


def scan_db(db_path: str) -> tuple[int, int, int, int]:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        rows = conn.execute("SELECT COUNT(*) FROM entries").fetchone()[0]
        lemmas = conn.execute(
            "SELECT COUNT(DISTINCT headword) FROM entries"
        ).fetchone()[0]
        total = conn.execute(
            "SELECT COALESCE(SUM(json_array_length(translations_json)), 0) "
            "FROM entries"
        ).fetchone()[0]
        senses = conn.execute(
            "SELECT COUNT(*) FROM entries WHERE sense <> ''"
        ).fetchone()[0]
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
    return rows, lemmas, total, senses


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--src",
        default=os.path.join("Resources", "en-ru.sqlite3"),
        help="path to the WikDict en-ru.sqlite3 source",
    )
    parser.add_argument(
        "--db",
        default=os.path.join("Resources", "dict.sqlite"),
        help="path to the built SQLite dictionary",
    )
    args = parser.parse_args()

    for path, label in ((args.src, "source"), (args.db, "SQLite")):
        if not os.path.exists(path):
            raise SystemExit(f"{label} file not found: {path}")

    src = scan_source(args.src)
    db_rows, db_lemmas, db_translations, db_senses = scan_db(args.db)

    cleaned_out = src["source_tokens"] - src["raw_kept"]
    duplicate_translations = src["raw_kept"] - src["grouped_translations"]
    merged_rows = src["source_rows"] - src["grouped_rows"]

    print(f"source     : {args.src}")
    print(f"SQLite     : {args.db}")
    print()
    print("| stage                                    | count   |")
    print("|------------------------------------------|---------|")
    print(f"| source lemmas (distinct headword)         | {src['lemmas']:7d} |")
    print(f"| source sense rows (translation)           | {src['source_rows']:7d} |")
    print(f"| source translations (pipe tokens)         | {src['source_tokens']:7d} |")
    print(f"| SQLite rows (headword+pos+sense)          | {db_rows:7d} |")
    print(f"| SQLite lemmas (distinct headword)         | {db_lemmas:7d} |")
    print(f"| SQLite SUM(json_array_length)             | {db_translations:7d} |")
    print(f"| SQLite rows with a sense                  | {db_senses:7d} |")
    print()
    print("| difference                                | count   |")
    print("|-------------------------------------------|---------|")
    print(f"| tokens dropped by markup/empty cleaning   | {cleaned_out:7d} |")
    print(f"| duplicate translation strings             | {duplicate_translations:7d} |")
    print(f"| sense rows merged (same word+pos+sense)   | {merged_rows:7d} |")
    print()

    rows_ok = db_rows == src["grouped_rows"]
    lemmas_ok = db_lemmas == src["lemmas"]
    translations_ok = db_translations == src["grouped_translations"]
    identity_ok = (
        src["source_tokens"]
        == db_translations + cleaned_out + duplicate_translations
    )
    rows_identity_ok = src["source_rows"] == db_rows + merged_rows

    if rows_ok and lemmas_ok and translations_ok and identity_ok and rows_identity_ok:
        print(
            "вердикт: сходится — "
            f"{src['lemmas']} лемм, {db_rows} строк; "
            f"{src['source_tokens']} токенов = {db_translations} переводов + "
            f"{cleaned_out} очищено + {duplicate_translations} дублей"
        )
        return 0

    print(
        "вердикт: расходится — "
        f"rows {db_rows} vs {src['grouped_rows']}, "
        f"lemmas {db_lemmas} vs {src['lemmas']}, "
        f"translations {db_translations} vs {src['grouped_translations']}"
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())

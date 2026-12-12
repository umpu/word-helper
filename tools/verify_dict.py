#!/usr/bin/env python3
"""Reconcile the merged dictionary counters: WikDict + kaikki vs SQLite.

Rebuilds the merge in memory with the same functions as
``build_dict_merged.py`` and checks that the SQLite file stores exactly the
expected lemmas, rows, translations, senses, IPA and examples.

Usage:
    python3 tools/verify_dict.py --kaikki path/to/full.jsonl.gz
    python3 tools/verify_dict.py --src Resources/en-ru.sqlite3 \
        --kaikki path/to/full.jsonl.gz --db Resources/dict.sqlite
"""

from __future__ import annotations

import argparse
import gzip
import json
import os
import re
import sqlite3
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_dict_merged as builder  # noqa: E402
import build_dict_wikdict as wikdict  # noqa: E402

MAX_EXAMPLES = builder.MAX_EXAMPLES_PER_LEMMA


def scan_kaikki(path: str) -> dict[str, int]:
    records = 0
    lemmas: set[str] = set()
    translation_pairs = 0
    with builder.open_jsonl(path) as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                raw = json.loads(line)
            except json.JSONDecodeError:
                continue
            word = builder.clean_text(raw.get("word"))
            if (
                not word
                or not builder.has_latin(word)
                or builder.has_digit(word)
            ):
                continue
            ru = [
                builder.clean_text(t.get("word"))
                for t in raw.get("translations") or []
                if t.get("code") in (None, "ru")
            ]
            ru = [value for value in ru if value]
            if not ru:
                continue
            records += 1
            lemmas.add(wikdict.norm_headword(word))
            translation_pairs += len(ru)
    return {
        "records": records,
        "lemmas": len(lemmas),
        "translation_pairs": translation_pairs,
    }


def scan_wikdict(path: str) -> dict[str, int]:
    lemmas: set[str] = set()
    rows = 0
    tokens = 0
    for headword, _pos, _sense, translations in wikdict.iter_source_rows(path):
        headword = builder.clean_text(headword)
        if (
            not headword
            or not translations
            or not builder.has_latin(headword)
            or builder.has_digit(headword)
        ):
            continue
        lemmas.add(wikdict.norm_headword(headword))
        rows += 1
        tokens += len(translations)
    return {"lemmas": len(lemmas), "rows": rows, "tokens": tokens}


def scan_db(path: str) -> dict[str, int]:
    conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
    try:
        columns = {row[1] for row in conn.execute("PRAGMA table_info(entries)")}
        for required in ("sense", "ipa"):
            if required not in columns:
                raise SystemExit(f"entries is missing the {required!r} column")
        if "examples" not in {
            row[0]
            for row in conn.execute(
                "SELECT name FROM sqlite_master WHERE type='table'"
            )
        }:
            raise SystemExit("examples table is missing")

        rows = conn.execute("SELECT COUNT(*) FROM entries").fetchone()[0]
        lemmas = conn.execute(
            "SELECT COUNT(DISTINCT headword_normalized) FROM entries"
        ).fetchone()[0]
        translations = 0
        senses = 0
        ipa = 0
        broken = 0
        duplicates = 0
        for blob, sense, ipa_value in conn.execute(
            "SELECT translations_json, sense, ipa FROM entries"
        ):
            try:
                values = json.loads(blob)
            except json.JSONDecodeError:
                broken += 1
                continue
            if not isinstance(values, list) or not values or not all(
                isinstance(v, str) and v for v in values
            ):
                broken += 1
                continue
            translations += len(values)
            if len(values) != len(set(values)):
                duplicates += 1
            if sense:
                senses += 1
            if ipa_value:
                ipa += 1
        examples = conn.execute("SELECT COUNT(*) FROM examples").fetchone()[0]
        orphan_examples = conn.execute(
            "SELECT COUNT(*) FROM examples ex "
            "LEFT JOIN entries e ON e.id = ex.entry_id WHERE e.id IS NULL"
        ).fetchone()[0]
        max_per_lemma = conn.execute(
            "SELECT COALESCE(MAX(c), 0) FROM ("
            "SELECT e.headword_normalized, COUNT(*) c FROM examples ex "
            "JOIN entries e ON e.id = ex.entry_id GROUP BY 1)"
        ).fetchone()[0]
        integrity = conn.execute("PRAGMA integrity_check").fetchone()[0]
        version = conn.execute("PRAGMA user_version").fetchone()[0]
    finally:
        conn.close()

    if broken:
        raise SystemExit(f"invalid translations_json in {broken} rows")
    if duplicates:
        raise SystemExit(f"duplicate translation strings in {duplicates} rows")
    if orphan_examples:
        raise SystemExit(f"{orphan_examples} examples point at missing entries")
    if max_per_lemma > MAX_EXAMPLES:
        raise SystemExit(f"{max_per_lemma} examples on one lemma (max {MAX_EXAMPLES})")
    if integrity != "ok":
        raise SystemExit(f"integrity_check: {integrity}")

    return {
        "rows": rows,
        "lemmas": lemmas,
        "translations": translations,
        "senses": senses,
        "ipa": ipa,
        "examples": examples,
        "max_per_lemma": max_per_lemma,
        "version": version,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--src",
        default=os.path.join("Resources", "en-ru.sqlite3"),
        help="WikDict en-ru.sqlite3 source",
    )
    parser.add_argument(
        "--kaikki",
        default=os.environ.get("KAIKKI_JSONL", ""),
        help="kaikki EN→RU slice (.jsonl or .jsonl.gz)",
    )
    parser.add_argument(
        "--db",
        default=os.path.join("Resources", "dict.sqlite"),
        help="built SQLite dictionary",
    )
    args = parser.parse_args()

    if not args.kaikki:
        raise SystemExit("missing --kaikki: pass the kaikki EN→RU JSONL slice")
    for path, label in (
        (args.src, "WikDict source"),
        (args.kaikki, "kaikki slice"),
        (args.db, "SQLite"),
    ):
        if not os.path.exists(path):
            raise SystemExit(f"{label} not found: {path}")

    wd = scan_wikdict(args.src)
    kaikki = scan_kaikki(args.kaikki)

    entries, kaikki_records, examples_by_lemma = builder.prepare_entries(
        args.src, args.kaikki
    )
    expected_rows = 0
    expected_translations = 0
    expected_senses = 0
    expected_ipa = 0
    for key, record in entries.items():
        if not record["translations"]:
            continue
        expected_rows += 1
        expected_translations += len(record["translations"])
        kaikki_record = kaikki_records.get(key) or {}
        if kaikki_record.get("sense") or record["sense"]:
            expected_senses += 1
        if kaikki_record.get("ipa"):
            expected_ipa += 1
    expected_examples = sum(
        min(len(values), MAX_EXAMPLES) for values in examples_by_lemma.values()
    )
    # Cleaning can drop a source row (no Latin letters, empty translations),
    # so the authoritative lemma set is the in-memory merge, not the raw
    # sources. This still validates that SQLite stores exactly what the
    # shared builder computes.
    expected_lemmas = {
        norm
        for (norm, _pos), record in entries.items()
        if record["translations"]
    }

    db = scan_db(args.db)

    print(f"WikDict    : {args.src}")
    print(f"kaikki     : {args.kaikki}")
    print(f"SQLite     : {args.db}")
    print()
    print("| stage                                      | WikDict | kaikki | SQLite |")
    print("|--------------------------------------------|---------|--------|--------|")
    print(f"| lemmas (normalized)                        | {wd['lemmas']:7d} | {kaikki['lemmas']:7d} | {db['lemmas']:6d} |")
    print(f"| rows / records                             | {wd['rows']:7d} | {kaikki['records']:6d} | {db['rows']:6d} |")
    print(f"| translations                               | {wd['tokens']:7d} | {kaikki['translation_pairs']:6d} | {db['translations']:6d} |")
    print(f"| senses                                     |       - |      - | {db['senses']:6d} |")
    print(f"| entries with IPA                           |       - |      - | {db['ipa']:6d} |")
    print(f"| examples                                   |       - |      - | {db['examples']:6d} |")
    print()
    print("| check                                      | expected | actual |")
    print("|--------------------------------------------|----------|--------|")
    print(f"| entries rows                               | {expected_rows:8d} | {db['rows']:6d} |")
    print(f"| translations                               | {expected_translations:8d} | {db['translations']:6d} |")
    print(f"| rows with sense                            | {expected_senses:8d} | {db['senses']:6d} |")
    print(f"| rows with IPA                              | {expected_ipa:8d} | {db['ipa']:6d} |")
    print(f"| examples                                   | {expected_examples:8d} | {db['examples']:6d} |")
    print()
    print(f"user_version: {db['version']} (expected {builder.SCHEMA_VERSION})")
    ipa_pct = 100.0 * db["ipa"] / db["rows"] if db["rows"] else 0
    sense_pct = 100.0 * db["senses"] / db["rows"] if db["rows"] else 0
    print(f"IPA coverage: {ipa_pct:.2f}% of rows; sense coverage: {sense_pct:.2f}%")

    ok = (
        db["rows"] == expected_rows
        and db["translations"] == expected_translations
        and db["senses"] == expected_senses
        and db["ipa"] == expected_ipa
        and db["examples"] == expected_examples
        and db["version"] == builder.SCHEMA_VERSION
        and db["lemmas"] == len(expected_lemmas)
    )
    if ok:
        print(
            "вердикт: сходится — "
            f"{db['lemmas']} лемм, {db['rows']} строк, "
            f"{db['translations']} переводов, {db['senses']} смыслов, "
            f"{db['ipa']} с IPA, {db['examples']} примеров"
        )
        return 0

    print(
        "вердикт: расходится — "
        f"rows {db['rows']} vs {expected_rows}, "
        f"translations {db['translations']} vs {expected_translations}, "
        f"senses {db['senses']} vs {expected_senses}, "
        f"ipa {db['ipa']} vs {expected_ipa}, "
        f"examples {db['examples']} vs {expected_examples}"
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())

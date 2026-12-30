#!/usr/bin/env python3
"""Reconcile the merged dictionary counters: WikDict + kaikki vs SQLite.

Rebuilds the merge in memory with the same functions as
``build_dict_merged.py`` and checks that the SQLite file stores exactly the
expected lemmas, rows, translations, senses, IPA and examples.

Without the source files (for example in CI) the committed dictionary is
verified on its own with ``--db-only``: schema, integrity, JSON, counters and
data-quality checks that do not require rebuilding the merge.

Usage:
    python3 tools/verify_dict.py --kaikki path/to/full.jsonl.gz
    python3 tools/verify_dict.py --src Resources/en-ru.sqlite3 \
        --kaikki path/to/full.jsonl.gz --db Resources/dict.sqlite
    python3 tools/verify_dict.py --db-only --db Resources/dict.sqlite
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

# Quality checks reported by scan_db(). Empty/uppercase normalized keys and
# unknown POS are hard invariants. The three ceilings below are pinned to the
# current committed dictionary so CI catches regressions without pretending
# the data is cleaner than it is; as the builder is improved they should be
# lowered. See WH-5/WH-12/WH-18.
MAX_SENSE_LENGTH = 1000
MAX_EMPTY_POS_PERCENT = 26.0
MAX_SUSPICIOUS_HEADWORDS = 270
KNOWN_POS = {
    "",
    "Adjective",
    "Adverb",
    "Article",
    "Conjunction",
    "Contraction",
    "Determiner",
    "Interfix",
    "Interjection",
    "Noun",
    "Number",
    "Numeral",
    "Particle",
    "Phrase",
    "Postposition",
    "Preposition",
    "Prepositional_phrase",
    "Prefix",
    "Pronoun",
    "Proper_noun",
    "Proverb",
    "Punctuation",
    "Suffix",
    "Symbol",
    "Verb",
}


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


def scan_db(path: str) -> dict[str, int | float]:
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
        empty_pos = conn.execute(
            "SELECT COUNT(*) FROM entries WHERE pos = ''"
        ).fetchone()[0]
        invalid_headwords = conn.execute(
            "SELECT COUNT(*) FROM entries WHERE "
            "headword_normalized = '' "
            "OR headword_normalized <> TRIM(headword_normalized) "
            "OR headword_normalized <> LOWER(headword_normalized)"
        ).fetchone()[0]
        suspicious_headwords = conn.execute(
            "SELECT COUNT(*) FROM entries WHERE "
            "headword_normalized GLOB '*[А-Яа-яЁё]*' "
            "OR instr(headword, '[') > 0 OR instr(headword, ']') > 0 "
            "OR headword LIKE '#%'"
        ).fetchone()[0]
        max_sense_length = conn.execute(
            "SELECT COALESCE(MAX(LENGTH(sense)), 0) FROM entries"
        ).fetchone()[0]
        unknown_pos = conn.execute(
            "SELECT COUNT(*) FROM entries WHERE pos NOT IN ("
            + ",".join("?" for _ in KNOWN_POS)
            + ")",
            sorted(KNOWN_POS),
        ).fetchone()[0]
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
    empty_pos_percent = 100.0 * empty_pos / rows if rows else 0.0
    if empty_pos_percent > MAX_EMPTY_POS_PERCENT:
        raise SystemExit(
            f"{empty_pos} rows without pos ({empty_pos_percent:.2f}%, "
            f"max {MAX_EMPTY_POS_PERCENT:.2f}%)"
        )
    if invalid_headwords:
        raise SystemExit(
            f"{invalid_headwords} entries with invalid headword_normalized"
        )
    if suspicious_headwords > MAX_SUSPICIOUS_HEADWORDS:
        raise SystemExit(
            f"{suspicious_headwords} entries with suspicious headwords "
            f"(max {MAX_SUSPICIOUS_HEADWORDS})"
        )
    if max_sense_length > MAX_SENSE_LENGTH:
        raise SystemExit(
            f"sense length {max_sense_length} exceeds {MAX_SENSE_LENGTH}"
        )
    if unknown_pos:
        raise SystemExit(f"{unknown_pos} entries with unknown pos")

    return {
        "rows": rows,
        "lemmas": lemmas,
        "translations": translations,
        "senses": senses,
        "ipa": ipa,
        "examples": examples,
        "max_per_lemma": max_per_lemma,
        "version": version,
        "empty_pos": empty_pos,
        "empty_pos_percent": empty_pos_percent,
        "invalid_headwords": invalid_headwords,
        "suspicious_headwords": suspicious_headwords,
        "max_sense_length": max_sense_length,
        "unknown_pos": unknown_pos,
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
    parser.add_argument(
        "--db-only",
        action="store_true",
        help="verify the committed SQLite file without the source dictionaries",
    )
    args = parser.parse_args()

    if args.db_only:
        if not os.path.exists(args.db):
            raise SystemExit(f"SQLite not found: {args.db}")
        db = scan_db(args.db)
        print(f"SQLite     : {args.db}")
        print()
        print(f"user_version: {db['version']} (expected {builder.SCHEMA_VERSION})")
        print(
            f"rows: {db['rows']}, lemmas: {db['lemmas']}, "
            f"translations: {db['translations']}, senses: {db['senses']}, "
            f"ipa: {db['ipa']}, examples: {db['examples']}"
        )
        print(
            f"empty pos: {db['empty_pos']} ({db['empty_pos_percent']:.2f}%), "
            f"invalid headwords: {db['invalid_headwords']}, "
            f"suspicious headwords: {db['suspicious_headwords']}, "
            f"max sense length: {db['max_sense_length']}, "
            f"unknown pos: {db['unknown_pos']}"
        )
        if db["version"] != builder.SCHEMA_VERSION:
            print(
                f"вердикт: расходится — user_version {db['version']} "
                f"vs {builder.SCHEMA_VERSION}"
            )
            return 1
        print(
            "вердикт: готовый словарь корректен — "
            f"схема v{db['version']}, {db['rows']} строк, "
            f"{db['translations']} переводов"
        )
        return 0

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
    print(
        f"empty pos: {db['empty_pos']} ({db['empty_pos_percent']:.2f}%), "
        f"invalid headwords: {db['invalid_headwords']}, "
        f"suspicious headwords: {db['suspicious_headwords']}, "
        f"max sense length: {db['max_sense_length']}, "
        f"unknown pos: {db['unknown_pos']}"
    )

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

#!/usr/bin/env python3
"""Build the app's merged EN→RU SQLite dictionary (WikDict + kaikki).

Sources
-------
1. WikDict en-ru.sqlite3, release 2_2026-11 (2026-11-25)
   https://download.wikdict.com/dictionaries/sqlite/2_2026-11/en-ru.sqlite3
   CC BY-SA 4.0 (see ../NOTICE). Provides lemmas, Russian translations,
   part of speech and a short English sense gloss per translation row.

2. kaikki.org raw-wiktextract EN→RU slice (JSONL / JSONL.gz), produced by
   ``process.py`` in runs/2026-12-13-1300-h-superdict-limits/. Provides senses
   (English glosses), IPA (``sounds[].ipa``) and English usage examples.

Merge model
-----------
The lookup key is the normalized lemma (NFKD, combining marks removed,
casefold) followed by the canonical part of speech: ``(lemma, pos)``. One
``entries`` row is written per key.

* ``translations_json`` — union, exact-string deduplicated, WikDict tokens
  first (source order), kaikki tokens appended.
* ``sense`` — first English gloss from kaikki; WikDict sense when kaikki has
  no gloss for the key.
* ``ipa`` — first kaikki ``sounds[].ipa`` matching ``/…/``; empty otherwise.
* ``examples(entry_id, text)`` — up to three English examples per lemma from
  kaikki, attached to the lemma's first (lowest-id) entry.

WikDict rows without a POS are backfilled with the unique kaikki POS for the
same lemma when one exists; otherwise they stay under POS ``""``.

Only the Python standard library is used.

Usage:
    python3 tools/build_dict_merged.py --kaikki /path/to/full.jsonl.gz
    python3 tools/build_dict_merged.py --src Resources/en-ru.sqlite3 \
        --kaikki /path/to/full.jsonl.gz --out Resources/dict.sqlite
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
import build_dict_wikdict as wikdict  # noqa: E402

DEFAULT_SRC = os.path.join("Resources", "en-ru.sqlite3")
DEFAULT_OUT = os.path.join("Resources", "dict.sqlite")
SCHEMA_VERSION = 3
MAX_EXAMPLES_PER_LEMMA = 3

# kaikki part-of-speech tags → the WikDict names already understood by
# ContentView.posLabel. Unknown tags keep their own spelling.
KAIKKI_POS = {
    "noun": "Noun",
    "verb": "Verb",
    "adj": "Adjective",
    "adv": "Adverb",
    "name": "Proper_noun",
    "phrase": "Phrase",
    "prep_phrase": "Prepositional_phrase",
    "intj": "Interjection",
    "proverb": "Proverb",
    "prefix": "Prefix",
    "num": "Numeral",
    "prep": "Preposition",
    "suffix": "Suffix",
    "pron": "Pronoun",
    "conj": "Conjunction",
    "det": "Determiner",
    "particle": "Particle",
    "contraction": "Contraction",
    "postp": "Postposition",
    "symbol": "Symbol",
    "punct": "Punctuation",
}

_IPA = re.compile(r"^/.+/$")
_CYRILLIC = re.compile(r"[\u0400-\u04FF]")
_LATIN = re.compile(r"[A-Za-z]")


def canon_kaikki_pos(pos: str) -> str:
    pos = (pos or "").strip()
    if not pos:
        return ""
    mapped = KAIKKI_POS.get(pos)
    if mapped:
        return mapped
    return pos[:1].upper() + pos[1:]


def clean_text(value: str | None) -> str:
    """NFC + collapse whitespace; preserve stress marks and letter case."""
    if not value:
        return ""
    return unicodedata.normalize("NFC", " ".join(value.split())).strip()


def clean_example(value: str | None) -> str:
    text = clean_text(value)
    if not text:
        return ""
    # Keep English examples only: drop lines that are mostly Cyrillic or that
    # carry no Latin letters at all (quotes, numbers).
    if _CYRILLIC.search(text) or not _LATIN.search(text):
        return ""
    return text


def open_jsonl(path: str):
    if path.endswith(".gz"):
        return gzip.open(path, "rt", encoding="utf-8")
    return open(path, "r", encoding="utf-8")


def load_kaikki(path: str):
    """Return ({key: record}, {lemma: set(pos)})."""
    records: dict[tuple[str, str], dict] = {}
    lemma_pos: dict[str, set[str]] = {}

    with open_jsonl(path) as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                raw = json.loads(line)
            except json.JSONDecodeError:
                continue

            word = clean_text(raw.get("word"))
            if not word:
                continue
            pos = canon_kaikki_pos(raw.get("pos"))
            key = (wikdict.norm_headword(word), pos)

            ipa = ""
            for sound in raw.get("sounds") or []:
                # raw-wiktextract: {"ipa": "/…/"}; processed slice: "/…/".
                raw_ipa = sound if isinstance(sound, str) else sound.get("ipa")
                value = clean_text(raw_ipa)
                if value and _IPA.match(value):
                    ipa = value
                    break

            sense = ""
            examples: list[str] = []
            for sense_obj in raw.get("senses") or []:
                if not sense:
                    for gloss in sense_obj.get("glosses") or []:
                        value = clean_text(gloss)
                        if value:
                            sense = value
                            break
                for example in sense_obj.get("examples") or []:
                    # raw-wiktextract: {"text": "…"}; processed slice: "…".
                    raw_text = (
                        example if isinstance(example, str) else example.get("text")
                    )
                    text = clean_example(raw_text)
                    if text and text not in examples:
                        examples.append(text)
                        if len(examples) >= MAX_EXAMPLES_PER_LEMMA:
                            break
                if len(examples) >= MAX_EXAMPLES_PER_LEMMA:
                    break

            translations: list[str] = []
            seen: set[str] = set()
            for translation in raw.get("translations") or []:
                # raw-wiktextract tags each entry with code; the processed
                # slice keeps only Russian, so code may be absent.
                code = translation.get("code")
                if code not in (None, "ru"):
                    continue
                value = clean_text(translation.get("word"))
                if value and value not in seen:
                    seen.add(value)
                    translations.append(value)
            if not translations:
                continue

            record = records.get(key)
            if record is None:
                records[key] = {
                    "headword": word,
                    "ipa": ipa,
                    "sense": sense,
                    "translations": translations,
                    "examples": examples,
                }
                lemma_pos.setdefault(key[0], set()).add(pos)
            else:
                # Defensive: duplicate (lemma, pos) records in the slice.
                if not record["ipa"]:
                    record["ipa"] = ipa
                if not record["sense"]:
                    record["sense"] = sense
                seen = set(record["translations"])
                for value in translations:
                    if value not in seen:
                        seen.add(value)
                        record["translations"].append(value)
                for text in examples:
                    if text not in record["examples"]:
                        record["examples"].append(text)
                lemma_pos.setdefault(key[0], set()).add(pos)

    return records, lemma_pos


def load_wikdict(src_path: str, kaikki_lemmas: dict[str, set[str]]):
    """Return ({key: record}, {lemma: list(examples)})."""
    entries: dict[tuple[str, str], dict] = {}

    for headword, pos, sense, translations in wikdict.iter_source_rows(src_path):
        if not headword:
            continue
        norm = wikdict.norm_headword(headword)
        if not pos:
            candidates = kaikki_lemmas.get(norm)
            if candidates and len(candidates) == 1:
                pos = next(iter(candidates))
        key = (norm, pos)

        record = entries.get(key)
        if record is None:
            record = entries[key] = {
                "headword": headword,
                "sense": "",
                "translations": [],
            }
        if not record["sense"] and sense:
            record["sense"] = sense
        seen = set(record["translations"])
        for value in translations:
            if value not in seen:
                seen.add(value)
                record["translations"].append(value)

    return entries


def prepare_entries(src_path: str, kaikki_path: str):
    """Merge both sources in memory; shared by the builder and verifier."""
    kaikki, kaikki_lemmas = load_kaikki(kaikki_path)
    entries = load_wikdict(src_path, kaikki_lemmas)

    # Add kaikki-only keys. Translations go after WikDict's, per the spec.
    for key, record in kaikki.items():
        existing = entries.get(key)
        if existing is None:
            entries[key] = {
                "headword": record["headword"],
                "sense": record["sense"],
                "translations": list(record["translations"]),
            }
            continue
        seen = set(existing["translations"])
        for value in record["translations"]:
            if value not in seen:
                seen.add(value)
                existing["translations"].append(value)

    # examples per lemma: union across POS, first three, attached to the
    # lemma's first entry below.
    examples_by_lemma: dict[str, list[str]] = {}
    for (norm, _pos), record in kaikki.items():
        bucket = examples_by_lemma.setdefault(norm, [])
        for text in record["examples"]:
            if text not in bucket:
                bucket.append(text)
    return entries, kaikki, examples_by_lemma


def build(src_path: str, kaikki_path: str, out_path: str) -> dict[str, int]:
    entries, kaikki, examples_by_lemma = prepare_entries(src_path, kaikki_path)

    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    if os.path.exists(out_path):
        os.remove(out_path)

    conn = sqlite3.connect(out_path)
    cur = conn.cursor()
    cur.execute(
        """
        CREATE TABLE entries (
            id INTEGER PRIMARY KEY,
            headword_normalized TEXT NOT NULL,
            headword TEXT NOT NULL,
            pos TEXT NOT NULL,
            translations_json TEXT NOT NULL,
            sense TEXT NOT NULL,
            ipa TEXT NOT NULL
        )
        """
    )
    cur.execute(
        """
        CREATE TABLE examples (
            id INTEGER PRIMARY KEY,
            entry_id INTEGER NOT NULL,
            text TEXT NOT NULL
        )
        """
    )

    stats = {
        "lemmas": 0,
        "rows": 0,
        "translations": 0,
        "senses": 0,
        "ipa": 0,
        "examples": 0,
    }
    inserted: list[tuple[tuple[str, str], str, dict]] = []
    for key in sorted(entries):
        norm, pos = key
        record = entries[key]
        if not record["translations"]:
            continue
        inserted.append((key, norm, record))

    batch: list[tuple[str, str, str, str, str, str]] = []
    first_entry_by_lemma: dict[str, int] = {}
    cur.execute("BEGIN")
    next_id = 1
    for key, norm, record in inserted:
        kaikki_record = kaikki.get(key)
        sense = (kaikki_record or {}).get("sense") or record["sense"]
        ipa = (kaikki_record or {}).get("ipa") or ""
        batch.append(
            (
                norm,
                record["headword"],
                key[1],
                json.dumps(record["translations"], ensure_ascii=False),
                sense,
                ipa,
            )
        )
        stats["rows"] += 1
        stats["translations"] += len(record["translations"])
        stats["senses"] += 1 if sense else 0
        stats["ipa"] += 1 if ipa else 0
        first_entry_by_lemma.setdefault(norm, next_id)
        next_id += 1
        if len(batch) >= 2000:
            cur.executemany(
                "INSERT INTO entries (headword_normalized, headword, pos, "
                "translations_json, sense, ipa) VALUES (?, ?, ?, ?, ?, ?)",
                batch,
            )
            batch.clear()
    if batch:
        cur.executemany(
            "INSERT INTO entries (headword_normalized, headword, pos, "
            "translations_json, sense, ipa) VALUES (?, ?, ?, ?, ?, ?)",
            batch,
        )

    example_batch: list[tuple[int, str]] = []
    for norm in sorted(examples_by_lemma):
        entry_id = first_entry_by_lemma.get(norm)
        if entry_id is None:
            continue
        for text in examples_by_lemma[norm][:MAX_EXAMPLES_PER_LEMMA]:
            example_batch.append((entry_id, text))
            stats["examples"] += 1
        if len(example_batch) >= 2000:
            cur.executemany(
                "INSERT INTO examples (entry_id, text) VALUES (?, ?)",
                example_batch,
            )
            example_batch.clear()
    if example_batch:
        cur.executemany(
            "INSERT INTO examples (entry_id, text) VALUES (?, ?)", example_batch
        )

    cur.execute(
        "CREATE INDEX idx_entries_normalized ON entries(headword_normalized)"
    )
    cur.execute(
        "CREATE INDEX idx_entries_headword ON entries(headword_normalized, pos)"
    )
    cur.execute("CREATE INDEX idx_examples_entry ON examples(entry_id)")
    cur.execute(f"PRAGMA user_version = {SCHEMA_VERSION}")
    conn.commit()
    conn.execute("VACUUM")
    conn.close()

    stats["lemmas"] = conn_total_lemmas(out_path)
    return stats


def conn_total_lemmas(db_path: str) -> int:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        return conn.execute(
            "SELECT COUNT(DISTINCT headword_normalized) FROM entries"
        ).fetchone()[0]
    finally:
        conn.close()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--src", default=DEFAULT_SRC, help="WikDict en-ru.sqlite3")
    parser.add_argument(
        "--kaikki",
        default=os.environ.get("KAIKKI_JSONL", ""),
        help="kaikki EN→RU slice (.jsonl or .jsonl.gz)",
    )
    parser.add_argument("--out", default=DEFAULT_OUT, help="output sqlite path")
    args = parser.parse_args()

    if not args.kaikki:
        raise SystemExit(
            "missing --kaikki: pass the kaikki EN→RU JSONL slice "
            "(e.g. runs/2026-12-13-1300-h-superdict-limits/full.jsonl.gz)"
        )
    if not os.path.exists(args.kaikki):
        raise SystemExit(f"kaikki slice not found: {args.kaikki}")
    if not os.path.exists(args.src):
        wikdict.download_source(args.src)

    stats = build(args.src, args.kaikki, args.out)
    size = os.path.getsize(args.out)
    print(
        f"wrote {args.out}: {stats['lemmas']} lemmas, {stats['rows']} rows, "
        f"{stats['translations']} translations, {stats['senses']} senses, "
        f"{stats['ipa']} with IPA, {stats['examples']} examples, "
        f"{size} bytes ({size / 1048576:.2f} MiB)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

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

* ``translations_json`` — union, case-insensitively deduplicated, WikDict
  tokens first (source order), kaikki tokens appended.
* ``sense`` — first English gloss from kaikki; WikDict sense when kaikki has
  no gloss for the key.
* ``ipa`` — first kaikki ``sounds[].ipa`` matching ``/…/``; empty otherwise.
* ``examples(entry_id, text)`` — up to three English examples per lemma from
  kaikki, attached to the lemma's first (lowest-id) entry.

Every text field is cleaned first: HTML tags/comments and entities are
removed or decoded, wiki markup is unwrapped, invisible/control characters
are dropped, whitespace is collapsed, known trailing grammatical marks are
stripped from translations, and lemmas without any Latin letter are dropped.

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
import html
import json
import os
import re
import sqlite3
import sys
import unicodedata

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_dict_wikdict as wikdict  # noqa: E402
import trim_senses  # noqa: E402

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
_DIGIT = re.compile(r"[0-9]")

# --- Cleaning layer -------------------------------------------------------
#
# Every text field (headword, translations, sense, examples, ipa) goes through
# the same deterministic cleanup before it reaches SQLite. The rules are the
# ones from runs/2026-12-13-1830-h-dict-anomalies/00-brief.md:
#   * strip HTML comments and tags, keep their text content;
#   * decode HTML entities (named and numeric);
#   * drop wiki templates {{...}}, unwrap wiki links [[a|b]] -> b;
#   * drop italics/bold quotes ''...'' -> ...;
#   * drop invisible/control characters and non-breaking spaces;
#   * collapse whitespace and trim.

_HTML_COMMENT = re.compile(r"<!--.*?-->", re.S)
_HTML_TAG = re.compile(r"<[^>]*>")
_WIKI_TEMPLATE = re.compile(r"\{\{.*?\}\}", re.S)
_WIKI_LINK = re.compile(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]")
_QUOTES = re.compile(r"'{2,5}")
_INVISIBLE = re.compile(r"[\u200b-\u200f\u2060\ufeff\u00ad\u0000-\u001f\u007f]")

# Trailing grammatical/register marks stripped from translations (rule 8).
# Explicit list, longest first so "technical" wins over "f".
_TRAILING_MARKS = ("technical", "fig.", "etc.", "lit.", "pl", "f", "m", "n")


def has_latin(value: str) -> bool:
    """True when the string contains at least one ASCII Latin letter."""
    return bool(_LATIN.search(value or ""))


def has_digit(value: str) -> bool:
    """True when the string contains an ASCII digit.

    Lemmas with digits are dropped on purpose: the app ships its own keyboard
    with no number row, so such queries cannot be typed. Do not re-add them
    (see docs/architecture.md, "Сборка словаря"). Applies to headwords only —
    digits inside translations/senses stay, they are often meaningful.
    """
    return bool(_DIGIT.search(value or ""))


def strip_markup(value: str | None) -> str:
    """Remove HTML/entities/wiki/invisible markup from a raw string."""
    if not value:
        return ""
    text = _HTML_COMMENT.sub("", value)
    text = html.unescape(text)
    text = _HTML_TAG.sub("", text)
    text = _WIKI_TEMPLATE.sub("", text)
    text = _WIKI_LINK.sub(r"\1", text)
    text = (
        text.replace("[[", "")
        .replace("]]", "")
        .replace("{{", "")
        .replace("}}", "")
    )
    text = _QUOTES.sub("", text)
    text = _INVISIBLE.sub("", text)
    text = text.replace("\u00a0", " ")
    return text


def clean_text(value: str | None) -> str:
    """Strip markup, NFC-normalize, collapse whitespace and trim."""
    if not value:
        return ""
    text = strip_markup(value)
    return unicodedata.normalize("NFC", " ".join(text.split())).strip()


def strip_trailing_marks(value: str) -> str:
    """Remove known trailing grammatical/register marks (rule 8)."""
    text = value
    changed = True
    while changed:
        changed = False
        for mark in _TRAILING_MARKS:
            match = re.search(r"(?:^|\s)" + re.escape(mark) + r"$", text)
            if match:
                text = text[: match.start()].rstrip(" ,;")
                changed = True
    return text


def clean_translation(value: str | None) -> str:
    """Full cleanup for a translation token, including trailing marks."""
    text = clean_text(value)
    text = strip_trailing_marks(text)
    return " ".join(text.split()).strip()


def clean_ipa(value: str | None) -> str:
    """Keep IPA only when it matches /…/; otherwise return empty (rule 10)."""
    text = clean_text(value)
    return text if text and _IPA.match(text) else ""


def dedup_casefold(values: list[str]) -> list[str]:
    """Case-insensitive de-duplication, preserving the first occurrence."""
    seen: set[str] = set()
    result: list[str] = []
    for value in values:
        key = value.casefold()
        if key and key not in seen:
            seen.add(key)
            result.append(value)
    return result


def canon_kaikki_pos(pos: str) -> str:
    pos = (pos or "").strip()
    if not pos:
        return ""
    mapped = KAIKKI_POS.get(pos)
    if mapped:
        return mapped
    return pos[:1].upper() + pos[1:]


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
            if not word or not has_latin(word) or has_digit(word):
                continue
            pos = canon_kaikki_pos(raw.get("pos"))
            key = (wikdict.norm_headword(word), pos)

            ipa = ""
            for sound in raw.get("sounds") or []:
                # raw-wiktextract: {"ipa": "/…/"}; processed slice: "/…/".
                raw_ipa = sound if isinstance(sound, str) else sound.get("ipa")
                value = clean_ipa(raw_ipa)
                if value:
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
            for translation in raw.get("translations") or []:
                # raw-wiktextract tags each entry with code; the processed
                # slice keeps only Russian, so code may be absent.
                code = translation.get("code")
                if code not in (None, "ru"):
                    continue
                value = clean_translation(translation.get("word"))
                if value:
                    translations.append(value)
            translations = dedup_casefold(translations)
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
                record["translations"] = dedup_casefold(
                    record["translations"] + translations
                )
                for text in examples:
                    if text not in record["examples"]:
                        record["examples"].append(text)
                lemma_pos.setdefault(key[0], set()).add(pos)

    return records, lemma_pos


def load_wikdict(src_path: str, kaikki_lemmas: dict[str, set[str]]):
    """Return ({key: record}, {lemma: list(examples)})."""
    entries: dict[tuple[str, str], dict] = {}

    for headword, pos, sense, translations in wikdict.iter_source_rows(src_path):
        headword = clean_text(headword)
        if not headword or not has_latin(headword) or has_digit(headword):
            continue
        sense = clean_text(sense)
        translations = dedup_casefold(
            [clean_translation(value) for value in translations]
        )
        translations = [value for value in translations if value]
        if not translations:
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
        record["translations"] = dedup_casefold(
            record["translations"] + translations
        )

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
        existing["translations"] = dedup_casefold(
            existing["translations"] + record["translations"]
        )

    # examples per lemma: union across POS, first three, attached to the
    # lemma's first entry below.
    examples_by_lemma: dict[str, list[str]] = {}
    for (norm, _pos), record in kaikki.items():
        bucket = examples_by_lemma.setdefault(norm, [])
        for text in record["examples"]:
            if text not in bucket:
                bucket.append(text)
    return entries, kaikki, examples_by_lemma


def build(
    src_path: str,
    kaikki_path: str,
    out_path: str,
    trim_glosses: bool = True,
) -> dict[str, int]:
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
        "senses_trimmed": 0,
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
        if trim_glosses and sense:
            trimmed = trim_senses.trim_sense(sense)
            if trimmed != sense:
                stats["senses_trimmed"] += 1
                sense = trimmed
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
    parser.add_argument(
        "--no-trim-senses",
        action="store_true",
        help="keep full sense glosses (skip display trimming; see trim_senses.py)",
    )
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

    stats = build(
        args.src, args.kaikki, args.out, trim_glosses=not args.no_trim_senses
    )
    size = os.path.getsize(args.out)
    print(
        f"wrote {args.out}: {stats['lemmas']} lemmas, {stats['rows']} rows, "
        f"{stats['translations']} translations, {stats['senses']} senses "
        f"({stats['senses_trimmed']} trimmed), "
        f"{stats['ipa']} with IPA, {stats['examples']} examples, "
        f"{size} bytes ({size / 1048576:.2f} MiB)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

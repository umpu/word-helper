#!/usr/bin/env python3
"""Build the app's SQLite dictionary from the WikDict EN→RU SQLite dump.

Source: WikDict en-ru.sqlite3, release 2_2026-11 (2026-11-25)
        https://download.wikdict.com/dictionaries/sqlite/2_2026-11/en-ru.sqlite3
License: CC BY-SA 4.0 (see ../NOTICE)

The WikDict pair database stores one row per English sense in ``translation``:

    lexentry      "eng/<word>__<POS>__<sense_index>"  (POS lives in the key)
    written_rep   English headword
    sense         English gloss for the sense
    trans_list    Russian translations separated by " | "

We keep the sense dimension: one output row per (headword, pos, sense), so a
translation stays attached to the gloss it translates. Russian translations are
split on " | ", wiki markup (``[[target|display]]`` / ``[[word]]``) is stripped,
and identical strings inside one row are deduplicated.

Only the Python standard library is used.

Usage:
    python3 tools/build_dict_wikdict.py
    python3 tools/build_dict_wikdict.py --src path/to/en-ru.sqlite3
    python3 tools/build_dict_wikdict.py --out Resources/dict.sqlite
    python3 tools/build_dict_wikdict.py --tei Resources/eng-rus.tei  # fallback
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sqlite3
import sys
import tempfile
import unicodedata
import urllib.request

RELEASE = "2_2026-11"
SRC_URL = (
    "https://download.wikdict.com/dictionaries/sqlite/"
    f"{RELEASE}/en-ru.sqlite3"
)
SRC_SHA256 = "0a547256d3868d0eebe38e0b6c4306e70f7dadb12622c3877249ae117de8d7a7"
DEFAULT_SRC = os.path.join("Resources", "en-ru.sqlite3")
DEFAULT_OUT = os.path.join("Resources", "dict.sqlite")

# ``[[target|display]]`` keeps the display form, ``[[word]]`` keeps the word.
_WIKI_LINK = re.compile(r"\[\[(?:[^\]|]*\|)?([^\]]*)\]\]")
_PIPE_SPLIT = re.compile(r"\s*\|\s*")


def norm_headword(text: str) -> str:
    """Normalization used for lookup: lowercase, folded, no diacritics."""
    text = text.replace("\u2019", "'").replace("\u2018", "'")
    text = unicodedata.normalize("NFKD", text)
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    return text.casefold().strip()


def clean_translation(value: str) -> str:
    """Strip wiki markup, collapse whitespace, normalize to NFC."""
    value = _WIKI_LINK.sub(r"\1", value)
    value = value.replace("[[", "").replace("]]", "")
    return unicodedata.normalize("NFC", " ".join(value.split())).strip()


def split_translations(trans_list: str | None) -> list[str]:
    """Split a WikDict trans_list into cleaned, order-preserving unique tokens."""
    if not trans_list:
        return []
    seen: set[str] = set()
    result: list[str] = []
    for raw in _PIPE_SPLIT.split(trans_list):
        value = clean_translation(raw)
        if value and value not in seen:
            seen.add(value)
            result.append(value)
    return result


def pos_from_lexentry(lexentry: str | None) -> str:
    """Extract POS from ``eng/<word>__<POS>__<n>``; empty string if absent."""
    if not lexentry:
        return ""
    parts = lexentry.rsplit("__", 2)
    if len(parts) != 3:
        return ""
    return parts[1].strip()


def sha256_of(path: str) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_source(dest: str) -> None:
    """Download the pinned WikDict release and verify its sha256."""
    os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        archive = os.path.join(tmp, "en-ru.sqlite3")
        print(f"downloading {SRC_URL}")
        urllib.request.urlretrieve(SRC_URL, archive)
        print(f"downloaded {os.path.getsize(archive)} bytes")
        actual = sha256_of(archive)
        if actual != SRC_SHA256:
            raise SystemExit(
                f"sha256 mismatch: expected {SRC_SHA256}, got {actual}"
            )
        os.replace(archive, dest)
    print(f"saved {dest}")


def iter_source_rows(src_path: str):
    """Yield (headword, pos, sense, [translations]) from the WikDict database."""
    conn = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True)
    try:
        cursor = conn.execute(
            "SELECT written_rep, lexentry, sense, trans_list "
            "FROM translation "
            "WHERE trans_list IS NOT NULL AND trans_list <> '' "
            "ORDER BY written_rep, lexentry, sense"
        )
        for headword, lexentry, sense, trans_list in cursor:
            translations = split_translations(trans_list)
            if not translations:
                continue
            yield (
                (headword or "").strip(),
                pos_from_lexentry(lexentry),
                (sense or "").strip(),
                translations,
            )
    finally:
        conn.close()


def build(src_path: str, out_path: str) -> dict[str, int]:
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
            sense TEXT NOT NULL
        )
        """
    )

    # Aggregate rows sharing (headword, pos, sense); order preserved.
    grouped: dict[tuple[str, str, str], list[str]] = {}
    lemmas: set[str] = set()
    for headword, pos, sense, translations in iter_source_rows(src_path):
        if not headword:
            continue
        key = (headword, pos, sense)
        bucket = grouped.get(key)
        if bucket is None:
            bucket = grouped[key] = []
        seen = set(bucket)
        for value in translations:
            if value not in seen:
                bucket.append(value)
                seen.add(value)
        lemmas.add(headword)

    # One transaction for the whole load.
    rows = 0
    translations_total = 0
    batch: list[tuple[str, str, str, str, str]] = []
    cur.execute("BEGIN")
    for (headword, pos, sense), translations in grouped.items():
        if not translations:
            continue
        batch.append(
            (
                norm_headword(headword),
                headword,
                pos,
                json.dumps(translations, ensure_ascii=False),
                sense,
            )
        )
        translations_total += len(translations)
        rows += 1
        if len(batch) >= 2000:
            cur.executemany(
                "INSERT INTO entries "
                "(headword_normalized, headword, pos, translations_json, sense) "
                "VALUES (?, ?, ?, ?, ?)",
                batch,
            )
            batch.clear()
    if batch:
        cur.executemany(
            "INSERT INTO entries "
            "(headword_normalized, headword, pos, translations_json, sense) "
            "VALUES (?, ?, ?, ?, ?)",
            batch,
        )

    cur.execute(
        "CREATE INDEX idx_entries_normalized ON entries(headword_normalized)"
    )
    cur.execute(
        "CREATE INDEX idx_entries_headword ON entries(headword_normalized, pos)"
    )
    cur.execute("PRAGMA user_version = 2")
    conn.commit()
    conn.close()
    return {
        "rows": rows,
        "lemmas": len(lemmas),
        "translations": translations_total,
    }


def build_from_tei(tei_path: str, out_path: str) -> dict[str, int]:
    """Fallback: reuse the legacy FreeDict TEI builder (no sense column data)."""
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import build_dict  # type: ignore

    rows, translations = build_dict.build(tei_path, out_path)
    conn = sqlite3.connect(out_path)
    try:
        conn.execute("ALTER TABLE entries ADD COLUMN sense TEXT NOT NULL DEFAULT ''")
        conn.commit()
    finally:
        conn.close()
    return {"rows": rows, "lemmas": rows, "translations": translations}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--src", default=None, help="path to WikDict en-ru.sqlite3"
    )
    parser.add_argument("--out", default=DEFAULT_OUT, help="output sqlite path")
    parser.add_argument(
        "--tei",
        default=None,
        help="optional FreeDict TEI fallback (used only if --src is absent)",
    )
    args = parser.parse_args()

    if args.tei:
        stats = build_from_tei(args.tei, args.out)
    else:
        src_path = args.src or DEFAULT_SRC
        if not os.path.exists(src_path):
            download_source(src_path)
        if not os.path.exists(src_path):
            raise SystemExit(f"source not found: {src_path}")
        stats = build(src_path, args.out)

    size = os.path.getsize(args.out)
    print(
        f"wrote {args.out}: {stats['lemmas']} lemmas, {stats['rows']} rows, "
        f"{stats['translations']} translations, "
        f"{size} bytes ({size / 1048576:.2f} MiB)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Convert the FreeDict eng-rus TEI dump into the app's SQLite dictionary.

Source: FreeDict English-Russian 2026.12.07
        https://download.freedict.org/dictionaries/eng-rus/2026.12.07/
License: CC BY-SA 4.0 (see ../NOTICE and Resources/FreeDict-eng-rus-COPYING.txt)

Usage:
    python3 tools/build_dict.py                 # use existing TEI or download it
    python3 tools/build_dict.py --tei path/to/eng-rus.tei
    python3 tools/build_dict.py --out Resources/dict.sqlite

Only the Python standard library is used (tarfile + lzma handle .tar.xz).
"""

from __future__ import annotations

import argparse
import json
import os
import sqlite3
import sys
import tarfile
import tempfile
import unicodedata
import urllib.request
import xml.etree.ElementTree as ET

TEI_NS = "http://www.tei-c.org/ns/1.0"
XML_LANG = "{http://www.w3.org/XML/1998/namespace}lang"
SRC_URL = (
    "https://download.freedict.org/dictionaries/eng-rus/2026.12.07/"
    "freedict-eng-rus-2026.12.07.src.tar.xz"
)
SRC_NAME = "freedict-eng-rus-2026.12.07.src.tar.xz"
DEFAULT_TEI = os.path.join("Resources", "eng-rus.tei")
DEFAULT_OUT = os.path.join("Resources", "dict.sqlite")


def norm_headword(text: str) -> str:
    """Normalization used for lookup: lowercase, folded, no diacritics."""
    text = text.replace("\u2019", "'").replace("\u2018", "'")
    text = unicodedata.normalize("NFKD", text)
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    return text.casefold().strip()


def download_tei(dest: str) -> None:
    """Download the FreeDict .src.tar.xz and extract eng-rus.tei to dest."""
    os.makedirs(os.path.dirname(dest) or ".", exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        archive = os.path.join(tmp, SRC_NAME)
        print(f"downloading {SRC_URL}")
        urllib.request.urlretrieve(SRC_URL, archive)
        print(f"downloaded {os.path.getsize(archive)} bytes")
        with tarfile.open(archive, "r:xz") as tar:
            member = next(
                m for m in tar.getmembers() if m.name.endswith("eng-rus.tei")
            )
            source = tar.extractfile(member)
            if source is None:
                raise RuntimeError("eng-rus.tei not found in archive")
            with open(dest, "wb") as out:
                out.write(source.read())
    print(f"extracted TEI to {dest}")


def clean_translation(value: str) -> str:
    """Whitespace-trimmed NFC text. Stress marks and case are preserved."""
    return unicodedata.normalize("NFC", " ".join(value.split())).strip()


def iter_entries(tei_path: str):
    """Yield (headword, pos, [raw translations]) — one TEI entry at a time."""
    ns = {"t": TEI_NS}
    context = ET.iterparse(tei_path, events=("end",))
    for _event, elem in context:
        if elem.tag != f"{{{TEI_NS}}}entry":
            continue

        orth = elem.find("t:form/t:orth", ns)
        if orth is None or not orth.text:
            elem.clear()
            continue
        headword = orth.text.strip()
        pos_nodes = elem.findall("t:gramGrp/t:pos", ns)
        pos = pos_nodes[0].text.strip() if pos_nodes and pos_nodes[0].text else ""

        translations: list[str] = []
        for cit in elem.iter(f"{{{TEI_NS}}}cit"):
            if cit.get("type") != "trans" or cit.get(XML_LANG) != "ru":
                continue
            for quote in cit.findall("t:quote", ns):
                value = clean_translation(quote.text or "")
                if value:
                    translations.append(value)

        elem.clear()
        yield headword, pos, translations


def parse_entries(tei_path: str):
    """Yield (headword, pos, [unique translations]) grouped by headword+pos.

    Translations are deduplicated by their exact string (after NFC + whitespace
    normalization). Stress marks are significant, so forms that differ only in
    stress position are kept separately.
    """
    grouped: dict[tuple[str, str], list[str]] = {}
    order: list[tuple[str, str]] = []

    for headword, pos, translations in iter_entries(tei_path):
        if not translations:
            continue

        key = (headword, pos)
        bucket = grouped.get(key)
        if bucket is None:
            bucket = grouped[key] = []
            order.append(key)
        seen = set(bucket)
        for value in translations:
            if value not in seen:
                bucket.append(value)
                seen.add(value)

    for key in order:
        yield key[0], key[1], grouped[key]


def build(tei_path: str, out_path: str) -> tuple[int, int]:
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
            translations_json TEXT NOT NULL
        )
        """
    )

    rows = 0
    translations_total = 0
    batch: list[tuple[str, str, str, str]] = []
    for headword, pos, translations in parse_entries(tei_path):
        batch.append(
            (
                norm_headword(headword),
                headword,
                pos,
                json.dumps(translations, ensure_ascii=False),
            )
        )
        translations_total += len(translations)
        rows += 1
        if len(batch) >= 2000:
            cur.executemany(
                "INSERT INTO entries "
                "(headword_normalized, headword, pos, translations_json) "
                "VALUES (?, ?, ?, ?)",
                batch,
            )
            batch.clear()
    if batch:
        cur.executemany(
            "INSERT INTO entries "
            "(headword_normalized, headword, pos, translations_json) "
            "VALUES (?, ?, ?, ?)",
            batch,
        )

    cur.execute(
        "CREATE INDEX idx_entries_normalized ON entries(headword_normalized)"
    )
    cur.execute(
        "CREATE INDEX idx_entries_headword ON entries(headword_normalized, pos)"
    )
    conn.commit()

    cur.execute("PRAGMA user_version = 1")
    conn.commit()
    conn.close()
    return rows, translations_total


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tei", default=None, help="path to eng-rus.tei")
    parser.add_argument("--out", default=DEFAULT_OUT, help="output sqlite path")
    args = parser.parse_args()

    tei_path = args.tei
    if tei_path is None:
        candidates = [DEFAULT_TEI]
        tei_path = next((p for p in candidates if os.path.exists(p)), None)
        if tei_path is None:
            tei_path = os.path.join("Resources", "eng-rus.tei")
            download_tei(tei_path)

    rows, translations = build(tei_path, args.out)
    size = os.path.getsize(args.out)
    print(
        f"wrote {args.out}: {rows} entries, {translations} translations, "
        f"{size} bytes ({size / 1048576:.2f} MiB)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Stream kaikki raw-wiktextract, keep EN entries with RU translations.

Download the source once from https://kaikki.org/dictionary/raw-wiktextract-data.jsonl.gz
(~2.9 GiB) and run:

    python3 tools/process_kaikki.py raw-wiktextract-data.jsonl.gz [OUTDIR]

OUTDIR defaults to ``tools/.cache`` (git-ignored). The build consumes
``OUTDIR/full.jsonl.gz``.

Produces:
  full.jsonl.gz    rich records incl. examples
  noex.jsonl.gz    same minus examples (gzip-compressed JSONL)
  dict.sqlite      app schema: entries(id, headword_normalized, headword, pos,
                   translations_json, sense)
  stats.json       counters
"""
import gzip, json, re, sqlite3, sys, unicodedata, os

SRC = sys.argv[1] if len(sys.argv) > 1 else "raw-wiktextract-data.jsonl.gz"
OUTDIR = (
    sys.argv[2]
    if len(sys.argv) > 2
    else os.path.join(os.path.dirname(os.path.abspath(__file__)), ".cache")
)
os.makedirs(OUTDIR, exist_ok=True)

IPA_RE = re.compile(r"^/.+/$")


def norm_headword(text: str) -> str:
    text = text.replace("\u2019", "'").replace("\u2018", "'")
    text = unicodedata.normalize("NFKD", text)
    text = "".join(ch for ch in text if not unicodedata.combining(ch))
    return text.casefold().strip()


def parse_entry(r):
    """Return (word, pos, sounds_ipa, senses, ru_translations) or None."""
    if r.get("lang_code") != "en":
        return None
    word = (r.get("word") or "").strip()
    if not word:
        return None
    ru = []
    for t in r.get("translations") or []:
        if t.get("code") == "ru":
            w = (t.get("word") or "").strip()
            if w:
                ru.append({"sense": (t.get("sense") or "").strip(), "word": w})
    if not ru:
        return None
    ipa = []
    for s in r.get("sounds") or []:
        v = s.get("ipa")
        if v and IPA_RE.match(v):
            if v not in ipa:
                ipa.append(v)
    senses = []
    for s in r.get("senses") or []:
        glosses = [g for g in (s.get("glosses") or []) if g]
        if not glosses:
            continue
        ex = [e.get("text") for e in (s.get("examples") or []) if e.get("text")]
        senses.append({
            "glosses": glosses,
            "tags": s.get("tags") or [],
            "examples": ex,
        })
    return word, (r.get("pos") or "").strip(), ipa, senses, ru


def main():
    full_path = os.path.join(OUTDIR, "full.jsonl.gz")
    noex_path = os.path.join(OUTDIR, "noex.jsonl.gz")
    db_path = os.path.join(OUTDIR, "dict.sqlite")
    for p in (full_path, noex_path, db_path):
        if os.path.exists(p):
            os.remove(p)

    conn = sqlite3.connect(db_path)
    cur = conn.cursor()
    cur.execute("""
        CREATE TABLE entries (
            id INTEGER PRIMARY KEY,
            headword_normalized TEXT NOT NULL,
            headword TEXT NOT NULL,
            pos TEXT NOT NULL,
            translations_json TEXT NOT NULL,
            sense TEXT NOT NULL
        )
    """)
    cur.execute("BEGIN")

    samples = {}
    want = {"run", "fly", "bank"}
    lemmas = set()
    n_entries = 0       # filtered records (word+pos)
    n_with_ipa = 0
    n_with_ex = 0
    n_senses = 0
    n_trans = 0
    n_rows = 0

    batch = []
    ffull = gzip.open(full_path, "wt", encoding="utf-8")
    fnoex = gzip.open(noex_path, "wt", encoding="utf-8")
    try:
        with gzip.open(SRC, "rt", encoding="utf-8") as fh:
            for line in fh:
                # Cheap C-level pre-filter before the expensive json.loads:
                # both must be present for a record to survive (quote-safe,
                # won't match "rue"/"enm"/"en-GB").
                if '"lang_code": "en"' not in line or '"code": "ru"' not in line:
                    continue
                line = line.strip()
                if not line:
                    continue
                try:
                    r = json.loads(line)
                except Exception:
                    continue
                parsed = parse_entry(r)
                if not parsed:
                    continue
                word, pos, ipa, senses, ru = parsed
                n_entries += 1
                lemmas.add(word)
                n_senses += len(senses)
                n_trans += len(ru)
                if ipa:
                    n_with_ipa += 1
                has_ex = any(s["examples"] for s in senses)
                if has_ex:
                    n_with_ex += 1

                full_rec = {
                    "word": word,
                    "pos": pos,
                    "sounds": ipa,
                    "senses": senses,
                    "translations": ru,
                }
                ffull.write(json.dumps(full_rec, ensure_ascii=False) + "\n")
                noex_rec = {
                    "word": word,
                    "pos": pos,
                    "sounds": ipa,
                    "senses": [{"glosses": s["glosses"], "tags": s["tags"]}
                               for s in senses],
                    "translations": ru,
                }
                fnoex.write(json.dumps(noex_rec, ensure_ascii=False) + "\n")

                # SQLite: one row per (word, pos, translation.sense label)
                grouped = {}
                for t in ru:
                    grouped.setdefault(t["sense"], [])
                    if t["word"] not in grouped[t["sense"]]:
                        grouped[t["sense"]].append(t["word"])
                hn = norm_headword(word)
                for sense_label, words in grouped.items():
                    batch.append((hn, word, pos,
                                  json.dumps(words, ensure_ascii=False),
                                  sense_label))
                    n_rows += 1
                    if len(batch) >= 2000:
                        cur.executemany(
                            "INSERT INTO entries (headword_normalized, headword, "
                            "pos, translations_json, sense) VALUES (?,?,?,?,?)",
                            batch)
                        batch.clear()

                if word in want and word not in samples:
                    samples[word] = full_rec

        if batch:
            cur.executemany(
                "INSERT INTO entries (headword_normalized, headword, "
                "pos, translations_json, sense) VALUES (?,?,?,?,?)", batch)
    finally:
        ffull.close()
        fnoex.close()

    cur.execute("CREATE INDEX idx_entries_normalized ON entries(headword_normalized)")
    cur.execute("CREATE INDEX idx_entries_headword ON entries(headword_normalized, pos)")
    cur.execute("PRAGMA user_version = 2")
    conn.commit()
    conn.close()

    stats = {
        "lemmas": len(lemmas),
        "entries": n_entries,
        "senses": n_senses,
        "translations": n_trans,
        "sqlite_rows": n_rows,
        "with_ipa": n_with_ipa,
        "with_examples": n_with_ex,
        "pct_ipa": round(100.0 * n_with_ipa / n_entries, 2) if n_entries else 0,
        "pct_examples": round(100.0 * n_with_ex / n_entries, 2) if n_entries else 0,
        "full_jsonl_bytes": os.path.getsize(full_path),
        "noex_jsonl_bytes": os.path.getsize(noex_path),
        "sqlite_bytes": os.path.getsize(db_path),
    }
    with open(os.path.join(OUTDIR, "stats.json"), "w") as fh:
        json.dump(stats, fh, ensure_ascii=False, indent=2)
    with open(os.path.join(OUTDIR, "samples.json"), "w") as fh:
        json.dump(samples, fh, ensure_ascii=False, indent=2)
    print(json.dumps(stats, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

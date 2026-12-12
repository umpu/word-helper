#!/usr/bin/env python3
"""Trim service tails from English sense glosses (display-only, reversible).

The app shows the sense gloss with no line limit, so a gloss that ends with a
``See also …`` / ``Synonyms: …`` block carries reference scaffolding into the
result screen. This module removes only that scaffolding. It does **not**
shorten the definition itself:

* multiple definition sentences are kept;
* ``;``-separated enumerations are kept (they are distinct senses of a word);
* no character or line-length cap is applied.

Cutting rule (a "tail" must start after a sentence/clause boundary ``.`` or
``;`` so a whole-gloss ``Synonym of X`` or ``Compare; compare to …`` is never
erased):

* ``See also``, ``Synonyms``, ``Compare``, ``Cf.``, ``Usage notes`` sections;
* ``Quotations:``, ``Examples:``, ``Etymology:`` sections (colon required, so
  an explanatory ``Examples include …`` inside a definition is kept);
* bracketed citation / reference inserts ``[...]`` and their reference numbers.

Sources keep the full text; rebuild the untrimmed dictionary any time with
``tools/build_dict_merged.py ... --no-trim-senses``. See
``docs/dictionary-sources.md`` ("Сокращение глосс").
"""

from __future__ import annotations

import re

# Tail keywords that start a reference/genealogy section and are safe to drop
# when they follow a sentence or clause boundary.
_BOUNDARY_TAILS = re.compile(
    r"(?:[.;:]\s+)"
    r"(See also|Synonyms|Compare|Cf\.|Usage notes?)"
    r"(?=\s|$|[,.;:])",
    re.IGNORECASE,
)
# Section headers that only count as tails when they carry a colon; this keeps
# explanatory prose like "Examples include digits …" intact.
_COLON_TAILS = re.compile(
    r"(?:[.;:]\s+)(Quotations?|Examples?|Etymology)\s*:",
    re.IGNORECASE,
)
# Bracketed citation / reference inserts, e.g. "[citation needed]", "[1]".
_CITATION = re.compile(r"\[[^\]]*\]")
_SPACES = re.compile(r"\s+")
# A gloss that itself begins with a keyword (e.g. "Compare; compare to; compare
# with." or "Synonym of X.") is a definition/reference, not trailing
# scaffolding: never cut it.
_STARTS_TAIL = re.compile(
    r"^\s*(See also|Synonyms?|Compare|Cf\.|Usage notes?|Quotations?|Examples?|Etymology)\b",
    re.IGNORECASE,
)
# Keep at least this much text before a cut, so a gloss that itself starts with
# a keyword (e.g. "Compare; compare to; compare with.") is never reduced to the
# bare keyword.
_MIN_KEEP = 20


def _earliest_tail(sense: str) -> int | None:
    positions = []
    for regex in (_BOUNDARY_TAILS, _COLON_TAILS):
        for match in regex.finditer(sense):
            # Cut from the keyword (skip the ".;: " boundary we matched).
            if match.start(1) >= _MIN_KEEP:
                positions.append(match.start(1))
    if not positions:
        return None
    return min(positions)


def trim_sense(sense: str) -> str:
    """Return ``sense`` with service tails and citations removed."""
    if not sense:
        return sense

    out = _CITATION.sub("", sense)

    if not _STARTS_TAIL.match(out):
        cut = _earliest_tail(out)
        if cut is not None:
            out = out[:cut]

    out = _SPACES.sub(" ", out).strip().rstrip(" ;,:")

    # Never let trimming destroy a gloss: if nothing meaningful is left, keep
    # the original text instead.
    if len(out) < 3 or not re.search(r"[A-Za-z]", out):
        return sense
    return out

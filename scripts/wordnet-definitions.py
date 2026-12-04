#!/usr/bin/env python3
"""Builds the iPhone's offline definitions (Apps/iOS/Rise/WordNetDefinitions.deflate) from Princeton
WordNet 3.1, as the Mac's synonyms come from it too.

    curl -LO https://wordnetcode.princeton.edu/wn3.1.dict.tar.gz && tar xzf wn3.1.dict.tar.gz
    python3 scripts/wordnet-definitions.py dict

Each line is a word or phrase of up to four words, a tab, and its commonest sense's gloss, without its examples:
"infamous\tHaving an exceedingly bad reputation". The commonest sense is the first of the part
of speech whose first sense was tagged most often in WordNet's corpus, nouns first on a tie.
Irregular forms ("went", "mice") carry their root's. Lines are sorted by their bytes, which the
app's binary search relies on. The file is raw DEFLATE, as Foundation's `.zlib` decompresses it:
about a third of its 10 MB.

WordNet 3.1 Copyright 2011 by Princeton University. All rights reserved. Used under its licence,
https://wordnet.princeton.edu/license-and-commercial-use.
"""
import re
import sys
import zlib
from pathlib import Path

folder = Path(sys.argv[1] if len(sys.argv) > 1 else "dict")
out = Path(__file__).resolve().parent.parent / "Apps/iOS/Rise/WordNetDefinitions.deflate"
files = {"n": "noun", "v": "verb", "a": "adj", "r": "adv"}
order = "nvar"
TAXON = re.compile(r"^(genus|family|order|class|subclass|suborder|superfamily|phylum|subphylum|division|tribe|subfamily|subgenus|superorder|kingdom|subkingdom) ")
# Longer glosses are cut at a word, as a row shows one line of them.
LIMIT = 90


def gloss(pos, offset, cache={}):
    if pos not in cache:
        cache[pos] = (folder / f"data.{files[pos]}").open("rb")
    data = cache[pos]
    data.seek(int(offset))
    line = data.readline().decode("utf-8")
    text = line.split(" | ", 1)[1].strip() if " | " in line else ""
    # The definition comes before its examples, which are quoted.
    for stop in ('; "', ' "', '"'):
        if stop in text:
            text = text.split(stop, 1)[0]
    text = text.strip(" ;:,").replace("`", "'")
    if len(text) > LIMIT:
        text = text[:LIMIT].rsplit(" ", 1)[0].rstrip(" ,;:") + "…"
    return text[:1].upper() + text[1:] if text else ""


# lemma%pos:... offset sense_number tag_count, from index.sense.
best = {}
for line in (folder / "index.sense").open(encoding="utf-8"):
    key, offset, number, count = line.split()
    if number != "1":
        continue
    lemma, rest = key.split("%", 1)
    kind = {"1": "n", "2": "v", "3": "a", "4": "r", "5": "a"}[rest.split(":", 1)[0]]
    rank = (int(count), -order.index(kind))
    word = lemma.replace("_", " ").lower()
    if word not in best or rank > best[word][0]:
        best[word] = (rank, kind, offset)

definitions = {}
for word, (_, kind, offset) in best.items():
    text = gloss(kind, offset)
    # Only what the address bar's questions take: up to four words, and not biology's ranks.
    if text and len(word.split()) <= 4 and not re.search(r"\d", word) and not TAXON.match(word):
        definitions[word] = text

# Irregular forms, from the exception lists: "went go", "mice mouse".
for pos in order:
    for line in (folder / f"{files[pos]}.exc").open(encoding="utf-8"):
        parts = line.split()
        if len(parts) < 2:
            continue
        form, root = parts[0].replace("_", " "), parts[1].replace("_", " ")
        if form not in definitions and root in definitions:
            definitions[form] = definitions[root]

rows = sorted(f"{word}\t{text}".encode("utf-8") for word, text in definitions.items())
deflate = zlib.compressobj(9, zlib.DEFLATED, -15)
out.write_bytes(deflate.compress(b"\n".join(rows) + b"\n") + deflate.flush())
print(f"{len(rows)} definitions, {out.stat().st_size/1e6:.1f} MB: {out}")

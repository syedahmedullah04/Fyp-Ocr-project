"""Builds the app's offline dictionary: assets/dictionary/lughat.tsv.gz.

Sources (downloaded by hand, see README in this folder):
  * Wiktionary data extracted by kaikki.org (wiktextract), CC BY-SA 4.0:
      https://kaikki.org/dictionary/Arabic/kaikki.org-dictionary-Arabic.jsonl
      https://kaikki.org/dictionary/Urdu/kaikki.org-dictionary-Urdu.jsonl
  * Quran word-by-word meanings (English), table "meanings" of
      Quran-Database-Full-multilingual_master_source.db from
      https://github.com/hosein7hosein/Quran_Full_Database_Word_By_Word (Apache-2.0)

Only the word, the source and a few short meanings are kept. Each output
line: key TAB source TAB word TAB meanings ("; " between them); key = the
word normalised exactly like lib/book_search.dart (normalizeForSearch,
spaces removed).

Run:  python tools/build_dictionary.py ARABIC.jsonl URDU.jsonl QURAN.db
"""
import collections
import gzip
import json
import re
import sqlite3
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "assets" / "dictionary" / "lughat.tsv.gz"

# --- same rules as lib/book_search.dart ------------------------------------
_IGNORED = re.compile("[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640"
                      "\u200B-\u200F\u202A-\u202E\u2066-\u2069\uFEFF]")
_SAME = {
    "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ٲ": "ا", "ٳ": "ا",
    "ي": "ی", "ى": "ی", "ے": "ی", "ۓ": "ی", "ئ": "ی", "ې": "ی", "ۍ": "ی",
    "ه": "ہ", "ة": "ہ", "ۃ": "ہ", "ھ": "ہ", "ۀ": "ہ", "ە": "ہ",
    "ك": "ک", "ڪ": "ک",
    "ؤ": "و",
}


def normalize(text: str) -> str:
    out = []
    for ch in text:
        if _IGNORED.match(ch) or ch.isspace():
            continue
        ch = _SAME.get(ch, ch)
        o = ord(ch)
        if 0x0660 <= o <= 0x0669:
            ch = chr(o - 0x0660 + 0x30)
        elif 0x06F0 <= o <= 0x06F9:
            ch = chr(o - 0x06F0 + 0x30)
        out.append(ch.lower())
    return "".join(out)


# Letters of a word as lib/dictionary.dart cleanWord keeps them.
_NOT_WORD = re.compile("[^\u0621-\u063A\u0641-\u065F\u0670-\u06D3\u06D5\u06FA-\u06FF0-9A-Za-z]")
_ARABIC_SCRIPT = re.compile("[\u0621-\u064A\u0671-\u06D3]")

MAX_MEANINGS = 4
MAX_LEN = 90


def short(gloss: str) -> str:
    g = " ".join(gloss.replace("\t", " ").replace(";", ",").split())
    return g if len(g) <= MAX_LEN else g[:MAX_LEN - 1].rstrip() + "…"


class Table:
    def __init__(self):
        self.rows = {}           # (key, source) -> [word, [meanings]]

    def add(self, key, source, word, meanings):
        if not key or not meanings:
            return
        row = self.rows.setdefault((key, source), [word, []])
        for m in meanings:
            if m and m not in row[1] and len(row[1]) < MAX_MEANINGS:
                row[1].append(m)

    def has(self, key, source):
        return (key, source) in self.rows


def wiktionary(path, source, table, forms_too):
    lemma_meanings = {}
    with open(path, encoding="utf8") as f:
        for line in f:
            d = json.loads(line)
            word = d.get("word", "")
            if not _ARABIC_SCRIPT.search(word):
                continue
            meanings = []
            for s in d.get("senses", []):
                gl = s.get("glosses") or s.get("raw_glosses")
                if gl:
                    meanings.append(short(gl[-1]))
            meanings = [m for m in dict.fromkeys(meanings) if m]
            if not meanings:
                continue
            head = next((x["form"] for x in d.get("forms", [])
                         if "canonical" in (x.get("tags") or [])), word)
            key = normalize(_NOT_WORD.sub("", word))
            table.add(key, source, head, meanings)
            lemma_meanings.setdefault(key, (head, meanings))
            # Inflected forms of nouns / adjectives (al-, plural, ...). Verbs have
            # a hundred forms each; the Quran's verb forms come from the Quran data.
            if forms_too is not None and d.get("pos") in ("noun", "adj", "name"):
                for x in d.get("forms", []):
                    tags = set(x.get("tags") or [])
                    form = x.get("form", "")
                    if (not _ARABIC_SCRIPT.search(form) or tags & {"canonical", "romanization",
                                                                  "table-tags", "inflection-template"}):
                        continue
                    fkey = normalize(_NOT_WORD.sub("", form))
                    if fkey and fkey != key:
                        forms_too.append((fkey, head, meanings))
    return lemma_meanings


def main(arabic, urdu, quran_db):
    table = Table()
    # Quran word forms first: they are what the books' Quran lines contain.
    db = sqlite3.connect(quran_db)
    counts = collections.defaultdict(collections.Counter)
    heads = {}
    for word, meaning in db.execute("select arabicword, englishmeaning from meanings"):
        clean = " ".join(_NOT_WORD.sub(" ", word or "").split())
        if not clean or " " in clean or not meaning or meaning.strip() in ("-", ""):
            continue
        key = normalize(clean)
        counts[key][short(meaning)] += 1
        heads.setdefault(key, word.strip().split()[0])
    for key, c in counts.items():
        table.add(key, "q", heads[key], [m for m, _ in c.most_common(MAX_MEANINGS)])
    n_quran = len(counts)

    forms = []
    wiktionary(arabic, "a", table, forms)
    for fkey, head, meanings in forms:      # inflected forms -> "form of" the lemma
        if not table.has(fkey, "a"):
            table.add(fkey, "a", head, [f"(form of {head}) {meanings[0]}"] + meanings[1:2])
    wiktionary(urdu, "u", table, None)

    OUT.parent.mkdir(parents=True, exist_ok=True)
    lines = [f"{k}\t{s}\t{w}\t{'; '.join(m)}" for (k, s), (w, m) in sorted(table.rows.items())]
    data = ("\n".join(lines) + "\n").encode("utf8")
    with gzip.open(OUT, "wb", compresslevel=9) as f:
        f.write(data)
    by_source = collections.Counter(s for (_, s) in table.rows)
    print(f"{len(lines)} entries (quran forms {n_quran}; by source {dict(by_source)}), "
          f"{len(data) / 1e6:.1f} MB -> {OUT.stat().st_size / 1e6:.1f} MB gz")


if __name__ == "__main__":
    main(*sys.argv[1:4])

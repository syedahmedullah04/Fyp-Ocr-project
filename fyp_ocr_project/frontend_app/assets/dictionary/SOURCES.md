# Offline dictionary (lughat.tsv.gz)

Made by `tools/build_dictionary.py` (only the word and a few short meanings
are kept). Each line: key, source, word, meanings.

| Source | What | Licence |
|---|---|---|
| `a`, `u` | Wiktionary entries for Arabic and Urdu, extracted by kaikki.org (wiktextract, Tatu Ylonen): <https://kaikki.org/dictionary/Arabic/kaikki.org-dictionary-Arabic.jsonl>, <https://kaikki.org/dictionary/Urdu/kaikki.org-dictionary-Urdu.jsonl> (downloaded 2026-10-15). Meanings are in English. | Wiktionary text: CC BY-SA 4.0 (and GFDL). This adapted file is shared under CC BY-SA 4.0 as well. |
| `q` | Quran word-by-word meanings (English), table `meanings` of `Quran-Database-Full-multilingual_master_source.db` from <https://github.com/hosein7hosein/Quran_Full_Database_Word_By_Word> (downloaded 2026-10-15). | The repository is labelled Apache-2.0; it does not name where the word-by-word meanings originally come from. |

Urdu word-by-word meanings of the Quran (e.g. from the Quran.com API) are
not included: the Quran Foundation developer terms do not allow storing
their content in an app or redistributing it.

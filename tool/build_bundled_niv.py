#!/usr/bin/env python3
"""Build the bundled offline NIV asset from the supplied Bible-niv archive.

The source archive keeps the exact NIV verse text (including deliberately
empty verses). This script only reshapes it into the app's installed-package
layout:

    manifest.json
    books/<bookId>/<chapter>.json
    LICENSE.txt
    ATTRIBUTION.txt

Run from the repository root:

    python tool/build_bundled_niv.py
"""

from __future__ import annotations

import json
import os
import sys
import zipfile

SOURCE = "Bible-niv-main.zip"
TARGET = os.path.join("assets", "bibles", "niv.zip")

# (source book name, app book id, OSIS id, testament)
CANON = [
    ("Genesis", "gen", "Gen", "old"),
    ("Exodus", "exo", "Exod", "old"),
    ("Leviticus", "lev", "Lev", "old"),
    ("Numbers", "num", "Num", "old"),
    ("Deuteronomy", "deu", "Deut", "old"),
    ("Joshua", "jos", "Josh", "old"),
    ("Judges", "jdg", "Judg", "old"),
    ("Ruth", "rut", "Ruth", "old"),
    ("1 Samuel", "1sa", "1Sam", "old"),
    ("2 Samuel", "2sa", "2Sam", "old"),
    ("1 Kings", "1ki", "1Kgs", "old"),
    ("2 Kings", "2ki", "2Kgs", "old"),
    ("1 Chronicles", "1ch", "1Chr", "old"),
    ("2 Chronicles", "2ch", "2Chr", "old"),
    ("Ezra", "ezr", "Ezra", "old"),
    ("Nehemiah", "neh", "Neh", "old"),
    ("Esther", "est", "Esth", "old"),
    ("Job", "job", "Job", "old"),
    ("Psalms", "psa", "Ps", "old"),
    ("Proverbs", "pro", "Prov", "old"),
    ("Ecclesiastes", "ecc", "Eccl", "old"),
    ("Song Of Solomon", "sng", "Song", "old"),
    ("Isaiah", "isa", "Isa", "old"),
    ("Jeremiah", "jer", "Jer", "old"),
    ("Lamentations", "lam", "Lam", "old"),
    ("Ezekiel", "eze", "Ezek", "old"),
    ("Daniel", "dan", "Dan", "old"),
    ("Hosea", "hos", "Hos", "old"),
    ("Joel", "jol", "Joel", "old"),
    ("Amos", "amo", "Amos", "old"),
    ("Obadiah", "oba", "Obad", "old"),
    ("Jonah", "jon", "Jonah", "old"),
    ("Micah", "mic", "Mic", "old"),
    ("Nahum", "nam", "Nah", "old"),
    ("Habakkuk", "hab", "Hab", "old"),
    ("Zephaniah", "zep", "Zeph", "old"),
    ("Haggai", "hag", "Hag", "old"),
    ("Zechariah", "zec", "Zech", "old"),
    ("Malachi", "mal", "Mal", "old"),
    ("Matthew", "mat", "Matt", "new"),
    ("Mark", "mrk", "Mark", "new"),
    ("Luke", "luk", "Luke", "new"),
    ("John", "jhn", "John", "new"),
    ("Acts", "act", "Acts", "new"),
    ("Romans", "rom", "Rom", "new"),
    ("1 Corinthians", "1co", "1Cor", "new"),
    ("2 Corinthians", "2co", "2Cor", "new"),
    ("Galatians", "gal", "Gal", "new"),
    ("Ephesians", "eph", "Eph", "new"),
    ("Philippians", "php", "Phil", "new"),
    ("Colossians", "col", "Col", "new"),
    ("1 Thessalonians", "1th", "1Thess", "new"),
    ("2 Thessalonians", "2th", "2Thess", "new"),
    ("1 Timothy", "1ti", "1Tim", "new"),
    ("2 Timothy", "2ti", "2Tim", "new"),
    ("Titus", "tit", "Titus", "new"),
    ("Philemon", "phm", "Phlm", "new"),
    ("Hebrews", "heb", "Heb", "new"),
    ("James", "jas", "Jas", "new"),
    ("1 Peter", "1pe", "1Pet", "new"),
    ("2 Peter", "2pe", "2Pet", "new"),
    ("1 John", "1jn", "1John", "new"),
    ("2 John", "2jn", "2John", "new"),
    ("3 John", "3jn", "3John", "new"),
    ("Jude", "jud", "Jude", "new"),
    ("Revelation", "rev", "Rev", "new"),
]

ATTRIBUTION = (
    "New International Version (NIV(R)). Copyright (c) 1973, 1978, 1984, 2011 "
    "by Biblica, Inc.(TM) Used by permission. All rights reserved worldwide.\n"
    "Offline JSON dataset supplied for the RCZ Kanyama church app "
    "(Bible-niv repository, MIT-licensed packaging by Arul John, 2025).\n"
)


def compact(value: object) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def main() -> int:
    if not os.path.exists(SOURCE):
        print(f"Missing source archive: {SOURCE}", file=sys.stderr)
        return 1

    with zipfile.ZipFile(SOURCE) as source_zip:
        names = set(source_zip.namelist())
        source_books = json.loads(
            source_zip.read("Bible-niv-main/Books.json").decode("utf-8-sig")
        )
        by_name = {entry[0]: entry for entry in CANON}
        if len(source_books) != 66 or set(source_books) != set(by_name):
            print("The source book list does not match the 66-book canon.", file=sys.stderr)
            return 1

        book_entries = []
        total_chapters = 0
        total_verses = 0
        empty_verses = 0
        files: dict[str, str] = {}

        for source_name, book_id, osis_id, testament in CANON:
            path = f"Bible-niv-main/{source_name}.json"
            if path not in names:
                print(f"Missing source book file: {path}", file=sys.stderr)
                return 1
            data = json.loads(source_zip.read(path).decode("utf-8-sig"))
            if data["book"] != source_name:
                print(f"Unexpected book name in {path}: {data['book']}", file=sys.stderr)
                return 1
            chapters = data["chapters"]
            if len(chapters) != int(data["count"]):
                print(f"Chapter count mismatch in {source_name}", file=sys.stderr)
                return 1

            book_entries.append(
                {
                    "id": book_id,
                    "osisId": osis_id,
                    "name": source_name,
                    "englishName": source_name,
                    "testament": testament,
                    "chapterCount": len(chapters),
                }
            )
            total_chapters += len(chapters)

            for chapter in chapters:
                chapter_number = int(chapter["chapter"])
                verses = []
                for verse in chapter["verses"]:
                    number = int(verse["verse"])
                    text = verse["text"]
                    if not text.strip():
                        empty_verses += 1
                    verses.append({"number": number, "text": text})
                total_verses += len(verses)
                files[f"books/{book_id}/{chapter_number}.json"] = compact(
                    {
                        "bookId": book_id,
                        "chapter": chapter_number,
                        "verses": verses,
                    }
                )

        if total_chapters != 1189 or total_verses != 31103:
            print(
                f"Unexpected NIV totals: {total_chapters} chapters, "
                f"{total_verses} verses",
                file=sys.stderr,
            )
            return 1

        manifest = {
            "schemaVersion": 1,
            "translation": {
                "id": "niv",
                "name": "New International Version",
                "shortName": "NIV",
                "languageCode": "en",
                "languageName": "English",
                "version": "2011",
                "attribution": ATTRIBUTION.strip(),
                "license": "NIV text (c) Biblica, Inc.(TM). Source dataset packaging MIT (c) 2025 Arul John.",
            },
            "books": book_entries,
        }
        files["manifest.json"] = compact(manifest)
        files["LICENSE.txt"] = (
            source_zip.read("Bible-niv-main/LICENSE").decode("utf-8-sig").strip()
        )
        files["ATTRIBUTION.txt"] = ATTRIBUTION.strip()

    os.makedirs(os.path.dirname(TARGET), exist_ok=True)
    with zipfile.ZipFile(TARGET, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as target:
        for name in sorted(files):
            target.writestr(name, files[name].encode("utf-8"))

    size = os.path.getsize(TARGET)
    print(
        f"Wrote {TARGET}: 66 books, {total_chapters} chapters, "
        f"{total_verses} verses, {empty_verses} empty verses, "
        f"{size / (1024 * 1024):.2f} MB compressed"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

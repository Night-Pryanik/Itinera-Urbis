#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""i18n_check_po.py - check a localization catalog without rebuilding it.

Checks the catalog file (locale/ru.po by default) and reports:

  * duplicate msgids (not allowed in .po; the engine takes the first one);
  * entries with an empty msgstr - the message exists but has no translation.
    The exception is symbols and digits ("0", "X", "*"): they are identical in
    every language, so an empty msgstr means "show as in the original";
  * msgids containing Cyrillic (source text not translated - the project source
    language is English, so Cyrillic must not appear there);
  * how many entries carry a context (msgctxt) - the context separates the
    same source text into several translations.

The catalog is parsed as a whole, including multi-line gettext entries
(`msgid`/`msgstr ""` followed by continuation lines).

Run: python tools/i18n_check_po.py [path-to-catalog]
"""

import io
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from i18n_audit import CYRILLIC, parse_po, po_needs_translation  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "locale", "ru.po")
    with io.open(path, encoding="utf-8") as fh:
        entries = parse_po(fh.read())

    seen = {}
    duplicates = []
    empty = []
    cyrillic = []
    with_context = 0
    for entry in entries:
        key = (entry["msgctxt"], entry["msgid"])
        if entry["msgctxt"]:
            with_context += 1
        if key in seen:
            duplicates.append(key)
        else:
            seen[key] = True
        # An empty msgstr is only a problem when there is something to
        # translate. Symbols and digits need no translation.
        if not entry["msgstr"] and not entry.get("msgstr_plural") \
                and po_needs_translation(entry["msgid"]):
            empty.append(key)
        if CYRILLIC.search(entry["msgid"]):
            cyrillic.append(key)

    print("Catalog: %s" % os.path.relpath(path, ROOT))
    print("  entries: %d (with context: %d)" % (len(seen), with_context))
    print("  untranslated: %d" % len(empty))
    for ctx, msgid in empty[:20]:
        print("     [%s] %s" % (ctx, msgid[:100]))
    print("  msgid with Cyrillic: %d" % len(cyrillic))
    for ctx, msgid in cyrillic[:20]:
        print("     [%s] %s" % (ctx, msgid[:100]))
    print("  duplicate msgid: %d" % len(duplicates))
    for ctx, msgid in duplicates[:20]:
        print("     [%s] %s" % (ctx, msgid[:100]))
    ok = not (empty or cyrillic or duplicates)
    print("Result: %s" % ("OK" if ok else "issues found"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

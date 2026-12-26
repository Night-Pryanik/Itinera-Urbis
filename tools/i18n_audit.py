#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""i18n_audit.py - shared helpers for parsing project strings.

Used by the other localization tools (i18n_build_po.py and others):
parses GDScript with comments stripped, string literals, data/*.json
(JSON with // comments, as Godot itself accepts) and .po catalogs
(including multi-line gettext entries).

"""

import re

CYRILLIC = re.compile(r"[\u0400-\u04FF]")
# Single-line GDScript string literal with either quote style.
GDS_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')


def strip_json_comments(text):
    """Remove // comments and /* */ blocks while preserving line offsets.

    Returns the same length of text with comments replaced by spaces so
    json.loads accepts the comments Godot allows in data files. String
    literals inside the data are left untouched.
    """
    out = []
    i = 0
    n = len(text)
    in_string = False
    while i < n:
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(text[i + 1])
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if ch == '"':
            in_string = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if ch == "/" and i + 1 < n and text[i + 1] == "*":
            out.append(" ")
            i += 1
            if i < n:
                out.append(" ")
                i += 1
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            if i < n:
                out.append(" ")
                i += 1
            if i < n:
                out.append(" ")
                i += 1
            continue
        out.append(ch)
        i += 1
    return "".join(out)


def code_strip_comments(lines):
    """Strip comments from GDScript lines.

    Returns a list of (1-based line number, code without comments).
    """
    result = []
    in_string = None  # quote that opened a multi-line literal
    for idx, raw in enumerate(lines, start=1):
        code = []
        i = 0
        n = len(raw)
        while i < n:
            ch = raw[i]
            if in_string is not None:
                code.append(ch)
                if ch == "\\" and i + 1 < n:
                    code.append(raw[i + 1])
                    i += 2
                    continue
                if ch == in_string:
                    in_string = None
                i += 1
                continue
            if ch == "#":
                break
            if ch in ('"', "'"):
                in_string = ch
                code.append(ch)
                i += 1
                continue
            code.append(ch)
            i += 1
        result.append((idx, "".join(code)))
    return result


def unescape_gd(value):
    return (
        value.replace("\\n", "\n")
        .replace("\\t", "\t")
        .replace('\\"', '"')
        .replace("\\'", "'")
        .replace("\\\\", "\\")
    )


# --- .po catalog ---------------------------------------------------------

# Catalog field: msgctxt / msgid / msgstr with the first line of the value.
PO_FIELD = re.compile(r'^(msgctxt|msgid|msgstr)\s+"(.*)"\s*$')
# Gettext plural forms: msgstr[0] / msgstr[1] / ...
PO_PLURAL = re.compile(r'^msgstr\[(\d+)\]\s+"(.*)"\s*$')
# Continuation line: quoted text without a field name.
PO_CONTINUATION = re.compile(r'^"(.*)"\s*$')
# A word is at least two letters in a row. Single characters and digits
# ("0", "X", "*") are identical in every language, so an empty msgstr for
# them means "show as in the original" rather than a missing translation.
PO_WORD = re.compile(r"[A-Za-z\u0400-\u04FF]{2}")


def unescape_po(value):
    return (
        value.replace("\\n", "\n")
        .replace("\\t", "\t")
        .replace('\\"', '"')
        .replace("\\\\", "\\")
    )


def parse_po(text):
    """Parse .po catalog text into a list of entries.

    Each entry is a dict with msgctxt / msgid / msgstr decoded values. Entries
    with an empty msgid (file header) are skipped: there is nothing to check.

    Gettext wraps long strings over several lines - first `msgstr ""`, then
    continuation lines `"..."` - so a one-line regex would read them as EMPTY
    and skip multi-line msgid values entirely.
    """
    raw_entries = []
    current = None
    field = None
    for raw in text.split("\n"):
        line = raw.strip()
        if not line:
            # A blank line separates entries. Comments (`#`) and anything else
            # that is neither a field nor a continuation is simply skipped.
            if current is not None:
                raw_entries.append(current)
            current, field = None, None
            continue
        matched = PO_FIELD.match(line)
        if matched:
            if current is None:
                current = {}
            current[matched.group(1)] = matched.group(2)
            field = matched.group(1)
            continue
        plural = PO_PLURAL.match(line)
        if plural and current is not None:
            idx = int(plural.group(1))
            current.setdefault("msgstr_plural", {})
            current["msgstr_plural"][idx] = (current["msgstr_plural"].get(idx, "")
                                             + plural.group(2))
            field = "msgstr_plural"
            continue
        continued = PO_CONTINUATION.match(line)
        if continued and current is not None and field is not None and isinstance(
                current.get(field), str):
            current[field] += continued.group(1)
    if current is not None:
        raw_entries.append(current)

    return [
        {
            "msgctxt": unescape_po(entry.get("msgctxt", "")),
            "msgid": unescape_po(entry.get("msgid", "")),
            "msgstr": unescape_po(entry.get("msgstr", "")),
            "msgstr_plural": entry.get("msgstr_plural", {}),
        }
        for entry in raw_entries
        if entry.get("msgid")
    ]


def po_needs_translation(msgid):
    """Whether msgid needs a translation (see PO_WORD)."""
    return bool(PO_WORD.search(msgid))

#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""i18n_build_po.py - rebuild localization catalogs from the project state.

Message sources are the project itself:

  * tr("..."), tr_n("...", "..."), TranslationServer.translate("...") and
    TranslationServer.translate_plural("...", "...", n, "context") calls in
    GDScript. The second string argument is msgctxt (context): it lets the same
    source text have different translations;
  * text / tooltip_text / placeholder_text properties in .tscn - Godot
    translates them itself, using the property value as the key;
  * game fields name / description / flavor / text and priority_names values in
    data/*.json (translations are applied by data_loader.gd);
  * theme preset name_key in theme/presets/*.json (translated by
    settings_menu.gd via tr(name_key)).

Strings from data/*.json are keyed by CONTEXT: msgctxt is the path of JSON keys
from the collection to the field (data_loader._localize_display_fields builds
it the same way), while msgid stays the English text. Thus "Jewelry" on a
technology and "Jewelry" on a product group are two independent entries. A
contextual entry inherits the translation of an existing entry without context,
and the entry without context is removed if its text belongs only to data: code
and scenes look up such strings without context, so those stay as separate
entries in the catalog.

Catalogs must not keep orphans. An entry that no call in the project leads to
is dropped together with its translation on rebuild: otherwise the catalog
accumulates wording of removed mechanics and it becomes impossible to tell what
is still in use. The only exception is text supplied as a value from
configuration rather than a literal (tr(variable)): the scanner cannot see it,
so such entries are listed in DYNAMIC_ENTRIES explicitly.

What the script does:

  * messages.pot - template: all source messages with EMPTY translations;
  * <code>.po     - translations for language <code>. Existing translations are
                    PRESERVED: the script adds new messages and updates msgids
                    but never touches what the translator wrote.

Location comments such as `#: scripts/...:123` are intentionally NOT written:
line numbers go stale on the first edit and add no value.

Run:  python tools/i18n_build_po.py [language-code]   (ru by default)
"""

import io
import json
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from i18n_audit import (  # noqa: E402
    unescape_gd,
    strip_json_comments,
    code_strip_comments,
    parse_po,
)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCALE_DIR = os.path.join(ROOT, "locale")

SOURCE_LANGUAGE = "en"          # language the msgids are written in
DEFAULT_TARGET = "ru"           # default catalog language

# Player-visible data fields (the same list as in data_loader.gd).
# A string field is translated whole, a list field line by line (effects).
DATA_FIELDS = ("name", "description", "flavor", "effects", "full_name", "text")
VALUE_MAP_FIELDS = ("priority_names",)

# Entries the scanner cannot see because their text comes from configuration
# rather than a literal. They are listed here explicitly: otherwise a rebuild
# would drop a live string as an orphan together with its translation.
#
#   "Taxes", "Poll tax", "Population consumption" - names of treasury income
#       types and sources (CityData.TAX_INCOME_TYPE / TAX_INCOME_SOURCE /
#       POPULATION_INCOME_TYPE). ui_helpers.gd translates them via
#       tr(str(type_row.name)) - the call string is built at runtime, so in
#       source these texts appear only as constant values.
#
# Theme preset names ("Theme: ...") are NOT listed here: they are read from
# theme/presets/*.json (scan_theme_presets), so a new preset enters the catalog
# automatically. When adding a new constant translated by tr(variable), add it
# here as well; otherwise its translation would be lost on the next build.
DYNAMIC_ENTRIES = (
    ("", "Taxes"),
    ("", "Poll tax"),
    ("", "Population consumption"),
    # The names of law categories and power levels (CityData.LAW_CATEGORIES and
    # LAWS.lawkeeper_powers.options): management_tab.gd translates them from values.
    ("", "Justice"),
    ("", "Minimal"),
    ("", "Limited"),
    ("", "Ordinary"),
    ("", "Extended"),
    ("", "Unlimited"),
    # The sources of the entertainment of the city (CityData.ENTERTAINMENT_SOURCE_*):
    # the section "Culture and entertainment" translates them via tr(source_name), so the
    # scanner does not see the literal calls.
    ("", "City"),
    ("", "Citizens"),
    # The sources of the happiness pool (CityData.get_happiness_source_rates()):
    # the sections of the city and the status bar translate them via tr(source).
    ("", "Goods diversity"),
    ("", "Crime"),
    # Improvement property labels are translated from a dictionary of message ids
    # in scripts/encyclopedia_tab.gd, so the scanner cannot see the tr() arguments.
    ("", "conducts water"),
    ("", "canal"),
    ("", "no worker required"),
    ("", "no road is laid"),
    ("", "opens the water resources of its water body"),
    ("", "requires a harbor on the same water body"),
)

# Translation calls. Both tr() in regular functions and
# TranslationServer.translate() (needed in static functions where GDScript
# forbids tr()) are recognized. translate_plural(singular, plural, n, context)
# returns the plural form according to the catalog language's rule.
TR_CALL = re.compile(r"(?:^|[^\w.])(tr|tr_n|atr|TranslationServer\.translate(?:_plural)?)\s*\(")
SCENE_PROP = re.compile(r'^(text|tooltip_text|placeholder_text)\s*=\s*"(.*)"\s*$')
CYRILLIC = re.compile(r"[\u0400-\u04FF]")

# Plural rules for catalogs. The template (messages.pot) always carries the
# source language rule (en); a target catalog carries the rule of its language.
# If an existing catalog already declares a rule, it is kept as is.
PLURAL_RULES = {
    "en": (2, "(n != 1)"),
    "ru": (3, "(n%10==1 && n%100!=11 ? 0 : n%10>=2 && n%10<=4 && (n%100<10 || n%100>=20) ? 1 : 2)"),
}
TEMPLATE_NPLURALS = PLURAL_RULES["en"][0]

# Parsing an existing .po
PO_LANG = re.compile(r'^"Language: (.*)\\n"$', re.M)
PO_PLURAL_FORMS = re.compile(r'Plural-Forms:\s*nplurals\s*=\s*(\d+);\s*plural=(.*?);?\\n')


def po_escape(value):
    """Escape a string for .po (gettext syntax)."""
    out = value.replace("\\", "\\\\").replace('"', '\\"')
    return out.replace("\n", "\\n").replace("\t", "\\t").replace("\r", "\\r")


def po_unescape(value):
    out = value.replace("\\n", "\n").replace("\\t", "\t").replace("\\r", "\r")
    return out.replace('\\"', '"').replace("\\\\", "\\")


def add_entry(entries, msgid, msgctxt=""):
    if msgid:
        entries.setdefault((msgctxt, msgid), 0)
        entries[(msgctxt, msgid)] += 1


def string_args(line, open_paren_index):
    """String arguments of the CALL, not every string until end of line.

    open_paren_index is the index of the opening parenthesis. Scanning stops
    at the matching closing one and collects only top-level string literals.
    Otherwise `tr("Built: %s") % data["building_name"]` would treat
    "building_name" as context.
    """
    args = []
    depth = 0
    i = open_paren_index
    n = len(line)
    in_string = None
    start = 0
    while i < n:
        ch = line[i]
        if in_string:
            if ch == "\\" and i + 1 < n:
                i += 2
                continue
            if ch == in_string:
                args.append(unescape_gd(line[start + 1:i]))
                in_string = None
            i += 1
            continue
        if ch in ('"', "'"):
            in_string = ch
            start = i
            i += 1
            continue
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                break
        i += 1
    return args


def scan_scripts(entries, dynamic_calls, plurals):
    base = os.path.join(ROOT, "scripts")
    for dirpath, dirnames, filenames in os.walk(base):
        dirnames[:] = [d for d in dirnames if d != "_backup_fogbug"]
        for fname in sorted(filenames):
            if not fname.endswith(".gd"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, fname), ROOT).replace("\\", "/")
            with io.open(os.path.join(ROOT, rel), encoding="utf-8") as fh:
                lines = fh.read().split("\n")
            # Comments are stripped: they may mention "tr(", and without
            # stripping service words would leak into the catalog.
            code_lines = [code for _lineno, code in code_strip_comments(lines)]
            for lineno, line in enumerate(code_lines, start=1):
                for call in TR_CALL.finditer(line):
                    # The literal must be the FIRST argument. In
                    # tr(str(x), "ctx") the only string inside the parentheses
                    # is the context, and in tr(str(d.get("name", ""))) it is
                    # the field name; neither is a msgid.
                    raw_args = line[call.end():].lstrip()
                    if not raw_args.startswith(('"', "'")):
                        dynamic_calls.append("%s:%d  %s" % (rel, lineno, line.strip()[:90]))
                        continue
                    args = string_args(line, call.end() - 1)
                    if not args:
                        # A call with a non-literal argument (tr(variable))
                        # is invisible to the scanner: such messages must be
                        # listed in DYNAMIC_ENTRIES explicitly.
                        dynamic_calls.append("%s:%d  %s" % (rel, lineno, line.strip()[:90]))
                        continue
                    kind = call.group(1)
                    if kind == "tr_n":
                        # In tr_n("one", "many", n) the first two arguments
                        # are texts, not a context.
                        add_entry(entries, args[0], "")
                        if len(args) >= 2:
                            add_entry(entries, args[1], "")
                    elif kind == "TranslationServer.translate_plural":
                        # translate_plural(singular, plural, n, context).
                        # string_args collects only string literals; the numeric
                        # argument n does not enter args, so the context is
                        # always the last string of the call.
                        ctx = args[-1] if len(args) >= 3 else ""
                        add_entry(entries, args[0], ctx)
                        if len(args) >= 2:
                            plurals[(ctx, args[0])] = args[1]
                    else:
                        # The second string argument of tr()/translate() is the context.
                        ctx = args[1] if len(args) >= 2 else ""
                        add_entry(entries, args[0], ctx)


def scan_scenes(entries):
    base = os.path.join(ROOT, "scenes")
    for dirpath, dirnames, filenames in os.walk(base):
        for fname in sorted(filenames):
            if not fname.endswith(".tscn"):
                continue
            path = os.path.join(dirpath, fname)
            with io.open(path, encoding="utf-8") as fh:
                lines = fh.read().split("\n")
            for line in lines:
                m = SCENE_PROP.match(line)
                if m and m.group(2):
                    # Escaping in .tscn and .po is identical, so msgid is taken
                    # UNESCAPED: otherwise `\"` would remain in the property
                    # value and Godot would not find the string by such a key.
                    add_entry(entries, po_unescape(m.group(2)))


def scan_data(entries, data_texts):
    """Collect strings from data/*.json together with their context.

    The context is the path of JSON keys from the file root to the field:
    array elements do not change it. The rule mirrors
    data_loader._localize_display_fields, so both implementations produce the
    same keys; otherwise the game would not find a translation.

    data_texts is the set of msgids that belong only to data: main() uses it to
    drop entries without context whose text moved to contextual keys.
    """
    base = os.path.join(ROOT, "data")
    for dirpath, dirnames, filenames in os.walk(base):
        for fname in sorted(filenames):
            if not fname.endswith(".json"):
                continue
            path = os.path.join(dirpath, fname)
            with io.open(path, encoding="utf-8") as fh:
                try:
                    data = json.loads(strip_json_comments(fh.read()))
                except Exception:  # noqa: BLE001
                    continue

            def walk(node, context):
                if isinstance(node, dict):
                    for key, value in node.items():
                        key_context = key if not context else context + "." + key
                        if key in DATA_FIELDS and isinstance(value, str):
                            add_entry(entries, value, key_context)
                            data_texts.add(value)
                            # Covers also render a lowercase list form at runtime
                            # (data_loader._localize_cover_names_in_lists), so the
                            # same text is translated under one more context.
                            if key == "name" and context == "covers":
                                add_entry(entries, value, "covers.name_in_list")
                        elif key in DATA_FIELDS and isinstance(value, list):
                            for item in value:
                                if isinstance(item, str):
                                    add_entry(entries, item, key_context)
                                    data_texts.add(item)
                        elif key in VALUE_MAP_FIELDS and isinstance(value, dict):
                            for label in value.values():
                                if isinstance(label, str):
                                    add_entry(entries, label, key_context)
                                    data_texts.add(label)
                        else:
                            walk(value, key_context)
                elif isinstance(node, list):
                    for item in node:
                        walk(item, context)

            walk(data, "")


def scan_theme_presets(entries):
    """Collect theme preset name_key values.

    settings_menu.gd translates them via tr(name_key): the preset name lives in
    theme/presets/*.json, not in code, so the call scanner cannot see it.
    """
    base = os.path.join(ROOT, "theme", "presets")
    if not os.path.isdir(base):
        return
    for fname in sorted(os.listdir(base)):
        if not fname.endswith(".json"):
            continue
        with io.open(os.path.join(base, fname), encoding="utf-8") as fh:
            try:
                data = json.loads(strip_json_comments(fh.read()))
            except Exception:  # noqa: BLE001
                continue
        name_key = data.get("name_key") if isinstance(data, dict) else None
        if isinstance(name_key, str):
            add_entry(entries, name_key)


def read_existing_po(path):
    """Read an existing .po: translations and the plural rule.

    Returns (translations, plural_translations, lang, plural_rule), where
    translations is {(msgctxt, msgid): msgstr} for regular entries,
    plural_translations is {(msgctxt, msgid): {n: msgstr[n]}} for plural
    entries, and plural_rule is (nplurals, expression) from the header when
    present.

    Parsing is done by the shared parse_po rather than per-line regexes: the
    catalog stores long strings across multiple lines (`msgstr ""` followed by
    continuations), so a one-line parser would read them as EMPTY.
    """
    if not os.path.isfile(path):
        return {}, {}, None, None
    with io.open(path, encoding="utf-8") as fh:
        text = fh.read()
    lang = None
    lang_match = PO_LANG.search(text)
    if lang_match:
        lang = lang_match.group(1).strip() or None
    translations = {}
    plural_translations = {}
    for entry in parse_po(text):
        key = (entry["msgctxt"], entry["msgid"])
        if entry.get("msgstr_plural"):
            plural_translations[key] = entry["msgstr_plural"]
        else:
            translations[key] = entry["msgstr"]
    plural_rule = None
    rule_match = PO_PLURAL_FORMS.search(text)
    if rule_match:
        plural_rule = (int(rule_match.group(1)), rule_match.group(2).strip())
    return translations, plural_translations, lang, plural_rule


def header(language, is_template, nplurals=None, plural_expr=None):
    """Catalog header.

    The wording is deliberately neutral: the source language is one for all
    catalogs, and the target is the one named in the Language header. No
    language has a special role in the header, so a translator of another
    language does not have to guess whether there is a "primary" translation.

    The plural rule in the template remains the source language rule; a
    translator replaces both nplurals and the expression with the target
    language rule.
    """
    role = ("template for translators; every msgstr is empty" if is_template
            else "translations for the language named in Language")
    if nplurals is None or plural_expr is None:
        nplurals, plural_expr = PLURAL_RULES.get(language or "en", PLURAL_RULES["en"])
    lines = [
        "# Itinera Urbis — localization catalog.",
        "# Copyright (C) 2026 the authors of Itinera Urbis.",
        "# This file is distributed under the same license as the Itinera Urbis project.",
        "#",
        "# Source language: %s. Every target language has its own file in locale/," % SOURCE_LANGUAGE,
        "# built from the same msgids.",
        "# Catalog role: %s." % role,
        "#",
    ]
    if is_template:
        lines.append("# The header keeps the plural rule of the SOURCE language: a translator replaces")
        lines.append("# both nplurals and the expression with the rule of the target language.")
        lines.append("#")
    lines += [
        'msgid ""',
        'msgstr ""',
        '"Project-Id-Version: Itinera Urbis\\n"',
        '"Language: %s\\n"' % (language if language else ""),
        '"MIME-Version: 1.0\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"',
        '"Plural-Forms: nplurals=%d; plural=%s;\\n"' % (nplurals, plural_expr),
    ]
    return "\n".join(lines) + "\n"


def write_catalog(path, head, entries, translations, plural_translations, plurals, nplurals):
    with io.open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(head)
        for _ctx, msgid in sorted(entries):
            fh.write("\n")
            if _ctx:
                fh.write('msgctxt "%s"\n' % po_escape(_ctx))
            fh.write('msgid "%s"\n' % po_escape(msgid))
            plural_form = plurals.get((_ctx, msgid))
            if plural_form is not None:
                # Entry with plural forms: msgstr[n] for as many forms as
                # the rule in the catalog header declares.
                fh.write('msgid_plural "%s"\n' % po_escape(plural_form))
                forms = plural_translations.get((_ctx, msgid), {})
                for i in range(nplurals):
                    fh.write('msgstr[%d] "%s"\n' % (i, po_escape(forms.get(i, ""))))
            else:
                fh.write('msgstr "%s"\n' % po_escape(translations.get((_ctx, msgid), "")))


def main():
    target = sys.argv[1] if len(sys.argv) > 1 else DEFAULT_TARGET
    po_path = os.path.join(LOCALE_DIR, "%s.po" % target)

    entries = {}
    plurals = {}
    dynamic_calls = []
    data_texts = set()
    scan_scripts(entries, dynamic_calls, plurals)
    scan_scenes(entries)
    scan_data(entries, data_texts)
    scan_theme_presets(entries)
    found = set(entries)

    existing_trans, existing_plural, lang, existing_rule = read_existing_po(po_path)
    lang = lang or target
    existing_keys = set(existing_trans) | set(existing_plural)

    # A contextual entry inherits the translation of an existing entry without
    # context: the same English text may already be translated under the plain
    # key. Nothing written by a translator is lost, and new languages get a
    # meaningful template instead of empty msgstr values.
    translations = dict(existing_trans)
    for ctx, msgid in entries:
        if ctx and (ctx, msgid) not in translations and ("", msgid) in existing_trans:
            translations[(ctx, msgid)] = existing_trans[("", msgid)]
    plural_translations = dict(existing_plural)

    # The catalog keeps no orphans: an entry that no call in the project leads
    # to does not enter a new build. Only entries from DYNAMIC_ENTRIES (text
    # supplied from configuration) and - as a special case - an entry WITHOUT
    # context whose text moved to contextual data keys stay alive: nobody looks
    # it up from code or scenes, and in the catalog it would be a dead duplicate
    # next to the contextual entry. New messages from code are added with EMPTY
    # msgstr - their translation is not written yet.
    all_entries = dict(entries)
    for key in DYNAMIC_ENTRIES:
        all_entries.setdefault(key, 0)
    # A catalog names its own language under "language.name", the code of the
    # language as the msgid (localization_manager.language_own_name reads it).
    # The scanner cannot see this data, so keep it explicitly for the target.
    all_entries.setdefault(("language.name", lang), 0)

    dropped = []
    moved = []
    for key in existing_keys:
        if key in all_entries:
            continue
        if not key[0] and key[1] in data_texts:
            moved.append(key)
            continue
        dropped.append(key)

    # Plural rule: keep what the existing catalog declares, otherwise use the
    # target language rule. The template always carries the source language rule.
    if existing_rule is not None:
        nplurals, plural_expr = existing_rule
    else:
        nplurals, plural_expr = PLURAL_RULES.get(lang, PLURAL_RULES["en"])

    write_catalog(os.path.join(LOCALE_DIR, "messages.pot"),
                  header(None, True, TEMPLATE_NPLURALS, PLURAL_RULES["en"][1]),
                  all_entries, {}, {}, plurals, TEMPLATE_NPLURALS)
    write_catalog(po_path, header(lang, False, nplurals, plural_expr),
                  all_entries, translations, plural_translations, plurals, nplurals)

    def has_translation(key):
        if key in plurals:
            return bool(plural_translations.get(key))
        return bool(translations.get(key))

    dropped.sort()
    translated = sum(1 for k in all_entries if has_translation(k))
    untranslated = sorted(k for k in all_entries if not has_translation(k))
    with_context = sum(1 for ctx, _m in all_entries if ctx)
    cyrillic = [k for k in all_entries if CYRILLIC.search(k[1])]
    missing_dynamic = sorted(k for k in DYNAMIC_ENTRIES if k not in existing_keys)

    print("Catalog language: %s" % lang)
    print("Messages in template: %d (with context: %d)" % (len(all_entries), with_context))
    print("  found in project: %d" % len(found))
    print("  from DYNAMIC_ENTRIES: %d" % len(DYNAMIC_ENTRIES))
    print("  translated: %d" % translated)
    print("  untranslated: %d" % len(untranslated))
    if untranslated:
        for ctx, msgid in untranslated[:20]:
            print("     [%s] %s" % (ctx, msgid[:90]))
    if moved:
        print("  moved to context (entry without context removed): %d" % len(moved))
        for ctx, msgid in moved[:10]:
            print("     [%s] %s" % (ctx, msgid[:90]))
    if cyrillic:
        print("  WARNING: source text contains Cyrillic: %d" % len(cyrillic))
        for ctx, msgid in cyrillic[:20]:
            print("     [%s] %r" % (ctx, msgid[:90]))
    if dropped:
        print("  dropped orphans (no call in project): %d" % len(dropped))
        for ctx, msgid in dropped[:20]:
            print("     [%s] %s" % (ctx, msgid[:90]))
    if missing_dynamic:
        print("  WARNING: DYNAMIC_ENTRIES missing from catalog: %d" % len(missing_dynamic))
        for ctx, msgid in missing_dynamic:
            print("     [%s] %s" % (ctx, msgid[:90]))
    if dynamic_calls:
        print("\nTranslation calls with a NON-literal argument (%d) - the scanner"
              " cannot see them; live entries for them are listed in"
              " DYNAMIC_ENTRIES:" % len(dynamic_calls))
        for item in dynamic_calls:
            print("   %s" % item)
    print("\nWritten: locale/messages.pot, locale/%s.po" % target)


if __name__ == "__main__":
    main()

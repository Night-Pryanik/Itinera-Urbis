# Headless test of the main-menu title easter egg (scripts/title_dates.gd)
# and the Hebrew calendar conversion behind its one movable holiday
# (scripts/hebrew_calendar.gd):
#   godot --headless --path . --script res://tests/test_title_dates.gd
#
# Checks:
#   1. Every fixed-date row resolves to its own texture on its date, and an
#      ordinary day resolves to none.
#   2. The Hebrew conversion matches reference anchors (5 Iyar =
#      Independence Day across common and leap years), and the movable row
#      resolves through it.
#   3. Every texture named in the table exists (a missing PNG would silently
#      keep the default title instead of failing loudly).
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func _check(cond: bool, msg: String) -> void:
    if cond:
        return
    _failed = true
    print("FAIL: ", msg)


func _run() -> void:
    # 1. The fixed dates.
    for entry in TitleDates.SPECIAL_DATES:
        var row: Dictionary = entry
        var path := str(row["texture"])
        _check(ResourceLoader.exists(path), "the title texture exists: %s" % path)
        if row.has("month"):
            var got := TitleDates.texture_for_date(2026, int(row["month"]), int(row["day"]))
            _check(got == path,
                    "the date %d-%02d resolves to %s (got %s)" % [int(row["month"]), int(row["day"]), path, got])
    _check(TitleDates.texture_for_date(2026, 3, 26).is_empty(),
            "the day after Greece's national day is ordinary")
    _check(TitleDates.texture_for_date(2026, 1, 1).is_empty(),
            "New Year's Day is ordinary")

    # 2. The Hebrew anchors (reference conversions) and the movable row.
    _check(HebrewCalendar.gregorian_to_hebrew(2025, 9, 23) == [5786, 1, 1],
            "1 Tishri 5786 is 23 Sep 2025")
    _check(HebrewCalendar.gregorian_to_hebrew(2026, 4, 22) == [5786, 8, 5],
            "5 Iyar 5786 is 22 Apr 2026")
    _check(HebrewCalendar.gregorian_to_hebrew(2025, 5, 3) == [5785, 8, 5],
            "5 Iyar 5785 is 3 May 2025")
    _check(HebrewCalendar.gregorian_to_hebrew(2024, 5, 13) == [5784, 9, 5],
            "5 Iyar 5784 (a leap year, month 9) is 13 May 2024")
    _check(HebrewCalendar.gregorian_to_hebrew(2027, 5, 12) == [5787, 9, 5],
            "5 Iyar 5787 (a leap year, month 9) is 12 May 2027")
    _check(HebrewCalendar.gregorian_to_hebrew(2028, 5, 1) == [5788, 8, 5],
            "5 Iyar 5788 is 1 May 2028")
    _check(TitleDates.texture_for_date(2026, 4, 22)
            == "res://backgrounds/main_menu/logo_title_il.png",
            "5 Iyar 5786 resolves to the Israel title")
    _check(TitleDates.texture_for_date(2026, 4, 23).is_empty(),
            "the day after Independence Day is ordinary")
    # The leap-year trap: month 8 is Nisan then, so 5 Nisan must NOT resolve —
    # only the true 5 Iyar (month 9) may pick the Israel title.
    _check(TitleDates.texture_for_date(2024, 5, 13)
            == "res://backgrounds/main_menu/logo_title_il.png",
            "5 Iyar 5784 (leap year) resolves to the Israel title")
    _check(TitleDates.texture_for_date(2024, 4, 13).is_empty(),
            "5 Nisan 5784 does not resolve (month 8 in a leap year is Nisan)")
    _check(TitleDates.texture_for_date(2027, 5, 12)
            == "res://backgrounds/main_menu/logo_title_il.png",
            "5 Iyar 5787 (leap year) resolves to the Israel title")
    _check(TitleDates.texture_for_date(2027, 4, 12).is_empty(),
            "5 Nisan 5787 does not resolve")

    # 3. The holiday captions: every row has a key, every key resolves to a
    # name (the watchdog pins the locale to English), and the mapping agrees
    # with the dates — including the leap-year Iyar trap.
    for entry in TitleDates.SPECIAL_DATES:
        var hrow: Dictionary = entry
        var hkey := str(hrow.get("holiday_key", ""))
        _check(not hkey.is_empty(), "the row %s has a holiday key" % hrow.get("texture", "?"))
        var htext := TitleDates.holiday_text(hkey)
        _check(not htext.is_empty() and htext != hkey,
                "the holiday key %s resolves to a name" % hkey)
    _check(TitleDates.holiday_key_for_date(2026, 7, 4) == "us", "4 July is the US holiday")
    _check(TitleDates.holiday_key_for_date(2026, 4, 22) == "il", "5 Iyar 5786 is the Israel holiday")
    _check(TitleDates.holiday_key_for_date(2024, 5, 13) == "il",
            "5 Iyar 5784 (leap year) is the Israel holiday")
    _check(TitleDates.holiday_key_for_date(2024, 4, 13).is_empty(),
            "5 Nisan 5784 is not a holiday")
    _check(TitleDates.holiday_text("gr") == "Greek Independence Day",
            "the Greek holiday name resolves in the pinned locale")

    if not _failed:
        print("TITLE DATES TEST OK")
    quit(2 if _failed else 0)

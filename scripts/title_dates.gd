# The main-menu title easter egg: on a country's national day the game calls
# itself by that country's own name for "Paths of the City" — Greece on
# 25 March (Ὁδοὶ τῆς Πόλεως), the USA on 4 July (Paths of the City), Russia
# on 12 June (Пути города), and so on. Each variant is a baked logo
# (backgrounds/main_menu/logo_title_<code>.png, made by
# tools/make_title_logos.py) that swaps into the TitleLogo texture for the
# day; the subtitle is absent on an easter-egg day, by design.
#
# Five seconds in, the menu also fades in the holiday's name under the title,
# in the game's current language (holiday_text) — so the special day explains
# itself to a player who does not read the day's language.
#
# Adding a country: render its PNG with the generator script and add one row
# here. Fixed dates are month/day; the one movable holiday (Israel's
# Independence Day, 5 Iyar) goes through HebrewCalendar. Korea keeps its
# 1 March (Samiljeol) because 3 October is already Germany's Unity Day.
# The holiday literals in holiday_text are written out explicitly, like the
# validator's labels: the catalogue builder only sees literal tr() calls.
# tests/test_title_dates.gd checks every row's texture exists and every
# holiday key resolves to a text.
class_name TitleDates
extends RefCounted

const SPECIAL_DATES: Array = [
    {"month": 2, "day": 11, "holiday_key": "jp", "texture": "res://backgrounds/main_menu/logo_title_jp.png"},  # Japan, National Foundation Day
    {"month": 3, "day": 1, "holiday_key": "kr", "texture": "res://backgrounds/main_menu/logo_title_kr.png"},  # Korea, Samiljeol
    {"month": 3, "day": 25, "holiday_key": "gr", "texture": "res://backgrounds/main_menu/logo_title_gr.png"},  # Greece, Independence Day
    {"month": 6, "day": 2, "holiday_key": "it", "texture": "res://backgrounds/main_menu/logo_title_it.png"},  # Italy, Republic Day
    {"month": 6, "day": 10, "holiday_key": "pt", "texture": "res://backgrounds/main_menu/logo_title_pt.png"},  # Portugal, Day of Portugal
    {"month": 6, "day": 12, "holiday_key": "ru", "texture": "res://backgrounds/main_menu/logo_title_ru.png"},  # Russia, Russia Day
    {"month": 7, "day": 4, "holiday_key": "us", "texture": "res://backgrounds/main_menu/logo_title_us.png"},  # USA, Independence Day
    {"month": 7, "day": 14, "holiday_key": "fr", "texture": "res://backgrounds/main_menu/logo_title_fr.png"},  # France, Bastille Day
    {"month": 8, "day": 24, "holiday_key": "ua", "texture": "res://backgrounds/main_menu/logo_title_ua.png"},  # Ukraine, Independence Day
    {"month": 9, "day": 23, "holiday_key": "sa", "texture": "res://backgrounds/main_menu/logo_title_sa.png"},  # Saudi Arabia, National Day
    {"month": 10, "day": 1, "holiday_key": "cn", "texture": "res://backgrounds/main_menu/logo_title_cn.png"},  # China, National Day
    {"month": 10, "day": 3, "holiday_key": "de", "texture": "res://backgrounds/main_menu/logo_title_de.png"},  # Germany, Unity Day
    {"month": 10, "day": 12, "holiday_key": "es", "texture": "res://backgrounds/main_menu/logo_title_es.png"},  # Spain, National Day
    {"month": 10, "day": 28, "holiday_key": "cs", "texture": "res://backgrounds/main_menu/logo_title_cs.png"},  # Czechia, Foundation Day
    {"month": 10, "day": 29, "holiday_key": "tr", "texture": "res://backgrounds/main_menu/logo_title_tr.png"},  # Türkiye, Republic Day
    {"month": 11, "day": 11, "holiday_key": "pl", "texture": "res://backgrounds/main_menu/logo_title_pl.png"},  # Poland, Independence Day
    {"hebrew_iyar_day": 5, "holiday_key": "il", "texture": "res://backgrounds/main_menu/logo_title_il.png"},  # Israel, Independence Day (5 Iyar; month 8 or 9 by leap year)
]


# The table row for a Gregorian date, or an empty dictionary on an ordinary day.
static func row_for_date(year: int, month: int, day: int) -> Dictionary:
    var hebrew: Array = []
    for entry in SPECIAL_DATES:
        var row: Dictionary = entry
        if row.has("month"):
            if int(row["month"]) == month and int(row["day"]) == day:
                return row
        else:
            if hebrew.is_empty():
                hebrew = HebrewCalendar.gregorian_to_hebrew(year, month, day)
            if int(hebrew[1]) == HebrewCalendar.iyar_month(int(hebrew[0])) \
                    and int(hebrew[2]) == int(row["hebrew_iyar_day"]):
                return row
    return {}


# The special title texture for a Gregorian date, or "" on an ordinary day.
static func texture_for_date(year: int, month: int, day: int) -> String:
    var row := row_for_date(year, month, day)
    return str(row.get("texture", "")) if not row.is_empty() else ""


static func texture_for_today() -> String:
    var today: Dictionary = Time.get_date_dict_from_system()
    return texture_for_date(int(today["year"]), int(today["month"]), int(today["day"]))


# The holiday key of a Gregorian date, or "" on an ordinary day.
static func holiday_key_for_date(year: int, month: int, day: int) -> String:
    var row := row_for_date(year, month, day)
    return str(row.get("holiday_key", "")) if not row.is_empty() else ""


static func holiday_key_for_today() -> String:
    var today: Dictionary = Time.get_date_dict_from_system()
    return holiday_key_for_date(int(today["year"]), int(today["month"]), int(today["day"]))


# The holiday's name in the current language. The literals are listed
# explicitly (see the header): a dictionary of msgids would hide them from
# the catalogue builder.
static func holiday_text(key: String) -> String:
    match key:
        "jp":
            return tr("National Foundation Day (Japan)")
        "kr":
            return tr("Independence Movement Day")
        "gr":
            return tr("Greek Independence Day")
        "it":
            return tr("Republic Day (Italy)")
        "pt":
            return tr("Day of Portugal")
        "ru":
            return tr("Russia Day")
        "us":
            return tr("Independence Day")
        "fr":
            return tr("Bastille Day")
        "ua":
            return tr("Independence Day of Ukraine")
        "sa":
            return tr("Saudi National Day")
        "cn":
            return tr("National Day of China")
        "de":
            return tr("German Unity Day")
        "es":
            return tr("National Day of Spain")
        "cs":
            return tr("Foundation Day (Czechia)")
        "tr":
            return tr("Republic Day (Türkiye)")
        "pl":
            return tr("Independence Day (Poland)")
        "il":
            return tr("Independence Day (Israel)")
        _:
            return key

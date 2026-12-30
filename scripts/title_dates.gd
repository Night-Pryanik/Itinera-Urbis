# The main-menu title easter egg: on a country's national day the game calls
# itself by that country's own name for "Paths of the City" — Greece on
# 25 March (Ὁδοὶ τῆς Πόλεως), the USA on 4 July (Paths of the City), Russia
# on 12 June (Пути города), and so on. Each variant is a baked logo
# (backgrounds/main_menu/logo_title_<code>.png, made by
# tools/make_title_logos.py) that swaps into the TitleLogo texture for the
# day; the subtitle is absent on an easter-egg day, by design.
#
# Adding a country: render its PNG with the generator script and add one row
# here. Fixed dates are month/day; the one movable holiday (Israel's
# Independence Day, 5 Iyar) goes through HebrewCalendar. Korea keeps its
# 1 March (Samiljeol) because 3 October is already Germany's Unity Day.
# tests/test_title_dates.gd checks every row's texture exists.
class_name TitleDates
extends RefCounted

const SPECIAL_DATES: Array = [
    {"month": 2, "day": 11, "texture": "res://backgrounds/main_menu/logo_title_jp.png"},  # Japan, National Foundation Day
    {"month": 3, "day": 1, "texture": "res://backgrounds/main_menu/logo_title_kr.png"},  # Korea, Samiljeol
    {"month": 3, "day": 25, "texture": "res://backgrounds/main_menu/logo_title_gr.png"},  # Greece, Independence Day
    {"month": 6, "day": 2, "texture": "res://backgrounds/main_menu/logo_title_it.png"},  # Italy, Republic Day
    {"month": 6, "day": 10, "texture": "res://backgrounds/main_menu/logo_title_pt.png"},  # Portugal, Day of Portugal
    {"month": 6, "day": 12, "texture": "res://backgrounds/main_menu/logo_title_ru.png"},  # Russia, Russia Day
    {"month": 7, "day": 4, "texture": "res://backgrounds/main_menu/logo_title_us.png"},  # USA, Independence Day
    {"month": 7, "day": 14, "texture": "res://backgrounds/main_menu/logo_title_fr.png"},  # France, Bastille Day
    {"month": 8, "day": 24, "texture": "res://backgrounds/main_menu/logo_title_ua.png"},  # Ukraine, Independence Day
    {"month": 9, "day": 23, "texture": "res://backgrounds/main_menu/logo_title_sa.png"},  # Saudi Arabia, National Day
    {"month": 10, "day": 1, "texture": "res://backgrounds/main_menu/logo_title_cn.png"},  # China, National Day
    {"month": 10, "day": 3, "texture": "res://backgrounds/main_menu/logo_title_de.png"},  # Germany, Unity Day
    {"month": 10, "day": 12, "texture": "res://backgrounds/main_menu/logo_title_es.png"},  # Spain, National Day
    {"month": 10, "day": 28, "texture": "res://backgrounds/main_menu/logo_title_cs.png"},  # Czechia, Foundation Day
    {"month": 10, "day": 29, "texture": "res://backgrounds/main_menu/logo_title_tr.png"},  # Türkiye, Republic Day
    {"month": 11, "day": 11, "texture": "res://backgrounds/main_menu/logo_title_pl.png"},  # Poland, Independence Day
    {"hebrew_iyar_day": 5, "texture": "res://backgrounds/main_menu/logo_title_il.png"},  # Israel, Independence Day (5 Iyar; month 8 or 9 by leap year)
]


# The special title texture for a Gregorian date, or "" on an ordinary day.
static func texture_for_date(year: int, month: int, day: int) -> String:
    var hebrew: Array = []
    for entry in SPECIAL_DATES:
        var row: Dictionary = entry
        if row.has("month"):
            if int(row["month"]) == month and int(row["day"]) == day:
                return str(row["texture"])
        else:
            if hebrew.is_empty():
                hebrew = HebrewCalendar.gregorian_to_hebrew(year, month, day)
            if int(hebrew[1]) == HebrewCalendar.iyar_month(int(hebrew[0])) \
                    and int(hebrew[2]) == int(row["hebrew_iyar_day"]):
                return str(row["texture"])
    return ""


static func texture_for_today() -> String:
    var today: Dictionary = Time.get_date_dict_from_system()
    return texture_for_date(int(today["year"]), int(today["month"]), int(today["day"]))

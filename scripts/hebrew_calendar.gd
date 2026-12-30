# Gregorian <-> Hebrew calendar conversion, for the one movable holiday of the
# main-menu title easter egg (scripts/title_dates.gd): Independence Day,
# 5 Iyar, falls on a different Gregorian date every year.
#
# The arithmetic is the standard molad + postponements computation: the months
# elapsed before Tishri of a year, the molad of Tishri in parts (25920 to a
# day, one lunation 765433 parts), then the four postponement rules (molad at
# or after noon, GaTRaD, BeTuTaKPaT, and Rosh Hashanah never on Sunday,
# Wednesday or Friday). Month lengths follow from the year length. Verified
# against reference conversions for every day of 1900-2100; the anchors are
# pinned in tests/test_title_dates.gd.
#
# Months are counted from Tishri here, the order the year actually starts in.
# Iyar is the 8th month in a common year but the 9th in a leap year, where
# Adar I and Adar II both count (see iyar_month).
class_name HebrewCalendar
extends RefCounted

const PARTS_PER_DAY := 25920
const LUNATION_PARTS := 765433  # 29 days, 12 hours, 793 parts
# Rata Die (1 = 1 Jan of Gregorian year 1) of the elapsed-day count below:
# elapsed days run from the day of the epoch molad, Rata Die from year 1.
const EPOCH_OFFSET := -1373427


static func is_leap_year(year: int) -> bool:
    return year % 19 in [0, 3, 6, 8, 11, 14, 17]


# The month number (from Tishri) of Iyar: Adar I and Adar II both count in a
# leap year, pushing Nisan to 8 and Iyar to 9. A fixed month number for Iyar
# would silently land on Nisan in leap years.
static func iyar_month(year: int) -> int:
    return 9 if is_leap_year(year) else 8


# The molad of Tishri of the year: [days since the epoch day, parts of the day
# from 18:00]. The epoch molad itself is Monday, 5h 204p, so day 0 is a Monday.
static func _molad(year: int) -> Array:
    var months := (235 * year - 234) / 19
    var total := 204 + 5 * 1080 + months * LUNATION_PARTS
    return [total / PARTS_PER_DAY, total % PARTS_PER_DAY]


# Elapsed days from the epoch day to 1 Tishri of the year (before the offset).
static func _rosh_hashanah_elapsed(year: int) -> int:
    var molad := _molad(year)
    var day: int = molad[0]
    var rem: int = molad[1]
    var dow := (day + 1) % 7  # 0 = Sunday; day 0 is the Monday epoch molad.
    var postpone := rem >= 19440  # The molad falls at or after noon.
    postpone = postpone or (dow == 2 and rem >= 9924 and not is_leap_year(year))
    postpone = postpone or (dow == 1 and rem >= 16789 and is_leap_year(year - 1))
    var d := day + (1 if postpone else 0)
    if (d + 1) % 7 in [0, 3, 5]:
        d += 1
    return d


# Rata Die of 1 Tishri of the Hebrew year.
static func rosh_hashanah_rd(year: int) -> int:
    return _rosh_hashanah_elapsed(year) + EPOCH_OFFSET


static func gregorian_to_rd(year: int, month: int, day: int) -> int:
    var y1 := year - 1
    var days := y1 * 365 + y1 / 4 - y1 / 100 + y1 / 400
    var month_days := [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    if year % 4 == 0 and (year % 100 != 0 or year % 400 == 0):
        month_days[1] = 29
    var total := days + day
    for i in range(month - 1):
        total += int(month_days[i])
    return total


# The month lengths of the Hebrew year from Tishri: Tishri, Cheshvan, Kislev,
# Tevet, Shevat, Adar (Adar I + Adar II in a leap year), Nisan, Iyar, Sivan,
# Tammuz, Av, Elul.
static func month_lengths(year: int) -> Array:
    var length := rosh_hashanah_rd(year + 1) - rosh_hashanah_rd(year)
    var cheshvan := 30 if length % 10 == 5 else 29
    var kislev := 29 if length % 10 == 3 else 30
    var months: Array = [30, cheshvan, kislev, 29, 30]
    if is_leap_year(year):
        months.append_array([30, 29])
    else:
        months.append(29)
    months.append_array([30, 29, 30, 29, 30, 29])
    return months


# [hebrew_year, month_from_tishri, day_of_month] for a Gregorian date.
static func gregorian_to_hebrew(year: int, month: int, day: int) -> Array:
    var r := gregorian_to_rd(year, month, day)
    var hy := year + 3760
    while rosh_hashanah_rd(hy) > r:
        hy -= 1
    while rosh_hashanah_rd(hy + 1) <= r:
        hy += 1
    var rem := r - rosh_hashanah_rd(hy)
    var hm := 1
    for ml in month_lengths(hy):
        if rem < int(ml):
            break
        rem -= int(ml)
        hm += 1
    return [hy, hm, rem + 1]

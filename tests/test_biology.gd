# Headless regression test for the biology technology.
#
# Biology is a renaissance technology (prerequisites: pharmacopoeia and natural
# philosophy) that raises every agricultural trade at once: the profession-
# targeted modifier record names the eight trades, so one entry per profession
# reaches every field, fold and garden the trade works — the map improvements
# of the farmer, the herder, the stockman, the swineherd, the vinedresser, the
# planter and the beekeeper, and the gardener's physic garden in the city — with
# a +10% multiplier. The test checks the technology, its prerequisites, the
# profession-targeted modifier record and the resulting +10% multiplier on both
# sides: a map improvement and a city building.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const TECH_ID := "biology"
const TRADE_IMPROVEMENTS := {
    "farmer": "farm",
    "herder": "pasture",
    "stockman": "farmstead",
    "swineherd": "pigsty",
    "vinedresser": "vineyard",
    "planter": "plantation",
    "beekeeper": "beehive",
}
const GARDENER_BUILDING := "physic_garden"

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    _test_technology(gd)
    _test_modifier(gd)
    _test_multiplier(city)

    WATCHDOG.report_skipped()
    print("BIOLOGY TEST FAILED" if _failed else "BIOLOGY TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, TECH_ID)
    _check(not tech.is_empty(), "biology is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "renaissance", "biology belongs to the renaissance era")
    _check(float(tech.get("science_cost", 0)) > 0, "biology has a science cost")
    _check(_option_has(tech, ["pharmacopoeia", "natural_philosophy"]),
        "biology needs both pharmacopoeia and natural philosophy")
    _check(str(tech.get("icon", "")) != "", "biology names an icon")

func _test_modifier(gd: Node) -> void:
    var record: Dictionary = {}
    for entry in gd.modifiers.get("tech_modifiers", []):
        if str(entry.get("tech_id", "")) == TECH_ID:
            record = entry
            break
    _check(not record.is_empty(), "biology has a tech modifier")
    if record.is_empty():
        return
    var prof_mult: Dictionary = record.get("profession_production_multiplier", {})
    for trade in TRADE_IMPROVEMENTS:
        _check(absf(float(prof_mult.get(trade, 1.0)) - 1.1) < 0.0001,
            "biology raises the " + trade + " trade by 10%")
    _check(absf(float(prof_mult.get("gardener", 1.0)) - 1.1) < 0.0001,
        "biology raises the gardener trade by 10%")

func _test_multiplier(city: Node) -> void:
    var saved_techs: Array = city.unlocked_technologies.duplicate()
    city.unlocked_technologies = []
    for trade in TRADE_IMPROVEMENTS:
        var imp_id := str(TRADE_IMPROVEMENTS[trade])
        _check(absf(city.get_improvement_production_multiplier(imp_id, false) - 1.0) < 0.0001,
            "no biology bonus on " + imp_id + " before the research")
    _check(absf(city.get_building_production_multiplier(GARDENER_BUILDING, false) - 1.0) < 0.0001,
        "no biology bonus on the physic garden before the research")
    city.unlocked_technologies.append(TECH_ID)
    for trade in TRADE_IMPROVEMENTS:
        var imp_id := str(TRADE_IMPROVEMENTS[trade])
        _check(absf(city.get_improvement_production_multiplier(imp_id, false) - 1.1) < 0.0001,
            "biology raises " + imp_id + " production by 10% after the research")
    _check(absf(city.get_building_production_multiplier(GARDENER_BUILDING, false) - 1.1) < 0.0001,
        "biology raises the physic garden production by 10% after the research")
    city.unlocked_technologies = saved_techs

func _option_has(tech: Dictionary, ids: Array) -> bool:
    for option in tech.get("prerequisites", []):
        if not option is Array:
            continue
        var matches := true
        for id in ids:
            if not option.has(id):
                matches = false
        if matches:
            return true
    return false

func _record(records: Array, id: String) -> Dictionary:
    for record in records:
        if str(record.get("id", "")) == id:
            return record
    return {}

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

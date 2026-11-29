# Headless regression test for the water-powered sawmill technology.
#
# The medieval technology needs both wood processing and water power. Its frame
# saw is driven by the stream, and the bonus is expressed per profession: one
# entry for the lumberjack trade reaches its only producer, the woodcutter's
# camp, but only where fresh water runs. The test checks the technology, its two
# prerequisites, the water-gated record and the resulting +20% multiplier.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const IMPROVEMENT_ID := "lumberjack_hut"
const PROFESSION_ID := "lumberjack"
const TECH_ID := "water_sawmill"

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
    print("WATER SAWMILL TEST FAILED" if _failed else "WATER SAWMILL TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, TECH_ID)
    _check(not tech.is_empty(), "the water-powered sawmill is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "medieval", "the water-powered sawmill belongs to the medieval era")
    _check(float(tech.get("science_cost", 0)) > 0, "the water-powered sawmill has a science cost")
    _check(_option_has(tech, ["wood_processing", "water_power"]),
        "the water-powered sawmill needs both wood processing and water power")

func _test_modifier(gd: Node) -> void:
    var camp: Dictionary = gd.improvements.get(IMPROVEMENT_ID, {})
    _check(str(camp.get("profession", "")) == PROFESSION_ID,
        "the woodcutter's camp is worked by the lumberjack trade")
    var record: Dictionary = {}
    for entry in gd.modifiers.get("tech_modifiers", []):
        if str(entry.get("tech_id", "")) == TECH_ID:
            record = entry
            break
    _check(not record.is_empty(), "the water-powered sawmill has a tech modifier")
    if record.is_empty():
        return
    _check(bool(record.get("requires_water", false)),
        "the water-powered sawmill bonus requires fresh water")
    var prof_mult: Dictionary = record.get("profession_production_multiplier", {})
    _check(absf(float(prof_mult.get(PROFESSION_ID, 1.0)) - 1.2) < 0.0001,
        "the water-powered sawmill raises the lumberjack trade by 20%")

func _test_multiplier(city: Node) -> void:
    var saved_techs: Array = city.unlocked_technologies.duplicate()
    city.unlocked_technologies = []
    for has_water in [false, true]:
        _check(absf(city.get_improvement_production_multiplier(IMPROVEMENT_ID, has_water) - 1.0) < 0.0001,
            "the camp has no sawmill bonus before the research, water=%s" % has_water)
    city.unlocked_technologies.append(TECH_ID)
    _check(absf(city.get_improvement_production_multiplier(IMPROVEMENT_ID, false) - 1.0) < 0.0001,
        "the camp has no sawmill bonus without fresh water")
    _check(absf(city.get_improvement_production_multiplier(IMPROVEMENT_ID, true) - 1.2) < 0.0001,
        "the camp produces 20%% more with fresh water after the research")
    city.unlocked_technologies = saved_techs

func _record(records: Array, id: String) -> Dictionary:
    for record in records:
        if str(record.get("id", "")) == id:
            return record
    return {}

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

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

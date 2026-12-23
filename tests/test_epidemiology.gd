# Headless regression test for the epidemiology technology and its health effect.
#
# Epidemiology, grown from quarantine through microbiology and medicine, carries
# the science of the spread: it reads the road of the contagion through the crowd,
# and by order of the city its people keep their distance — the excess health drain
# of the city's crowding is cut by thirty percent through the tech modifier target
# "health_crowding", so a large city keeps the health dynamics of a smaller one.
# This test pins the technology that carries it: its gate, the shape of its record,
# and the effect on the crowding relief, the multiplier and the expense of the city.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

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
    _test_record(gd)
    _test_effect(city)

    WATCHDOG.report_skipped()
    print("EPIDEMIOLOGY TEST FAILED" if _failed else "EPIDEMIOLOGY TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, "epidemiology")
    _check(not tech.is_empty(), "epidemiology is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "renaissance", "epidemiology belongs to the renaissance era")
    _check(float(tech.get("science_cost", 0)) == 10.0, "epidemiology keeps its science cost")
    _check(_option_has(tech, ["quarantine", "microbiology", "medicine"]),
        "epidemiology grows from quarantine through microbiology and medicine")
    _check(str(tech.get("icon", "")) == "epidemiology.png", "epidemiology names its icon")
    _check(root.get_node("IconRegistry").get_texture("epidemiology.png") != null,
        "the epidemiology icon loads")
    _check("crowding" in str(tech.get("description", "")),
        "the description announces the crowding effect")

func _test_record(gd: Node) -> void:
    var record := _crowding_record(gd, "epidemiology")
    _check(not record.is_empty(), "epidemiology carries a health crowding record")
    if record.is_empty():
        return
    _check(str(record.get("icon", "")) == "health.png", "the record names the health icon")
    _check(str(record.get("name", "")) != "", "the record names its effect for the tech tree")
    var mods: Array = record.get("modifiers", [])
    _check(mods.size() == 1, "the record carries one modifier")
    if mods.size() != 1:
        return
    _check(str(mods[0].get("target", "")) == "health_crowding",
        "the modifier targets the health crowding")
    _check(str(mods[0].get("type", "")) == "percent", "the modifier is a percentage")
    _check(float(mods[0].get("value", 0)) == -30.0,
        "the modifier cuts the excess by thirty percent")

func _test_effect(city: Node) -> void:
    # A new city knows farming and herbalism — neither of them eases the crowding.
    city.total_population = 20
    _check(is_equal_approx(city.get_health_crowding_relief(), 1.0),
        "without epidemiology the full crowding excess applies")
    _check(is_equal_approx(city.get_health_crowding_multiplier(), pow(2.0, 0.35)),
        "without epidemiology the drain of twenty citizens carries the full excess")

    city.unlocked_technologies.append("epidemiology")
    _check(is_equal_approx(city.get_health_crowding_relief(), 0.7),
        "epidemiology cuts the crowding excess by thirty percent")
    _check(is_equal_approx(city.get_health_crowding_multiplier(),
        1.0 + (pow(2.0, 0.35) - 1.0) * 0.7),
        "the kept distance relieves the crowded drain")
    _check(is_equal_approx(city.get_health_population_expense(),
        20.0 * (1.0 + (pow(2.0, 0.35) - 1.0) * 0.7)),
        "the relief shows in the health the citizens write off")

    # The linear part of the drain is never touched, so a small city drains its
    # health exactly as before.
    city.total_population = 5
    _check(is_equal_approx(city.get_health_crowding_multiplier(), 1.0),
        "a small city stays linear with epidemiology as well")
    _check(is_equal_approx(city.get_health_population_expense(), 5.0),
        "the linear drain per citizen stays untouched")

    city.unlocked_technologies.erase("epidemiology")
    city.total_population = 20
    _check(is_equal_approx(city.get_health_crowding_relief(), 1.0),
        "without the technology the full excess returns")

func _crowding_record(gd: Node, tech_id: String) -> Dictionary:
    var records: Array = gd.modifiers.get("tech_modifiers", [])
    for record in records:
        if str(record.get("tech_id", "")) != tech_id:
            continue
        for mod in record.get("modifiers", []):
            if str(mod.get("target", "")) == "health_crowding":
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

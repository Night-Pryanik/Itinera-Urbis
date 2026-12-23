# Headless regression test for the epidemiology technology and its effect on the
# thresholds of the health tiers.
#
# Epidemiology, grown from quarantine through microbiology and medicine, deepens
# the thresholds of the urban sickness: poor health spans the deficit of −1..−7,
# the widespread illness −8..−14, and the epidemic begins only at −15 and below
# (the plain thresholds are −1, −5 and −10). The epidemic itself always remains
# reachable — the knowledge only lets the city stand closer to the line before it
# crosses it. This test pins the technology, the shape of its record, and the
# thresholds, the tiers, the penalties and the death rate of a real city.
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
    _check("threshold" in str(tech.get("description", "")),
        "the description announces the deepened thresholds")

func _test_record(gd: Node) -> void:
    var record := _threshold_record(gd, "epidemiology")
    _check(not record.is_empty(), "epidemiology carries a tier threshold record")
    if record.is_empty():
        return
    _check(str(record.get("icon", "")) == "health.png", "the record names the health icon")
    _check(str(record.get("name", "")) != "", "the record names its effect for the tech tree")
    var mods: Array = record.get("modifiers", [])
    _check(mods.size() == 2, "the record carries two modifiers")
    if mods.size() != 2:
        return
    var seen := {}
    for mod in mods:
        seen[str(mod.get("target", ""))] = float(mod.get("value", 0.0))
    _check(seen.has("health_tier2_threshold")
        and is_equal_approx(float(seen.get("health_tier2_threshold", 0.0)), -8.0),
        "the illness threshold deepens to −8")
    _check(seen.has("health_tier3_threshold")
        and is_equal_approx(float(seen.get("health_tier3_threshold", 0.0)), -15.0),
        "the epidemic threshold deepens to −15")

func _test_effect(city: Node) -> void:
    # Ten citizens balance the base care exactly, so health_worker_income is the dial
    # of the balance: the dynamics of the city is the worker income alone.
    city.total_population = 10
    city.health_worker_income = 0.0
    _check(is_equal_approx(city.get_health_balance(), 0.0), "the sample starts balanced")

    # The plain thresholds of a new city: −5 and −10.
    var plain: Vector2 = city.get_health_tier_thresholds()
    _check(is_equal_approx(plain.x, -5.0) and is_equal_approx(plain.y, -10.0),
        "without the technology the plain thresholds of −5 and −10 hold")
    city.health_worker_income = -6.0
    _check(city.health_tier() == 2, "a deficit of −6 is the widespread illness by default")
    city.health_worker_income = -12.0
    _check(city.health_tier() == 3, "a deficit of −12 is the epidemic by default")

    city.unlocked_technologies.append("epidemiology")
    var deepened: Vector2 = city.get_health_tier_thresholds()
    _check(is_equal_approx(deepened.x, -8.0) and is_equal_approx(deepened.y, -15.0),
        "epidemiology deepens the thresholds to −8 and −15")

    city.health_worker_income = -6.0
    _check(city.health_tier() == 1, "with epidemiology a deficit of −6 is only poor health")
    city.health_worker_income = -8.0
    _check(city.health_tier() == 2, "the widespread illness begins at −8, not before")
    city.health_worker_income = -12.0
    _check(city.health_tier() == 2,
        "with epidemiology a deficit of −12 is the widespread illness, not the epidemic")
    _check(is_equal_approx(city.get_health_production_multiplier(), 0.75),
        "the penalties of the tier follow the deepened thresholds")
    city.health_worker_income = -14.0
    _check(city.health_tier() == 2, "the epidemic does not begin before −15")
    city.health_worker_income = -15.0
    _check(city.health_tier() == 3,
        "the epidemic begins at −15 — it always remains reachable")
    city.health_worker_income = -16.0
    _check(city.health_tier() == 3, "the epidemic holds below −15 as well")

    # The boundary of the poor health stays where it was.
    city.health_worker_income = -1.0
    _check(city.health_tier() == 1, "poor health still begins at −1")
    city.health_worker_income = 0.0
    _check(city.health_tier() == 0, "a balanced city carries no tier")

    # The death rate begins slowly at the deepened edge, as it did at the plain one.
    city.health_worker_income = -15.0
    _check(is_equal_approx(city.health_death_rate(), 0.2),
        "the epidemic at its deepened edge kills at the base rate")
    city.health_worker_income = -16.0
    _check(is_equal_approx(city.health_death_rate(), 0.3),
        "each point below the deepened edge raises the death rate")

    city.unlocked_technologies.erase("epidemiology")
    city.health_worker_income = -6.0
    _check(city.health_tier() == 2, "without the technology the plain thresholds return")
    city.health_worker_income = 0.0

func _threshold_record(gd: Node, tech_id: String) -> Dictionary:
    var records: Array = gd.modifiers.get("tech_modifiers", [])
    for record in records:
        if str(record.get("tech_id", "")) != tech_id:
            continue
        for mod in record.get("modifiers", []):
            if str(mod.get("target", "")) == "health_tier2_threshold":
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

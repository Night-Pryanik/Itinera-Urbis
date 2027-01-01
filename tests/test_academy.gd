# Headless regression test for the Academy and its fixed-science bonus.
#   godot --headless --path . --script res://tests/test_academy.gd
#
# The Academy is a unique, upkeep-free learning centre with the same construction
# profile as a university and three production/recipe slots, but only one resident.
# Once it is built, each library, scriptorium and university receives
# max(50% of its fixed additional_yield.science, 1) before the other science multipliers.
# The Academy
# itself does not receive this bonus.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false
var _city = null
var _gdata = null
var _main_map = null

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    await process_frame
    get_root().get_node("SaveManager").new_game()
    _city = get_root().get_node("CityData")
    _gdata = get_root().get_node("GameData")

    _test_data()
    _test_unique_limit()

    _main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(_main_map)
    await process_frame
    await process_frame
    _test_science_bonus()

    _main_map.queue_free()
    WATCHDOG.report_skipped()
    print("ACADEMY TEST FAILED" if _failed else "ACADEMY TEST OK")
    quit(1 if _failed else 0)

func _test_data() -> void:
    var academy: Dictionary = _gdata.get_building_data("academy")
    _check(not academy.is_empty(), "the Academy building must exist")
    if academy.is_empty():
        return
    _check(str(academy.get("name", "")) == "Academy", "the Academy keeps its name")
    _check(float(academy.get("work_cost", 0)) == 80.0,
            "the Academy keeps the university construction work")
    _check(float(academy.get("maintenance_cost", -1)) == 0.0,
            "the Academy has zero upkeep")
    _check(str(academy.get("profession", "")) == "scientist",
            "the Academy employs the ordinary scholar")
    _check(float(academy.get("production_slots", 0)) == 3.0,
            "the Academy has three production slots")
    _check(str(academy.get("unlock_tech", "")) == "education",
            "the Academy opens with Education")
    _check(academy.get("default_recipes", []) == ["science"],
            "the Academy starts with the science recipe")
    _check(float(academy.get("additional_yield", {}).get("science", 0)) == 5.0,
            "the Academy has its own fixed science yield")
    _check(bool(academy.get("unique", false)), "the Academy is unique")
    _check(_city._auto_assign_slots("academy") == ["science", "empty", "empty"],
            "three slots do not create three scholars or three science yields")

    var university: Dictionary = _gdata.get_building_data("university")
    _check(float(university.get("maintenance_cost", 0)) != float(academy.get("maintenance_cost", 0)),
            "the Academy does not copy the university's upkeep")
    var science: Dictionary = _gdata.get_craft("science")
    var places: Array = science.get("produced_in", [])
    for building_id in ["library", "scriptorium", "university", "academy"]:
        _check(building_id in places,
                "the science recipe must be available in %s" % building_id)
        _check(_city.can_craft_in("science", building_id),
                "the science slot must pass the building recipe check for %s" % building_id)

func _test_unique_limit() -> void:
    _city.ignore_build_requirements = false
    _city.city_built_buildings.clear()
    _city.building_construction.clear()
    _check(_city.is_unique_building("academy"), "the unique flag must reach CityData")
    _check(bool(_city.check_building_additional_req("academy").get("ok", false)),
            "the first Academy must be allowed")

    _city.city_built_buildings.append({"id": "academy", "slots": []})
    var refused: Dictionary = _city.check_building_additional_req("academy")
    _check(not bool(refused.get("ok", true)), "a second built Academy must be refused")
    _check(str(refused.get("reason", "")).contains(
            tr("At most one building of this type per city")),
            "the uniqueness refusal must be shown to the player")

    _city.city_built_buildings.clear()
    _city.building_construction["test_academy"] = {
        "building_id": "academy", "build_key": "test_academy", "slots": []}
    _check(_city.get_building_count("academy") == 1,
            "an Academy under construction must occupy the unique place")
    _check(not bool(_city.check_building_additional_req("academy").get("ok", true)),
            "a second Academy cannot start while the first is under construction")
    _city.building_construction.clear()

    # The same rule applies to an action waiting for the active pause to resume.
    var stub_map := Node.new()
    stub_map.name = "MainMap"
    get_root().add_child(stub_map)
    var ap = load("res://scripts/active_pause.gd").new()
    ap.name = "ActivePause"
    stub_map.add_child(ap)
    ap.set("_active", true)
    _check(ap.intercept({"key": "building:academy", "subject": "academy", "label": "Academy"}),
            "the test Academy must enter the active-pause queue")
    _check(_city.get_building_count("academy") == 1,
            "a queued Academy must occupy the unique place")
    _check(not bool(_city.check_building_additional_req("academy").get("ok", true)),
            "a second Academy cannot be queued behind the first")
    ap.cancel_by_key("building:academy")
    _check(_city.get_building_count("academy") == 0,
            "cancelling the queued Academy must free the unique place")
    stub_map.free()
    _city.set("_active_pause_ref", null)

func _test_science_bonus() -> void:
    var tm = _main_map.get_node("TownsfolkManager")
    _city.food_consumption_enabled = false
    _city.food_per_citizen = 0
    _city.city_food_pool.clear()
    _city.total_population = 4
    _city.idle_population = 4
    _city.city_built_buildings = [
        {"id": "library", "slots": ["science"], "quality_priority": "best"},
        {"id": "scriptorium", "slots": ["science"], "quality_priority": "best"},
        {"id": "university", "slots": ["science"], "quality_priority": "best"},
    ]
    _city.city_storage.clear()
    _city.city_quality_detail.clear()
    _city.unlocked_technologies = ["writing"]
    _city.chosen_specialization_ids.clear()
    _city.specialization_claimed = 0
    _city.specialization_challenge_picks = 0
    tm.assigned_buildings.clear()
    for i in range(3):
        _check(tm.assign_townsfolk(i), "each learning building needs its ordinary scholar")

    # Without an Academy the fixed bases are unchanged.
    _city.do_tick()
    _check(is_equal_approx(_city.science_buildings_rate_per_sec, 9.0),
            "library + scriptorium + university must give 1 + 3 + 5 without Academy")
    for building_id in ["library", "scriptorium", "university"]:
        _check(is_zero_approx(float(_science_entry(building_id).get("academy_bonus", -1))),
                "%s must have no Academy bonus before Academy is built" % building_id)
    _check(is_zero_approx(_city.get_academy_science_bonus("library", 1.0)),
            "the helper must not activate before the Academy is built")

    # Add one Academy and one scholar. The other three buildings keep one scholar each;
    # the Academy's two remaining recipe slots stay empty. Three recipe slots do not
    # mean three residents: the building still has exactly one ordinary scholar.
    _city.city_built_buildings.append({
        "id": "academy", "slots": ["science", "empty", "empty"], "quality_priority": "best"})
    _city.idle_population = 1
    _check(tm.assign_townsfolk(3), "the Academy must accept one ordinary scholar")
    _check(not tm.assign_townsfolk(3),
            "the other recipe slots must not admit additional residents")
    _check(tm.get_assigned_count() == 4 and tm.get_population_assigned_count() == 4,
            "the Academy staffing count is one resident, not three recipe slots")
    _check(not tm.is_legendary(3), "an ordinary Academy resident is not legendary before the claim")
    _city.do_tick()

    var expected := {
        "library": [1.0, 1.0],
        "scriptorium": [3.0, 1.5],
        "university": [5.0, 2.5],
        "academy": [5.0, 0.0],
    }
    for building_id in expected:
        var entry: Dictionary = _science_entry(building_id)
        _check(not entry.is_empty(), "the science breakdown must contain %s" % building_id)
        if entry.is_empty():
            continue
        _check(is_equal_approx(float(entry.get("fixed", 0)), float(expected[building_id][0])),
                "%s must keep its original additional_yield.science base" % building_id)
        _check(is_equal_approx(float(entry.get("academy_bonus", -1)),
                float(expected[building_id][1])),
                "%s must receive the approved fixed-science bonus" % building_id)
    _check(is_equal_approx(_city.science_buildings_rate_per_sec, 19.0),
            "the resulting fixed bases must total 2 + 4.5 + 7.5 + 5 = 19")
    _check(is_equal_approx(_city.get_academy_science_bonus("academy", 5.0), 0.0),
            "the Academy itself must be excluded from its bonus")
    _check(is_zero_approx(_city.get_academy_science_bonus("hand_mill", 4.0)),
            "unrelated buildings must not receive the Academy bonus")
    _check(is_zero_approx(_city.get_academy_science_bonus("library", 0.0)),
            "a building without a fixed science base must not receive free science")

func _science_entry(building_id: String) -> Dictionary:
    var source: String = _gdata.building_source_id(building_id)
    for entry in _city.science_breakdown.get("buildings", []):
        if str(entry.get("name", "")) == source:
            return entry
    return {}

func _check(condition: bool, message: String) -> void:
    if condition:
        return
    _failed = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: ", message)

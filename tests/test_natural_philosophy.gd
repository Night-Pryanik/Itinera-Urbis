# Headless test of the Natural Philosophy branch:
#   godot --headless --path . --script res://tests/test_natural_philosophy.gd
#
# The natural philosophy stands on the pharmacopoeia alone: the study of nature grows
# from the written knowledge of its remedies. The +15% scholar output once carried
# by Astronomy was moved to Natural Philosophy: the habit of seeking the reason of
# things, not the reading of the sky, is what speeds the scholars. The test checks:
#   0. The contract of the technology itself: era, science cost, prerequisite,
#      icon (kept from the original stub test).
#   1. The data: Natural Philosophy, its era, its prerequisite, its effect row
#      and its modifier bound to scholar production.
#   2. The multiplier is 1.0 before the research and 1.15 after it.
#   3. The science rate of a staffed library grows by 15%, while the base income
#      of science stays untouched: the bonus belongs to the scholars.
#   4. The breakdown keeps the technology bonus separate from the consumption
#      bonus, so the tooltip does not name the writing set as its source.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")

    var philosophy: Dictionary = {}
    for t in gdata.technologies:
        if str(t.get("id", "")) == "natural_philosophy":
            philosophy = t
    check(not philosophy.is_empty(), "the technology \"natural_philosophy\" must exist", state)
    check(str(philosophy.get("era", "")) == "antiquity",
            "Natural Philosophy must belong to the Antiquity era", state)
    var prereqs: Array = philosophy.get("prerequisites", [])
    check(prereqs.size() == 1 and prereqs[0] == ["pharmacopoeia"],
            "Natural Philosophy must grow from the pharmacopoeia", state)
    check(float(philosophy.get("science_cost", -1)) == 40.0,
            "Natural Philosophy must cost 40 science", state)
    check(root.get_node("IconRegistry").get_texture("natural_philosophy.png") != null,
            "the natural philosophy icon must load", state)
    var effects: Array = philosophy.get("unlock_effects", [])
    check(effects.size() == 1 and str(effects[0].get("icon", "")) == "science.png" \
            and str(effects[0].get("name", "")) == "Natural Philosophy: +15% scholar output",
            "Natural Philosophy must announce its scholar effect", state)

    var modifier_value := 0.0
    for mod in gdata.modifiers.get("tech_modifiers", []):
        if str(mod.get("tech_id", "")) != "natural_philosophy":
            continue
        for entry in mod.get("modifiers", []):
            if str(entry.get("target", "")) == "scholar_production":
                modifier_value = float(entry.get("value", 0))
    check(is_equal_approx(modifier_value, 15.0),
            "Natural Philosophy must add 15%% to scholar production, got %f" % modifier_value, state)

    check(is_equal_approx(city.get_scholar_production_mult(), 1.0),
            "before the research the scholar multiplier must be 1.0", state)
    city.unlocked_technologies.append("natural_philosophy")
    check(is_equal_approx(city.get_scholar_production_mult(), 1.15),
            "after the research the scholar multiplier must be 1.15", state)

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")
    city.food_consumption_enabled = false
    # The debug toggle must spare the citizens even at an empty storage. new_game()
    # seeds 10 beef, which would keep the famine from firing without this reset.
    city.city_storage["beef"] = 0
    city.total_population = 20
    # The health dynamics is kept neutral for these samples: the consumption of the
    # health is turned off (a field set here would be overwritten by the publish of
    # the next tick, and the sickness tiers would cut the output and start the epidemic).
    root.get_node("GameData").game_balance["health_per_citizen"] = 0.0
    city.idle_population = 4
    city.city_storage["writing_set"] = 1000
    city.city_built_buildings = [
        {"id": "library", "slots": ["science"], "quality_priority": "best"}
    ]
    tm.assigned_buildings.clear()
    check(tm.assign_townsfolk(0), "a townsfolk must be assignable to the library", state)

    city.unlocked_technologies.erase("natural_philosophy")
    city.do_tick()
    var plain_rate: float = city.science_buildings_rate_per_sec
    check(plain_rate > 0.0, "a staffed library must produce science", state)
    var plain_total: float = city.get_science_rate_per_sec()

    city.unlocked_technologies.append("natural_philosophy")
    city.do_tick()
    var boosted_rate: float = city.science_buildings_rate_per_sec
    check(city.total_population == 20,
            "with food consumption disabled an empty storage must not starve the citizens", state)
    check(is_equal_approx(boosted_rate, plain_rate * 1.15),
            "Natural Philosophy must raise the scholars' output by 15%% (%.3f -> %.3f)" \
                    % [plain_rate, boosted_rate], state)
    # The base income of science (1.0/sec) must NOT be multiplied: only the
    # rate of the working buildings changes.
    check(is_equal_approx(city.get_science_rate_per_sec() - plain_total,
            (boosted_rate - plain_rate)),
            "the base science must stay untouched by Natural Philosophy", state)

    var breakdown: Dictionary = city.get_science_breakdown()
    var buildings: Array = breakdown.get("buildings", [])
    check(buildings.size() == 1, "the breakdown must hold the one library", state)
    if not buildings.is_empty():
        var entry: Dictionary = buildings[0]
        check(is_equal_approx(float(entry.get("bonus", 1.0)), 1.25),
                "the consumption bonus must stay separate (got %f)" \
                        % float(entry.get("bonus", 1.0)), state)
        check(is_equal_approx(float(entry.get("tech_bonus", 1.0)), 1.15),
                "the technology bonus must be reported separately (got %f)" \
                        % float(entry.get("tech_bonus", 1.0)), state)

    main_map.free()
    if state["failed"]:
        print("NATURAL PHILOSOPHY TEST FAILED")
        quit(1)
    else:
        print("NATURAL PHILOSOPHY TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

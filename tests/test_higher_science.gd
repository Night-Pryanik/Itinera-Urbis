# Headless regression test for the Higher Science specialization — the third
# step of the science branch.
#
# Higher Science stands on Advanced Science and waits for both Chemistry and a
# completed Academy. Its bonus adds another +0.10 to research speed, so the
# complete three-step line gives a multiplier of 1.3.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(main_map)
    await process_frame
    await process_frame
    var city = root.get_node("CityData")
    city.total_population = 0
    city.specialization_claimed = 0
    city.specialization_challenge_picks = 0
    city.chosen_specialization_ids.clear()
    city.city_storage.clear()

    _test_data(city)
    _test_availability(city)
    _test_claim_and_bonus(city)

    main_map.queue_free()
    WATCHDOG.report_skipped()
    print("HIGHER SCIENCE TEST FAILED" if _failed else "HIGHER SCIENCE TEST OK")
    quit(1 if _failed else 0)

func _test_data(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("higher_science")
    _check(not spec.is_empty(), "higher science is a specialization")
    if spec.is_empty():
        return
    _check(str(spec.get("name", "")) == "Higher Science", "the third step keeps its name")
    _check(str(spec.get("icon", "")) == "open_book.png", "the third step names its icon")
    _check(root.get_node("IconRegistry").get_texture("open_book.png") != null,
        "the higher science icon loads")
    var prereqs: Array = spec.get("prerequisites", [])
    _check(prereqs == [["advanced_science"]],
        "the third step still has Advanced Science as its only specialization predecessor")
    var unlock = spec.get("unlock", [])
    _check(unlock is Array and unlock.size() == 2,
        "the third step has both its technology and Academy gates")
    var has_chemistry := false
    var has_academy := false
    for condition in unlock:
        if condition.get("type", "") == "technology" and condition.get("id", "") == "chemistry":
            has_chemistry = true
        if condition.get("type", "") == "building" and condition.get("id", "") == "academy":
            has_academy = true
    _check(has_chemistry, "the third step requires Chemistry")
    _check(has_academy, "the Academy must be built before the third step can be claimed")
    var bonuses: Array = spec.get("bonuses", [])
    _check(bonuses.size() == 1 and str(bonuses[0].get("type", "")) == "research_speed" \
            and is_equal_approx(float(bonuses[0].get("value", 0)), 0.10),
        "the third step adds another tenth to research speed")

func _test_availability(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("higher_science")
    if spec.is_empty():
        return
    var old_buildings: Array = city.city_built_buildings.duplicate(true)
    city.city_built_buildings.clear()
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.erase("chemistry")
    _check(not city.is_specialization_available(spec),
        "without the second step, Chemistry and Academy the third step is unavailable")
    city.chosen_specialization_ids.append("advanced_science")
    _check(not city.is_specialization_available(spec),
        "without Chemistry and Academy the third step stays unavailable")
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.append("chemistry")
    _check(not city.is_specialization_available(spec),
        "without Advanced Science the third step stays unavailable")
    city.chosen_specialization_ids.append("advanced_science")
    _check(not city.is_specialization_available(spec),
        "Chemistry without a completed Academy does not open the third step")
    city.city_built_buildings.append({"id": "academy", "slots": ["science", "empty", "empty"]})
    _check(city.is_specialization_available(spec),
        "with Advanced Science, Chemistry and a completed Academy the third step is available")
    _check(city.get_specialization_unlock_text(spec) == "Chemistry and Academy",
        "the unlock wording names both requirements rather than raw type and id")
    city.city_built_buildings = old_buildings

func _test_claim_and_bonus(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("higher_science")
    if spec.is_empty():
        return
    city.city_built_buildings = [
        {"id": "academy", "slots": ["science", "empty", "empty"], "quality_priority": "best"}
    ]
    var tm = root.get_node("MainMap").get_node("TownsfolkManager")
    tm.assigned_buildings.clear()
    city.total_population = 1
    city.idle_population = 1
    _check(tm.assign_townsfolk(0), "an ordinary Academy scholar must be present before the claim")
    city.chosen_specialization_ids.clear()
    city.chosen_specialization_ids.append("science")
    city.chosen_specialization_ids.append("advanced_science")
    if "chemistry" not in city.unlocked_technologies:
        city.unlocked_technologies.append("chemistry")
    city.specialization_claimed = 0
    city.specialization_challenge_picks = 0
    _check(not city.choose_specialization("higher_science"),
            "an unearned pick must not claim the third step")
    _check(not tm.is_legendary(0),
            "a refused claim must not assign the legendary scholar")
    city.grant_specialization_pick()
    _check(not tm.is_legendary(0), "offering a pick must not create a legendary scholar")
    _check(city.choose_specialization("higher_science"),
        "the earned pick may be spent on the third step")
    _check(city.is_specialization_chosen("higher_science"),
        "the third step is taken once and for all")
    _check(tm.is_legendary(0) and tm.get_legendary_person_id(0) == "legendary_scholar",
        "a successful claim replaces the ordinary Academy scholar with the legendary scholar")
    _check(city.idle_population == 1 and tm.get_population_assigned_count() == 0,
        "the displaced ordinary scholar becomes free and the legendary scholar is not population")
    _check(is_equal_approx(city.get_specialization_multiplier("research_speed"), 1.3),
        "all three steps give a multiplier of 1.3 (got %f)" \
                % city.get_specialization_multiplier("research_speed"))

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

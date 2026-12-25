# Headless regression test for the Higher Science specialization — the third
# step of the science branch.
#
# Higher Science stands on Advanced Science and currently waits for Chemistry,
# a Renaissance technology used as a temporary gate until Early Modern
# technologies are available. Its bonus adds another +0.10 to research speed,
# so the complete three-step line gives a multiplier of 1.3.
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
        "the third step stands on the second step alone")
    var unlock = spec.get("unlock", {})
    _check(unlock is Dictionary and str(unlock.get("type", "")) == "technology" \
            and str(unlock.get("id", "")) == "chemistry",
        "the temporary gate is the Renaissance Chemistry technology")
    var bonuses: Array = spec.get("bonuses", [])
    _check(bonuses.size() == 1 and str(bonuses[0].get("type", "")) == "research_speed" \
            and is_equal_approx(float(bonuses[0].get("value", 0)), 0.10),
        "the third step adds another tenth to research speed")
    var source_text := FileAccess.get_file_as_string("res://data/specializations.json")
    _check(source_text.contains("TEMPORARY") and source_text.contains("Early Modern"),
        "the temporary Renaissance gate is documented in the data")

func _test_availability(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("higher_science")
    if spec.is_empty():
        return
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.erase("chemistry")
    _check(not city.is_specialization_available(spec),
        "without the second step and Chemistry the third step is unavailable")
    city.chosen_specialization_ids.append("advanced_science")
    _check(not city.is_specialization_available(spec),
        "without Chemistry the third step stays unavailable")
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.append("chemistry")
    _check(not city.is_specialization_available(spec),
        "without Advanced Science the third step stays unavailable")
    city.chosen_specialization_ids.append("advanced_science")
    _check(city.is_specialization_available(spec),
        "with Advanced Science chosen and Chemistry known the third step is available")
    _check(city.get_specialization_unlock_text(spec) == "Chemistry",
        "the unlock wording names Chemistry rather than a raw type and id")

func _test_claim_and_bonus(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("higher_science")
    if spec.is_empty():
        return
    city.chosen_specialization_ids.clear()
    city.chosen_specialization_ids.append("science")
    city.chosen_specialization_ids.append("advanced_science")
    if "chemistry" not in city.unlocked_technologies:
        city.unlocked_technologies.append("chemistry")
    city.specialization_claimed = 0
    city.specialization_challenge_picks = 0
    city.grant_specialization_pick()
    _check(city.choose_specialization("higher_science"),
        "the earned pick may be spent on the third step")
    _check(city.is_specialization_chosen("higher_science"),
        "the third step is taken once and for all")
    _check(is_equal_approx(city.get_specialization_multiplier("research_speed"), 1.3),
        "all three steps give a multiplier of 1.3 (got %f)" \
                % city.get_specialization_multiplier("research_speed"))

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

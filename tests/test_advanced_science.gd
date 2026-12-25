# Headless regression test for the Advanced Science specialization — the second
# step of the science branch.
#
# A branch is available only when its predecessors are chosen and its "unlock"
# conditions hold (CityData.is_specialization_available). Advanced Science stands
# on the base Science specialization and waits for the medieval Higher Education:
# the university is its seedbed. Its bonus deepens the research speed of the line:
# +0.10 on top of the +0.10 of the base Science.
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
    var gd = root.get_node("GameData")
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
    print("ADVANCED SCIENCE TEST FAILED" if _failed else "ADVANCED SCIENCE TEST OK")
    quit(1 if _failed else 0)

func _test_data(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("advanced_science")
    _check(not spec.is_empty(), "advanced science is a specialization")
    if spec.is_empty():
        return
    _check(str(spec.get("name", "")) == "Advanced Science", "the branch keeps its name")
    _check(str(spec.get("icon", "")) == "education.png", "the branch names its icon")
    _check(root.get_node("IconRegistry").get_texture("education.png") != null,
        "the advanced science icon loads")
    var prereqs: Array = spec.get("prerequisites", [])
    _check(prereqs == [["science"]], "the branch stands on the base science alone")
    var unlock = spec.get("unlock", {})
    _check(unlock is Dictionary and str(unlock.get("type", "")) == "technology" \
            and str(unlock.get("id", "")) == "education",
        "the branch waits for the higher education technology")
    var bonuses: Array = spec.get("bonuses", [])
    _check(bonuses.size() == 1 and str(bonuses[0].get("type", "")) == "research_speed" \
            and is_equal_approx(float(bonuses[0].get("value", 0)), 0.10),
        "the branch adds a tenth to the research speed")

func _test_availability(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("advanced_science")
    if spec.is_empty():
        return
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.erase("education")
    _check(not city.is_specialization_available(spec),
        "without the base science and the higher education the branch is unavailable")
    city.chosen_specialization_ids.append("science")
    _check(not city.is_specialization_available(spec),
        "without the higher education the branch stays unavailable")
    city.chosen_specialization_ids.clear()
    city.unlocked_technologies.append("education")
    _check(not city.is_specialization_available(spec),
        "without the base science the branch stays unavailable")
    city.chosen_specialization_ids.append("science")
    _check(city.is_specialization_available(spec),
        "with the base science chosen and the higher education known the branch is available")
    # The wording of the unlock condition names the technology, not the raw type and id.
    _check(city.get_specialization_unlock_text(spec) == "Higher Education",
        "the branch says it waits for the Higher Education by name")

func _test_claim_and_bonus(city: Node) -> void:
    var spec: Dictionary = city.get_specialization("advanced_science")
    if spec.is_empty():
        return
    city.chosen_specialization_ids.clear()
    city.chosen_specialization_ids.append("science")
    if "education" not in city.unlocked_technologies:
        city.unlocked_technologies.append("education")
    city.specialization_claimed = 0
    city.specialization_challenge_picks = 0
    city.grant_specialization_pick()
    _check(city.choose_specialization("advanced_science"),
        "the earned pick may be spent on the advanced science")
    _check(city.is_specialization_chosen("advanced_science"),
        "the branch is taken once and for all")
    _check(is_equal_approx(city.get_specialization_multiplier("research_speed"), 1.2),
        "the two steps of the line give a fifth together (got %f)" \
                % city.get_specialization_multiplier("research_speed"))

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

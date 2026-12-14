# Headless test of the requirements of the era transition:
#   godot --headless --path . --script res://tests/test_era_requirements.gd
#
# The transition into an era is opened by what the city has PRODUCED IN THE CURRENT ERA
# (data/eras.json, advance_requirements), and not by what it holds: a granary eaten or sold to a
# town must not undo the progress. The count belongs to the era, so the transition starts a new
# one — for the first era "the era" is the whole game. Checks:
#
#   1. The data: the Antiquity era asks for 10000 units of the food category.
#   2. The counter: production accumulates, a write-off from the storage does not lower it, and
#      goods that merely land in the storage (a purchase) do not raise it.
#   3. The progress of a requirement: a category sums every good of the category and ignores the
#      others; a single good counts only itself.
#   4. is_era_advance_ready: false for an era without requirements, false while a requirement is
#      unmet, true once every requirement of the list is met.
#   5. The interface: the heading of the era that is being entered carries the counter, and the
#      counter is rewritten when the production moves it.
#   6. The world: the offer of the transition appears once the requirement is met, a refusal
#      leaves the button in the HUD, and the confirmation advances the era and starts a new count.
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

    # The map owns the new game: it runs CityData.setup() itself (main_map._initialize_map), so
    # the counter is fed only after the world exists.
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame

    # --- 1. The data of the era ---
    var antiquity_index := -1
    for i in range(gdata.eras.size()):
        if str(gdata.eras[i].get("id", "")) == "antiquity":
            antiquity_index = i
    check(antiquity_index > 0, "the Antiquity era must follow another one", state)
    var requirements: Array = city.get_era_requirements(antiquity_index)
    check(requirements.size() == 1, "the Antiquity era must have one requirement", state)
    var requirement: Dictionary = requirements[0] if requirements.size() > 0 else {}
    check(str(requirement.get("category", "")) == "food",
            "the requirement must count the food category", state)
    check(city.get_era_requirement_amount(requirement) == 10000,
            "the requirement must ask for 10000 units", state)
    check(city.get_era_requirements(0).is_empty(),
            "the first era must have no requirement to enter it", state)
    check(not city.is_era_advance_ready(0),
            "an era without requirements is never offered for the transition", state)

    # --- 2. The counter of the era ---
    check(city.get_era_produced("wheat") == 0, "a new city has produced nothing", state)
    city.record_era_production("wheat", 400)
    check(city.get_era_produced("wheat") == 400, "production must accumulate", state)
    city.add_to_storage("wheat", 400)
    city.remove_from_storage("wheat", 400)
    check(city.get_era_produced("wheat") == 400,
            "eating or selling the goods must not lower the counter", state)
    # An arrival that is not a production of the city: the counter ignores it.
    city.add_to_storage("barley", 250)
    check(city.get_era_produced("barley") == 0,
            "a purchase that only lands in the storage is not a production", state)
    city.record_era_production("wheat", 0)
    check(city.get_era_produced("wheat") == 400, "a zero production changes nothing", state)

    # --- 3. The progress of a requirement ---
    check(city.get_era_produced_of_category("food") == 400,
            "the category sums the produced food and nothing else", state)
    var single := {"product": "wheat", "amount": 500}
    check(city.get_era_requirement_progress(single) == 400,
            "a requirement on one good counts only that good", state)
    check(not city.is_era_requirement_met(single), "400 of 500 is not met", state)
    check(not city.is_era_advance_ready(antiquity_index),
            "the era is not ready while its requirement is unmet", state)
    city.record_era_production("barley", 100)
    check(city.get_era_requirement_progress(requirement) == 500,
            "every good of the category counts towards the category requirement", state)

    # --- 4. The world before the requirement is met ---
    check(main_map.era_advance_button != null, "the button of the transition must exist", state)
    check(not main_map.era_dialog.visible, "no offer before the requirement is met", state)
    check(not main_map.era_advance_button.visible,
            "the button stays hidden before the requirement is met", state)

    # --- 5. The interface: the counter in the heading of the era ---
    main_map.open_city()
    main_map.city_ui.show_technologies_tab()
    await process_frame
    await process_frame
    var tree = main_map.city_ui.tech_tree
    check(tree._era_requirement_labels.size() == 1,
            "the tree must show the counter of the one era with a requirement", state)
    var heading: RichTextLabel = null
    if tree._era_requirement_labels.size() > 0:
        heading = tree._era_requirement_labels[0]["label"]
    if heading != null:
        check(heading.text.contains("(500/10000)"),
                "the heading must show the produced units against the required ones, got \"%s\""
                        % heading.text.replace("\n", " | "), state)
        check(heading.text.contains(city.get_era_requirement_name(requirement)),
                "the heading must name the counted category", state)
        check(not heading.text.contains("✔"),
                "an unmet requirement carries no check mark", state)
    city.record_era_production("wheat", 9500)
    tree.update_progress()
    if heading != null:
        check(heading.text.contains("(10000/10000)"),
                "the counter must follow the production, got \"%s\""
                        % heading.text.replace("\n", " | "), state)
        check(heading.text.contains("✔"), "a met requirement must carry the check mark", state)
    check(city.is_era_advance_ready(antiquity_index),
            "the era is ready once the requirement is met", state)
    main_map.city_ui.hide()
    await process_frame

    # --- 6. The offer of the transition ---
    main_map._simulation_tick(city.SIMULATION_TICK)
    check(main_map.era_dialog.visible,
            "the offer appears on the tick that meets the requirement", state)
    check(paused, "the offer stops the simulation", state)

    main_map._on_era_dialog_declined()
    check(not main_map.era_dialog.visible, "declining closes the offer", state)
    check(not paused, "declining resumes the world", state)
    check(main_map.era_advance_button.visible,
            "a refusal leaves the button of the transition in the HUD", state)

    main_map._show_era_advance_offer()
    main_map._on_era_dialog_confirmed()
    check(not main_map.era_dialog.visible, "the transition closes the offer", state)
    check(main_map.current_era == 1, "the confirmation advances the era", state)
    check(city.current_era_index == 1, "the era of the city follows the map", state)
    check(not main_map.era_advance_button.visible,
            "the button disappears after the transition", state)
    # The transition judges the tasks of the era, and the reward of a finished one is a window
    # over the stopped world of its own (see challenge_manager.gd).
    if main_map.challenge_news_dialog != null and main_map.challenge_news_dialog.visible:
        main_map.challenge_news_dialog.hide()
        main_map.apply_pause_state()
    check(not paused, "the world runs after the transition", state)

    # --- 7. The new era starts a new count ---
    check(city.get_era_produced("wheat") == 0,
            "the transition must clear the production of the previous era", state)
    check(not city.is_era_advance_ready(antiquity_index),
            "an era already entered is no longer offered", state)

    _finish(main_map, state)

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("ERA REQUIREMENTS TEST FAILED")
        quit(1)
    else:
        print("ERA REQUIREMENTS TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

# Headless test of the requirements of the era transition:
#   godot --headless --path . --script res://tests/test_era_requirements.gd
#
# The transition into an era is opened by what the city has PRODUCED AND EARNED IN THE CURRENT ERA
# (data/eras.json, advance_requirements), and not by what it holds: a granary eaten or sold to a
# town, or a treasury spent on a building, must not undo the progress. The count belongs to the
# era, so the transition starts a new one — for the first era "the era" is the whole game. Checks:
#
#   1. The data: the Antiquity era asks for 10000 units of the food category, the Medieval era for
#      10000 coins earned.
#   2. The counter of the goods: production accumulates, a write-off from the storage does not
#      lower it, and goods that merely land in the storage (a purchase) do not raise it.
#   3. The counter of the money: every income of the treasury counts, spending does not lower it,
#      and a refund of the player's own coins is not an income.
#   4. The progress of a requirement: a category sums every good of the category and ignores the
#      others; a single good counts only itself; a requirement on money counts the income.
#   5. is_era_advance_ready: false for an era without requirements, false while a requirement is
#      unmet, true once every requirement of the list is met.
#   6. The interface: the heading of the era that is being entered carries the counter, and the
#      counter is rewritten when the production moves it.
#   7. The world: the offer of the transition appears once the requirement is met, a refusal
#      leaves the button in the HUD, and the confirmation advances the era and starts a new count.
#   8. The new era counts its own income only: the coins of the previous era do not carry over.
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
    var medieval_index := -1
    var renaissance_index := -1
    for i in range(gdata.eras.size()):
        var era_id := str(gdata.eras[i].get("id", ""))
        if era_id == "antiquity":
            antiquity_index = i
        elif era_id == "medieval":
            medieval_index = i
        elif era_id == "renaissance":
            renaissance_index = i
    check(antiquity_index > 0, "the Antiquity era must follow another one", state)
    check(medieval_index == antiquity_index + 1,
            "the Medieval era must follow the Antiquity one", state)
    var requirements: Array = city.get_era_requirements(antiquity_index)
    check(requirements.size() == 1, "the Antiquity era must have one requirement", state)
    var requirement: Dictionary = requirements[0] if requirements.size() > 0 else {}
    check(str(requirement.get("category", "")) == "food",
            "the requirement must count the food category", state)
    check(city.get_era_requirement_amount(requirement) == 10000,
            "the requirement must ask for 10000 units", state)
    var medieval_requirements: Array = city.get_era_requirements(medieval_index)
    check(medieval_requirements.size() == 1,
            "the Medieval era must have one requirement", state)
    var money_requirement: Dictionary = medieval_requirements[0] \
            if medieval_requirements.size() > 0 else {}
    check(bool(money_requirement.get("money", false)),
            "the Medieval era must be entered by the coins earned", state)
    check(city.get_era_requirement_amount(money_requirement) == 10000,
            "the Medieval era must ask for 10000 coins", state)
    check(renaissance_index == medieval_index + 1,
            "the Renaissance era must follow the Medieval one", state)
    var renaissance_requirements: Array = city.get_era_requirements(renaissance_index)
    check(renaissance_requirements.size() == 2,
            "the Renaissance era must have two requirements", state)
    var counted: Dictionary = {}
    for req in renaissance_requirements:
        counted[str(req.get("product", ""))] = city.get_era_requirement_amount(req)
    check(int(counted.get("entertainment", 0)) == 10000,
            "the Renaissance era must ask for 10000 units of entertainment", state)
    check(int(counted.get("science", 0)) == 10000,
            "the Renaissance era must ask for 10000 units of science", state)
    check(city.get_era_requirements(0).is_empty(),
            "the first era must have no requirement to enter it", state)
    check(not city.is_era_advance_ready(0),
            "an era without requirements is never offered for the transition", state)

    # --- 2. The counter of the goods of the era ---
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

    # --- 3. The counter of the money of the era ---
    # The treasury itself is not the measure: the starting coins were never earned, and a coin
    # spent on a building does not undo the income that paid for it.
    check(city.get_era_earned_money() == 0, "a new city has earned nothing yet", state)
    var treasury_before: int = city.treasury
    city.record_treasury_income("@test:income", 3000)
    check(city.get_era_earned_money() == 3000, "every income of the era must be counted", state)
    check(city.treasury == treasury_before, "record_treasury_income only accounts the income", state)
    city.add_treasury(-1000)
    check(city.get_era_earned_money() == 3000,
            "spending the coins must not lower what was earned", state)
    # A refund of a cancelled build comes back through add_treasury, not through an income.
    city.add_treasury(1000)
    check(city.get_era_earned_money() == 3000, "a refund of the own coins is not an income", state)
    city.record_treasury_income("@test:income", 7000)
    check(city.get_era_earned_money() == 10000, "the income must accumulate", state)
    check(city.get_era_requirement_progress(money_requirement) == 10000,
            "a requirement on money counts the coins earned in the era", state)
    check(city.is_era_requirement_met(money_requirement),
            "10000 earned of 10000 is met", state)
    check(not city.get_era_requirement_name(money_requirement).is_empty(),
            "a requirement on money must have a name", state)
    check(not city.get_era_requirement_icon(money_requirement).is_empty(),
            "a requirement on money must have an icon", state)
    # The flag is read strictly: only a real boolean true counts the money, so a word like
    # "false" does not silently switch the whole goal to the coins.
    var word_flag := {"money": "false", "amount": 10}
    check(city.get_era_requirement_progress(word_flag) == 0,
            "a money flag that is not a boolean does not count the coins", state)
    check(not city.get_era_requirement_name(word_flag).contains(
                city.get_era_requirement_name(money_requirement)),
            "a money flag that is not a boolean is not the money requirement", state)

    # --- 4. The virtual products of the era: science and entertainment ---
    # Neither has a pool or a release into the storage: they are credited as rates, so whole
    # units must be counted only when the accumulated fraction reaches one.
    check(city.get_era_produced("science") == 0, "a new city has produced no science", state)
    check(city.get_era_produced("entertainment") == 0,
            "a new city has produced no entertainment", state)
    for i in range(9):
        city.record_era_production_rate("science", 0.1)
    check(city.get_era_produced("science") == 0,
            "a fraction of a point is not a produced unit yet", state)
    city.record_era_production_rate("science", 0.2)
    check(city.get_era_produced("science") == 1,
            "a full unit of the rate is counted once", state)
    city.record_era_production_rate("entertainment", 3.5)
    city.record_era_production_rate("entertainment", 2.5)
    check(city.get_era_produced("entertainment") == 6,
            "the fractions of the entertainment sum into whole units", state)
    var sci_req := {"product": "science", "amount": 10}
    check(city.get_era_requirement_progress(sci_req) == 1,
            "a requirement on science counts the produced points", state)
    check(not city.is_era_advance_ready(renaissance_index),
            "the Renaissance era is not ready while its virtual goods are unmet", state)

    # --- 5. The progress of a requirement ---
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

    # --- 6. The world before the requirement is met ---
    check(main_map.era_advance_button != null, "the button of the transition must exist", state)
    check(not main_map.era_dialog.visible, "no offer before the requirement is met", state)
    check(not main_map.era_advance_button.visible,
            "the button stays hidden before the requirement is met", state)

    # --- 7. The interface: the counter in the heading of the era ---
    main_map.open_city()
    main_map.city_ui.show_technologies_tab()
    await process_frame
    await process_frame
    var tree = main_map.city_ui.tech_tree
    var eras_with_requirements := 0
    for era in gdata.eras:
        if not (era.get("advance_requirements", []) as Array).is_empty():
            eras_with_requirements += 1
    check(tree._era_requirement_labels.size() == eras_with_requirements,
            "the tree must show a heading for every era that has a requirement", state)
    # The heading of the era being entered carries the live counter; the headings of later eras
    # show their goals at zero, because nothing of those goals is counted yet.
    var heading: RichTextLabel = null
    var later_heading: RichTextLabel = null
    var renaissance_heading: RichTextLabel = null
    for entry in tree._era_requirement_labels:
        if int(entry["era_index"]) == antiquity_index:
            heading = entry["label"]
        elif int(entry["era_index"]) == medieval_index:
            later_heading = entry["label"]
        elif int(entry["era_index"]) == renaissance_index:
            renaissance_heading = entry["label"]
    check(heading != null, "the era being entered must have a heading", state)
    check(later_heading != null, "the next era must have a heading", state)
    check(renaissance_heading != null,
            "the era with the virtual requirements must have a heading", state)
    if heading != null:
        check(heading.text.contains("500/10000"),
                "the heading must show the produced units against the required ones, got \"%s\""
                        % heading.text.replace("\n", " | "), state)
        check(heading.text.contains(city.get_era_requirement_name(requirement)),
                "the heading must name the counted category", state)
        check(heading.text.contains("produced") and heading.text.contains("per era"),
                "the heading must say that the goods were produced for the era, got \"%s\""
                        % heading.text.replace("\n", " | "), state)
        check(not heading.text.contains("✔"),
                "an unmet requirement carries no check mark", state)
    if later_heading != null:
        check(later_heading.text.contains(city.get_era_requirement_name(money_requirement)),
                "the heading of a later era must name the goal of the coins", state)
        check(later_heading.text.contains("0/10000"),
                "the goal of a later era is shown as a counter at zero, got \"%s\""
                        % later_heading.text.replace("\n", " | "), state)
        check(later_heading.text.contains("per era"),
                "the goal of a later era must carry the note that it is counted for the era", state)
        check(not later_heading.text.contains("✔"),
                "the counter of a later era carries no check mark", state)
    if renaissance_heading != null:
        check(renaissance_heading.text.contains(
                        city.get_era_requirement_name({"product": "entertainment"}))
                and renaissance_heading.text.contains(
                        city.get_era_requirement_name({"product": "science"})),
                "the Renaissance heading must name both virtual goals, got \"%s\""
                        % renaissance_heading.text.replace("\n", " | "), state)
        check(renaissance_heading.text.contains("0/10000")
                and renaissance_heading.text.count("per era") >= 2,
                "both virtual goals are shown as counters at zero for the era", state)
    city.record_era_production("wheat", 9500)
    tree.update_progress()
    if heading != null:
        check(heading.text.contains("10000/10000"),
                "the counter must follow the production, got \"%s\""
                        % heading.text.replace("\n", " | "), state)
        check(heading.text.contains("✔"), "a met requirement must carry the check mark", state)
    check(city.is_era_advance_ready(antiquity_index),
            "the era is ready once the requirement is met", state)
    main_map.city_ui.hide()
    await process_frame

    # --- 8. The offer of the transition ---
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

    # --- 9. The new era starts a new count ---
    check(city.get_era_produced("wheat") == 0,
            "the transition must clear the production of the previous era", state)
    check(city.get_era_earned_money() == 0,
            "the transition must clear the coins earned in the previous era", state)
    check(not city.is_era_advance_ready(antiquity_index),
            "an era already entered is no longer offered", state)

    # --- 10. The money of the new era ---
    # The city is in the Antiquity era now, so the requirement of the Medieval era is the one that
    # is measured: its counter counts the income of the new era only.
    check(city.get_era_requirement_progress(money_requirement) == 0,
            "the coins of the previous era do not count towards the new one", state)
    check(not city.is_era_advance_ready(medieval_index),
            "the next era is not ready before its own income", state)
    city.record_treasury_income("@test:income", 10000)
    check(city.is_era_advance_ready(medieval_index),
            "the era is ready once the coins of the era are earned", state)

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

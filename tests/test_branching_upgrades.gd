# Headless test of branching building upgrades:
#   godot --headless --path . --script res://tests/test_branching_upgrades.gd
#
# Checks:
#   1. The hand mill declares three improved versions, and a single-target building
#      still answers with one id.
#   2. Only technologies that are already researched are offered; an unresearched
#      target cannot be chosen even when its id is passed explicitly.
#   3. The chosen version is the one that is built and the one that completes the
#      upgrade (with its own production slots).
#   4. The "Upgrade" button opens the choice window when there are several options,
#      and keeps the old direct behaviour when there is only one.
#
# IMPORTANT: the script is compiled BEFORE the autoloads are registered, so the
# autoloads are taken through the scene tree.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var cdata = get_root().get_node("CityData")

    _test_data(cdata, state)
    await _test_choice(cdata, state)
    await _test_queued_choice(main_map, cdata, state)
    await _test_ui(main_map, cdata, state)

    if state["failed"]:
        print("BRANCHING UPGRADES TEST FAILED")
        quit(1)
    else:
        print("BRANCHING UPGRADES TEST OK")
        quit(0)

func _reset_mill(cdata: Node) -> void:
    cdata.city_built_buildings = [{
        "id": "hand_mill", "slots": ["grind_grain_hand"], "quality_priority": "best"
    }]

# The builders raise every building but the yard itself, so a real (not instant)
# upgrade can only start once a yard is built and staffed; run one tick so the
# builders' labour and crew count are counted.
func _staff_yard(main_map: Node, cdata: Node) -> void:
    cdata.city_built_buildings.append({"id": "builders_yard", "slots": ["construction_work"]})
    cdata.idle_population = maxi(cdata.idle_population, 1)
    var tm = main_map.get_node("TownsfolkManager")
    tm.assign_townsfolk(cdata.city_built_buildings.size() - 1)
    cdata.do_tick()

func _test_data(cdata: Node, state: Dictionary) -> void:
    var expected := ["animal_mill", "water_mill", "windmill"]
    check(cdata.get_building_upgrade_targets("hand_mill") == expected,
            "the hand mill offers three improved versions (got: %s)"
                    % str(cdata.get_building_upgrade_targets("hand_mill")), state)
    check(cdata.get_building_upgrade_target("hand_mill") == "animal_mill",
            "the first option stays the answer of the single-target accessor", state)
    check(cdata.get_building_upgrade_targets("glassmaker_house") == ["glass_workshop"],
            "a building with one upgrade keeps its single target", state)
    check(cdata.get_building_upgrade_target("glassmaker_house") == "glass_workshop",
            "the old accessor still returns a string for a single upgrade", state)

func _test_choice(cdata: Node, state: Dictionary) -> void:
    _reset_mill(cdata)
    cdata.unlocked_technologies.clear()
    check(cdata.get_unlocked_building_upgrade_targets("hand_mill").is_empty(),
            "without technologies the mill offers no upgrade", state)
    check(not cdata.can_upgrade_building(0), "the upgrade button is absent", state)

    cdata.unlocked_technologies.append("draft_animals")
    check(cdata.get_unlocked_building_upgrade_targets("hand_mill") == ["animal_mill"],
            "only the researched draft animals upgrade is offered", state)
    check(cdata.can_upgrade_building(0), "one unlocked upgrade is enough for the button", state)
    var locked = cdata.start_building_upgrade(0, "windmill")
    check(not bool(locked.get("ok", false)),
            "an unresearched version cannot be started by its id", state)

    cdata.unlocked_technologies.append("water_wheel")
    cdata.unlocked_technologies.append("windmill")
    check(cdata.get_unlocked_building_upgrade_targets("hand_mill").size() == 3,
            "all three versions are offered once their technologies are known", state)

    # The completion has to accept the chosen id, not only the first declared one.
    check(cdata.complete_building_upgrade(0, "windmill"),
            "the chosen windmill upgrade completes", state)
    var bld: Dictionary = cdata.city_built_buildings[0]
    check(str(bld.get("id", "")) == "windmill",
            "the mill became the chosen windmill (got: %s)" % str(bld.get("id", "")), state)
    check((bld.get("slots", []) as Array).size() == 2,
            "the windmill brings its two production slots", state)
    check(str(bld.get("quality_priority", "")) == "best",
            "the quality priority survives the upgrade", state)

    # The full pipeline: the id chosen in the window reaches the build and the completion.
    _reset_mill(cdata)
    cdata.ignore_build_requirements = true
    var result = cdata.start_building_upgrade(0, "windmill")
    check(bool(result.get("ok", false)), "the chosen upgrade starts", state)
    await process_frame
    check(str(cdata.city_built_buildings[0].get("id", "")) == "windmill",
            "the build finishes into the chosen windmill", state)
    cdata.ignore_build_requirements = false

func _test_queued_choice(main_map: Node, cdata: Node, state: Dictionary) -> void:
    _reset_mill(cdata)
    cdata.unlocked_technologies = ["draft_animals", "water_wheel", "windmill"]
    cdata.ignore_build_requirements = true
    var ap = main_map.active_pause
    ap.set_active(true)
    var result = cdata.start_building_upgrade(0, "windmill")
    check(bool(result.get("ok", false)) and ap.has_pending_key("upgrade:0"),
            "an upgrade chosen during the active pause is queued", state)
    var pending: Dictionary = ap.get_pending_by_prefix("upgrade:0")
    check(str(pending.get("label", "")) == "Windmill",
            "the queue remembers the chosen version (got: %s)" % str(pending.get("label", "")), state)
    ap.set_active(false)
    await process_frame
    check(str(cdata.city_built_buildings[0].get("id", "")) == "windmill",
            "the resumed queue performs the chosen upgrade", state)
    cdata.ignore_build_requirements = false

func _test_ui(main_map: Node, cdata: Node, state: Dictionary) -> void:
    _reset_mill(cdata)
    cdata.unlocked_technologies.clear()
    cdata.unlocked_technologies.append("draft_animals")
    cdata.unlocked_technologies.append("water_wheel")
    cdata.unlocked_technologies.append("windmill")
    _staff_yard(main_map, cdata)
    main_map.open_city()
    await process_frame
    var city_ui = main_map.city_ui
    city_ui._on_building_detail_requested("hand_mill")
    await process_frame
    var panel = city_ui.building_panel
    check(panel != null and panel.visible, "the details of the hand mill are open", state)
    if panel == null:
        return
    var panel_data = city_ui.data_cache.duplicate()
    panel_data["ui_helpers"] = city_ui.ui_helpers

    var button := Button.new()
    button.custom_minimum_size = Vector2(28, 28)
    panel.add_child(button)
    await process_frame

    # The tooltip of a branching upgrade names no variant: that is what the
    # choice window is for.
    check(panel._fill_upgrade_tooltip_content(0), "the upgrade tooltip is filled", state)
    var tooltip_texts := _collect_texts(panel.upgrade_tooltip_content)
    check(_contains(tooltip_texts, "Choose an upgrade"),
            "the tooltip speaks of the choice, not of one variant", state)
    check(not _contains(tooltip_texts, "Animal Mill"),
            "the tooltip must not name the first variant", state)
    panel._show_upgrade_tooltip_panel(button)
    panel._upgrade_tooltip_locked = true

    panel._on_upgrade_pressed(0, button)
    check(panel.upgrade_choice_popup != null and panel.upgrade_choice_popup.visible,
            "several upgrades open the choice window", state)
    if panel.upgrade_choice_popup == null:
        return
    var options := _collect_option_buttons(panel.upgrade_choice_popup)
    check(options.size() == 3,
            "the choice window lists the three researched upgrades (got %d)" % options.size(), state)
    var texts := _collect_texts(panel.upgrade_choice_popup)
    for name in ["Animal Mill", "Water Mill", "Windmill"]:
        check(_contains(texts, name), "the choice window names \"%s\"" % name, state)

    # Even a pinned tooltip must not reappear over the open list.
    panel._hovered_upgrade_btn = button
    panel._hovered_upgrade_index = 0
    panel._upgrade_hover_timer = 10.0
    panel._process_upgrade_tooltip(0.1)
    check(not panel.upgrade_tooltip_panel.visible,
            "the tooltip stays hidden while the choice window is open", state)

    # A choice that cannot be afforded must say so where the player is looking.
    cdata.city_storage.clear()
    panel._on_upgrade_choice_selected(0, "animal_mill")
    check(panel.upgrade_choice_popup.visible,
            "a failed choice keeps the window open", state)
    var error_texts := _collect_texts(panel.upgrade_choice_popup)
    check(_contains(error_texts, "Missing:"),
            "the window reports the missing materials", state)
    check(not _contains(error_texts, "@processed_construction_materials"),
            "group keys must not be shown to the player", state)
    check(not _contains(error_texts, "planks"),
            "raw product ids must not be shown to the player", state)
    var hud = main_map.get_node_or_null("HUD")
    if hud != null:
        var message_texts: Array = hud.get_message_texts()
        var reports_missing := false
        for text in message_texts:
            if str(text).contains("Missing:"):
                reports_missing = true
                break
        check(reports_missing, "the HUD reports the missing materials", state)

    panel._on_cancel_upgrade_choice()
    check(not panel.upgrade_choice_popup.visible, "Cancel closes the choice window", state)

    # A successful upgrade switches the details window to the improved building.
    _reset_mill(cdata)
    cdata.ignore_build_requirements = true
    cdata.unlocked_technologies = ["draft_animals", "water_wheel", "windmill"]
    panel.open("hand_mill", panel_data)
    await process_frame
    panel._on_upgrade_choice_selected(0, "windmill")
    check(str(panel.building_id) == "windmill",
            "the window follows the upgraded building (got: %s)" % str(panel.building_id), state)
    check(str(panel.title_label.text) == "Windmill",
            "the title names the improved building", state)
    check(str(panel.info_label.text) == "Buildings: 1",
            "the improved building is present (got: %s)" % str(panel.info_label.text), state)
    var slot_texts := _collect_texts(panel.slots_container)
    check(_contains(slot_texts, "Slot 1:") and _contains(slot_texts, "Slot 2:"),
            "the improved building shows its two production slots", state)
    cdata.ignore_build_requirements = false

    # A slow upgrade stays with the old building during the work and follows the
    # improved one when the work finishes.
    _reset_mill(cdata)
    _staff_yard(main_map, cdata)
    cdata.unlocked_technologies = ["draft_animals", "water_wheel", "windmill"]
    var gdata = get_root().get_node("GameData")
    var windmill_data: Dictionary = gdata.get_building_data("windmill")
    var old_cost = int(windmill_data.get("work_cost", 0))
    windmill_data["work_cost"] = 50
    for bundle in gdata.parse_additional_cost(windmill_data.get("additional_cost", [])):
        for res_id in bundle:
            if gdata.is_group_key(str(res_id)):
                for prod in gdata.product_groups.get(str(res_id).trim_prefix("@"), []):
                    cdata.city_storage[str(prod)] = 1000
            else:
                cdata.city_storage[str(res_id)] = 1000
    panel.open("hand_mill", panel_data)
    await process_frame
    panel._on_upgrade_choice_selected(0, "windmill")
    check(str(cdata.city_built_buildings[0].get("id", "")) == "hand_mill",
            "the building waits for the work to finish", state)
    check(str(panel.building_id) == "hand_mill",
            "the window keeps the old building during the work", state)
    check(cdata.complete_building_upgrade(0, "windmill"), "the slow upgrade completes", state)
    cdata.emit_signal("city_updated")
    await process_frame
    check(str(panel.building_id) == "windmill",
            "the window follows the building after the work finishes", state)
    windmill_data["work_cost"] = old_cost

    # With only one researched version the button keeps its old direct behaviour.
    _reset_mill(cdata)
    cdata.unlocked_technologies = ["draft_animals"]
    panel.open("hand_mill", panel_data)
    await process_frame
    panel._on_upgrade_pressed(0, button)
    check(panel.upgrade_choice_popup == null or not panel.upgrade_choice_popup.visible,
            "one upgrade does not open the choice window", state)

func _collect_option_buttons(node: Node) -> Array:
    var out: Array = []
    if node is Button and node.has_meta("upgrade_choice_target"):
        out.append(node)
    for child in node.get_children():
        for found in _collect_option_buttons(child):
            out.append(found)
    return out

func _collect_texts(node: Node) -> Array:
    var out: Array = []
    if node is Label:
        out.append(str((node as Label).text))
    for child in node.get_children():
        for found in _collect_texts(child):
            out.append(found)
    return out

func _contains(texts: Array, needle: String) -> bool:
    for text in texts:
        if str(text).contains(needle):
            return true
    return false

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

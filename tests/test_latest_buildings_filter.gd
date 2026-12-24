# Headless test of the "show only the latest versions of buildings" toggle on the
# Buildings tab:
#   godot --headless --path . --script res://tests/test_latest_buildings_filter.gd
#
# Checks:
#   1. The checkbox is present, textless, on by default, and has a tooltip and an icon.
#   2. With a full upgrade chain unlocked (herbalist's house -> infirmary -> hospital),
#      only the last building is offered. With the checkbox off all three are offered.
#   3. A branching upgrade (hand mill -> animal/water/wind mill -> water mill) keeps
#      the terminal branches and hides the ancestors.
#   4. The state is written to user://settings.cfg.
#
# IMPORTANT: compiled before the autoloads are registered, so we take them from the tree.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _city = null

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state: Dictionary = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    _city = get_root().get_node("CityData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(3):
        await process_frame

    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "the city interface is found", state)
    if city_ui == null:
        _finish(main_map, state)
        return
    var tab = city_ui.buildings_tab
    var header = city_ui.get_node_or_null(
        "ContentPanel/BuildingsPanel/PanelsLayout/AvailableBuildingsPanel/VBoxContainer/Header")
    var checkbox = tab.only_latest_checkbox
    check(header != null and checkbox != null, "the header and its checkbox exist", state)
    var icon = header.get_node_or_null("LatestVersionsIcon") if header != null else null
    check(checkbox != null and checkbox.button_pressed,
        "the checkbox is on by default", state)
    check(checkbox != null and checkbox.text == "",
        "the checkbox has no text", state)
    check(checkbox != null and not checkbox.tooltip_text.is_empty(),
        "the checkbox has a tooltip", state)
    check(icon != null and icon.texture != null,
        "the small upgrade icon has a texture", state)

    # The healing chain: all three unlocked.
    _city.unlocked_technologies = ["herbalism", "pharmacopoeia", "medicine", "hospitals"]
    city_ui.refresh()
    main_map.open_city()
    city_ui._switch_tab("buildings")
    for _i in range(3):
        await process_frame
    if icon != null and checkbox != null:
        var icon_rect: Rect2 = icon.get_global_rect()
        var check_rect: Rect2 = checkbox.get_global_rect()
        var header_rect: Rect2 = header.get_global_rect()
        # STRETCH_SCALE scales the 32x32 texture into the control instead of drawing it
        # at its native size; 24x24 matches the outer frame of the checkbox.
        check(icon.expand_mode == TextureRect.EXPAND_IGNORE_SIZE
                and icon.stretch_mode == TextureRect.STRETCH_SCALE,
            "the icon scales the texture down to its control instead of the native 32x32", state)
        check(icon_rect.size == Vector2(24, 24),
            "the icon matches the outer frame of the checkbox", state)
        check(header_rect.position.y > 64.0 and check_rect.position.y > 64.0
                and icon_rect.position.y > 64.0,
            "the header clears the top bar", state)
        check(absf(icon_rect.get_center().y - check_rect.get_center().y) < 1.0,
            "the icon is vertically aligned with the checkbox", state)
        check(icon_rect.position.x < check_rect.position.x,
            "the icon sits next to the checkbox in the header", state)
    check(tab.building_buttons.has("hospital"), "the latest version is shown", state)
    check(not tab.building_buttons.has("healer_house") and not tab.building_buttons.has("infirmary"),
        "older versions of the chain are hidden when the checkbox is on", state)

    checkbox.button_pressed = false
    check(tab.building_buttons.has("healer_house") and tab.building_buttons.has("infirmary")
            and tab.building_buttons.has("hospital"),
        "all versions of the chain are shown when the checkbox is off", state)

    var config := ConfigFile.new()
    check(config.load("user://settings.cfg") == OK
            and not bool(config.get_value("interface", "show_latest_building_versions", true)),
        "the off state is saved in settings.cfg", state)

    checkbox.button_pressed = true
    check(tab.building_buttons.has("hospital")
            and not tab.building_buttons.has("healer_house")
            and not tab.building_buttons.has("infirmary"),
        "the filter applies again when the checkbox is turned back on", state)
    check(config.load("user://settings.cfg") == OK
            and bool(config.get_value("interface", "show_latest_building_versions", false)),
        "the on state is saved in settings.cfg", state)

    # The branching mill upgrade: animal_mill -> water_mill, plus hand_mill -> windmill.
    _city.unlocked_technologies = ["draft_animals", "water_wheel", "windmill"]
    city_ui.refresh()
    city_ui._switch_tab("buildings")
    check(tab.building_buttons.has("water_mill") and tab.building_buttons.has("windmill"),
        "both terminal branches are shown", state)
    check(not tab.building_buttons.has("hand_mill") and not tab.building_buttons.has("animal_mill"),
        "the ancestors of both branches are hidden", state)

    checkbox.button_pressed = false
    check(tab.building_buttons.has("hand_mill") and tab.building_buttons.has("animal_mill"),
        "the branching ancestors are shown when the checkbox is off", state)

    _finish(main_map, state)

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("LATEST BUILDINGS FILTER TEST FAILED")
        quit(1)
    else:
        print("LATEST BUILDINGS FILTER TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

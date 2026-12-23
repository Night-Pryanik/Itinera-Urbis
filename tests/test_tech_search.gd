# Test of the technology search field.
#   godot --headless --path . --script res://tests/test_tech_search.gd
#
# The field sits next to the "Research" button of the technologies tab. Typing a part of
# a name filters the technologies by a case-insensitive substring, and picking a match
# scrolls the tree to that technology and selects its button.
#
# Checks:
#   1. The search field is next to the "Research" button.
#   2. The substring search matches any part of a word and ignores case.
#   3. Typing opens the dropdown with the matching technologies.
#   4. Picking a match hides the dropdown, scrolls the tree to the technology and
#      selects its button (the highlight frame is applied).
#   5. An empty query hides the dropdown; a query without matches reports that.
extends SceneTree

# The hang watchdog — see tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")
const SETTLE_FRAMES := 4

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state: Dictionary = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    get_root().size = Vector2i(1280, 720)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", state)
    if city_ui == null:
        _finish(state)
        return

    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var tree = city_ui.tech_tree
    var field: LineEdit = city_ui.tech_search_field
    var research_button: Button = city_ui.start_research_button
    check(field != null and field.is_visible_in_tree(), "the search field is shown", state)
    if field == null:
        _finish(state)
        return

    # 1. The field is next to the "Research" button on the same row.
    var field_rect: Rect2 = field.get_global_rect()
    var button_rect: Rect2 = research_button.get_global_rect()
    check(field_rect.position.x >= button_rect.end.x and field_rect.position.x - button_rect.end.x <= 40.0,
        "the search field stands next to the Research button (gap %.0f)"
            % (field_rect.position.x - button_rect.end.x), state)
    check(field_rect.position.y < button_rect.end.y and button_rect.position.y < field_rect.end.y,
        "the search field shares the row of the Research button", state)

    # 2. The substring search matches any part of a word and ignores case.
    var compass_name := str(tree._get_tech_data("compass").get("name", ""))
    var silvered_name := str(tree._get_tech_data("silvered_glass").get("name", ""))
    check(not compass_name.is_empty() and not silvered_name.is_empty(),
        "the reference technologies exist", state)
    var compass_query := compass_name.substr(1, 5)
    var compass_matches: Array = tree.search_technologies(compass_query.to_upper())
    check(compass_matches.has("compass"),
        "a middle part of a name in another case finds the technology", state)
    var glass_query := "glass"
    var glass_matches: Array = tree.search_technologies(glass_query)
    var expected_glass: Array = []
    for tech in get_root().get_node("GameData").technologies:
        if not (tech is Dictionary):
            continue
        if str(tech.get("name", "")).to_lower().find(glass_query) >= 0:
            expected_glass.append(str(tech.get("id", "")))
    expected_glass.sort()
    var got_glass: Array = glass_matches.duplicate()
    got_glass.sort()
    check(got_glass == expected_glass and glass_matches.has("silvered_glass"),
        "every technology whose name contains the query is found", state)

    # 3. Typing opens the dropdown with the matches.
    var popup: PanelContainer = tree._search_popup
    var scroll: ScrollContainer = tree._scroll
    scroll.scroll_horizontal = 0
    scroll.scroll_vertical = 0
    await process_frame
    await process_frame
    var before_h: int = scroll.scroll_horizontal
    var before_v: int = scroll.scroll_vertical

    field.text = "ompass"
    field.text_changed.emit(field.text)
    await process_frame
    check(popup.visible, "typing opens the results dropdown", state)
    var rows: Array = tree._search_list.get_children()
    check(rows.size() == 1 and rows[0] is Button and (rows[0] as Button).text == compass_name,
        "the dropdown lists the matching technology", state)

    # 4. Picking a match scrolls the tree to it and selects its button.
    field.text = "vered"
    field.text_changed.emit(field.text)
    await process_frame
    var target_row: Button = null
    for row in tree._search_list.get_children():
        if row is Button and (row as Button).text == silvered_name:
            target_row = row
            break
    check(target_row != null, "the dropdown holds the row of the target technology", state)
    if target_row != null:
        target_row.pressed.emit()
    check(tree._focus_scroll_active, "picking a match starts the glide of the scroll", state)
    check(tree._focus_pulse_tech_id == "silvered_glass",
        "picking a match starts the pulse around the technology", state)
    var wait_until: int = Time.get_ticks_msec() + 2000
    while tree._focus_scroll_active and Time.get_ticks_msec() < wait_until:
        await create_timer(0.02).timeout
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(not popup.visible, "picking a match hides the dropdown", state)
    check(tree.get_selected_tech_id() == "silvered_glass",
        "picking a match selects the technology", state)
    check(tree._related_techs.has("silvered_glass"),
        "the related technologies are highlighted", state)
    var tech_button: Button = tree._tech_nodes["silvered_glass"]["button"]
    var style := tech_button.get_theme_stylebox("normal") as StyleBoxFlat
    check(style != null and style.border_width_left == 3,
        "the button of the selected technology gets the highlight frame", state)
    var scroll_rect: Rect2 = scroll.get_global_rect()
    var tech_rect: Rect2 = tech_button.get_global_rect()
    check(scroll_rect.has_point(tech_rect.get_center()),
        "the tree scrolls the target technology into the view", state)
    check(scroll.scroll_horizontal != before_h or scroll.scroll_vertical != before_v,
        "the scroll position changes to reach the target technology", state)

    # 5. An empty query hides the dropdown; a query without matches reports that.
    field.text = ""
    field.text_changed.emit(field.text)
    await process_frame
    check(not popup.visible, "an empty query hides the dropdown", state)
    field.text = "zzzzzz"
    field.text_changed.emit(field.text)
    await process_frame
    check(popup.visible and tree._search_list.get_child_count() == 1
            and tree._search_list.get_child(0) is Label,
        "a query without matches shows the empty result", state)
    tree.hide_search_results()
    check(not popup.visible, "the dropdown can be hidden explicitly", state)

    _finish(state)

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH SEARCH TEST FAILED")
        quit(1)
    else:
        print("TECH SEARCH TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

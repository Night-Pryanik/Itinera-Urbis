# Headless test of the REFRESH OF THE RESOURCE LIST of the city interface.
#   godot --headless --path . --script res://tests/test_city_open_refresh.gd
#
# The list of the "Resources" tab is not rebuilt on every opening of the city: the rows
# that are already on the screen are updated in place, because every text node of a row
# costs a shaping of the face of the interface, and the rebuild is the most expensive part
# of the opening. The rows are rebuilt when their composition changes (a good appeared or
# disappeared, a new domesticated animal) or when their look changes (the palette, the
# pictures of a tileset).
#
# Checks:
#   1. The opening of the city builds the list, and the row of a good shows its amount.
#   2. The second opening reuses the rows of the first one — the same nodes — and the
#      values of the rows follow the storage.
#   3. A good that appears in the storage gets a row, and a good that loses its last
#      source of income loses its row: the composition change rebuilds the list.
#   4. The emptying of the storage empties the list.
#   5. A change of the palette rebuilds the rows: their colours are per-node overrides,
#      and a value update does not bring them back.
#   6. A new domesticated animal gets a row in the section "Tamed resources".
#   7. The status-bar readouts open the exact tab and section of the city window.
#
# IMPORTANT: the script is compiled BEFORE the autoloads are registered, so we take them
# through the scene tree.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# Enough frames for the deferred layout of the freshly built rows.
const SETTLE_FRAMES := 3

var _city = null
var _gdata = null

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state: Dictionary = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    _city = get_root().get_node("CityData")
    _gdata = get_root().get_node("GameData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "the city interface is found", state)
    if city_ui == null:
        _finish(main_map, state)
        return
    var res = city_ui.resources_tab

    # --- 1. The first opening builds the list ---
    _stock("wheat", 40)
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var rows_before: int = res.amount_labels.size()
    check(rows_before > 0, "the list has rows after the first opening", state)
    var label_before = res.amount_labels.get("wheat")
    check(label_before != null, "the good in the storage has a row", state)
    check(label_before != null and label_before.text.contains("40"),
        "the row shows the amount of the good (got: \"%s\")"
            % (label_before.text if label_before != null else "null"), state)

    # --- 2. The second opening reuses the rows ---
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var label_after = res.amount_labels.get("wheat")
    check(label_after == label_before,
        "the second opening reuses the row of the good instead of building a new one", state)

    # The values follow the storage, even though the rows were not rebuilt.
    _stock("wheat", 15)
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(res.amount_labels.get("wheat") == label_before,
        "the row of the good is the same node after the third opening", state)
    check(label_before != null and label_before.text.contains("55"),
        "the reused row shows the new amount of the good (got: \"%s\")"
            % (label_before.text if label_before != null else "null"), state)

    # --- 3. A good that appears gets a row ---
    _stock("barley", 12)
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(res.amount_labels.has("barley"),
        "a good that appeared in the storage gets a row", state)
    check(res.amount_labels.size() > rows_before,
        "the list grew with the new good", state)

    # --- 4. A good that loses its last source of income loses its row ---
    # The good is written off completely: the stock is gone and nothing produces it.
    _city.city_storage.erase("barley")
    _city.production_rates.erase("barley")
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(not res.amount_labels.has("barley"),
        "a good that lost its last source of income loses its row", state)

    # --- 5. The emptying of the storage empties the list ---
    _city.city_storage.clear()
    _city.production_rates.clear()
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(res.amount_labels.size() == 0,
        "the list is empty when the storage is (got: %d rows)"
            % res.amount_labels.size(), state)

    # --- 6. A change of the palette rebuilds the rows ---
    _stock("wheat", 7)
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var themed_label = res.amount_labels.get("wheat")
    check(themed_label != null, "the list is built again after the emptying", state)
    var color_before = themed_label.get_theme_color("font_color") if themed_label != null else Color(0, 0, 0, 0)
    var theme_manager = get_root().get_node_or_null("ThemeManager")
    if theme_manager != null:
        var preset_before = theme_manager.get_preset_id()
        theme_manager.apply_preset("graphite")
        for _i in range(SETTLE_FRAMES):
            await process_frame
        var rebuilt_label = res.amount_labels.get("wheat")
        check(rebuilt_label != null and rebuilt_label != themed_label,
            "a change of the palette rebuilds the rows of the list", state)
        theme_manager.apply_preset(preset_before)
        for _i in range(SETTLE_FRAMES):
            await process_frame

    # --- 6. A new domesticated animal gets a row ---
    var tamed_before := _tamed_rows(res)
    _city.domesticated_resources.append("live_cows")
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_tamed_rows(res) > tamed_before,
        "a new domesticated animal gets a row in the section \"Tamed resources\" (got: %d, was %d)"
            % [_tamed_rows(res), tamed_before], state)

    # --- 7. The status bar lands on the exact tab and section ---
    # The bar belongs to the map, so the city is closed before each click. The
    # readouts are named by the segment keys of status_bar.gd.
    var bar = main_map.top_right_panel
    var navigation := [
        {"segment": "treasury", "tab": "management", "section": "Policies"},
        {"segment": "happiness", "tab": "resources", "section": "happiness"},
        {"segment": "public_order", "tab": "resources", "section": "public_order"},
        {"segment": "health", "tab": "resources", "section": "health"},
    ]
    for entry in navigation:
        city_ui.close_city()
        var segment: String = entry["segment"]
        var expected_tab: String = entry["tab"]
        var expected_section: String = entry["section"]
        bar._on_segment_clicked(segment)
        await process_frame
        check(city_ui.visible and city_ui.active_tab == expected_tab,
            "the %s status-bar segment opens the %s tab (got \"%s\")"
                % [segment, expected_tab, city_ui.active_tab], state)
        var reached_section: String = city_ui.management_panel.page if expected_tab == "management" \
                else city_ui.resources_tab.active_section
        check(reached_section == expected_section,
            "the %s status-bar segment opens the %s section (got \"%s\")"
                % [segment, expected_section, reached_section], state)

    _finish(main_map, state)

# Puts a good into the storage of the city.
func _stock(pid: String, amount: int) -> void:
    _city.add_to_storage(pid, amount, "common")

# The number of the rows of the section "Tamed resources".
func _tamed_rows(res) -> int:
    if res.tamed_list == null or not is_instance_valid(res.tamed_list):
        return -1
    return res.tamed_list.get_child_count()

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("CITY OPEN REFRESH TEST FAILED")
        quit(1)
    else:
        print("CITY OPEN REFRESH TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

# Headless regression test for the raised fields placement rule at the UI seam:
#   godot --headless --path . --script res://tests/test_raised_fields_ui_menu.gd
#
# Raised fields may only be built on an empty FLOODPLAIN hex, never on a plain,
# a lake or a swamp. The unified improved_by list must not offer them on a
# natural-resource land cell (e.g. a natural wheat field), and the build must
# refuse them there even if something other than the menu tries to start it. These
# two guards are the point of enforcement; the menu filtering is only a
# convenience.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func _run() -> void:
    var city = get_root().get_node("CityData")
    # World generation re-seeds the global RNG from this field; seed() alone
    # would still leave the generated map (and the towns on it) random.
    city.world_seed = 31415
    get_root().get_node("SaveManager").new_game()
    var gdata = get_root().get_node("GameData")
    gdata.load_all_data()
    city.unlocked_technologies.append_array(["farming", "raised_fields", "plantations"])

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(6):
        await process_frame
    # Wait for the world generation to finish before we touch tile_data: a later
    # generation pass would otherwise overwrite our floodplain setup.
    while bool(main_map.world_generating):
        await process_frame

    var panel = main_map.find_child("ControlPanel", true, false)
    if panel == null:
        _check(false, "the control panel is found", {})
        main_map.free()
        _finish()
        return

    var pos := _find_scenario_hexes(main_map)
    _check(not pos.is_empty(), "a plain hex and a neighbouring floodplain are found", {})
    if pos.is_empty():
        main_map.free()
        _finish()
        return
    var pr: int = pos.plain_row
    var pc: int = pos.plain_col
    var fr: int = pos.floodplain_row
    var fc: int = pos.floodplain_col
    var plain_tile: Dictionary = main_map.tile_data[pr][pc]
    var floodplain_tile: Dictionary = main_map.tile_data[fr][fc]

    # --- A natural wheat field on dry land ---
    plain_tile["resource"] = "wheat_field"
    plain_tile["in_influence"] = true
    plain_tile["improvement"] = null
    plain_tile.erase("crop_bred")

    var acts: Array = panel._collect_actions(pr, pc, plain_tile)
    var has_farm := false
    var has_raised := false
    for a in acts:
        if str(a.get("type", "")) == "build_improvement":
            if str(a.get("imp_id", "")) == "farm":
                has_farm = true
            if str(a.get("imp_id", "")) == "raised_fields":
                has_raised = true
    _check(has_farm, "a natural wheat field offers the farm", {})
    _check(not has_raised, "a natural wheat field does NOT offer raised fields", {})

    # --- The build itself refuses the raised fields on dry land ---
    var bm = main_map.build_manager
    var refused: bool = not bm.start_build(pr, pc, "raised_fields")
    _check(refused, "starting a raised fields build on dry land is refused", {})

    # --- An empty floodplain hex still offers the raised fields (breeding) ---
    if "wheat_field" not in city.domesticated_resources:
        city.domesticated_resources.append("wheat_field")
    floodplain_tile["in_influence"] = true
    floodplain_tile["resource"] = null
    floodplain_tile["improvement"] = null
    floodplain_tile["terrain"] = "temperate_floodplain"
    floodplain_tile["cover"] = "none"
    floodplain_tile.erase("crop_bred")
    var acts2: Array = panel._collect_actions(fr, fc, floodplain_tile)
    var has_raised2 := false
    for a in acts2:
        if str(a.get("imp_id", "")) == "raised_fields":
            has_raised2 = true
    _check(has_raised2, "an empty floodplain hex offers raised fields", {})

    main_map.free()
    _finish()


# Finds a bare plain hex inside the influence ring and turns one neighbour into a
# floodplain; the floodplain neighbor is where raised fields may stand.
func _find_scenario_hexes(main_map) -> Dictionary:
    var gdata = get_root().get_node("GameData")
    var tile_data = main_map.tile_data
    for r in range(main_map.region_start_row, main_map.region_end_row + 1):
        for c in range(main_map.region_start_col, main_map.region_end_col + 1):
            if r < 0 or r >= tile_data.size() or c < 0 or c >= tile_data[r].size():
                continue
            var t = tile_data[r][c]
            if t == null:
                continue
            if gdata.terrain_family(str(t.get("terrain", ""))) != "plain":
                continue
            if str(t.get("cover", "none")) != "none":
                continue
            if t.get("improvement", null) != null:
                continue
            if t.get("resource", null) != null or t.get("crop_bred", null) != null:
                continue
            if bool(t.get("has_town", false)) or bool(t.get("decorative", false)):
                continue
            if bool(t.get("in_town_influence", false)):
                continue
            if r == main_map.city_row and c == main_map.city_col:
                continue
            t["in_influence"] = true
            for n in HexUtils.get_neighbors_odd_r(r, c, tile_data.size(), tile_data[r].size()):
                var nt = tile_data[n.row][n.col]
                if nt == null:
                    continue
                if n.row == main_map.city_row and n.col == main_map.city_col:
                    continue
                if bool(nt.get("has_town", false)) or bool(nt.get("decorative", false)):
                    continue
                # The panel offers no builds inside a foreign town's influence ring.
                if bool(nt.get("in_town_influence", false)):
                    continue
                nt["terrain"] = "temperate_floodplain"
                nt["cover"] = "none"
                nt["in_influence"] = true
                nt["resource"] = null
                nt["improvement"] = null
                nt.erase("crop_bred")
                return {
                    "plain_row": r, "plain_col": c,
                    "floodplain_row": n.row, "floodplain_col": n.col,
                }
    return {}


func _check(condition: bool, message: String, _state: Dictionary) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)


func _finish() -> void:
    WATCHDOG.report_skipped()
    print("RAISED FIELDS UI MENU TEST FAILED" if _failed else "RAISED FIELDS UI MENU TEST OK")
    quit(1 if _failed else 0)

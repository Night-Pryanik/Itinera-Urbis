# Headless regression test for the chinampa placement rule at the UI seam:
#   godot --headless --path . --script res://tests/test_chinampa_ui_menu.gd
#
# A chinampa may only be built on a freshwater-LAKE hex standing at the shore
# (adjacent to land), never on dry land and never in the middle of the lake. The
# unified improved_by list must not offer it on a natural-resource land cell
# (e.g. a natural wheat field), and the build must refuse it there even if
# something other than the menu tries to start it. These two guards are the point
# of enforcement; the menu filtering is only a convenience.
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
    city.unlocked_technologies.append_array(["farming", "chinampas", "plantations"])

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    # Let the map and the panel settle before we touch tile_data; under a warm
    # parallel run a short wait lets later generation passes overwrite our setup.
    for _i in range(24):
        await process_frame

    var panel = main_map.find_child("ControlPanel", true, false)
    if panel == null:
        _check(false, "the control panel is found", {})
        main_map.free()
        _finish()
        return

    var pos := _find_scenario_hexes(main_map)
    _check(not pos.is_empty(), "a plain hex and a neighbouring shore are found", {})
    if pos.is_empty():
        main_map.free()
        _finish()
        return
    var pr: int = pos.plain_row
    var pc: int = pos.plain_col
    var lr: int = pos.lake_row
    var lc: int = pos.lake_col
    var plain_tile: Dictionary = main_map.tile_data[pr][pc]
    var lake_tile: Dictionary = main_map.tile_data[lr][lc]

    # --- A natural wheat field on dry land ---
    plain_tile["resource"] = "wheat_field"
    plain_tile["in_influence"] = true
    plain_tile["improvement"] = null
    plain_tile.erase("crop_bred")

    var acts: Array = panel._collect_actions(pr, pc, plain_tile)
    var has_farm := false
    var has_chinampa := false
    for a in acts:
        if str(a.get("type", "")) == "build_improvement":
            if str(a.get("imp_id", "")) == "farm":
                has_farm = true
            if str(a.get("imp_id", "")) == "chinampa":
                has_chinampa = true
    _check(has_farm, "a natural wheat field offers the farm", {})
    _check(not has_chinampa, "a natural wheat field does NOT offer a chinampa", {})

    # --- The build itself refuses the chinampa on dry land ---
    var bm = main_map.build_manager
    var refused: bool = not bm.start_build(pr, pc, "chinampa")
    _check(refused, "starting a chinampa build on dry land is refused", {})

    # --- An empty shore-lake hex still offers the chinampa (breeding) ---
    # The breeding menu only lists domesticated species; breed wheat right before
    # the menu is built, so the offer depends on the rule, not on session state.
    if "wheat_field" not in city.domesticated_resources:
        city.domesticated_resources.append("wheat_field")

    # A late map pass may reshape the shoreline after we set it up, so pin the
    # lake and every neighbour to a definite state, let any pending pass finish,
    # and pin again right before the assertion.
    _pin_lake_scenario(main_map, lr, lc, lake_tile)
    for _i in range(8):
        await process_frame
    _pin_lake_scenario(main_map, lr, lc, lake_tile)

    var acts2: Array = panel._collect_actions(lr, lc, lake_tile)
    var has_chinampa2 := false
    for a in acts2:
        if str(a.get("imp_id", "")) == "chinampa":
            has_chinampa2 = true
    _check(has_chinampa2, "an empty shore-lake hex offers a chinampa", {})

    main_map.free()
    _finish()


# Finds a bare plain hex inside the influence ring and turns one neighbour into a
# freshwater lake; the lake neighbor is the shore where a chinampa may stand.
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
                nt["terrain"] = "lake"
                nt["cover"] = "none"
                nt["in_influence"] = true
                nt["resource"] = null
                nt["improvement"] = null
                nt.erase("crop_bred")
                return {
                    "plain_row": r, "plain_col": c,
                    "lake_row": n.row, "lake_col": n.col,
                }
    return {}


# Pins the shore-lake scenario to a definite state: the lake itself plus land
# all around it, so the shore edge holds no matter what a late map pass did.
func _pin_lake_scenario(main_map, row: int, col: int, lake_tile: Dictionary) -> void:
    lake_tile["in_influence"] = true
    lake_tile["terrain"] = "lake"
    lake_tile["cover"] = "none"
    lake_tile["resource"] = null
    lake_tile["improvement"] = null
    lake_tile.erase("crop_bred")
    for n in HexUtils.get_neighbors_odd_r(row, col, main_map.map_rows, main_map.map_cols):
        var nt = main_map.tile_data[n.row][n.col]
        if nt == null:
            continue
        if n.row == main_map.city_row and n.col == main_map.city_col:
            continue
        if bool(nt.get("has_town", false)):
            continue
        nt["terrain"] = "boreal_plain"
        nt["cover"] = "none"
        nt["in_influence"] = true
        nt["resource"] = null
        nt["improvement"] = null
        nt.erase("crop_bred")


func _check(condition: bool, message: String, _state: Dictionary) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)


func _finish() -> void:
    WATCHDOG.report_skipped()
    print("CHINAMPA UI MENU TEST FAILED" if _failed else "CHINAMPA UI MENU TEST OK")
    quit(1 if _failed else 0)

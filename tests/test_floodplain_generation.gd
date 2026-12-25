# Headless integration test for the river floodplain generation:
#   godot --headless --path . --script res://tests/test_floodplain_generation.gd
#
# The post-processing _apply_floodplains (world.gd) turns the plains along
# a flooding river system into floodplains. Every floodplain hex must:
#   - be of the family "floodplain";
#   - sit outside the starting Influence Ring (the guaranteed farmland is never
#     touched);
#   - be adjacent to at least one river hex (a hex with river_edges);
#   - carry no bred crop; a river resource may stand on it (the resources are placed
#     AFTER the floodplains), and so may a decorative improvement of a town standing on
#     that resource;
#   - have a terrain_icon re-picked for the new terrain (so the tileset texture
#     is drawn instead of a flat coloured polygon);
#   - carry a cover re-rolled for the floodplain (flooded forests, reeds), not
#     the plain's old cover and not always "none".
# The test checks the invariants on a freshly generated map; which river system
# floods does not matter. World generation seeds itself from CityData.world_seed.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func _run() -> void:
    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(6):
        await process_frame
    while bool(main_map.world_generating):
        await process_frame

    _check_generation(main_map)
    main_map.free()
    _finish()


func _check_generation(main_map) -> void:
    var tile_data: Array = main_map.tile_data
    var rows: int = main_map.map_rows
    var cols: int = main_map.map_cols
    var gdata = get_root().get_node("GameData")

    var floodplain_hexes := 0
    var river_hexes := 0
    var floodplain_with_cover := 0
    for r in range(rows):
        for c in range(cols):
            var tile = tile_data[r][c]
            if tile == null:
                continue
            if str(tile.get("terrain", "")) == "":
                continue
            if gdata.terrain_family(str(tile.get("terrain", ""))) == "floodplain":
                floodplain_hexes += 1
                _check_floodplain_hex(main_map, r, c, tile)
                if str(tile.get("cover", "none")) != "none":
                    floodplain_with_cover += 1
            if tile.get("river_edges", []).size() > 0:
                river_hexes += 1

    _check(river_hexes > 0, "the generated map has rivers", {})
    # The floodplain cover pool includes the flooded forests and reeds, so a
    # map with floodplains must show at least one floodplain bearing a cover
    # (otherwise the cover is not being re-rolled).
    if floodplain_hexes > 0:
        _check(floodplain_with_cover > 0,
                "at least one floodplain must carry a cover (flooded forest / reeds)", {})
    print("floodplain hexes: ", floodplain_hexes, ", with cover: ", floodplain_with_cover,
            ", river hexes: ", river_hexes)


func _check_floodplain_hex(main_map, row: int, col: int, tile: Dictionary) -> void:
    # Outside the starting Influence Ring.
    _check(not bool(tile.get("in_influence", false)),
            "a floodplain must lie outside the starting Influence Ring", {row: row, col: col})
    # No bred crop; a resource is allowed (the resources are placed after the floodplains).
    # An improvement may only be a decorative one of a town standing on that resource.
    _check(tile.get("crop_bred", null) == null,
            "a floodplain must carry no bred crop", {row: row, col: col})
    if tile.get("improvement", null) != null:
        _check(bool(tile.get("decorative", false)),
                "an improvement on a floodplain must be a decorative town one", {row: row, col: col})
    # Adjacent to a river hex.
    var touches_river := false
    for n in HexUtils.get_neighbors_odd_r(row, col, main_map.map_rows, main_map.map_cols):
        var nt = main_map.tile_data[n.row][n.col]
        if nt != null and nt.get("river_edges", []).size() > 0:
            touches_river = true
            break
    _check(touches_river, "a floodplain must be adjacent to a river", {row: row, col: col})
    # The terrain icon is baked into the hex; it must be re-picked when a plain
    # turns into a floodplain (otherwise the map draws a flat colour).
    var expected_icon: String = str(tile.get("terrain_icon", ""))
    var mh = load("res://scripts/map_helpers.gd")
    _check(expected_icon == mh.get_terrain_icon(row, col, main_map.tile_data),
            "a floodplain must have the terrain icon of its belt", {row: row, col: col})
    _check(expected_icon != "", "a floodplain must have a non-empty terrain icon", {row: row, col: col})


func _check(condition: bool, message: String, _ctx: Dictionary) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)


func _finish() -> void:
    WATCHDOG.report_skipped()
    print("FLOODPLAIN GENERATION TEST FAILED" if _failed else "FLOODPLAIN GENERATION TEST OK")
    quit(1 if _failed else 0)

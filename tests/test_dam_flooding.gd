# Headless test for the interaction of a dam with an ordinary improvement on the
# same hex:
#   godot --headless --path . --script res://tests/test_dam_flooding.gd
#
# Covers the two rules:
#   1. Building a dam on a floodplain drains it back to its pre-floodplain
#      terrain. Raised fields standing on the drained land degrade into an
#      ordinary farm — the wetland yield bonus and its upkeep belong to a
#      floodplain, not to dry land.
#   2. Demolishing a dam floods the cell again and destroys any ordinary
#      improvement standing on it, along with its bred crop.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const DAM := "earthen_dam"
const IMP := "raised_fields"
const CROP := "wheat_field"


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func _run() -> void:
    var state = {"failed": false}

    seed(31415)
    get_root().get_node("SaveManager").new_game()
    var gdata = get_root().get_node("GameData")
    gdata.load_all_data()

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    await process_frame

    if WATCHDOG.wants_case("dam_converts_raised_fields"):
        _test_dam_converts_raised_fields(main_map, gdata, state)
    if WATCHDOG.wants_case("dam_demolish_destroys_improvement"):
        _test_dam_demolish_destroys_improvement(main_map, gdata, state)

    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()

    WATCHDOG.report_skipped()
    if state["failed"]:
        print("DAM FLOODING TEST FAILED")
        quit(1)
    else:
        print("DAM FLOODING TEST OK")
        quit(0)


# Turns a bare plain hex of the start region into an empty floodplain that
# carries the raised fields. The pre-floodplain terrain is remembered, so the
# dam can restore it (a plain of the climate variety is the pre-floodplain
# terrain of a floodplain).
func _make_floodplain_with_raised_fields(main_map, gdata) -> Dictionary:
    var tile_data = main_map.tile_data
    for r in range(main_map.region_start_row, main_map.region_end_row + 1):
        for c in range(main_map.region_start_col, main_map.region_end_col + 1):
            if r < 0 or r >= tile_data.size() or c < 0 or c >= tile_data[r].size():
                continue
            var tile = tile_data[r][c]
            if tile == null:
                continue
            if gdata.terrain_family(str(tile.get("terrain", ""))) != "plain":
                continue
            if tile.get("improvement", null) != null or tile.get("crop_bred", null) != null:
                continue
            if bool(tile.get("has_town", false)) or bool(tile.get("decorative", false)):
                continue
            tile["cover"] = "none"
            tile["resource"] = null
            tile.erase("quality")
            tile["pre_floodplain_terrain"] = str(tile.get("terrain", ""))
            tile["terrain"] = "temperate_floodplain"
            main_map._apply_improvement(r, c, IMP, CROP)
            return {"row": r, "col": c}
    return {}


func _test_dam_converts_raised_fields(main_map, gdata, state: Dictionary) -> void:
    var hex := _make_floodplain_with_raised_fields(main_map, gdata)
    if hex.is_empty():
        check(false, "the generated map must have a plain hex to flood", state)
        return

    var tile = main_map.tile_data[hex.row][hex.col]
    check(str(tile.get("improvement", "")) == IMP,
        "raised fields stand on the floodplain before the dam", state)
    check(str(tile.get("crop_bred", "")) == CROP,
        "the bred crop survives on the raised fields", state)

    main_map._apply_improvement(hex.row, hex.col, DAM)

    check(str(tile.get("second_improvement", "")) == DAM,
        "the dam occupies the second layer", state)
    check(str(tile.get("improvement", "")) == "farm",
        "raised fields degrade into a farm when the dam drains the floodplain", state)
    check(str(tile.get("crop_bred", "")) == CROP,
        "the bred crop survives the conversion into a farm", state)
    check(not gdata.terrain_family(str(tile.get("terrain", ""))) == "floodplain",
        "the dam restores the drained terrain", state)


func _test_dam_demolish_destroys_improvement(main_map, gdata, state: Dictionary) -> void:
    var hex := _make_floodplain_with_raised_fields(main_map, gdata)
    if hex.is_empty():
        check(false, "the generated map must have a plain hex to flood", state)
        return

    main_map._apply_improvement(hex.row, hex.col, DAM)
    var tile = main_map.tile_data[hex.row][hex.col]
    check(str(tile.get("second_improvement", "")) == DAM,
        "the dam stands before the demolition", state)

    main_map._on_build_completed(hex.row, hex.col, "demolish_second_improvement", null)

    check(tile.get("second_improvement", null) == null,
        "the demolition removes the dam", state)
    check(tile.get("improvement", null) == null,
        "the flood destroys the ordinary improvement on the cell", state)
    check(tile.get("crop_bred", null) == null,
        "the flood destroys the bred crop of the improvement", state)
    check(gdata.terrain_family(str(tile.get("terrain", ""))) == "floodplain",
        "the gone dam lets the floodplain return", state)


func check(condition: bool, message: String, state: Dictionary) -> void:
    if not condition:
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)
        state["failed"] = true

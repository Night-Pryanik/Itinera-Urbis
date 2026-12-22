extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# The unique lakes must stand on dry land and keep clear of the water around them.
# The synthetic maps make the old failure deterministic: the old placement took
# whatever hex it drew, so it always put a lake into the sea or onto a shore.
const ROWS := 15
const COLS := 15
const CITY_ROW := 7
const CITY_COL := 7
const SEED := 20261222

var _gdata = null

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var state := {"failed": false}
    await process_frame
    get_root().get_node("SaveManager").new_game()
    _gdata = get_root().get_node("GameData")

    if WATCHDOG.wants_case("all_sea"):
        _test_all_sea(state)
    if WATCHDOG.wants_case("water_ring"):
        _test_water_ring(state)
    if WATCHDOG.wants_case("dry_inland"):
        _test_dry_inland(state)

    WATCHDOG.report_skipped()
    if state["failed"]:
        print("UNIQUE TERRAIN TEST FAILED")
        quit(1)
    else:
        print("UNIQUE TERRAIN TEST OK")
        quit(0)

# --- the scenarios -----------------------------------------------------------

func _test_all_sea(state: Dictionary) -> void:
    var tiles := _grid("sea")
    _place(tiles)
    var found := _count(tiles)
    check(found.is_empty(), "unique lakes were placed in the sea: %s" % str(found), state)

# Every land hex of this map touches the sea, so no cluster may be accepted.
func _test_water_ring(state: Dictionary) -> void:
    var tiles := _grid("checker")
    _place(tiles)
    var found := _count(tiles)
    check(found.is_empty(), "a unique lake touches the sea: %s" % str(found), state)

# On dry land all the types are still placed, and their clusters do not touch
# each other (the lakes are impassable to the placement check as well).
func _test_dry_inland(state: Dictionary) -> void:
    var tiles := _grid("plain")
    _place(tiles)
    var found := _count(tiles)
    var ids := _unique_ids()
    check(found.size() == ids.size(),
            "a dry map skipped a unique type: %s" % str(found), state)
    for terrain_id in ids:
        check(int(found.get(terrain_id, 0)) > 0,
                "the unique type %s was not placed on dry land" % terrain_id, state)
    _check_no_water_contact(tiles, state)

# --- the helpers -------------------------------------------------------------

func _grid(mode: String) -> Array:
    var tiles: Array = []
    for row in range(ROWS):
        var data_row: Array = []
        for col in range(COLS):
            var terrain := "plain"
            if mode == "sea":
                terrain = "sea"
            elif mode == "checker" and (row + col) % 2 == 0:
                terrain = "sea"
            if row == CITY_ROW and col == CITY_COL:
                terrain = "plain"
            data_row.append({"terrain": terrain, "cover": "none", "improvement": null})
        tiles.append(data_row)
    return tiles

func _place(tiles: Array) -> void:
    var generator = load("res://scripts/map_generator.gd").new()
    generator.log_stages = false
    seed(SEED)
    generator.place_unique_terrains(tiles, ROWS, COLS, CITY_ROW, CITY_COL)
    generator.free()

func _unique_ids() -> Array[String]:
    var ids: Array[String] = []
    for terrain_id in _gdata.terrains.keys():
        if bool(_gdata.terrains[terrain_id].get("unique", false)):
            ids.append(str(terrain_id))
    return ids

func _count(tiles: Array) -> Dictionary:
    var ids := _unique_ids()
    var found := {}
    for row in range(ROWS):
        for col in range(COLS):
            var terrain_id := str(tiles[row][col].get("terrain", ""))
            if not ids.has(terrain_id):
                continue
            found[terrain_id] = int(found.get(terrain_id, 0)) + 1
    return found

func _is_water_barrier(terrain_id: String) -> bool:
    if not _gdata.terrains.has(terrain_id):
        return false
    return int(_gdata.terrains[terrain_id].get("move_cost", 1)) >= 999

func _check_no_water_contact(tiles: Array, state: Dictionary) -> void:
    var ids := _unique_ids()
    var hex_utils = load("res://scripts/HexUtils.gd")
    for row in range(ROWS):
        for col in range(COLS):
            var terrain_id := str(tiles[row][col].get("terrain", ""))
            if not ids.has(terrain_id):
                continue
            for neighbor in hex_utils.get_neighbors_odd_r(row, col, ROWS, COLS):
                var neighbor_id := str(tiles[neighbor.row][neighbor.col].get("terrain", ""))
                if neighbor_id == terrain_id:
                    continue
                check(not _is_water_barrier(neighbor_id),
                        "the lake at (%d,%d) touches %s at (%d,%d)" %
                        [row, col, neighbor_id, neighbor.row, neighbor.col], state)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if not condition:
        state["failed"] = true
        print("FAIL: ", message)

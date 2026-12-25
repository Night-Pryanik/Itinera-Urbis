# Headless test for the "near_river" spawn condition:
#   godot --headless --path . --script res://tests/test_near_river_spawn.gd
#
# The rivers and the floodplains along them are carved BEFORE the resources are placed,
# so the resources with the near_river condition (clay, rice, taro, jute, the platinum
# placer) spawn on the riverbanks. The test checks:
#   - the geometric condition: a hex with river_edges passes near_river, a hex without
#     them does not (the plain, the floodplain and the swamp branches of clay);
#   - the food-plant guarantee (ensure_food_plant) respects spawn_conditions: with only a
#     river plant left it places it only on a hex with river_edges and places nothing when
#     the Ring has no river;
#   - on a generated map every resource with spawn_conditions satisfies its geometric
#     conditions, every specimen of the river plants stands by a river, and the river
#     resources actually appear (the map is searched over a few seeds for one that holds
#     all four of them).
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const ROWS := 11
const COLS := 11
const CITY_ROW := 5
const CITY_COL := 5
const RIVER_PLANTS := ["rice_field", "taro_field", "jute_field"]
const RIVER_RESOURCES := ["clay_deposit", "rice_field", "taro_field", "jute_field", "platinum_placer"]
const SEED_ATTEMPTS := [111, 333, 444, 112, 113, 114]

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    get_root().get_node("SaveManager").new_game()
    var gd = get_root().get_node("GameData")
    _test_condition(gd)
    _test_food_plant_guarantee(gd)
    await _test_generated_map(gd)
    WATCHDOG.report_skipped()
    print("NEAR RIVER SPAWN TEST FAILED" if _failed else "NEAR RIVER SPAWN TEST OK")
    quit(1 if _failed else 0)

func _test_condition(gd: Node) -> void:
    var helpers = load("res://scripts/map_helpers.gd")
    var rice: Dictionary = gd.raw_resources.get("rice_field", {})
    var clay: Dictionary = gd.raw_resources.get("clay_deposit", {})
    _check(not rice.is_empty() and not clay.is_empty(), "the river resources exist in the data")
    var floodplain_id := _terrain_of_family(gd, "floodplain")
    var swamp_id := _terrain_of_family(gd, "swamp")
    _check(floodplain_id != "" and swamp_id != "", "the floodplain and the swamp terrains exist")
    var grid := [
        [{"terrain": "plain", "cover": "none", "resource": null},
         {"terrain": "plain", "cover": "none", "resource": null, "river_edges": [0]}],
        [{"terrain": floodplain_id, "cover": "none", "resource": null},
         {"terrain": floodplain_id, "cover": "none", "resource": null, "river_edges": [0]}],
        [{"terrain": swamp_id, "cover": "none", "resource": null},
         {"terrain": swamp_id, "cover": "none", "resource": null, "river_edges": [0]}],
    ]
    _check(not helpers.is_hex_conditions_met(grid, 0, 0, rice), "rice needs a river")
    _check(helpers.is_hex_conditions_met(grid, 0, 1, rice), "rice fits a plain by a river")
    _check(not helpers.is_hex_conditions_met(grid, 1, 0, rice), "rice needs a river on a floodplain")
    _check(helpers.is_hex_conditions_met(grid, 1, 1, rice), "rice fits a floodplain by a river")
    _check(not helpers.is_hex_conditions_met(grid, 0, 0, clay), "clay needs a river on a plain")
    _check(helpers.is_hex_conditions_met(grid, 0, 1, clay), "clay fits a plain by a river")
    _check(not helpers.is_hex_conditions_met(grid, 1, 0, clay), "clay needs a river on a floodplain")
    _check(helpers.is_hex_conditions_met(grid, 1, 1, clay), "clay fits a floodplain by a river")
    _check(helpers.is_hex_conditions_met(grid, 2, 0, clay), "clay fits a swamp without a river")

func _test_food_plant_guarantee(gd: Node) -> void:
    var helpers = load("res://scripts/map_helpers.gd")
    var city = get_root().get_node("CityData")
    var hidden := {}
    for res_id in gd.raw_resources.keys():
        if res_id == "rice_field":
            continue
        if gd.raw_resources[res_id].get("group") == "food_plants":
            hidden[res_id] = gd.raw_resources[res_id]
            gd.raw_resources.erase(res_id)
    var had_irrigation: bool = city.is_tech_unlocked("irrigation")
    if not had_irrigation:
        city.unlocked_technologies.append("irrigation")

    var dry := _plain_grid()
    var returned: String = helpers.ensure_food_plant(dry, 0, ROWS - 1, 0, COLS - 1, CITY_ROW, CITY_COL)
    _check(returned == "" and _food_plant_count(gd, dry) == 0,
            "a river plant is not forced onto a Ring without a river")

    var wet := _plain_grid()
    wet[2][2]["river_edges"] = [0]
    returned = helpers.ensure_food_plant(wet, 0, ROWS - 1, 0, COLS - 1, CITY_ROW, CITY_COL)
    _check(returned == "plain" and wet[2][2]["resource"] == "rice_field",
            "a river plant is guaranteed on the hex with a river")
    _check(_food_plant_count(gd, wet) == 1, "exactly one food plant is spawned")

    if not had_irrigation:
        city.unlocked_technologies.erase("irrigation")
    for res_id in hidden:
        gd.raw_resources[res_id] = hidden[res_id]

func _test_generated_map(gd: Node) -> void:
    var helpers = load("res://scripts/map_helpers.gd")
    var city = get_root().get_node("CityData")
    var save_manager = get_root().get_node("SaveManager")
    var chosen := false
    for seed_val in SEED_ATTEMPTS:
        save_manager.new_game()
        city.world_seed = seed_val
        var main_map = load("res://scenes/MainMap.tscn").instantiate()
        get_root().add_child(main_map)
        for _i in range(6):
            await process_frame
        while bool(main_map.world_generating):
            await process_frame
        var tile_data: Array = main_map.tile_data
        var rows: int = main_map.map_rows
        var cols: int = main_map.map_cols
        var counts := {}
        for rid in RIVER_RESOURCES:
            counts[rid] = 0
        var violations := 0
        var floodplains := 0
        for r in range(rows):
            for c in range(cols):
                var tile: Dictionary = tile_data[r][c]
                if gd.terrain_family(str(tile.get("terrain", ""))) == "floodplain":
                    floodplains += 1
                var res = tile.get("resource", null)
                if res == null or not gd.raw_resources.has(res):
                    continue
                var rdata: Dictionary = gd.raw_resources[res]
                if not rdata.get("spawn_conditions", []).is_empty():
                    if not helpers.is_hex_conditions_met(tile_data, r, c, rdata):
                        violations += 1
                        _check(false, "resource '%s' at (%d,%d) violates its spawn_conditions" % [res, r, c])
                if counts.has(res):
                    counts[res] += 1
                    var near: bool = tile.get("river_edges", []).size() > 0
                    if res in RIVER_PLANTS or res == "platinum_placer":
                        _check(near, "%s at (%d,%d) must stand by a river" % [res, r, c])
                    else:
                        var on_swamp: bool = gd.terrain_family(str(tile.get("terrain", ""))) == "swamp"
                        _check(near or on_swamp, "clay at (%d,%d) must stand by a river or on a swamp" % [r, c])
        _check(violations == 0, "seed %d: no resource violates its spawn_conditions" % seed_val)
        var all_found := true
        for rid in RIVER_RESOURCES:
            if int(counts[rid]) <= 0:
                all_found = false
        if all_found and not chosen:
            chosen = true
            _check(floodplains > 0, "seed %d: the map has floodplains" % seed_val)
            print("near_river spawn: seed ", seed_val, " counts ", counts, ", floodplains ", floodplains)
        main_map.free()
        await process_frame
        if chosen:
            break
    _check(chosen, "a generated map holds clay, rice, taro, jute and the platinum placer on the riverbanks")

func _plain_grid() -> Array:
    var grid: Array = []
    for r in range(ROWS):
        var row: Array = []
        for c in range(COLS):
            row.append({"terrain": "plain", "cover": "none", "resource": null})
        grid.append(row)
    return grid

func _food_plant_count(gd: Node, grid: Array) -> int:
    var n := 0
    for r in range(grid.size()):
        for c in range(grid[r].size()):
            var res = grid[r][c]["resource"]
            if res != null and gd.raw_resources.get(res, {}).get("group") == "food_plants":
                n += 1
    return n

func _terrain_of_family(gd: Node, family: String) -> String:
    for tid in gd.terrains:
        if gd.terrain_family(str(tid)) == family:
            return str(tid)
    return ""

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

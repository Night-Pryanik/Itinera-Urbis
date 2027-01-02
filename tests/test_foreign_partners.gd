# Headless test of the foreign partners (see scripts/foreign_partner_manager.gd):
#   godot --headless --path . --script res://tests/test_foreign_partners.gd
#
# The map is a small synthetic grid, so the test does not generate the world. Checks:
#
#   1. The count is clamped to the bounds of game_balance.json (foreign_trade block).
#   2. A resource inside a town ring is not unique: no partner sells it.
#   3. The unique resources (outside every ring) are dealt among the partners: each one is
#      the share of exactly one partner, and each partner gets one when there are enough.
#   4. A partner sells its share: the share is in its sell pool.
#   5. The voyage time of every partner lies in the range of the balance file.
#   6. The same seed gives the same partners; the save round trip keeps them.
#   7. Fewer unique resources than partners: the extra partners are created, and empty.
#   8. A game loaded in another era gets the pools of its era (refresh_pools).
#   9. No partner takes the name of the player's city.
#  10. Every good of a partner's pools has a quality level (the raw goods too).
#  11. The mode of a partner: the share of the sea on the map sets the share of sea partners,
#      the land partners never fall below foreign_partner_land_min, and a city with no land
#      path to the edge of the map gets sea partners only.
extends SceneTree

# The script is loaded at run time: a preloaded script is compiled before the autoloads exist,
# and it uses GameData.
const WATCHDOG = preload("res://tests/watchdog.gd")

var partner_script = null

var _failed := false


# The autoloads are registered only when _initialize runs: _init is too early for GameData.
func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")


func _run() -> void:
    await process_frame
    var gdata = get_root().get_node("GameData")
    gdata.load_all_data()
    # The autoload is looked up at run time: this file is compiled before the autoloads exist.
    partner_script = load("res://scripts/foreign_partner_manager.gd")
    var balance: Dictionary = gdata.game_balance
    var count_min := int(balance.get("foreign_partner_count_min", 4))
    var minutes_min := float(balance.get("foreign_voyage_minutes_min", 5.0))
    var minutes_max := float(balance.get("foreign_voyage_minutes_max", 10.0))

    var tiles := _grid_map()
    var towns := _towns()

    # 1. Clamping: a request below the minimum gives the minimum.
    var manager = partner_script.new()
    manager.generate(tiles, towns, 1, 4242, 0)
    check(manager.get_partners().size() == count_min,
            "a count below the minimum is clamped to %d" % count_min)

    # 3. Four unique resources and four partners: one each.
    manager.generate(tiles, towns, 4, 4242, 0)
    var partners: Array = manager.get_partners()
    check(partners.size() == 4, "four partners are created")

    var ids := {}
    for partner in partners:
        ids[str(partner["id"])] = true
    check(ids.size() == 4, "partner ids are unique")

    var dealt := {}
    for partner in partners:
        var share: Array = partner["base_ids"]
        check(share.size() == 1, "each partner gets one unique resource (%s)" % str(partner["id"]))
        for pid in share:
            dealt[str(pid)] = dealt.get(str(pid), 0) + 1
    check(dealt.keys().size() == 4, "the four unique resources are all dealt")
    for pid in dealt:
        check(int(dealt[pid]) == 1, "unique resource %s is dealt once" % pid)

    # 2. The resource of the ring is never sold by a partner.
    for partner in partners:
        check(not (partner["base_ids"] as Array).has("ring_ore"),
                "a ringed resource is not a share of %s" % str(partner["id"]))
        check(not (partner["sell_pool"] as Array).has("ring_ore"),
                "a ringed resource is not in the sell pool of %s" % str(partner["id"]))

    # 4. The share is in the sell pool of the partner.
    for partner in partners:
        for pid in partner["base_ids"]:
            check((partner["sell_pool"] as Array).has(pid),
                    "the share %s is in the sell pool of %s" % [pid, str(partner["id"])])

    # 5. Voyage times in range.
    for partner in partners:
        var minutes := float(partner["voyage_minutes"])
        check(minutes >= minutes_min - 0.001 and minutes <= minutes_max + 0.001,
                "voyage time of %s is in the balance range" % str(partner["id"]))

    # 6. Determinism and the save round trip.
    var first := JSON.stringify(manager.serialize())
    manager.generate(tiles, towns, 4, 4242, 0)
    check(JSON.stringify(manager.serialize()) == first, "the same seed gives the same partners")

    var restored = partner_script.new()
    restored.deserialize(JSON.parse_string(JSON.stringify(manager.serialize())))
    check(JSON.stringify(restored.serialize()) == first, "the save round trip keeps the partners")

    # 6b. Pools are rebuilt for the current era after a load: era 0 keeps the partners intact,
    # and a later era recomputes the same partners without losing any of them.
    var before_refresh := JSON.stringify(manager.get_partners())
    manager.refresh_pools(0)
    check(JSON.stringify(manager.get_partners()) == before_refresh,
            "refreshing the pools at era 0 keeps the partners unchanged")
    manager.refresh_pools(3)
    check(manager.get_partners().size() == 4,
            "refreshing the pools at a later era keeps the partners")

    # 6b2. Every good of a partner's pools has a quality level, the raw goods too: a good with no
    # level would be priced at the plain level whatever its quality is. Checked after the refresh.
    for partner in manager.get_partners():
        var levels: Dictionary = partner["quality"]
        var missing := 0
        for pid in (partner["sell_pool"] as Array) + (partner["buy_pool"] as Array):
            if not levels.has(str(pid)):
                missing += 1
        check(missing == 0, "every good of the partner %s has a quality level" % str(partner["id"]))

    # 6c. A game saved in era 0 and loaded in era 2 gets the pools of era 2 (the era gate of the
    # trade), exactly as a partner generated in era 2 would have them.
    var fresh_late = partner_script.new()
    fresh_late.generate(tiles, towns, 4, 4242, 2)
    var saved_early = partner_script.new()
    saved_early.generate(tiles, towns, 4, 4242, 0)
    var loaded_late = partner_script.new()
    loaded_late.deserialize(JSON.parse_string(JSON.stringify(saved_early.serialize())))
    loaded_late.refresh_pools(2)
    check(JSON.stringify(_pools_of(loaded_late)) == JSON.stringify(_pools_of(fresh_late)),
            "a loaded game gets the pools of its current era")

    # 6e. Every partner wants the carrier goods of the distant trade: at the medieval era the
    # cog and the draft wagon are on the buy pool of every partner (a partner that produces
    # the good itself has it on sale instead), so the city can export them; at era 0 the
    # goods of the later era are not wanted yet.
    for partner in fresh_late.get_partners():
        for item in ["cog", "draft_wagon"]:
            var sells: bool = (partner["sell_pool"] as Array).has(item)
            var buys: bool = (partner["buy_pool"] as Array).has(item)
            check(sells != buys,
                    "the partner %s trades the carrier good %s in one direction" % [str(partner["id"]), item])
    var era_zero = partner_script.new()
    era_zero.generate(tiles, towns, 4, 4242, 0)
    for partner in era_zero.get_partners():
        check(not (partner["buy_pool"] as Array).has("cog")
                and not (partner["buy_pool"] as Array).has("draft_wagon"),
                "the carrier goods of a later era are not wanted at era 0")

    # 6d. The city of the player is never the name of a partner, even if it is a name of the list.
    var city_data = get_root().get_node("CityData")
    var gd = get_root().get_node("GameData")
    var saved_city_name: String = city_data.city_name
    if not gd.city_names.is_empty():
        var own_name := str(gd.city_names[0])
        city_data.city_name = own_name
        var named = partner_script.new()
        named.generate(tiles, towns, 12, 4242, 0)
        var clashes := 0
        for partner in named.get_partners():
            if str(partner["name"]) == own_name:
                clashes += 1
        check(clashes == 0, "no partner takes the name of the player's city")
    city_data.city_name = saved_city_name

    # 7. Fewer unique resources than partners: the extra partners are empty, nothing fails.
    var sparse := _grid_map_with_one_free()
    var few = partner_script.new()
    few.generate(sparse, towns, 4, 99, 0)
    check(few.get_partners().size() == 4, "the partners are created even without unique resources")
    var empty_count := 0
    for partner in few.get_partners():
        if (partner["base_ids"] as Array).is_empty():
            empty_count += 1
    check(empty_count == 3, "three partners stay empty with one unique resource")

    # 11. The modes of the partners.
    for partner in manager.get_partners():
        check(str(partner.get("mode", "")) == "land",
                "an all-land map gives land partners only")

    var land_min := int(balance.get("foreign_partner_land_min", 2))
    var mostly_land = partner_script.new()
    mostly_land.generate(_grid_map_with_sea(_SEA_EIGHT), towns, 4, 4242, 0, 2, 2)
    check(_count_mode(mostly_land.get_partners(), "sea") == 1
            and _count_mode(mostly_land.get_partners(), "land") == 3,
            "a map with a third of sea gives one sea partner of four")

    var mostly_sea = partner_script.new()
    mostly_sea.generate(_grid_map_mostly_sea(), towns, 4, 4242, 0, 2, 2)
    check(_count_mode(mostly_sea.get_partners(), "sea") == 4 - land_min
            and _count_mode(mostly_sea.get_partners(), "land") == land_min,
            "a mostly sea map keeps the minimum of land partners")

    var ring: Array = []
    for n in HexUtils.get_neighbors_odd_r(2, 2, 5, 5):
        ring.append([n.row, n.col])
    var island := _grid_map_with_sea(ring)
    var island_no_coords = partner_script.new()
    island_no_coords.generate(island, towns, 4, 4242, 0)
    check(_count_mode(island_no_coords.get_partners(), "sea") == 1,
            "without the city hex only the share of the sea counts")
    var island_city = partner_script.new()
    island_city.generate(island, towns, 4, 4242, 0, 2, 2)
    check(_count_mode(island_city.get_partners(), "sea") == 4
            and _count_mode(island_city.get_partners(), "land") == 0,
            "a city cut off from the edge of the map by water has sea partners only")

    var modes_first := JSON.stringify(mostly_land.serialize())
    mostly_land.generate(_grid_map_with_sea(_SEA_EIGHT), towns, 4, 4242, 0, 2, 2)
    check(JSON.stringify(mostly_land.serialize()) == modes_first,
            "the same seed gives the same modes")
    var modes_restored = partner_script.new()
    modes_restored.deserialize(JSON.parse_string(modes_first))
    check(JSON.stringify(modes_restored.serialize()) == modes_first,
            "the save round trip keeps the modes")

    _finish()


# Eight sea hexes of the 5x5 grid (32% of the map), none of them a unique resource.
const _SEA_EIGHT := [[0, 1], [0, 2], [0, 3], [1, 0], [1, 4], [2, 0], [2, 4], [3, 0]]
# The 5x5 map with sea everywhere except a land corridor from the city (2,2) to the edge.
func _grid_map_mostly_sea() -> Array:
    var tiles := _grid_map()
    for row in range(5):
        for col in range(5):
            if (row == 2 and col == 2) or (row == 1 and col == 2) or (row == 0 and col == 2):
                continue
            tiles[row][col]["terrain"] = "sea"
    return tiles


# The 5x5 map with the given hexes turned into sea.
func _grid_map_with_sea(sea_hexes: Array) -> Array:
    var tiles := _grid_map()
    for hex in sea_hexes:
        tiles[int(hex[0])][int(hex[1])]["terrain"] = "sea"
    return tiles


func _count_mode(partners: Array, mode: String) -> int:
    var count := 0
    for partner in partners:
        if str(partner.get("mode", "")) == mode:
            count += 1
    return count


# A 5x5 map: the ring of the town covers the centre and its neighbours, and one resource lies
# inside the ring. Four resources lie outside it, in the corners.
func _grid_map() -> Array:
    var tiles: Array = []
    for row in range(5):
        var line: Array = []
        for col in range(5):
            line.append({"resource": ""})
        tiles.append(line)
    tiles[2][2]["resource"] = "ring_ore"
    tiles[0][0]["resource"] = "free_ore_a"
    tiles[4][4]["resource"] = "free_ore_b"
    tiles[0][4]["resource"] = "free_ore_c"
    tiles[4][0]["resource"] = "free_ore_d"
    return tiles


func _grid_map_with_one_free() -> Array:
    var tiles := _grid_map()
    tiles[4][4]["resource"] = ""
    tiles[0][4]["resource"] = ""
    tiles[4][0]["resource"] = ""
    return tiles


func _towns() -> Array:
    return [{
        "name": "Testtown",
        "influence_hexes": [
            {"row": 2, "col": 2}, {"row": 1, "col": 2}, {"row": 3, "col": 2},
            {"row": 2, "col": 1}, {"row": 2, "col": 3},
        ],
    }]


func _pools_of(manager) -> Array:
    var result: Array = []
    for partner in manager.get_partners():
        result.append([partner["sell_pool"], partner["buy_pool"], partner["quality"]])
    return result


func check(cond: bool, msg: String) -> void:
    if not cond:
        print("ASSERT FAILED: ", msg)
        _failed = true


func _finish() -> void:
    if _failed:
        print("FOREIGN PARTNERS TEST FAILED")
        quit(1)
    else:
        print("FOREIGN PARTNERS TEST OK")
        quit(0)

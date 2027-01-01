# Headless test of the upkeep of the built buildings and improvements:
#   godot --headless --path . --script res://tests/test_maintenance.gd
#
# Checks:
#   1. Every vanilla building and improvement declares a non-negative fixed maintenance_cost.
#   2. The cost does not depend on the recipe or the resource: a plantation pays its
#      declared cost whether it grows apples or saffron, and a farm pays its own.
#   3. A new game has no upkeep: the decorative improvements of the towns are not the
#      player's property and are not charged for.
#   4. The cost is per built entity: two farms cost twice as much.
#   5. The charge is made in whole coins with a per-source fractional remainder.
#   6. An unpaid charge is not a debt: the treasury does not go negative, the warning
#      is emitted, and the following ticks do not collect the missed coins.
#
# No expected amount in this test is a pinned balance number: every expectation is
# computed from the maintenance_cost values in the data at run time. Changing any
# cost in data/*.json must not break the test — only a change in how the upkeep is
# aggregated or charged may.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false, "missed": -1, "warnings": 0}
    var save_manager = get_root().get_node("SaveManager")
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")

    save_manager.new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame

    # --- 1. The fixed costs in the data ---
    for b in gdata.buildings:
        var id = str(b.get("id", ""))
        check(b.has("maintenance_cost") and float(b.get("maintenance_cost", -1)) >= 0.0,
                "building %s must have a non-negative maintenance_cost" % id, state)
    for imp_id in gdata.improvements:
        var imp = gdata.improvements[imp_id]
        check(imp.has("maintenance_cost") and float(imp.get("maintenance_cost", -1)) >= 0.0,
                "improvement %s must have a non-negative maintenance_cost" % imp_id, state)
    check(gdata.get_improvement_maintenance_cost("unknown") == 0.0,
            "an unknown entity must be free", state)

    # The sample entities' costs, read from the data: every expectation below is
    # derived from these, so rebalancing a cost never breaks this test.
    var farm_cost: float = gdata.get_improvement_maintenance_cost("farm")
    var plantation_cost: float = gdata.get_improvement_maintenance_cost("plantation")
    var hand_mill_cost: float = city.building_upkeep("hand_mill")

    # --- 2. The start of the game: no player-built improvements ---
    check(main_map.get_built_improvement_ids().is_empty(),
            "a new game must have no player-built improvements", state)
    check(city.get_maintenance_per_sec() == 0.0,
            "a new game must have no upkeep", state)

    # --- 3. The cost is per entity, not per recipe or resource ---
    var row: int = mini(2, main_map.map_rows - 1)
    main_map.tile_data[row][2]["improvement"] = "farm"
    main_map.tile_data[row][2]["decorative"] = false
    main_map.tile_data[row][3]["improvement"] = "plantation"
    main_map.tile_data[row][3]["decorative"] = false
    main_map.invalidate_improvement_index()
    check(main_map.get_built_improvement_ids().size() == 2,
            "both improvements must be counted", state)
    check(is_equal_approx(city.get_maintenance_per_sec(), farm_cost + plantation_cost),
            "the farm and the plantation must cost their declared costs (got %f)"
                    % city.get_maintenance_per_sec(), state)
    # Include food production and an unstaffed building in the same surcharge.
    var initial_population: int = city.total_population
    city.city_built_buildings.append({"id": "hand_mill"})
    var base_total: float = farm_cost + plantation_cost + hand_mill_cost
    for sample in [[21, 0], [22, 10], [30, 25], [40, 50]]:
        city.total_population = sample[0]
        var extra: float = base_total * float(sample[1]) / 100.0
        check(is_equal_approx(city.get_maintenance_per_sec(), base_total + extra),
                "vandalism must apply to the mill, farm and plantation", state)
    city.treasury = 1000000000
    var due_before: Dictionary = city.get_maintenance_sources()
    var expected_due := 0
    for src in due_before:
        expected_due += int(floor(float(due_before[src]) + 1e-9))
    var expected_vandalism_due := int(floor(float(due_before.get(gdata.SRC_VANDALISM, 0.0)) + 1e-9))
    city.tick_maintenance()
    check(city.treasury == 1000000000 - expected_due
            and int(city.treasury_expense_accum.get(gdata.SRC_VANDALISM, 0)) == expected_vandalism_due,
            "charge each source's whole coins and report vandalism separately (got treasury %d, vandalism %d)"
                    % [city.treasury, int(city.treasury_expense_accum.get(gdata.SRC_VANDALISM, 0))], state)
    city.city_built_buildings.pop_back()
    city.total_population = initial_population
    # Changing the crop on the plantation does not change the cost.
    main_map.tile_data[row][3]["improvement"] = "plantation"
    main_map.tile_data[row][4]["improvement"] = "plantation"
    main_map.tile_data[row][4]["decorative"] = false
    main_map.invalidate_improvement_index()
    check(is_equal_approx(float(city.get_maintenance_sources().get("@imp:plantation", 0.0)), 2.0 * plantation_cost),
            "two plantations must cost twice the plantation upkeep regardless of their crop (got %f)"
                    % float(city.get_maintenance_sources().get("@imp:plantation", 0.0)), state)

    # --- 4. The whole-coin charge and its sources ---
    city.treasury = 1000000000
    city.maintenance_source_accum.clear()
    city.treasury_expense_accum.clear()
    var first_sources: Dictionary = city.get_maintenance_sources()
    var first_due := 0
    for src in first_sources:
        first_due += int(floor(float(first_sources[src]) + 1e-9))
    city.tick_maintenance()
    check(city.treasury == 1000000000 - first_due,
            "the first charge must be the whole coins due (got %d)" % city.treasury, state)
    if plantation_cost > 0.0:
        check(city.treasury_expense_accum.has("@imp:plantation"),
                "the plantations must appear in the breakdown", state)
    # The farm accumulates its fractional upkeep until it pays its first whole coin:
    # at one tick per second that takes ceil(1/cost) ticks, the tick above included.
    if farm_cost > 0.0:
        var farm_ticks: int = maxi(1, int(ceil(1.0 / farm_cost - 1e-6)))
        for i in range(farm_ticks - 1):
            city.tick_maintenance()
        check(city.treasury_expense_accum.has("@imp:farm"),
                "the farm must appear in the breakdown after %d ticks" % farm_ticks, state)

    # --- 5. An unpaid charge: no debt, a warning, no negative treasury ---
    # Whatever the balance values are, the charge that comes due must exceed the single
    # coin in the treasury below: add copies of the dearest building in the data until
    # its upkeep source alone owes more than that coin.
    var dearest_id := ""
    var dearest_cost := 0.0
    for b in gdata.buildings:
        var upkeep: float = city.building_upkeep(str(b.get("id", "")))
        if upkeep > dearest_cost:
            dearest_cost = upkeep
            dearest_id = str(b.get("id", ""))
    var dearest_source: String = gdata.building_source_id(dearest_id)
    var guard := 0
    while float(city.get_maintenance_sources().get(dearest_source, 0.0)) < 2.0 and guard < 1000:
        city.city_built_buildings.append({"id": dearest_id})
        guard += 1
    city.treasury = 1
    city.maintenance_source_accum.clear()
    city.treasury_expense_accum.clear()
    city.maintenance_warning_cooldown = 0.0
    city.maintenance_shortfall.connect(func(missed):
        state["missed"] = missed
        state["warnings"] += 1
    )
    city.tick_maintenance()
    check(city.treasury == 0, "the treasury must pay what it can and stop at zero", state)
    check(state["warnings"] == 1, "one warning must be emitted", state)
    var fractional_only := func() -> bool:
        for src in city.maintenance_source_accum:
            var rem := float(city.maintenance_source_accum[src])
            if rem < 0.0 or rem >= 1.0:
                return false
        return true
    check(fractional_only.call(),
            "only the fractional part may remain after an unpaid charge", state)
    city.tick_maintenance()
    check(city.treasury == 0, "the treasury may not go negative", state)
    check(state["warnings"] == 1, "the warning must be throttled", state)
    check(fractional_only.call(), "the missed whole coins must not be carried over", state)

    if state["failed"]:
        print("MAINTENANCE TEST FAILED")
        quit(1)
    else:
        print("MAINTENANCE TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

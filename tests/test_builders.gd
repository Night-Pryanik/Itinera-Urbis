# Headless test of the builder profession: the builders of the staffed Builder's Yards
# raise the city's buildings while the citizens raise the yard and the carpenter's house;
# an unstaffed yard supplies nothing, and the supplies of the builder (binders and tools)
# raise the builders' labour through the virtual yield "construction_work".
#   godot --headless --path . --script res://tests/test_builders.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state := {"failed": false}
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")

    # A famine death would change the population under the checks.
    city.food_consumption_enabled = false
    city.food_per_citizen = 0
    city.city_food_pool.clear()
    city.total_population = 8
    city.idle_population = 8
    city.city_built_buildings = []
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.do_tick()
    check(absf(city.builder_construction_share) < 0.0001,
            "a city without a Builder's Yard must have no builder bonus", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.0),
            "a city without builders must build at base speed", state)

    # --- The data of the branch ---
    check(gdata.professions.has("builder"), "the profession \"builder\" must exist", state)
    var yard: Dictionary = gdata.get_building_data("builders_yard")
    check(not yard.is_empty(), "the building \"builders_yard\" must exist", state)
    check(str(yard.get("profession", "")) == "builder",
            "the Builder's Yard must employ the builder", state)
    check(str(yard.get("unlock_tech", "")) == "",
            "the Builder's Yard must be available from the start, without masonry", state)
    var yard_bundles: Array = gdata.parse_additional_cost(yard.get("additional_cost", []))
    check(yard_bundles.size() == 1 and (yard_bundles[0] as Dictionary).has("planks"),
            "the first yard must cost planks only, before any mason exists", state)
    check((yard.get("default_recipes", []) as Array).has("construction_work"),
            "the Builder's Yard must start with the construction work recipe", state)
    var recipe: Dictionary = gdata.get_craft("construction_work")
    check(not recipe.is_empty(), "the recipe \"construction_work\" must exist", state)
    check(int(recipe.get("display_result", {}).get("construction_work", 0)) == 4,
            "the construction work must give 4 units of the virtual yield", state)
    check(str(recipe.get("unlock_tech", "")) == "",
            "the construction work must be available from the start", state)
    check(gdata.is_virtual_product("construction_work"),
            "construction work must be a virtual product", state)
    check(not yard.get("additional_yield", {}).has("construction_work"),
            "the building must not grant passive construction work", state)
    check(not city.is_builder_built("builders_yard") and not city.is_builder_built("carpenter_house"),
            "the citizens must raise the first yard and the carpenter's house", state)
    check(city.is_builder_built("hand_mill"),
            "the builders must raise every other building", state)
    check(is_equal_approx(city.get_building_labor("builders_yard"),
            city.get_total_labor() * city.get_construction_speed_multiplier()),
            "the first yard must draw the citizens' labour", state)

    var binders: Array = gdata.product_groups.get("construction_binders", [])
    check(binders.has("cement_concrete"), "cement concrete must be a builder supply", state)
    var cons: Array = gdata.get_profession_consumption("builder", "builders_yard")
    var binder_rule: Dictionary = {}
    var tool_rule: Dictionary = {}
    for entry in cons:
        if str(entry.get("display_key", "")) == "@construction_binders":
            binder_rule = entry
        elif str(entry.get("display_key", "")) == "@instruments":
            tool_rule = entry
    check(not binder_rule.is_empty(), "the builder must consume the binders group", state)
    check(not tool_rule.is_empty(), "the builder must consume work tools", state)
    if not binder_rule.is_empty():
        check(is_equal_approx(gdata.get_entry_member_bonus(binder_rule, "clay"), 0.05)
                and is_equal_approx(gdata.get_entry_member_bonus(binder_rule, "mortar"), 0.20),
                "lime mortar must beat clay in the tier ladder of binders", state)
        check(is_equal_approx(gdata.get_entry_member_bonus(binder_rule, "pozzolanic_concrete"), 0.25),
                "Roman concrete must give the builder +25% production", state)
        check(is_equal_approx(gdata.get_entry_member_bonus(binder_rule, "cement_concrete"), 0.25),
                "cement concrete must give the builder +25% production", state)
        var mixes: Array = gdata.get_entry_members_ordered_by_tier(binder_rule)
        check(not mixes.is_empty() and str(mixes[0]) == "pozzolanic_concrete",
                "the builder must prefer Roman concrete over other mixes and binders", state)
    if not tool_rule.is_empty():
        var tiers: Array = gdata.get_entry_members_ordered_by_tier(tool_rule)
        check(not tiers.is_empty() and str(tiers[0]) == "damascus_tools",
                "the tool rule must prefer the strongest tools", state)

    # --- A yard adds its share only when staffed ---
    tm.assigned_buildings.clear()
    city.city_built_buildings = [
        {"id": "builders_yard", "slots": ["construction_work"], "quality_priority": "best"}
    ]
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.do_tick()
    check(absf(city.builder_construction_share) < 0.0001,
            "an unstaffed Builder's Yard must add no speed", state)
    check(is_zero_approx(city.get_builder_labor()) and city.get_builder_worker_count() == 0,
            "an unstaffed Builder's Yard must supply no labour and no crew", state)
    check(tm.assign_townsfolk(0), "a townsfolk must be assignable to the Builder's Yard", state)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.04) < 0.0001,
            "one staffed yard must add 4%%, got %f" % city.builder_construction_share, state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.04),
            "the builder bonus must reach the construction speed", state)
    check(is_equal_approx(city.get_builder_labor(), 5.0) and city.get_builder_worker_count() == 1,
            "one staffed yard must supply 5 labour/sec with one crew, got %f/%d"
            % [city.get_builder_labor(), city.get_builder_worker_count()], state)
    check(is_equal_approx(city.get_building_labor("hand_mill"), 5.0),
            "a building the builders raise must draw the builders' labour", state)
    check(city.is_builder_built("builders_yard"),
            "once a yard stands, later yards must be raised by the builders", state)
    check(is_equal_approx(city.get_building_labor("builders_yard"), 5.0),
            "a later yard must draw the builders' labour", state)

    city.city_built_buildings[0]["slots"] = ["construction_work", "construction_work"]
    city.do_tick()
    check(absf(city.builder_construction_share - 0.08) < 0.0001,
            "two construction recipe slots must add 8%%, got %f" % city.builder_construction_share, state)
    city.city_built_buildings[0]["slots"] = ["empty"]
    city.add_to_storage("mortar", 100)
    city.do_tick()
    check(is_zero_approx(city.builder_construction_share),
            "a staffed yard without a construction recipe must grant no bonus", state)
    check(city.get_storage_amount("mortar") == 100,
            "an idle yard must not consume construction supplies", state)
    check(int(city.get_townsfolk_professions_count().get("builder", 0)) == 0,
            "an idle yard must not enter professional supply demand", state)
    city.city_built_buildings[0]["slots"] = ["construction_work"]

    # --- The supplies of the builder raise the share through the virtual yield ---
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.add_to_storage("mortar", 100)
    city.add_to_storage("copper_tools", 100)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.052) < 0.0001,
            "mortar (+20%%) and copper tools (+10%%) must stack across groups, got %f"
            % city.builder_construction_share, state)

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.add_to_storage("pozzolanic_concrete", 100)
    city.add_to_storage("mortar", 100)
    city.add_to_storage("clay", 100)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.05) < 0.0001,
            "concrete (+25%%) must raise the yard share to 5%% without stacking binders, got %f"
            % city.builder_construction_share, state)
    check(city.get_storage_amount("pozzolanic_concrete") < 100,
            "the builder must consume concrete when it is available", state)
    check(city.get_storage_amount("mortar") == 100 and city.get_storage_amount("clay") == 100,
            "concrete must spare the weaker binders", state)
    city.city_storage.erase("pozzolanic_concrete")
    city.city_quality_detail.erase("pozzolanic_concrete")
    city.do_tick()
    check(absf(city.builder_construction_share - 0.048) < 0.0001,
            "when concrete runs out the builder must fall back to mortar, got %f"
            % city.builder_construction_share, state)

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.add_to_storage("cement_concrete", 100)
    city.add_to_storage("mortar", 100)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.05) < 0.0001,
            "cement concrete (+25%%) must raise the yard share to 5%%, got %f" % city.builder_construction_share, state)
    check(city.get_storage_amount("cement_concrete") < 100 and city.get_storage_amount("mortar") == 100,
            "the builder must consume cement concrete before weaker mortar", state)

    # A cheap clay gives a smaller bonus, and the empty binder shelf drops the share back.
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.add_to_storage("clay", 100)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.042) < 0.0001,
            "clay (+5%%) must give less than mortar, got %f" % city.builder_construction_share, state)
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.do_tick()
    check(absf(city.builder_construction_share - 0.04) < 0.0001,
            "without supplies the yard must fall back to the base share", state)

    # Two yards add their shares; a removed worker takes his share away.
    city.city_built_buildings.append(
        {"id": "builders_yard", "slots": ["construction_work"], "quality_priority": "best"}
    )
    city.idle_population = maxi(city.idle_population, 4)
    check(tm.assign_townsfolk(1), "the second Builder's Yard must get a worker", state)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.08) < 0.0001,
            "two staffed yards must add 8%%, got %f" % city.builder_construction_share, state)
    tm.remove_townsfolk(1)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.04) < 0.0001,
            "after the worker leaves his share must drop", state)

    # The yards' share is capped at +100% of the construction speed, however
    # large the counted share grows: the diversity bonus stacks on top of the cap.
    var mult_before_cap: float = city.get_construction_speed_multiplier()
    city.builder_construction_share = 2.5
    check(is_equal_approx(city.get_builder_construction_share(), 1.0),
            "the builders' share must be capped at +100%%", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(),
            mult_before_cap - 0.04 + 1.0),
            "the capped share must be the one the construction speed carries", state)

    # The same share discounts the upkeep of the built buildings, at most 1%
    # for each built building and never more than 50% in total.
    city.city_built_buildings = [city.city_built_buildings[0]]
    city.builder_construction_share = 0.10
    check(is_equal_approx(city.get_builder_maintenance_discount(), 0.01),
            "one built building must cap the upkeep discount at 1%%, got %f"
                    % city.get_builder_maintenance_discount(), state)
    for i in range(99):
        city.city_built_buildings.append(
            {"id": "builders_yard", "slots": ["construction_work"]})
    check(is_equal_approx(city.get_builder_maintenance_discount(), 0.10),
            "with 100 built buildings the share itself must bound the discount, got %f"
                    % city.get_builder_maintenance_discount(), state)
    city.builder_construction_share = 2.5
    check(is_equal_approx(city.get_builder_maintenance_discount(), 0.50),
            "the upkeep discount must never exceed 50%%, got %f"
                    % city.get_builder_maintenance_discount(), state)
    var yard_sources: Dictionary = city.get_maintenance_sources()
    var yard_gross: float = float(gdata.get_building_data("builders_yard").get("maintenance_cost", 0.0)) \
            * city.currency_upkeep_multiplier("builders_yard") \
            * float(city.city_built_buildings.size())
    check(is_equal_approx(float(yard_sources.get(gdata.building_source_id("builders_yard"), 0.0)),
            yard_gross * 0.5),
            "the maintenance sources must carry the discounted upkeep", state)

    # --- The hoisting mechanisms raise the productivity of the yard ---
    var hoist_tech := "hoisting_mechanisms"
    if not city.unlocked_technologies.has(hoist_tech):
        city.unlocked_technologies.append(hoist_tech)
    check(is_equal_approx(city.get_building_production_multiplier("builders_yard", false), 1.1),
            "the hoist must give the Builder's Yard +10% production", state)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.044) < 0.0001,
            "the hoist must raise the base share to 4.4%%, got %f" % city.builder_construction_share, state)
    check(is_equal_approx(city.get_builder_labor(), 5.5),
            "the hoist must raise the builders' labour to 5.5/sec, got %f" % city.get_builder_labor(), state)

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.add_to_storage("mortar", 100)
    city.do_tick()
    check(absf(city.builder_construction_share - 0.0528) < 0.0001,
            "the hoist and the mortar must multiply, got %f" % city.builder_construction_share, state)

    tm.remove_townsfolk(0)
    tm.assigned_buildings.clear()
    city.city_built_buildings = []
    main_map.free()
    city.city_storage.clear()
    city.city_quality_detail.clear()
    if state["failed"]:
        print("BUILDERS TEST FAILED")
        quit(1)
    else:
        print("BUILDERS TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        print("FAIL: ", message)

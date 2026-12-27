# Headless test of the trader profession: a staffed Market raises the price of goods
# sold on the internal market through the virtual yield "internal_market_trade"
# (10 units per slot = +10%), capped at +1% per resident of the city, so one
# trader gives +5% in a city of five, +10% in a city of fifteen, and two traders
# in a city of fifteen give +15%. An unstaffed market, or one without the trade
# recipe, adds nothing.
#   godot --headless --path . --script res://tests/test_market.gd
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

    # A famine death would change the population under the checks, and the health
    # dynamics is kept neutral for the same reason (see test_taxes.gd).
    city.food_consumption_enabled = false
    city.food_per_citizen = 0
    city.city_food_pool.clear()
    gdata.game_balance["health_per_citizen"] = 0.0
    city.total_population = 15
    city.idle_population = 15
    city.city_built_buildings = []
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    city.do_tick()
    check(absf(city.internal_market_trade_share) < 0.0001,
            "a city without a Market must have no traders' share", state)
    check(is_equal_approx(city.get_internal_market_trade_share(), 0.0),
            "a city without a Market must add nothing to the internal-market price", state)

    # --- The data of the branch ---
    check(gdata.professions.has("trader"), "the profession \"trader\" must exist", state)
    var market: Dictionary = gdata.get_building_data("market")
    check(not market.is_empty(), "the building \"market\" must exist", state)
    check(str(market.get("profession", "")) == "trader",
            "the Market must employ the trader", state)
    check(str(market.get("unlock_tech", "")) == "currency",
            "the Market must be unlocked by currency", state)
    check(int(market.get("production_slots", 0)) >= 1,
            "the Market must have a production slot", state)
    check((market.get("default_recipes", []) as Array).has("internal_market_trade"),
            "the Market must start with the internal market trade recipe", state)
    check(not city.is_unique_building("market"),
            "the city may keep more than one Market", state)
    check(not city.is_infrastructure_building("market"),
            "the number of Markets must not be limited by the population", state)
    var recipe: Dictionary = gdata.get_craft("internal_market_trade")
    check(not recipe.is_empty(), "the recipe \"internal_market_trade\" must exist", state)
    check((recipe.get("produced_in", []) as Array).has("market"),
            "the traders must work in the Market", state)
    check(int(recipe.get("display_result", {}).get("internal_market_trade", 0)) == 10,
            "one trader must give 10 units of the virtual yield", state)
    check(gdata.is_virtual_product("internal_market_trade"),
            "internal market trade must be a virtual product", state)
    check(gdata.get_price("internal_market_trade") <= 0.0,
            "internal market trade must be a virtual yield, not a priced good", state)
    check(not market.get("additional_yield", {}).has("internal_market_trade"),
            "a standing Market without a trader must not grant the bonus", state)

    # A priced good for the price checks: the traders must move the internal
    # price and leave the town price alone.
    var pid := ""
    for cand in gdata.products:
        if not gdata.parse_generated_id(str(cand)).is_empty():
            continue
        if float(gdata.products[cand].get("price", 0.0)) > 0.0:
            pid = str(cand)
            break
    check(not pid.is_empty(), "the data must have a priced product for the market checks", state)
    var base_price := float(gdata.products[pid].get("price", 0.0)) if not pid.is_empty() else 0.0
    var market_mult := float(gdata.game_balance.get("internal_market_price_multiplier", 1.0))
    var town_price: float = gdata.get_price(pid)

    # --- A market adds its share only when staffed with the trade recipe ---
    tm.assigned_buildings.clear()
    city.city_built_buildings = [
        {"id": "market", "slots": ["internal_market_trade"], "quality_priority": "best"}
    ]
    city.do_tick()
    check(absf(city.internal_market_trade_share) < 0.0001,
            "an unstaffed Market must add nothing", state)
    check(tm.assign_townsfolk(0), "a townsfolk must be assignable to the Market", state)
    check(str(tm.get_profession(0)) == "trader",
            "the resident of the Market must be a trader", state)
    city.do_tick()
    check(absf(city.internal_market_trade_share - 0.10) < 0.0001,
            "one trader must add 10%% before the cap, got %f" % city.internal_market_trade_share,
            state)
    check(absf(city.get_internal_market_trade_share() - 0.10) < 0.0001,
            "one trader in a city of 15 must add 10%%, got %f"
                    % city.get_internal_market_trade_share(), state)
    if not pid.is_empty():
        check(city.get_internal_market_price(pid)
                == int(round(base_price * market_mult * 1.1)),
                "one trader in a city of 15 must raise the internal price by 10%", state)
        check(city.get_internal_market_income(pid, {"common": 2})
                == city.get_internal_market_price(pid) * 2,
                "the traders' higher price must reach the internal-market income", state)
        check(is_equal_approx(gdata.get_price(pid), town_price),
                "the traders must not change town-market prices", state)

    # The same trader in a city of five is capped by the population.
    city.total_population = 5
    check(absf(city.get_internal_market_trade_share() - 0.05) < 0.0001,
            "one trader in a city of 5 must add 5%%, got %f"
                    % city.get_internal_market_trade_share(), state)
    if not pid.is_empty():
        check(city.get_internal_market_price(pid)
                == int(round(base_price * market_mult * 1.05)),
                "one trader in a city of 5 must raise the internal price by 5%", state)
    city.total_population = 15

    # A second trade slot in the same market adds its own share, like every
    # other virtual yield counted per slot.
    city.city_built_buildings[0]["slots"] = ["internal_market_trade", "internal_market_trade"]
    city.do_tick()
    check(absf(city.internal_market_trade_share - 0.20) < 0.0001,
            "two trade slots must add 20%% before the cap, got %f"
                    % city.internal_market_trade_share, state)
    city.city_built_buildings[0]["slots"] = ["empty"]
    city.do_tick()
    check(absf(city.internal_market_trade_share) < 0.0001,
            "a staffed Market without the trade recipe must add nothing", state)
    check(int(city.get_townsfolk_professions_count().get("trader", 0)) == 0,
            "an idle Market must not enter the professions at work", state)
    city.city_built_buildings[0]["slots"] = ["internal_market_trade"]

    # --- Two markets, two traders: the cap is the population, not the traders ---
    city.city_built_buildings.append(
        {"id": "market", "slots": ["internal_market_trade"], "quality_priority": "best"}
    )
    city.idle_population = maxi(city.idle_population, 4)
    check(tm.assign_townsfolk(1), "the second Market must get a trader", state)
    check(int(city.get_townsfolk_professions_count().get("trader", 0)) == 2,
            "both Markets must be staffed by traders", state)
    city.do_tick()
    check(absf(city.internal_market_trade_share - 0.20) < 0.0001,
            "two traders must add 20%% before the cap, got %f" % city.internal_market_trade_share,
            state)
    check(absf(city.get_internal_market_trade_share() - 0.15) < 0.0001,
            "two traders in a city of 15 must add 15%%, got %f"
                    % city.get_internal_market_trade_share(), state)
    if not pid.is_empty():
        check(city.get_internal_market_price(pid)
                == int(round(base_price * market_mult * 1.15)),
                "two traders in a city of 15 must raise the internal price by 15%", state)
    tm.remove_townsfolk(1)
    city.do_tick()
    check(absf(city.get_internal_market_trade_share() - 0.10) < 0.0001,
            "after the second trader leaves the share must drop to 10%%, got %f"
                    % city.get_internal_market_trade_share(), state)

    tm.remove_townsfolk(0)
    tm.assigned_buildings.clear()
    city.city_built_buildings = []
    main_map.free()
    city.city_storage.clear()
    city.city_quality_detail.clear()
    if state["failed"]:
        print("MARKET TEST FAILED")
        quit(1)
    else:
        print("MARKET TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        print("FAIL: ", message)

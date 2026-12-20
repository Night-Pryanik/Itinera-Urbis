# Headless test of the watchmaker's house and the tools of the watchmaker:
#   godot --headless --path . --script res://tests/test_watchmaker.gd
#
# The watchmaker cuts wheels, hardens pivots and seats them in ruby bearings, so the
# bench stands on the same precision instruments as the jeweler's. Checks:
#
#   1. The data: the house, the watch recipes, the products.
#   2. The consumption: the watchmaker draws the group of the precision instruments, and
#      the metal sets the precision exactly as it does for the jeweler.
#   3. The supply: the instruments stay with the metal workshops — the forge and the
#      smithing workshop make them, neither the jeweler's house nor the watchmaker's
#      house forges them.
#   4. The bench: a staffed house with steel instruments works a quarter faster, and
#      without instruments it falls back to the base rate.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# The metal ladder of the precision instruments: the same one the scholar, the alchemist
# and the jeweler draw (data/consumption/consumption_profession.json).
const LADDER := {
    "copper_precision_instruments": 0.10,
    "bronze_precision_instruments": 0.15,
    "brass_precision_instruments": 0.15,
    "iron_precision_instruments": 0.20,
    "steel_precision_instruments": 0.25,
    "damascus_precision_instruments": 0.30,
}

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}

    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")
    var wm = main_map.get_node("WorkerManager")
    # A famine death would unassign the citizen and change the population under the check.
    city.food_consumption_enabled = false
    city.food_per_citizen = 0
    city.city_food_pool.clear()

    _test_data(gdata, state)
    _test_consumption(gdata, state)
    _test_supply(gdata, state)
    _test_bench(city, tm, wm, state)

    _finish(main_map, state)

# --- 1. The data of the craft ---
func _test_data(gdata: Node, state: Dictionary) -> void:
    var house: Dictionary = gdata.get_building_data("watchmaker_house")
    check(not house.is_empty(), "the watchmaker's house must exist", state)
    if house.is_empty():
        return
    check(str(house.get("profession", "")) == "watchmaker",
            "the house must be worked by the watchmaker", state)
    check(str(house.get("unlock_tech", "")) == "clockwork",
            "the house must be unlocked by clockwork", state)
    var recipes: Array = house.get("default_recipes", [])
    check(recipes.has("watch") and recipes.has("luxury_watch"),
            "the house must start with the watch and the luxury watch", state)

    for pid in ["watch", "luxury_watch"]:
        var product: Dictionary = gdata.products.get(pid, {})
        check(not product.is_empty(), "the product must exist: " + pid, state)
        check(str(product.get("unlock_tech", "")) == "clockwork",
                "the watch opens with clockwork: " + pid, state)
        var recipe: Dictionary = gdata.get_craft(pid)
        check(not recipe.is_empty(), "the recipe must exist: " + pid, state)
        if recipe.is_empty():
            continue
        check(recipe.get("produced_in", []) == ["watchmaker_house"],
                "the watch is assembled in the watchmaker's house: " + pid, state)

# --- 2. The consumption of the profession ---
func _test_consumption(gdata: Node, state: Dictionary) -> void:
    var rule := _find_rule(gdata.get_profession_consumption("watchmaker"), "@precision_instruments")
    check(not rule.is_empty(), "the watchmaker must consume the precision instruments", state)
    if rule.is_empty():
        return
    check(float(rule.get("interval", 0)) == 20.0,
            "the instruments of the watchmaker wear out at the rate of the rule", state)
    check(int(rule.get("amount", 0)) == 10,
            "the watchmaker spends ten instruments at a time", state)
    for member in LADDER:
        check(absf(gdata.get_entry_member_bonus(rule, member) - float(LADDER[member])) < 0.0001,
                "the metal must set the precision of the bench as it does elsewhere: " + str(member),
                state)

    # The rule is shared: the same ladder serves the watchmaker and the jeweler.
    var jeweler := _find_rule(gdata.get_profession_consumption("jeweler"), "@precision_instruments")
    check(not jeweler.is_empty(), "the jeweler must consume the precision instruments", state)
    if not jeweler.is_empty():
        check(float(jeweler.get("interval", 0)) == float(rule.get("interval", 0)),
                "the watchmaker and the jeweler must wear the instruments out at the same rate",
                state)

# --- 3. The supply of the instruments ---
func _test_supply(gdata: Node, state: Dictionary) -> void:
    for member in LADDER:
        var recipe: Dictionary = gdata.get_craft(member)
        check(not recipe.is_empty(), "the recipe of the instrument must exist: " + str(member), state)
        if recipe.is_empty():
            continue
        var workshops: Array = recipe.get("produced_in", [])
        for house in ["watchmaker_house", "jeweler_house"]:
            check(not workshops.has(house),
                    "the instrument is not forged in the house of the craft that uses it: " + str(member),
                    state)
        for workshop in ["forge", "smithing_workshop"]:
            check(workshops.has(workshop),
                    "the metal workshops keep the supply of the instruments: " + str(member), state)

# --- 4. The bench itself ---
func _test_bench(city: Node, tm: Node, wm: Node, state: Dictionary) -> void:
    city.total_population = 20
    # The health dynamics is kept neutral for these samples: the consumption of the
    # health is turned off (a field set here would be overwritten by the publish of
    # the next tick, and the sickness tiers would cut the output and start the epidemic).
    root.get_node("GameData").game_balance["health_per_citizen"] = 0.0
    city.idle_population = 4
    tm.assigned_buildings.clear()
    city.city_built_buildings = [
        {"id": "watchmaker_house", "slots": ["watch"], "quality_priority": "best"}
    ]
    check(tm.assign_townsfolk(0), "a citizen must be assignable to the watchmaker's house", state)
    check(tm.get_profession(0) == "watchmaker",
            "the citizen of the house must be a watchmaker", state)

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("brass", 200, "common")
    city.add_to_storage("steel", 200, "common")
    city.add_to_storage("fine_clear_glass", 200, "common")
    city.do_tick()
    var bare: float = wm.get_building_production_bonus(0)
    check(is_equal_approx(bare, 1.0),
            "without instruments the house must work at the base rate, got %f" % bare, state)

    city.add_to_storage("steel_precision_instruments", 40, "common")
    city.do_tick()
    var bonus: float = wm.get_building_production_bonus(0)
    check(bonus > 1.24 and bonus < 1.26,
            "steel instruments must give the watchmaker a 1.25 bonus, got %f" % bonus, state)

func _find_rule(rules: Array, key: String) -> Dictionary:
    for entry in rules:
        if str(entry.get("display_key", "")) == key:
            return entry
    return {}

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("WATCHMAKER TEST FAILED")
        quit(1)
    else:
        print("WATCHMAKER TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

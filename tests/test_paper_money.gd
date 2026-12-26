# Headless regression test for Paper Money and the monetary modes.
#   godot --headless --path . --script res://tests/test_paper_money.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# Autoloads and the scene tree are ready only after initialization.
var _done := false

func _initialize() -> void:
    WATCHDOG.arm(self)

func _process(_delta) -> bool:
    if _done:
        return true
    _done = true
    _run()
    return true

func _run() -> void:
    var state := {"failed": false}
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")
    # Load after autoload registration; a top-level preload creates a cyclic
    # compile dependency between CraftContainer, GameData and CityData.
    var craft_container_script = load("res://scripts/craft_container.gd")

    # --- The declaration and the virtual recipe ---
    var paper_tech: Dictionary = {}
    for technology in gdata.technologies:
        if str(technology.get("id", "")) == "paper_money":
            paper_tech = technology
            break
    check(not paper_tech.is_empty(), "Paper Money must be declared", state)
    if not paper_tech.is_empty():
        check(str(paper_tech.get("era", "")) == "medieval",
                "Paper Money must belong to Medieval", state)
        check(paper_tech.get("prerequisites", []) == [["paper", "banking"]],
                "Paper Money must require exactly paper and banking", state)
        check(not ("printing" in paper_tech.get("prerequisites", [])) \
                and not ("assaying" in paper_tech.get("prerequisites", [])),
                "Printing and Assaying are not direct prerequisites", state)

    var paper_recipe: Dictionary = gdata.get_craft("print_paper_money")
    check(not paper_recipe.is_empty(), "the paper-credit recipe must exist", state)
    if not paper_recipe.is_empty():
        check("mint" in paper_recipe.get("produced_in", []),
                "paper credit must be made in the Mint", state)
        check(int(paper_recipe.get("resources", {}).get("paper", 0)) == 20,
                "printing must spend 20 paper", state)
        check(int(paper_recipe.get("display_result", {}).get("seigniorage", 0)) == 30,
                "one paper-credit cycle must pay 30 seigniorage", state)
        check(is_equal_approx(float(paper_recipe.get("time", 0.0)), 10.0),
                "one paper-credit cycle must take 10 seconds", state)
        check(paper_recipe.get("result", {}).is_empty(),
                "paper credit must not create a physical result", state)
    check(gdata.is_virtual_product("seigniorage"),
            "seigniorage must remain a virtual yield", state)
    check(gdata.get_price("seigniorage") <= 0.0,
            "seigniorage must not be a priced warehouse good", state)
    check(not gdata.products.has("paper_money"),
            "the technology id must not become a banknote product", state)

    var coin_recipes := ["strike_copper_coins", "strike_silver_coins", "strike_gold_coins"]
    for recipe_id in coin_recipes:
        check(city.is_coin_strike_recipe(recipe_id),
                "%s must be recognized as a coin strike" % recipe_id, state)
    check(not city.is_coin_strike_recipe("print_paper_money"),
            "paper printing must not be recognized as a coin strike", state)

    # --- Mode availability and recipe gates ---
    city.unlocked_technologies.clear()
    city.currency_mode = city.CURRENCY_COINS
    check(not city.set_currency_mode(city.CURRENCY_PAPER),
            "paper mode must require Paper Money", state)
    check(not city.set_currency_mode(city.CURRENCY_MIXED),
            "mixed mode must require Paper Money", state)
    check(not city.set_currency_mode("unknown"),
            "an unknown currency mode must be rejected", state)
    city.unlocked_technologies.append("paper_money")
    check(city.set_currency_mode(city.CURRENCY_PAPER),
            "Paper Money must unlock paper mode", state)
    check(not city.currency_recipe_allowed("strike_copper_coins"),
            "paper-only mode must disable coin strikes", state)
    check(city.currency_recipe_allowed("print_paper_money"),
            "paper-only mode must enable paper printing", state)
    check(city.currency_recipe_allowed("science", "library"),
            "currency modes must not disable ordinary recipes", state)
    check(city.set_currency_mode(city.CURRENCY_MIXED),
            "Paper Money must unlock mixed mode", state)
    check(city.currency_recipe_allowed("strike_copper_coins"),
            "mixed mode must enable coin strikes", state)
    check(city.currency_recipe_allowed("print_paper_money"),
            "mixed mode must enable paper printing", state)
    check(city.set_currency_mode(city.CURRENCY_COINS),
            "coins-only mode must remain available", state)
    check(not city.currency_recipe_allowed("print_paper_money"),
            "coins-only mode must disable paper printing", state)

    # A mode switch reconciles an existing Mint, not only its capacity resolver.
    # Coinage is the normal prerequisite of the Mint and of its coin strikes.
    city.unlocked_technologies.append("coinage")
    city.city_built_buildings = [{
        "id": "mint", "slots": ["strike_copper_coins"], "slot_containers": [],
    }]
    check(city.set_currency_mode(city.CURRENCY_MIXED),
            "mixed mode must be selectable for an existing Mint", state)
    check(city.city_built_buildings[0].get("slots", []) ==
            ["strike_copper_coins", "print_paper_money"],
            "mixed mode must add the paper-credit slot", state)
    check(city.set_currency_mode(city.CURRENCY_PAPER),
            "paper mode must be selectable for an existing Mint", state)
    check(city.city_built_buildings[0].get("slots", []) == ["print_paper_money"],
            "paper mode must remove the inactive coin slot", state)
    check(city.set_currency_mode(city.CURRENCY_COINS),
            "coins mode must be selectable after paper mode", state)
    check(city.city_built_buildings[0].get("slots", []) == ["strike_copper_coins"],
            "returning to coins must restore an ordinary coin slot", state)
    city.city_built_buildings.clear()

    # --- Assaying belongs to metal, not to paper credit ---
    city.unlocked_technologies.append("assaying")
    city.currency_mode = city.CURRENCY_COINS
    var coin_multiplier: float = city.get_building_production_multiplier("mint", false, "mint_worker")
    check(is_equal_approx(coin_multiplier, 1.5),
            "Assaying must multiply coin output", state)
    city.currency_mode = city.CURRENCY_PAPER
    check(is_equal_approx(city.get_building_production_multiplier("mint", false, "mint_worker"), 1.0),
            "paper-only mode must disable Assaying", state)
    check(is_equal_approx(city.get_building_production_multiplier_for_recipe(
            "mint", "print_paper_money", false, "mint_worker", 3.0), 3.0),
            "paper output must retain the complete multiplier in paper mode", state)
    city.currency_mode = city.CURRENCY_MIXED
    check(is_equal_approx(city.get_building_production_multiplier("mint", false, "mint_worker"), 1.5),
            "mixed mode must keep Assaying for metal", state)
    check(is_equal_approx(city.get_building_production_multiplier_for_recipe(
            "mint", "print_paper_money", false, "mint_worker", 3.0), 2.0),
            "mixed paper output must remove only Assaying", state)
    check(is_equal_approx(city.get_building_production_multiplier_for_recipe(
            "mint", "strike_copper_coins", false, "mint_worker", 3.0), 3.0),
            "mixed coin output must retain the complete multiplier", state)

    # --- Upkeep is a mode effect, with coins-only exactly at the old rates ---
    city.currency_mode = city.CURRENCY_COINS
    var mint_base: float = city.building_upkeep("mint")
    var tax_base: float = city.building_upkeep("tax_yard")
    var bakery_base: float = city.building_upkeep("bakery")
    city.currency_mode = city.CURRENCY_PAPER
    check(is_equal_approx(city.building_upkeep("mint"), mint_base * 1.5),
            "paper mode must raise Mint upkeep", state)
    check(is_equal_approx(city.building_upkeep("tax_yard"), tax_base * 1.5),
            "paper mode must raise Tax Yard upkeep", state)
    check(is_equal_approx(city.building_upkeep("bakery"), bakery_base),
            "paper mode must leave unrelated building upkeep unchanged", state)
    city.currency_mode = city.CURRENCY_MIXED
    check(is_equal_approx(city.building_upkeep("mint"), mint_base * 1.1),
            "mixed mode must raise Mint upkeep", state)
    check(is_equal_approx(city.building_upkeep("bakery"), bakery_base * 1.1),
            "mixed mode must raise built-building upkeep", state)
    city.city_built_buildings = [{"id": "school", "slots": []}]
    city.currency_mode = city.CURRENCY_COINS
    var school_upkeep_base: float = city.education_budget().upkeep
    city.currency_mode = city.CURRENCY_MIXED
    check(is_equal_approx(city.education_budget().upkeep, school_upkeep_base * 1.1),
            "the education forecast must include mixed building upkeep", state)

    # --- A real container pays virtual income, never a banknote good ---
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.treasury = 0
    city.treasury_income_accum.clear()
    city.treasury_income_product_accum.clear()
    city.treasury_expense_accum.clear()
    city.add_to_storage("paper", 20, "common")
    var container = craft_container_script.new(paper_recipe)
    for i in range(10):
        var tick_result: Dictionary = container.tick(1.0, true, "best", 1.0, {})
        city.tick_mint_seigniorage(container,
                city.get_seigniorage_per_cycle(paper_recipe, 1.0),
                bool(tick_result.get("completed", false)))
    check(int(container.get_virtual_paid(city.SEIGNIORAGE_YIELD_KEY)) == 30,
            "a complete paper cycle must pay exactly 30", state)
    check(int(city.treasury_income_accum.get(city.SEIGNIORAGE_INCOME_TYPE, 0)) == 30,
            "paper seigniorage must reach the treasury", state)
    check(int(city.get_storage_amount("paper")) == 0,
            "a complete paper cycle must spend all 20 paper", state)
    check(not city.city_storage.has("paper_money"),
            "paper credit must not enter the warehouse", state)

    # A starving Mint must not manufacture virtual income.
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.treasury_income_accum.clear()
    var starving = craft_container_script.new(paper_recipe)
    for i in range(10):
        var tick_result: Dictionary = starving.tick(1.0, true, "best", 1.0, {})
        city.tick_mint_seigniorage(starving,
                city.get_seigniorage_per_cycle(paper_recipe, 1.0),
                bool(tick_result.get("completed", false)))
    check(int(city.treasury_income_accum.get(city.SEIGNIORAGE_INCOME_TYPE, 0)) == 0,
            "a Mint without paper must pay nothing", state)

    # --- Save restoration validates the mode and reconciles Mint slots ---
    city.unlocked_technologies = ["coinage", "paper_money"]
    city.city_built_buildings = [{
        "id": "mint",
        "slots": ["strike_silver_coins", "print_paper_money"],
        "slot_containers": [],
    }]
    city.building_construction = {}
    save_manager.saved_data = {
        "city_name": "Paper Test",
        "unlocked_technologies": ["coinage", "paper_money"],
        "currency_mode": "mixed",
        "city_built_buildings": city.city_built_buildings.duplicate(true),
        "building_construction": {},
    }
    save_manager.apply_loaded_data()
    check(city.currency_mode == city.CURRENCY_MIXED,
            "a saved mixed mode must be restored", state)
    check(city.city_built_buildings[0].get("slots", []) ==
            ["strike_silver_coins", "print_paper_money"],
            "a compatible mixed save must keep both recipes", state)

    save_manager.saved_data["currency_mode"] = "paper"
    save_manager.apply_loaded_data()
    check(city.currency_mode == city.CURRENCY_PAPER,
            "a saved paper mode must be restored", state)
    check(city.city_built_buildings[0].get("slots", []) == ["print_paper_money"],
            "loading paper mode must remove inactive coin slots", state)

    save_manager.saved_data["currency_mode"] = "paper"
    save_manager.saved_data["unlocked_technologies"] = ["coinage"]
    save_manager.apply_loaded_data()
    check(city.currency_mode == city.CURRENCY_COINS,
            "a paper save without Paper Money must fall back to coins", state)
    check(not city.currency_recipe_allowed("print_paper_money"),
            "the fallback mode must not enable paper printing", state)
    check(not "print_paper_money" in city.city_built_buildings[0].get("slots", []),
            "the fallback mode must also remove paper slots from the save", state)

    if state["failed"]:
        print("PAPER MONEY TEST FAILED")
        quit(1)
    else:
        print("PAPER MONEY TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        return
    state["failed"] = true
    printerr("FAIL: ", message)

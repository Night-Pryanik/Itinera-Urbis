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
        check(str(paper_tech.get("description", "")).contains("[ref:buildings:mint"),
                "Paper Money must link to the Mint", state)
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
        check(str(paper_recipe.get("description", "")).contains("[ref:products:paper"),
                "the paper recipe must link to paper", state)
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

    _test_slot_assignment_regressions(city, save_manager, state)
    _test_currency_text_regressions(state)

    if state["failed"]:
        print("PAPER MONEY TEST FAILED")
        quit(1)
    else:
        print("PAPER MONEY TEST OK")
        quit(0)

func _test_slot_assignment_regressions(city, save_manager, state: Dictionary) -> void:
    city.unlocked_technologies = ["coinage", "paper_money"]
    city.currency_mode = city.CURRENCY_MIXED
    city.building_construction = {}
    city.city_built_buildings = [{
        "id": "mint",
        "slots": ["strike_copper_coins", "print_paper_money"],
        "slot_containers": [],
    }]
    var slots: Array = city.city_built_buildings[0]["slots"]

    check(city.can_assign_recipe_to_slot(
            "strike_silver_coins", "mint", 0, slots),
            "slot 0 must accept another coin strike", state)
    check(not city.can_assign_recipe_to_slot(
            "print_paper_money", "mint", 0, slots),
            "slot 0 must reject paper in Mixed mode", state)
    check(not city.can_assign_recipe_to_slot(
            "strike_silver_coins", "mint", 1, slots),
            "slot 1 must reject a coin strike", state)
    check(city.can_assign_recipe_to_slot("empty", "mint", 0, slots),
            "an empty choice must remain available", state)

    city.currency_mode = city.CURRENCY_PAPER
    var paper_slots := ["print_paper_money"]
    check(city.can_assign_recipe_to_slot(
            "print_paper_money", "mint", 0, paper_slots),
            "Paper-only must keep its single paper slot assignable", state)
    check(not city.can_assign_recipe_to_slot(
            "strike_copper_coins", "mint", 0, paper_slots),
            "Paper-only must reject coin strikes", state)
    city.currency_mode = city.CURRENCY_COINS
    var coin_slots := ["strike_copper_coins"]
    check(city.can_assign_recipe_to_slot(
            "strike_silver_coins", "mint", 0, coin_slots),
            "Coins-only must keep its single coin slot assignable", state)
    check(not city.can_assign_recipe_to_slot(
            "print_paper_money", "mint", 0, coin_slots),
            "Coins-only must reject paper", state)
    city.currency_mode = city.CURRENCY_MIXED

    var duplicate_coins := ["strike_copper_coins", "strike_silver_coins"]
    check(not city.can_assign_recipe_to_slot(
            "strike_gold_coins", "mint", 0, duplicate_coins),
            "a second coin recipe must be rejected", state)
    var duplicate_papers := ["print_paper_money", "print_paper_money"]
    check(not city.can_assign_recipe_to_slot(
            "print_paper_money", "mint", 1, duplicate_papers),
            "a second paper recipe must be rejected", state)
    check(city._normalize_mint_slots(duplicate_coins, 2) ==
            ["strike_copper_coins", "print_paper_money"],
            "normalization must remove a second coin recipe", state)
    var same_coins := ["strike_copper_coins", "strike_copper_coins"]
    check(city._normalize_mint_slots(same_coins, 2) ==
            ["strike_copper_coins", "print_paper_money"],
            "normalization must remove a repeated coin recipe", state)
    check(city._normalize_mint_slots(duplicate_papers, 2) ==
            ["strike_copper_coins", "print_paper_money"],
            "normalization must remove a second paper recipe", state)

    # Exercise the same callback used by the recipe popup, including its guard
    # for callers that bypass the filtered list.
    var panel = load("res://scripts/building_panel.gd").new()
    var button := Button.new()
    panel._on_craft_item_selected(0, 0, "strike_silver_coins", null, button)
    check(city.city_built_buildings[0]["slots"][0] == "strike_silver_coins",
            "a valid manual coin assignment must be applied", state)
    panel._on_craft_item_selected(0, 0, "print_paper_money", null, button)
    check(city.city_built_buildings[0]["slots"][0] == "strike_silver_coins",
            "an invalid manual paper assignment must be ignored", state)
    panel._on_craft_item_selected(0, 1, "strike_gold_coins", null, button)
    check(city.city_built_buildings[0]["slots"][1] == "print_paper_money",
            "an invalid manual coin assignment to slot 1 must be ignored", state)
    panel._on_craft_item_selected(0, 0, "empty", null, button)
    panel._on_craft_item_selected(0, 1, "empty", null, button)
    check(city.city_built_buildings[0]["slots"] == ["empty", "empty"],
            "manual assignment must allow empty slots", state)
    button.free()
    panel.free()

    # Ordinary mode transitions retain the existing Paper Money layout.
    city.city_built_buildings = [{
        "id": "mint", "slots": ["strike_copper_coins", "print_paper_money"],
        "slot_containers": [],
    }]
    city.currency_mode = city.CURRENCY_MIXED
    check(city.set_currency_mode(city.CURRENCY_PAPER),
            "Mixed must switch to Paper-only", state)
    check(city.city_built_buildings[0]["slots"] == ["print_paper_money"],
            "Paper-only must retain one paper slot", state)
    check(city.set_currency_mode(city.CURRENCY_MIXED),
            "Paper-only must switch back to Mixed", state)
    check(city.city_built_buildings[0]["slots"] ==
            ["strike_copper_coins", "print_paper_money"],
            "Mixed must restore the coin and paper slots", state)
    check(city.set_currency_mode(city.CURRENCY_COINS),
            "Mixed must switch to Coins-only", state)
    check(city.city_built_buildings[0]["slots"] == ["strike_copper_coins"],
            "Coins-only must shrink to one slot", state)

    # The reported regression: a second empty or coin slot must not survive a
    # return from Mixed to Coins-only, even without a paper recipe in slot 0.
    city.currency_mode = city.CURRENCY_MIXED
    city.city_built_buildings[0]["slots"] = ["strike_copper_coins", "empty"]
    check(city.set_currency_mode(city.CURRENCY_COINS),
            "Mixed with an empty second slot must switch to Coins-only", state)
    check(city.city_built_buildings[0]["slots"] == ["strike_copper_coins"],
            "an empty second slot must be removed in Coins-only", state)
    city.currency_mode = city.CURRENCY_MIXED
    city.city_built_buildings[0]["slots"] = ["strike_copper_coins", "strike_silver_coins"]
    check(city.set_currency_mode(city.CURRENCY_COINS),
            "Mixed with two coin slots must switch to Coins-only", state)
    check(city.city_built_buildings[0]["slots"] == ["strike_copper_coins"],
            "two coin slots must be compacted in Coins-only", state)

    # Save restoration uses the same validation and preserves explicit empties.
    save_manager.saved_data = {
        "city_name": "Slot Test",
        "unlocked_technologies": ["coinage", "paper_money"],
        "currency_mode": "mixed",
        "city_built_buildings": [{
            "id": "mint", "slots": ["empty", "print_paper_money"],
            "slot_containers": [],
        }],
        "building_construction": {},
    }
    save_manager.apply_loaded_data()
    check(city.city_built_buildings[0]["slots"] == ["empty", "print_paper_money"],
            "loading must preserve an empty Mixed slot", state)
    save_manager.saved_data["currency_mode"] = "coins"
    save_manager.saved_data["city_built_buildings"] = [{
        "id": "mint", "slots": ["strike_copper_coins", "empty"],
        "slot_containers": [],
    }]
    save_manager.apply_loaded_data()
    check(city.city_built_buildings[0]["slots"] == ["strike_copper_coins"],
            "loading Coins-only must remove a stale second slot", state)
    save_manager.saved_data["currency_mode"] = "mixed"
    save_manager.saved_data["city_built_buildings"] = [{
        "id": "mint", "slots": ["print_paper_money", "print_paper_money"],
        "slot_containers": [],
    }]
    save_manager.apply_loaded_data()
    check(city.city_built_buildings[0]["slots"] ==
            ["strike_copper_coins", "print_paper_money"],
            "loading must normalize duplicate paper recipes", state)


func _test_currency_text_regressions(state: Dictionary) -> void:
    var source := FileAccess.get_file_as_string("res://scripts/management_tab.gd")
    var template := FileAccess.get_file_as_string("res://locale/messages.pot")
    var russian := FileAccess.get_file_as_string("res://locale/ru.po")
    var texts := [
        "Coins only",
        "Paper only",
        "Mixed",
        "Coins only: the default mode, with the ordinary coin strikes, seigniorage and building upkeep.",
        "Paper only: the Mint uses paper credit, coin strikes and Assaying are disabled, and Mint and Tax Yard upkeep is increased. No physical banknote or trade bonus is created.",
        "Mixed: one coin-production slot and one virtual paper-credit slot. Upkeep of all built buildings is slightly increased.",
    ]
    for text in texts:
        check(source.contains("tr(\"" + text + "\")"),
                "currency text must have a literal tr() key: " + text, state)
        check(template.contains("msgid \"" + text + "\""),
                "the template must contain currency text: " + text, state)
        check(russian.contains("msgid \"" + text + "\""),
                "the Russian catalog must contain currency text: " + text, state)


func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        return
    state["failed"] = true
    printerr("FAIL: ", message)

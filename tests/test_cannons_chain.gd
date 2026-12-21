# Headless regression test for the cannons: three guns of three metals, three
# recipes on the existing technologies, and no new technology of their own.
#   godot --headless --path . --script res://tests/test_cannons_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    # --- 1. The three guns ---------------------------------------------------
    var bronze: Dictionary = gd.products.get("bronze_cannon", {})
    _check(not bronze.is_empty() and str(bronze.get("category", "")) == "weapons",
        "the bronze cannon is a weapons product")
    _check(int(bronze.get("price", 0)) == 300, "the bronze cannon costs 300")
    var iron: Dictionary = gd.products.get("cast_iron_cannon", {})
    _check(not iron.is_empty() and int(iron.get("price", 0)) == 150,
        "the cast-iron cannon costs 150")
    var steel: Dictionary = gd.products.get("steel_cannon", {})
    _check(not steel.is_empty() and int(steel.get("price", 0)) == 400,
        "the steel cannon costs 400")

    # --- 2. The recipes: materials hold the branch ---------------------------
    var bronze_recipe: Dictionary = gd.find_craft("bronze_cannon")
    _check(not bronze_recipe.is_empty(), "the bronze cannon recipe exists")
    var bres: Dictionary = bronze_recipe.get("resources", {})
    _check(int(bres.get("bronze", 0)) == 100 and int(bres.get("@smelting_fuel", 0)) == 30,
        "the bronze cannon is cast from a great mass of bronze and fuel")
    _check(int(bronze_recipe.get("result", {}).get("bronze_cannon", 0)) == 5,
        "the bronze recipe releases 5 guns")
    _check(str(bronze_recipe.get("unlock_tech", "")) == "gunpowder",
        "the bronze cannon waits for the gunpowder")

    var iron_recipe: Dictionary = gd.find_craft("cast_iron_cannon")
    _check(not iron_recipe.is_empty(), "the cast-iron cannon recipe exists")
    var ires: Dictionary = iron_recipe.get("resources", {})
    _check(int(ires.get("cast_iron", 0)) == 120,
        "the cast-iron cannon is cast from cast iron")
    _check(str(iron_recipe.get("unlock_tech", "")) == "blast_furnace",
        "the cast-iron cannon waits for the blast furnace")

    var steel_recipe: Dictionary = gd.find_craft("steel_cannon")
    _check(not steel_recipe.is_empty(), "the steel cannon recipe exists")
    var sres: Dictionary = steel_recipe.get("resources", {})
    _check(int(sres.get("steel", 0)) == 120,
        "the steel cannon is cast from steel")
    _check(str(steel_recipe.get("unlock_tech", "")) == "coking",
        "the steel cannon comes last, with the coke")

    # --- 3. The icons --------------------------------------------------------
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("bronze_cannon.png") != null, "the bronze cannon icon loads")
    _check(icons.get_texture("cast_iron_cannon.png") != null, "the cast-iron cannon icon loads")
    _check(icons.get_texture("steel_cannon.png") != null, "the steel cannon icon loads")

    WATCHDOG.report_skipped()
    for pid in ["bronze_cannon", "cast_iron_cannon", "steel_cannon"]:
        _check(pid in gd.product_groups.get("firearms_goods", []), pid + " joins the firearms group")
        _check(not (pid in gd.product_groups.get("weapons_goods", [])), pid + " stays out of the melee group")

    print("CANNONS CHAIN TEST FAILED" if _failed else "CANNONS CHAIN TEST OK")
    quit(1 if _failed else 0)

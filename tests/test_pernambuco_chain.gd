# Headless regression test for the pernambuco tree, its dye wood and the red dye:
#   godot --headless --path . --script res://tests/test_pernambuco_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const TREE_ID := "pernambuco_tree"
const WOOD_ID := "pernambuco_wood"
const DYE_ID := "brazilwood_red"

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    var tree: Dictionary = gd.raw_resources.get(TREE_ID, {})
    _check(not tree.is_empty(), "the pernambuco tree is a map resource")
    var produces: Dictionary = tree.get("produces", {})
    _check(produces.get(WOOD_ID, 0) > 0, "the pernambuco tree yields pernambuco wood")
    _check(produces.get("wood", 0) > 0, "the pernambuco tree yields common timber as well")
    _check(tree.get("improved_by", "") == "lumberjack_hut", "the pernambuco tree is worked by a forest camp")
    _check(tree.get("tech_required", "") == "dyeing", "the pernambuco tree needs dyeing")

    var generator = load("res://scripts/map_generator.gd").new()
    var tropics := [[{"terrain": "tropical_plain", "cover": "tropical_dry_forest", "climate": "tropical_dry"}]]
    generator.place_all_resources(tropics, {TREE_ID: tree}, 1, 1, -2, -2)
    _check(tropics[0][0].get("resource", "") == TREE_ID, "the pernambuco tree spawns in the tropical forest")
    var cold := [[{"terrain": "boreal_plain", "cover": "none", "climate": "boreal_wet"}]]
    generator.place_all_resources(cold, {TREE_ID: tree}, 1, 1, -2, -2)
    _check(cold[0][0].get("resource", "") != TREE_ID, "the pernambuco tree does not spawn in a boreal climate")
    generator.free()

    var wood: Dictionary = gd.products.get(WOOD_ID, {})
    var dye: Dictionary = gd.products.get(DYE_ID, {})
    _check(not wood.is_empty(), "pernambuco wood is a product")
    _check(not dye.is_empty() and str(dye.get("unlock_tech", "")) == "dyeing", "brazilwood red is a dyeing product")
    _check(float(dye.get("price", 0)) > float(wood.get("price", 0)),
        "the dye is worth more than the wood it is made from")

    var recipe: Dictionary = gd.find_craft(DYE_ID)
    _check(not recipe.is_empty(), "the brazilwood red recipe exists")
    _check(recipe.get("produced_in", []).has("dyer_house") and recipe.get("produced_in", []).has("dyeing_workshop"),
        "brazilwood red is made by the dyer")
    var ingredients: Array = gd.craft_alternatives(recipe)
    _check(ingredients.size() == 1 and str(ingredients[0][0].get("key", "")) == WOOD_ID,
        "brazilwood red is made from pernambuco wood")
    _check(gd.craft_extras.get(DYE_ID, {}).get("kind", "") == "dye", "brazilwood red can dye other goods")

    # The heartwood is a precious hardwood too, so the furniture maker competes with the dyer.
    _check((gd.product_groups.get("precious_woods", []) as Array).has(WOOD_ID),
        "pernambuco wood is a precious wood for fine furniture")

    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("pernambuco_tree.png") != null, "the pernambuco tree icon loads")
    _check(icons.get_texture("pernambuco_wood.png") != null, "the pernambuco wood icon loads")
    _check(icons.get_texture("brazilwood_red.png") != null, "the brazilwood red icon loads")

    WATCHDOG.report_skipped()
    print("PERNAMBUCO CHAIN TEST FAILED" if _failed else "PERNAMBUCO CHAIN TEST OK")
    quit(1 if _failed else 0)

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

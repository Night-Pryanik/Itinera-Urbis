# Headless regression test for the aquilaria tree and its perfumery chain:
#   godot --headless --path . --script res://tests/test_agarwood_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const TREE_ID := "aquilaria_tree"
const AGARWOOD_ID := "agarwood"
const OIL_ID := "agarwood_oil"

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    var tree: Dictionary = gd.raw_resources.get(TREE_ID, {})
    _check(not tree.is_empty(), "the aquilaria is a map resource")
    _check(tree.get("produces", {}).get(AGARWOOD_ID, 0) > 0, "the aquilaria yields agarwood")
    _check(tree.get("improved_by", "") == "lumberjack_hut", "the aquilaria is worked by a forest camp")
    _check(tree.get("tech_required", "") == "wood_processing", "the aquilaria needs wood processing")

    var generator = load("res://scripts/map_generator.gd").new()
    var tropics := [[{"terrain": "tropical_plain", "cover": "tropical_rainforest_sparse", "climate": "tropical_wet"}]]
    generator.place_all_resources(tropics, {TREE_ID: tree}, 1, 1, -2, -2)
    _check(tropics[0][0].get("resource", "") == TREE_ID,
        "the aquilaria spawns in the humid tropical forest")
    var cold := [[{"terrain": "boreal_plain", "cover": "none", "climate": "boreal_wet"}]]
    generator.place_all_resources(cold, {TREE_ID: tree}, 1, 1, -2, -2)
    _check(cold[0][0].get("resource", "") != TREE_ID, "the aquilaria does not spawn in a boreal climate")
    generator.free()

    var agarwood: Dictionary = gd.products.get(AGARWOOD_ID, {})
    var oil: Dictionary = gd.products.get(OIL_ID, {})
    _check(not agarwood.is_empty() and agarwood.get("category", "") == "perfumery",
        "agarwood is a perfumery product")
    _check(str(agarwood.get("unlock_tech", "")) == "wood_processing",
        "agarwood is available after wood processing")
    _check(not oil.is_empty() and str(oil.get("unlock_tech", "")) == "distillation",
        "agarwood oil is unavailable until distillation")
    _check(float(oil.get("price", 0)) > float(agarwood.get("price", 0)),
        "agarwood oil is worth more than the agarwood it is distilled from")
    _check(float(oil.get("price", 0)) <= float(gd.products.get("spirit_perfume", {}).get("price", 0)),
        "agarwood oil is not worth more than the fragrant spirit made from it")

    var oil_recipe: Dictionary = gd.find_craft(OIL_ID)
    _check(not oil_recipe.is_empty(), "the agarwood oil recipe exists")
    _check(str(oil_recipe.get("unlock_tech", "")) == "distillation", "agarwood oil is distilled")
    _check(oil_recipe.get("produced_in", []).has("perfumer_house")
            and oil_recipe.get("produced_in", []).has("perfumer_workshop"),
        "agarwood oil is made by the perfumer")
    var oil_ingredients: Array = gd.craft_alternatives(oil_recipe)
    _check(oil_ingredients.size() == 1 and str(oil_ingredients[0][0].get("key", "")) == AGARWOOD_ID,
        "agarwood oil is distilled from agarwood")

    for recipe_id in ["perfume", "incense", "attar"]:
        _check(_accepts(gd, recipe_id, AGARWOOD_ID), "%s accepts agarwood" % recipe_id)
    _check(_accepts(gd, "spirit_perfume", OIL_ID), "fragrant spirit accepts agarwood oil")

    # The citizens buy the finished goods, not the perfumer's feedstock.
    var perfumery: Array = gd.product_groups.get("perfumery", [])
    _check(not perfumery.has(AGARWOOD_ID) and not perfumery.has(OIL_ID),
        "agarwood and its oil are not written off by the citizens")

    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("aquilaria_tree.png") != null, "the aquilaria icon loads")
    _check(icons.get_texture("agarwood.png") != null, "the agarwood icon loads")
    _check(icons.get_texture("agarwood_oil.png") != null, "the agarwood oil icon loads")

    WATCHDOG.report_skipped()
    print("AGARWOOD CHAIN TEST FAILED" if _failed else "AGARWOOD CHAIN TEST OK")
    quit(1 if _failed else 0)

func _accepts(gd, recipe_id: String, product_id: String) -> bool:
    var recipe: Dictionary = gd.find_craft(recipe_id)
    if recipe.is_empty():
        return false
    for group in gd.craft_alternatives(recipe):
        for variant in group:
            if str(variant.get("key", "")) == product_id:
                return true
    return false

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

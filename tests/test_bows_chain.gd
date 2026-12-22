# Headless regression test for the bows: two bows and a crossbow of the bowyer,
# three recipes on the existing technologies, and no new technology of their own.
#   godot --headless --path . --script res://tests/test_bows_chain.gd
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

# The recipes of the bows mix plain costs with a choice of glue or resin; the
# check takes the first of every choice to read the amounts as one flat map.
func _res_map(res) -> Dictionary:
    var out: Dictionary = {}
    if typeof(res) == TYPE_DICTIONARY:
        for k in res:
            out[k] = int(res[k])
        return out
    if typeof(res) == TYPE_ARRAY:
        for part in res:
            if typeof(part) == TYPE_DICTIONARY:
                for k in part:
                    out[k] = int(part[k])
            elif typeof(part) == TYPE_ARRAY and part.size() > 0 and typeof(part[0]) == TYPE_DICTIONARY:
                for k in part[0]:
                    out[k] = int(part[0][k])
    return out

func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    # --- 1. The three weapons ------------------------------------------------
    var bow: Dictionary = gd.products.get("bow", {})
    _check(not bow.is_empty() and str(bow.get("category", "")) == "weapons",
        "the bow is a weapons product")
    _check(int(bow.get("price", 0)) == 50, "the bow costs 50")
    var composite: Dictionary = gd.products.get("composite_bow", {})
    _check(not composite.is_empty() and int(composite.get("price", 0)) == 120,
        "the composite bow costs 120")
    var crossbow: Dictionary = gd.products.get("crossbow", {})
    _check(not crossbow.is_empty() and int(crossbow.get("price", 0)) == 200,
        "the crossbow costs 200")

    # --- 2. The recipes: the bowyer alone, no forge --------------------------
    var bow_recipe: Dictionary = gd.find_craft("bow")
    _check(not bow_recipe.is_empty(), "the bow recipe exists")
    var bres: Dictionary = _res_map(bow_recipe.get("resources", {}))
    _check(int(bres.get("@bow_wood", 0)) == 30 and int(bres.get("ropes", 0)) == 10,
        "the bow is carved from a bow wood and strung with cord")
    _check(int(bow_recipe.get("result", {}).get("bow", 0)) == 10,
        "the bow recipe releases 10 bows")
    _check(str(bow_recipe.get("unlock_tech", "")) == "rope_making",
        "the bow waits for the twisted cord")
    var produced: Array = bow_recipe.get("produced_in", [])
    _check("bowyer_house" in produced and "bowyer_workshop" in produced,
        "the bow is made by the bowyer")

    var comp_recipe: Dictionary = gd.find_craft("composite_bow")
    _check(not comp_recipe.is_empty(), "the composite bow recipe exists")
    var cres: Dictionary = _res_map(comp_recipe.get("resources", {}))
    _check(int(cres.get("@bow_wood", 0)) == 20 and int(cres.get("leather", 0)) == 10,
        "the composite bow is laminated from a bow wood and leather")
    _check(int(cres.get("glue", 0)) == 5 or int(cres.get("resin", 0)) == 5,
        "the composite bow is glued with glue or resin")
    _check(str(comp_recipe.get("unlock_tech", "")) == "leatherworking",
        "the composite bow waits for the leatherworking")

    var xbow_recipe: Dictionary = gd.find_craft("crossbow")
    _check(not xbow_recipe.is_empty(), "the crossbow recipe exists")
    var xres: Dictionary = _res_map(xbow_recipe.get("resources", {}))
    _check(int(xres.get("planks", 0)) == 20 and int(xres.get("steel", 0)) == 10
        and int(xres.get("ropes", 0)) == 10,
        "the crossbow mounts steel on planks")
    _check(str(xbow_recipe.get("unlock_tech", "")) == "steel_making",
        "the crossbow waits for the steel")

    # --- 3. The bow woods ----------------------------------------------------
    var woods: Array = gd.product_groups.get("bow_wood", [])
    for pid in ["chestnut_wood", "maple_wood", "bamboo", "mulberry_wood", "yew_wood"]:
        _check(pid in woods, pid + " is a bow wood")
    _check(not ("wood" in woods), "plain wood is not a bow wood")
    _check(bres.has("@bow_wood"), "the bow takes its stave from the bow woods")
    _check(cres.has("@bow_wood"), "the composite bow takes its core from the bow woods")
    _check("yew_wood" in gd.product_groups.get("barrel_wood", []), "the yew also serves the cooper")
    _check(int(gd.products.get("yew_wood", {}).get("price", 0)) == 10, "yew wood costs 10")
    _check(int(gd.products.get("mulberry_wood", {}).get("price", 0)) == 6, "mulberry wood costs 6")
    var yew_tree: Dictionary = gd.raw_resources.get("yew_tree", {})
    _check(not yew_tree.is_empty(), "the yew tree exists")
    _check(int(yew_tree.get("produces", {}).get("yew_wood", 0)) == 10, "the yew gives its wood")
    _check(int(gd.raw_resources.get("mulberry_tree", {}).get("produces", {}).get("mulberry_wood", 0)) == 10,
        "the mulberry gives its wood")

    # --- 4. The shop of the bowyer ------------------------------------------
    var house: Dictionary = {}
    var workshop: Dictionary = {}
    for b in gd.buildings:
        if str(b.get("id", "")) == "bowyer_house":
            house = b
        if str(b.get("id", "")) == "bowyer_workshop":
            workshop = b
    _check(not house.is_empty() and str(house.get("profession", "")) == "bowyer",
        "the bowyer's house works with the bowyer")
    _check(str(house.get("upgrades_into", "")) == "bowyer_workshop",
        "the house grows into the workshop")
    _check(not workshop.is_empty() and str(workshop.get("profession", "")) == "bowyer",
        "the workshop works with the bowyer")
    _check(gd.professions.has("bowyer"), "the bowyer profession exists")

    # --- 5. The icons --------------------------------------------------------
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("bow.png") != null, "the bow icon loads")
    _check(icons.get_texture("composite_bow.png") != null, "the composite bow icon loads")
    _check(icons.get_texture("crossbow.png") != null, "the crossbow icon loads")
    _check(icons.get_texture("bowyer_house.png") != null, "the bowyer's house icon loads")
    _check(icons.get_texture("bowyer_workshop.png") != null, "the bowyer's workshop icon loads")
    _check(icons.get_texture("yew_tree.png") != null, "the yew tree icon loads")
    _check(icons.get_texture("yew_wood.png") != null, "the yew wood icon loads")
    _check(icons.get_texture("mulberry_wood.png") != null, "the mulberry wood icon loads")

    WATCHDOG.report_skipped()
    for pid in ["bow", "composite_bow", "crossbow"]:
        _check(not (pid in gd.product_groups.get("weapons_goods", [])), pid + " stays out of the melee group")

    print("BOWS CHAIN TEST FAILED" if _failed else "BOWS CHAIN TEST OK")
    quit(1 if _failed else 0)

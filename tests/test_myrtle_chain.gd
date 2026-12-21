# Headless regression test for the myrtle chain: the plant of the plantation,
# its two harvests, the oil of the perfumer, and the places the goods belong to.
#   godot --headless --path . --script res://tests/test_myrtle_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        print("FAIL: " + message)

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    # --- 1. The plant of the plantation --------------------------------------
    var plant: Dictionary = gd.raw_resources.get("myrtle_plant", {})
    _check(not plant.is_empty(), "the myrtle must exist as a plant of the map")
    _check(plant.get("improved_by", []) == ["plantation"] \
            and str(plant.get("tech_required", "")) == "plantations",
        "the myrtle is worked at the plantation like the other orchard crops")
    var harvest: Dictionary = plant.get("produces", {})
    _check(harvest.size() == 2 \
            and int(harvest.get("myrtle_berries", 0)) == 10 \
            and int(harvest.get("myrtle_leaves", 0)) == 10,
        "the myrtle rows yield both the berries and the leaves")
    _check(not Array(plant.get("breeding", [])).is_empty(),
        "the myrtle can be planted on the desert oases")

    # --- 2. The berries: fruit and wine --------------------------------------
    var berries: Dictionary = gd.products.get("myrtle_berries", {})
    _check(not berries.is_empty() and str(berries.get("category", "")) == "fruits",
        "the berries are a fruit product")
    _check(gd.product_groups.get("fruits", []).has("myrtle_berries"),
        "the citizens' fruit group includes the myrtle berries")
    _check(gd.product_groups.get("wine_fruits", []).has("myrtle_berries"),
        "the winemaker takes the myrtle berries for fruit wine")

    # --- 3. The leaves: spice, medicine, and the perfumer's oil --------------
    var leaves: Dictionary = gd.products.get("myrtle_leaves", {})
    _check(not leaves.is_empty() and str(leaves.get("category", "")) == "spices",
        "the leaves are a spice product")
    _check(gd.product_groups.get("spices", []).has("myrtle_leaves"),
        "the spice group includes the myrtle leaves")
    _check(gd.product_groups.get("medicine_materials", []).has("myrtle_leaves"),
        "the medicinal materials include the myrtle leaves")

    # The healer's supplies: the leaves are a strong local remedy — myrrh's tier.
    var myrrh_bonus := -1.0
    var myrtle_bonus := -1.0
    for rule in gd.consumption_rules:
        if not (rule is Dictionary):
            continue
        if str(rule.get("resource", "")) != "@medicine_materials":
            continue
        var members: Dictionary = rule.get("members", {})
        myrrh_bonus = float(members.get("myrrh", {}).get("production_bonus", -1.0))
        myrtle_bonus = float(members.get("myrtle_leaves", {}).get("production_bonus", -1.0))
        break
    _check(myrtle_bonus == 0.15,
        "the myrtle leaves must sit in the strongest tier of the medicines")
    _check(myrtle_bonus == myrrh_bonus,
        "the myrtle leaves keep the tier of myrrh")

    # The oil and the scents it enters.
    var oil: Dictionary = gd.products.get("myrtle_oil", {})
    _check(not oil.is_empty() and str(oil.get("category", "")) == "perfumery",
        "the oil is a perfumery product")
    var recipe: Dictionary = gd.find_craft("myrtle_oil")
    _check(not recipe.is_empty(), "the myrtle oil recipe must exist")
    var ingredients: Dictionary = recipe.get("resources", {})
    _check(ingredients.size() == 1 and int(ingredients.get("myrtle_leaves", 0)) == 20,
        "the oil is pressed from the leaves")
    var result: Dictionary = recipe.get("result", {})
    _check(result.size() == 1 and int(result.get("myrtle_oil", 0)) == 5,
        "the recipe releases the myrtle oil")
    for scent_id in ["perfume", "attar"]:
        var scent: Dictionary = gd.find_craft(scent_id)
        var accepts := false
        for variant_group in gd.craft_alternatives(scent):
            for variant in variant_group:
                if str(variant.get("key", "")) == "myrtle_oil":
                    accepts = true
        _check(accepts, "the %s recipe accepts the myrtle oil" % scent_id)

    # --- 4. The icons --------------------------------------------------------
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("myrtle_plant.png") != null, "the myrtle-plant icon loads")
    _check(icons.get_texture("myrtle_berries.png") != null, "the myrtle-berry icon loads")
    _check(icons.get_texture("myrtle_leaves.png") != null, "the myrtle-leaf icon loads")
    _check(icons.get_texture("myrtle_oil.png") != null, "the myrtle-oil icon loads")

    WATCHDOG.report_skipped()
    print("MYRTLE CHAIN TEST FAILED" if _failed else "MYRTLE CHAIN TEST OK")
    quit(1 if _failed else 0)

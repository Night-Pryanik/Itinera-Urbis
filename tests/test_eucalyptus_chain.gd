# Headless regression test for the eucalyptus chain: the tree of the plantation,
# its leaves and its bark, the oil of the perfumer, and the places the goods
# belong to.
#   godot --headless --path . --script res://tests/test_eucalyptus_chain.gd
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

    # --- 1. The tree of the plantation ---------------------------------------
    var tree: Dictionary = gd.raw_resources.get("eucalyptus_tree", {})
    _check(not tree.is_empty(), "the eucalyptus must exist as a plant of the map")
    _check(tree.get("improved_by", []) == ["plantation"] \
            and str(tree.get("tech_required", "")) == "plantations",
        "the eucalyptus is worked at the plantation like the other orchard trees")
    var harvest: Dictionary = tree.get("produces", {})
    _check(harvest.size() == 2 \
            and int(harvest.get("eucalyptus_leaves", 0)) == 10 \
            and int(harvest.get("eucalyptus_bark", 0)) == 10,
        "the eucalyptus rows yield both the leaves and the bark")
    _check(not Array(tree.get("breeding", [])).is_empty(),
        "the eucalyptus can be planted on the desert oases")

    # --- 2. The leaves: medicine and the perfumer's oil ----------------------
    var leaves: Dictionary = gd.products.get("eucalyptus_leaves", {})
    _check(not leaves.is_empty() and str(leaves.get("category", "")) == "other",
        "the leaves are an herbal product")
    _check(gd.product_groups.get("medicine_materials", []).has("eucalyptus_leaves"),
        "the medicinal materials include the eucalyptus leaves")

    # The healer's supplies: the respiratory workhorse — ginger's tier.
    var ginger_bonus := -1.0
    var eucalyptus_bonus := -1.0
    for rule in gd.consumption_rules:
        if not (rule is Dictionary):
            continue
        if str(rule.get("resource", "")) != "@medicine_materials":
            continue
        var members: Dictionary = rule.get("members", {})
        ginger_bonus = float(members.get("ginger", {}).get("production_bonus", -1.0))
        eucalyptus_bonus = float(members.get("eucalyptus_leaves", {}).get("production_bonus", -1.0))
        break
    _check(eucalyptus_bonus == 0.1,
        "the eucalyptus leaves must sit in the middle tier of the medicines")
    _check(eucalyptus_bonus == ginger_bonus,
        "the eucalyptus leaves keep the tier of ginger")

    var oil: Dictionary = gd.products.get("eucalyptus_oil", {})
    _check(not oil.is_empty() and str(oil.get("category", "")) == "perfumery",
        "the oil is a perfumery product")
    var recipe: Dictionary = gd.find_craft("eucalyptus_oil")
    _check(not recipe.is_empty(), "the eucalyptus oil recipe must exist")
    var ingredients: Dictionary = recipe.get("resources", {})
    _check(ingredients.size() == 1 and int(ingredients.get("eucalyptus_leaves", 0)) == 20,
        "the oil is pressed from the leaves")
    var result: Dictionary = recipe.get("result", {})
    _check(result.size() == 1 and int(result.get("eucalyptus_oil", 0)) == 5,
        "the recipe releases the eucalyptus oil")
    for scent_id in ["perfume", "attar"]:
        var scent: Dictionary = gd.find_craft(scent_id)
        var accepts := false
        for variant_group in gd.craft_alternatives(scent):
            for variant in variant_group:
                if str(variant.get("key", "")) == "eucalyptus_oil":
                    accepts = true
        _check(accepts, "the %s recipe accepts the eucalyptus oil" % scent_id)

    # --- 3. The bark: the paper and the tan ----------------------------------
    var bark: Dictionary = gd.products.get("eucalyptus_bark", {})
    _check(not bark.is_empty() and str(bark.get("category", "")) == "material",
        "the bark is a material product")
    _check(gd.product_groups.get("tannins", []).has("eucalyptus_bark"),
        "the tanning agents include the eucalyptus bark")
    _check(gd.product_groups.get("paper_fibers", []).has("eucalyptus_bark"),
        "the paper fibres include the eucalyptus bark")

    # --- 4. The icons --------------------------------------------------------
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("eucalyptus_plant.png") != null, "the eucalyptus icon loads")
    _check(icons.get_texture("eucalyptus_leaves.png") != null, "the leaf icon loads")
    _check(icons.get_texture("eucalyptus_bark.png") != null, "the bark icon loads")
    _check(icons.get_texture("eucalyptus_oil.png") != null, "the oil icon loads")

    WATCHDOG.report_skipped()
    print("EUCALYPTUS CHAIN TEST FAILED" if _failed else "EUCALYPTUS CHAIN TEST OK")
    quit(1 if _failed else 0)

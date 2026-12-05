# Headless regression test for the oil palm: technical pulp and nut kernels
# both press into vegetable oil, the kernels are eaten with @nuts while the
# pulp stays off the table, the sap brews toddy and boils sugar, the residue
# feeds livestock, and the tree spawns only in humid warm climates.
#   godot --headless --path . --script res://tests/test_oil_palm_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const PLANT_ID := "oil_palm"
const PULP_ID := "palm_pulp"
const KERNEL_ID := "palm_kernels"
const SAP_ID := "palm_sap"
const FEED_ID := "feed"

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    var palm: Dictionary = gd.raw_resources.get(PLANT_ID, {})
    _check(not palm.is_empty(), "the oil palm is a map resource")
    var produces: Dictionary = palm.get("produces", {})
    _check(float(produces.get(PULP_ID, 0)) > 0.0, "the oil palm yields technical palm pulp")
    _check(float(produces.get(KERNEL_ID, 0)) > 0.0, "the oil palm yields palm kernels")
    _check(float(produces.get(SAP_ID, 0)) > 0.0, "the oil palm yields palm sap")
    _check(float(produces.get(FEED_ID, 0)) > 0.0, "the oil palm yields livestock fodder")
    _check("plantation" in palm.get("improved_by", []), "plantations harvest the oil palm")
    _check(palm.get("tech_required", "") == "plantations", "cultivation requires plantations")
    var subgroup: Variant = palm.get("subgroup", [])
    var subgroups: Array = subgroup if subgroup is Array else [subgroup]
    _check(subgroups.has("oil_plants") and subgroups.has("nuts") and not subgroups.has("fruits"),
        "the oil palm is filed under oil plants and nuts")

    # The palm stands only in humid warm zones — rainforest cover and wet
    # clearings alike — and never in dry tropics or cold climates.
    var generator = load("res://scripts/map_generator.gd").new()
    var rainforest := [[{"terrain": "tropical_plain", "cover": "tropical_rainforest", "climate": "tropical_wet"}]]
    generator.place_all_resources(rainforest, {PLANT_ID: palm}, 1, 1, -2, -2)
    _check(rainforest[0][0].get("resource", "") == PLANT_ID, "the oil palm spawns in the rainforest")
    var wet_clearing := [[{"terrain": "tropical_plain", "cover": "none", "climate": "savanna_wet"}]]
    generator.place_all_resources(wet_clearing, {PLANT_ID: palm}, 1, 1, -2, -2)
    _check(wet_clearing[0][0].get("resource", "") == PLANT_ID, "the oil palm spawns on a wet savanna clearing")
    var dry_tropics := [[{"terrain": "tropical_plain", "cover": "none", "climate": "tropical_dry"}]]
    generator.place_all_resources(dry_tropics, {PLANT_ID: palm}, 1, 1, -2, -2)
    _check(dry_tropics[0][0].get("resource", "") != PLANT_ID, "the oil palm does not spawn in a dry tropical climate")
    var cold := [[{"terrain": "boreal_plain", "cover": "none", "climate": "boreal_wet"}]]
    generator.place_all_resources(cold, {PLANT_ID: palm}, 1, 1, -2, -2)
    _check(cold[0][0].get("resource", "") != PLANT_ID, "the oil palm does not spawn in a boreal climate")
    generator.free()

    var pulp: Dictionary = gd.products.get(PULP_ID, {})
    var kernels: Dictionary = gd.products.get(KERNEL_ID, {})
    _check(not pulp.is_empty() and str(pulp.get("category", "")) == "material",
        "palm pulp is a technical material")
    _check(not kernels.is_empty() and str(kernels.get("category", "")) == "nuts",
        "palm kernels are filed under nuts")

    var oil_crops: Array = gd.product_groups.get("oil_crops", [])
    var nuts: Array = gd.product_groups.get("nuts", [])
    var fruits: Array = gd.product_groups.get("fruits", [])
    _check(oil_crops.has(PULP_ID), "palm pulp is an oil crop for the press")
    _check(not fruits.has(PULP_ID) and not nuts.has(PULP_ID),
        "palm pulp is not eaten as fruit or nut")
    _check(oil_crops.has(KERNEL_ID), "palm kernels are an oil crop for the press")
    _check(nuts.has(KERNEL_ID) and not fruits.has(KERNEL_ID),
        "palm kernels are eaten with @nuts")

    # The press takes both the pulp and the kernels through @oil_crops.
    var oil: Dictionary = gd.find_craft("vegetable_oil")
    _check(not oil.is_empty(), "the vegetable oil recipe exists")
    if not oil.is_empty():
        var oil_terms: Array = gd.craft_alternatives(oil)
        _check(oil_terms.size() == 1 and str(oil_terms[0][0].get("key", "")) == "@oil_crops",
            "the press presses any oil crop")
        _test_cycle(city, oil, {PULP_ID: 20}, "vegetable_oil", "oil from palm pulp")
        _test_cycle(city, oil, {KERNEL_ID: 20}, "vegetable_oil", "oil from palm kernels")

    # The sap brews and boils with the coconut's, and the toddy distils on.
    var toddy: Dictionary = gd.find_craft("toddy")
    _check(not toddy.is_empty(), "the toddy recipe exists")
    if not toddy.is_empty():
        _test_cycle(city, toddy, {SAP_ID: 20}, "toddy", "toddy from palm sap")
    var sugar: Dictionary = gd.find_craft("sugar")
    _check(not sugar.is_empty(), "the sugar recipe exists")
    if not sugar.is_empty():
        var sugar_terms: Array = gd.craft_alternatives(sugar)
        var sap_in_sugar := false
        for term in sugar_terms:
            for variant in term:
                if str(variant.get("key", "")) == SAP_ID:
                    sap_in_sugar = true
        _check(sap_in_sugar, "palm sap is one of the sweet juices of the boiler")
        _test_cycle(city, sugar, {SAP_ID: 20}, "sugar", "sugar from palm sap")
    var arrack: Dictionary = gd.find_craft("arrack")
    _check(not arrack.is_empty(), "the arrack recipe exists")

    var icons = root.get_node("IconRegistry")
    _check(icons.get_texture("oil_palm.png") != null, "the oil palm icon loads")
    _check(icons.get_texture("palm_pulp.png") != null, "the palm pulp icon loads")
    _check(icons.get_texture("palm_kernels.png") != null, "the palm kernels icon loads")

    WATCHDOG.report_skipped()
    print("OIL PALM CHAIN TEST FAILED" if _failed else "OIL PALM CHAIN TEST OK")
    quit(1 if _failed else 0)

func _test_cycle(city: Node, recipe: Dictionary, inputs: Dictionary, output: String, label: String) -> void:
    city.city_storage.clear()
    for pid in inputs:
        city.add_to_storage(pid, inputs[pid], "common")
    var container = load("res://scripts/craft_container.gd").new(recipe)
    var result: Dictionary = container.tick(float(recipe.get("time", 1)), true, "best")
    _check(bool(result.get("completed", false)), label + " completion")
    var quantity := 0
    for release in result.get("releases", []):
        if str(release.get("pid", "")) == output:
            quantity += int(release.get("amount", 0))
    _check(quantity == int(recipe.get("result", {}).get(output, 0)), label + " output")
    for pid in inputs:
        _check(int(city.get_storage_amount(pid)) == 0, label + " consumes " + str(pid))

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

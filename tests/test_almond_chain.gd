# Headless regression test for almonds, almond oil, and perfume carriers:
#   godot --headless --path . --script res://tests/test_almond_chain.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const ALMONDS_ID := "almonds"
const ALMOND_OIL_ID := "almond_oil"

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var city = get_root().get_node("CityData")
    city.setup()

    var almonds: Dictionary = gd.products.get(ALMONDS_ID, {})
    _check(not almonds.is_empty() and str(almonds.get("category", "")) == "nuts",
        "almonds are a distinct nut product")
    _check(gd.product_groups.get("nuts", []).has(ALMONDS_ID),
        "the citizens' nut group includes almonds")
    _check(gd.product_groups.get("oil_crops", []).has(ALMONDS_ID),
        "almonds can also be pressed with the other oil crops")

    var nut_consumption: Dictionary = {}
    for entry in gd.get_profession_consumption("all"):
        if str(entry.get("display_key", "")) == "@nuts":
            nut_consumption = entry
            break
    _check(not nut_consumption.is_empty()
        and nut_consumption.get("group_members", []).has(ALMONDS_ID),
        "the residents consume almonds through @nuts")

    var additional_food_consumption: Dictionary = {}
    for aux_entry in gd.get_profession_consumption("all"):
        if str(aux_entry.get("display_key", "")) == "@aux_food":
            additional_food_consumption = aux_entry
            break
    _check(not additional_food_consumption.is_empty()
        and additional_food_consumption.get("group_members", []).has(ALMOND_OIL_ID),
        "the residents consume almond oil through @aux_food")

    var almond_tree: Dictionary = gd.raw_resources.get("almond_tree", {})
    _check(not almond_tree.is_empty()
        and int(almond_tree.get("produces", {}).get(ALMONDS_ID, 0)) > 0,
        "the almond tree yields almonds")
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("almonds.png") != null,
        "the almond icon loads")
    _check(icons.get_texture("almond_tree.png") != null,
        "the almond tree icon loads")

    var almond_oil: Dictionary = gd.products.get(ALMOND_OIL_ID, {})
    _check(not almond_oil.is_empty()
        and str(almond_oil.get("category", "")) == "aux_food",
        "almond oil is additional food, not a staple")
    _check(not city.city_food_pool.has(ALMOND_OIL_ID),
        "almond oil stays out of the staple-food pool")
    _check(not city.city_food_pool.has(ALMONDS_ID),
        "almonds remain in the separate nut-consumption group")

    var oil_recipe: Dictionary = gd.find_craft(ALMOND_OIL_ID)
    _check(not oil_recipe.is_empty(), "the almond-oil recipe exists")
    _check(oil_recipe.get("produced_in", []).has("oilmaker_house")
        and oil_recipe.get("produced_in", []).has("oil_mill")
        and city.can_craft_in(ALMOND_OIL_ID, "oilmaker_house")
        and city.can_craft_in(ALMOND_OIL_ID, "oil_mill"),
        "the oil press buildings can make almond oil")
    var oil_ingredients: Array = gd.craft_alternatives(oil_recipe)
    _check(oil_ingredients.size() == 1
        and str(oil_ingredients[0][0].get("key", "")) == ALMONDS_ID,
        "almond oil is pressed directly from almonds")

    city.add_to_storage(ALMONDS_ID, 20)
    var oil_container = load("res://scripts/craft_container.gd").new(oil_recipe)
    var oil_result: Dictionary = oil_container.tick(float(oil_recipe.get("time", 1.0)), true)
    _check(bool(oil_result.get("completed", false)),
        "the almond-oil recipe completes with almonds")
    _check(city.get_storage_amount(ALMONDS_ID) == 0,
        "the almond-oil recipe consumes its almonds")
    _check(_released_quantity(oil_result, ALMOND_OIL_ID)
        == int(oil_recipe.get("result", {}).get(ALMOND_OIL_ID, 0)),
        "the almond-oil recipe releases its product")
    oil_container.free()

    var perfume: Dictionary = gd.find_craft("perfume")
    var perfume_ingredients: Array = gd.craft_alternatives(perfume)
    var carrier_group: Array = []
    for ingredient_group in perfume_ingredients:
        var has_carrier := false
        for variant in ingredient_group:
            if str(variant.get("key", "")) in ["vegetable_oil", ALMOND_OIL_ID]:
                has_carrier = true
                break
        if has_carrier:
            carrier_group = ingredient_group
            break
    var carrier_keys: Array = []
    for carrier in carrier_group:
        carrier_keys.append(str(carrier.get("key", "")))
    _check(perfume_ingredients.size() == 2 and carrier_group.size() == 2
        and carrier_keys.has("vegetable_oil") and carrier_keys.has(ALMOND_OIL_ID),
        "perfume accepts either vegetable oil or almond oil in one carrier slot")
    if carrier_group.size() == 2:
        _check(int(carrier_group[0].get("amount", 0)) == 10
            and int(carrier_group[1].get("amount", 0)) == 10,
            "both perfume carriers use the same amount")

    city.setup()
    city.add_to_storage("frankincense", 20)
    city.add_to_storage(ALMOND_OIL_ID, 10)
    var perfume_container = load("res://scripts/craft_container.gd").new(perfume)
    var perfume_result: Dictionary = perfume_container.tick(float(perfume.get("time", 1.0)), true)
    _check(bool(perfume_result.get("completed", false)),
        "perfume can be made with almond oil and no vegetable oil")
    _check(city.get_storage_amount("vegetable_oil") == 0,
        "almond oil replaces rather than adds to vegetable oil")
    _check(_released_quantity(perfume_result, "perfume")
        == int(perfume.get("result", {}).get("perfume", 0)),
        "the perfume recipe still releases perfume")
    perfume_container.free()

    _check(icons.get_texture("almond_oil.png") != null, "the almond-oil icon loads")

    WATCHDOG.report_skipped()
    print("ALMOND CHAIN TEST FAILED" if _failed else "ALMOND CHAIN TEST OK")
    quit(1 if _failed else 0)

func _released_quantity(result: Dictionary, product_id: String) -> int:
    var quantity := 0
    for release in result.get("releases", []):
        if str(release.get("pid", "")) == product_id:
            quantity += int(release.get("amount", 0))
    return quantity

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

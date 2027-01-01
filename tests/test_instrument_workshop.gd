# Headless regression test for the instrument maker's house and its instruments:
#   godot --headless --path . --script res://tests/test_instrument_maker_house.gd
#
# Checks:
#   1. The house opens with Patronage of the Arts and is staffed by the instrument maker.
#   2. The mammals of the herd give guts at the slaughterhouse; the birds give none.
#   3. Three recipes make the same string instruments: gut strings from the start, silk
#      strings after Sericulture and metal strings of any drawn metal after Wire Drawing.
#   4. Every recipe completes a cycle in the house from its own string material.
#   5. Four recipes make the same wind instruments: wood from the start, bamboo or papyrus
#      reed after Plantations, fired clay or kaolin after Pottery and sheet metal after
#      Metallurgy.
#   6. Three recipes make the same percussion instruments: wood from the start, leather
#      drumheads after Leatherworking and metal gongs and cymbals after Metallurgy.
#   7. The musicians of the odeon wear out all three kinds of instruments, and each kind
#      gives its own production bonus.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const BUILDING_ID := "instrument_maker_house"
const MANUFACTORY_ID := "instrument_manufactory"
const PRODUCT_ID := "string_instruments"
const WIND_ID := "wind_instruments"
const HARD_METALS := ["copper", "bronze", "brass", "iron", "steel"]
const WIND_METALS := ["copper", "bronze", "brass", "iron", "steel", "silver", "gold"]
const PERCUSSION_ID := "percussion_instruments"
const GUTS_ID := "guts"
const STRING_METALS := ["copper", "bronze", "brass", "iron", "steel", "silver", "gold"]

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    _test_building(gd)
    _test_guts(gd)
    _test_recipes(gd, city)
    _test_wind_recipes(gd, city)
    _test_percussion_recipes(gd, city)
    _test_consumption(gd)

    WATCHDOG.report_skipped()
    print("INSTRUMENT MAKER'S HOUSE TEST FAILED" if _failed else "INSTRUMENT MAKER'S HOUSE TEST OK")
    quit(1 if _failed else 0)

func _test_building(gd: Node) -> void:
    var building: Dictionary = gd.get_building_data(BUILDING_ID)
    _check(not building.is_empty(), "the instrument maker's house exists")
    _check(str(building.get("unlock_tech", "")) == "art_patronage",
        "the instrument maker's house opens with Patronage of the Arts")
    _check(str(building.get("profession", "")) == "instrument_maker",
        "the instrument maker works in the house")
    _check(not gd.get_profession("instrument_maker").is_empty(), "the instrument maker profession exists")
    _check(building.get("default_recipes", []).has(PRODUCT_ID), "the house starts on gut-strung instruments")
    var icons = root.get_node("IconRegistry")
    _check(icons.get_texture(str(building.get("icon", ""))) != null, "the instrument maker's house icon loads")
    _check(str(building.get("upgrades_into", "")) == MANUFACTORY_ID,
        "the house upgrades into the instrument manufactory")
    var manufactory: Dictionary = gd.get_building_data(MANUFACTORY_ID)
    _check(not manufactory.is_empty(), "the instrument manufactory exists")
    _check(str(manufactory.get("unlock_tech", "")) == "guilds",
        "the instrument manufactory opens with Guilds")
    _check(str(manufactory.get("profession", "")) == "instrument_maker",
        "the instrument maker works in the manufactory")
    _check(float(manufactory.get("production_slots", 0)) == 3.0,
        "the manufactory has three production slots")
    _check(icons.get_texture(str(manufactory.get("icon", ""))) != null,
        "the instrument manufactory icon loads")

    var product: Dictionary = gd.products.get(PRODUCT_ID, {})
    _check(not product.is_empty(), "the string instruments are a product")
    _check(str(product.get("unlock_tech", "")) == "art_patronage",
        "the string instruments are available with Patronage of the Arts")

func _test_guts(gd: Node) -> void:
    var guts: Dictionary = gd.products.get(GUTS_ID, {})
    _check(not guts.is_empty() and str(guts.get("category", "")) == "material", "guts are a material")
    _check(root.get_node("IconRegistry").get_texture(str(guts.get("icon", ""))) != null, "the guts icon loads")
    for recipe_id in ["beef", "mutton", "goat_meat", "horse_meat", "pork", "venison",
            "camel_meat", "llama_meat", "alpaca_meat"]:
        var recipe: Dictionary = gd.find_craft(recipe_id)
        _check(int(recipe.get("result", {}).get(GUTS_ID, 0)) > 0, "butchering gives guts: " + recipe_id)
    for recipe_id in ["chicken_meat", "turkey_meat", "duck_meat", "goose_meat", "pigeon_meat"]:
        var recipe: Dictionary = gd.find_craft(recipe_id)
        _check(not recipe.is_empty() and not recipe.get("result", {}).has(GUTS_ID),
            "the birds give no guts: " + recipe_id)
    var instrument_price := float(gd.products.get(PRODUCT_ID, {}).get("price", 0))
    _check(float(guts.get("price", 0)) < instrument_price, "an instrument is worth more than its guts")

func _test_recipes(gd: Node, city: Node) -> void:
    var expected := {
        PRODUCT_ID: {"tech": "art_patronage", "inputs": {"planks": 20, GUTS_ID: 20}},
        "string_instruments_silk": {"tech": "sericulture", "inputs": {"planks": 20, "silk": 5}},
        "string_instruments_metal": {"tech": "wire_drawing", "inputs": {"planks": 20, "iron": 5}},
    }
    var count := 0
    for recipe in gd.crafts:
        if int(recipe.get("result", {}).get(PRODUCT_ID, 0)) > 0:
            count += 1
            _check(recipe.get("produced_in", []) == [BUILDING_ID, MANUFACTORY_ID],
                "the string instruments are made only in the house and the manufactory: " + str(recipe.get("id", "")))
    _check(count == 3, "three recipes make string instruments (got %d)" % count)

    for recipe_id in expected:
        var recipe: Dictionary = gd.find_craft(recipe_id)
        _check(not recipe.is_empty(), "the recipe exists: " + recipe_id)
        if recipe.is_empty():
            continue
        _check(str(recipe.get("unlock_tech", "")) == str(expected[recipe_id]["tech"]),
            "the recipe keeps its gate: " + recipe_id)
        _check(_ingredient_ids(recipe.get("resources", {})).has("planks"), "the body is wooden: " + recipe_id)
        _test_cycle(city, recipe, expected[recipe_id]["inputs"], recipe_id)

    var metal: Dictionary = gd.find_craft("string_instruments_metal")
    var metals: Array = _ingredient_ids(metal.get("resources", {}))
    for metal_id in STRING_METALS:
        _check(metals.has(metal_id), "metal strings can be drawn from " + metal_id)
        _check(not gd.products.get(metal_id, {}).is_empty(), "the string metal is a product: " + metal_id)
    _test_cycle(city, metal, {"planks": 20, "gold": 5}, "string_instruments_metal (gold)")

func _test_wind_recipes(gd: Node, city: Node) -> void:
    var product: Dictionary = gd.products.get(WIND_ID, {})
    _check(not product.is_empty(), "the wind instruments are a product")
    _check(str(product.get("unlock_tech", "")) == "art_patronage",
        "the wind instruments are available with Patronage of the Arts")

    var expected := {
        WIND_ID: {"tech": "art_patronage", "inputs": {"planks": 20}},
        "wind_instruments_reed": {"tech": "plantations", "inputs": {"bamboo": 20}},
        "wind_instruments_ceramic": {"tech": "pottery", "inputs": {"clay": 20}},
        "wind_instruments_metal": {"tech": "metallurgy", "inputs": {"brass": 5}},
    }
    var count := 0
    for recipe in gd.crafts:
        if int(recipe.get("result", {}).get(WIND_ID, 0)) > 0:
            count += 1
            _check(recipe.get("produced_in", []) == [BUILDING_ID, MANUFACTORY_ID],
                "the wind instruments are made only in the house and the manufactory: " + str(recipe.get("id", "")))
    _check(count == 4, "four recipes make wind instruments (got %d)" % count)

    for recipe_id in expected:
        var recipe: Dictionary = gd.find_craft(recipe_id)
        _check(not recipe.is_empty(), "the recipe exists: " + recipe_id)
        if recipe.is_empty():
            continue
        _check(str(recipe.get("unlock_tech", "")) == str(expected[recipe_id]["tech"]),
            "the recipe keeps its gate: " + recipe_id)
        _test_cycle(city, recipe, expected[recipe_id]["inputs"], recipe_id, WIND_ID)

    var reed: Dictionary = gd.find_craft("wind_instruments_reed")
    var reeds: Array = _ingredient_ids(reed.get("resources", {}))
    _check(reeds.has("bamboo") and reeds.has("papyrus_plant"), "the reed is bamboo or papyrus")
    _test_cycle(city, reed, {"papyrus_plant": 20}, "wind_instruments_reed (papyrus)", WIND_ID)

    var ceramic: Dictionary = gd.find_craft("wind_instruments_ceramic")
    _test_cycle(city, ceramic, {"kaolin": 20}, "wind_instruments_ceramic (kaolin)", WIND_ID)

    var metal: Dictionary = gd.find_craft("wind_instruments_metal")
    var metals: Array = _ingredient_ids(metal.get("resources", {}))
    for metal_id in WIND_METALS:
        _check(metals.has(metal_id), "horns can be hammered from " + metal_id)
        _check(not gd.products.get(metal_id, {}).is_empty(), "the horn metal is a product: " + metal_id)
    _test_cycle(city, metal, {"steel": 5}, "wind_instruments_metal (steel)", WIND_ID)

func _test_percussion_recipes(gd: Node, city: Node) -> void:
    var product: Dictionary = gd.products.get(PERCUSSION_ID, {})
    _check(not product.is_empty(), "the percussion instruments are a product")
    _check(str(product.get("unlock_tech", "")) == "art_patronage",
        "the percussion instruments are available with Patronage of the Arts")

    var expected := {
        PERCUSSION_ID: {"tech": "art_patronage", "inputs": {"planks": 20}},
        "percussion_instruments_leather": {"tech": "leatherworking", "inputs": {"planks": 10, "leather": 10}},
        "percussion_instruments_metal": {"tech": "metallurgy", "inputs": {"bronze": 5}},
    }
    var count := 0
    for recipe in gd.crafts:
        if int(recipe.get("result", {}).get(PERCUSSION_ID, 0)) > 0:
            count += 1
            _check(recipe.get("produced_in", []) == [BUILDING_ID, MANUFACTORY_ID],
                "the percussion instruments are made only in the house and the manufactory: " + str(recipe.get("id", "")))
    _check(count == 3, "three recipes make percussion instruments (got %d)" % count)

    for recipe_id in expected:
        var recipe: Dictionary = gd.find_craft(recipe_id)
        _check(not recipe.is_empty(), "the recipe exists: " + recipe_id)
        if recipe.is_empty():
            continue
        _check(str(recipe.get("unlock_tech", "")) == str(expected[recipe_id]["tech"]),
            "the recipe keeps its gate: " + recipe_id)
        _test_cycle(city, recipe, expected[recipe_id]["inputs"], recipe_id, PERCUSSION_ID)

    var metal: Dictionary = gd.find_craft("percussion_instruments_metal")
    var metals: Array = _ingredient_ids(metal.get("resources", {}))
    for metal_id in HARD_METALS:
        _check(metals.has(metal_id), "gongs and cymbals can be made from " + metal_id)
        _check(not gd.products.get(metal_id, {}).is_empty(), "the gong metal is a product: " + metal_id)
    _check(metals.has("cast_iron"), "the great bells can be cast from cast iron")
    _test_cycle(city, metal, {"iron": 5}, "percussion_instruments_metal (iron)", PERCUSSION_ID)

func _test_consumption(gd: Node) -> void:
    var icons = root.get_node("IconRegistry")
    for product_id in [PRODUCT_ID, WIND_ID, PERCUSSION_ID]:
        var icon := str(gd.products.get(product_id, {}).get("icon", ""))
        _check(icons.get_texture(icon) != null, "the icon loads: " + product_id)
    for product_id in [PRODUCT_ID, WIND_ID, PERCUSSION_ID]:
        var found := false
        for rule in gd.consumption_rules:
            if str(rule.get("resource", "")) != product_id:
                continue
            if not rule.get("profession", []).has("musician"):
                continue
            found = true
            _check(is_equal_approx(float(rule.get("production_bonus", 0)), 0.1),
                "the instruments give the concerts a +10% bonus: " + product_id)
        _check(found, "the musicians of the odeon use " + product_id)

func _test_cycle(city: Node, recipe: Dictionary, inputs: Dictionary, label: String,
        output: String = PRODUCT_ID) -> void:
    city.city_storage.clear()
    for pid in inputs:
        city.add_to_storage(pid, inputs[pid], "common")
    var container = load("res://scripts/craft_container.gd").new(recipe)
    var result: Dictionary = container.tick(float(recipe.get("time", 1)), true, "best")
    _check(bool(result.get("completed", false)), label + " completes a cycle")
    var quantity := 0
    for release in result.get("releases", []):
        if str(release.get("pid", "")) == output:
            quantity += int(release.get("amount", 0))
    _check(quantity == int(recipe.get("result", {}).get(output, 0)), label + " releases its instruments")
    for pid in inputs:
        _check(int(city.get_storage_amount(pid)) == 0, label + " consumes " + str(pid))

func _ingredient_ids(raw) -> Array:
    var ids: Array = []
    if raw is Dictionary:
        return raw.keys()
    if raw is Array:
        for term in raw:
            if term is Dictionary:
                ids.append_array(term.keys())
            elif term is Array:
                for variant in term:
                    if variant is Dictionary:
                        ids.append_array(variant.keys())
    return ids

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

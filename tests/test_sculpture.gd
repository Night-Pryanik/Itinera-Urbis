# Headless test of the art workshop's sculpture craft:
#   godot --headless --path . --script res://tests/test_sculpture.gd
#
# The art workshop runs the "sculpture" pass recipe instead of the shared
# "entertainment" one. The recipe spends one of three material groups — stone,
# metal or precious wood — as its craft ingredient, so the workshop produces
# entertainment only while one of them is in storage, and no material grants a
# production bonus.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const STONE_GROUP := [
    "marble", "granite", "soapstone", "limestone", "sandstone",
]
const METAL_GROUP := [
    "bronze", "brass", "copper", "cast_iron", "iron", "steel",
]
const PIGMENT_LIST := [
    "ochre", "indigo", "henna", "purple", "sepia", "rose_madder", "woad",
    "campeche", "brazilwood_red", "carthamin", "carmine", "cinnabar",
    "ultramarine", "malachite", "sumac_yellow", "quebracho_brown",
    "lead_white", "minium", "verdigris", "scheeles_green", "orpiment", "smalt",
]
const FRESCO_PIGMENT_LIST := [
    "ochre", "cinnabar", "ultramarine", "malachite", "lead_white",
    "minium", "verdigris", "orpiment", "smalt",
]
const TESSERAE_LIST := [
    "smalt", "violet_glass", "copper_ruby_glass", "gold_ruby_glass", "stemalit",
    "opal_glass",
    "marble", "granite", "porphyry", "basalt", "alabaster", "soapstone", "obsidian",
    "nephrite", "labradorite", "lazurite_ore", "amethyst", "opal", "pearl", "coral",
]

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    get_root().get_node("SaveManager").new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")
    gdata.load_all_data()

    _test_data(gdata, city)
    await _test_craft(gdata, city)

    print("SCULPTURE TEST FAILED" if _failed else "SCULPTURE TEST OK")
    quit(1 if _failed else 0)

func _test_data(gdata: Node, city: Node) -> void:
    var craft: Dictionary = {}
    for c in gdata.crafts:
        if str(c.get("id", "")) == "sculpture":
            craft = c
            break
    _check(not craft.is_empty(), "the sculpture craft exists")
    if craft.is_empty():
        return
    _check(str(craft.get("produced_in", [])).find("art_workshop") != -1,
        "the sculpture craft is produced in the art workshop")

    # The recipe offers the three material families as alternatives.
    var alternatives: Array = gdata.craft_alternatives(craft)
    _check(alternatives.size() == 1, "the sculpture craft has one material demand")
    if alternatives.size() != 1:
        return
    var term: Array = alternatives[0]
    var keys: Array = []
    for variant in term:
        keys.append(str(variant.get("key", "")))
    _check(keys.has("@sculpture_stone"), "stone is a sculpture material")
    _check(keys.has("@sculpture_metal"), "metal is a sculpture material")
    _check(keys.has("@precious_woods"), "precious wood is a sculpture material")
    var amount := int(term[0].get("amount", 0))
    _check(amount >= 10, "the craft spends at least ten units of material")

    _check(city.can_craft_in("sculpture", "art_workshop"),
        "the sculpture craft is craftable in the art workshop")
    _check(city.can_craft_in("painting", "art_workshop"),
        "the painting craft is craftable in the art workshop")
    _check(city.can_craft_in("fresco", "art_workshop"),
        "the fresco craft is craftable in the art workshop")

    # The building itself yields the same base entertainment as any cultural building; the
    # difference comes from the recipes — the material ones give two, the costless one stays
    # at one.
    var workshop: Dictionary = {}
    for b in gdata.buildings:
        if str(b.get("id", "")) == "art_workshop":
            workshop = b
            break
    _check(int(workshop.get("additional_yield", {}).get("entertainment", 0)) == 1,
        "the art workshop yields the base entertainment like the other cultural buildings")
    for craft_id in ["sculpture", "painting", "fresco", "mosaic", "terra_cotta",
            "featherwork", "shell_inlay", "lacquerware", "enamel_painting"]:
        var c: Dictionary = {}
        for rec in gdata.crafts:
            if str(rec.get("id", "")) == craft_id:
                c = rec
                break
        _check(int(c.get("display_result", {}).get("entertainment", 0)) == 2,
            craft_id + " declares a yield of two entertainment")

    # Each craft gates on the technology of its defining material, not on patronage alone:
    # sculpture and painting need only the art workshop, fresco and mosaic need lime and
    # glass, and the world crafts gate on their own materials.
    var expected_tech := {
        "sculpture": "art_patronage",
        "painting": "art_patronage",
        "fresco": "limestone_burning",
        "mosaic": "glassmaking",
        "terra_cotta": "pottery",
        "featherwork": "art_patronage",
        "shell_inlay": "art_patronage",
        "lacquerware": "wood_processing",
        "enamel_painting": "alchemy",
    }
    for craft_id in expected_tech:
        var c: Dictionary = {}
        for rec in gdata.crafts:
            if str(rec.get("id", "")) == craft_id:
                c = rec
                break
        _check(str(c.get("unlock_tech", "")) == expected_tech[craft_id],
            craft_id + " gates on the technology of its material (got \"%s\")"
                % str(c.get("unlock_tech", "")))

    # The theater and the odeon share the same base and the costless recipe.
    for bld_id in ["theater", "odeon"]:
        var cb: Dictionary = {}
        for b in gdata.buildings:
            if str(b.get("id", "")) == bld_id:
                cb = b
                break
        _check(int(cb.get("additional_yield", {}).get("entertainment", 0)) == 1,
            bld_id + " yields the base entertainment")
    var ent_recipe: Dictionary = {}
    for rec in gdata.crafts:
        if str(rec.get("id", "")) == "entertainment":
            ent_recipe = rec
            break
    _check(int(ent_recipe.get("display_result", {}).get("entertainment", 0)) == 1,
        "the entertainment recipe declares the base yield of one")

    _check_group(gdata, "sculpture_stone", STONE_GROUP)
    _check_group(gdata, "sculpture_metal", METAL_GROUP)
    _check((gdata.product_groups.get("precious_woods", []) as Array).size() > 0,
        "the precious woods group exists")

    _test_painting_data(gdata, city)
    _test_mosaic_data(gdata, city)
    _test_world_crafts_data(gdata, city)

    # The materials are craft ingredients, not consumption rules: no production bonus.
    for rule in gdata.consumption_rules:
        var res := str(rule.get("resource", ""))
        if res == "@sculpture_stone" or res == "@sculpture_metal" \
                or res == "@precious_woods":
            _check(false, res + " must not be a consumption rule")
            return

    # The sculptor wears out work tools, which carry the production bonus.
    _check(gdata.get_resource_consumer_professions("@instruments").has("artist"),
        "the artist must consume the work-tool group")
    var tools_rule := _find_rule(gdata, "@instruments", "artist")
    _check(not tools_rule.is_empty(), "the artist consumes the @instruments rule")
    if not tools_rule.is_empty():
        var members: Dictionary = tools_rule.get("members", {})
        _check(not members.is_empty(), "the tool rule carries per-metal bonuses")
        for pid in members:
            if float((members[pid] as Dictionary).get("production_bonus", 0.0)) <= 0.0:
                _check(false, pid + " must grant a production bonus")
                return

func _find_rule(gdata: Node, resource: String, prof: String) -> Dictionary:
    for rule in gdata.consumption_rules:
        if str(rule.get("resource", "")) != resource:
            continue
        if prof in (rule.get("profession", []) as Array):
            return rule
    return {}

func _check_group(gdata: Node, group_id: String, expected: Array) -> void:
    var group: Array = gdata.product_groups.get(group_id, [])
    for pid in expected:
        _check(group.has(pid), "the group " + group_id + " holds " + pid)
    _check(group.size() == expected.size(),
        "the group " + group_id + " holds exactly its members")

func _test_painting_data(gdata: Node, city: Node) -> void:
    var craft: Dictionary = {}
    for c in gdata.crafts:
        if str(c.get("id", "")) == "painting":
            craft = c
            break
    _check(not craft.is_empty(), "the painting craft exists")
    if craft.is_empty():
        return
    _check(str(craft.get("produced_in", [])).find("art_workshop") != -1,
        "the painting craft is produced in the art workshop")

    var alternatives: Array = gdata.craft_alternatives(craft)
    _check(alternatives.size() == 2, "painting needs a pigment and a ground")
    var keys: Array = []
    for term in alternatives:
        for variant in term:
            keys.append(str(variant.get("key", "")))
    _check(keys.has("@pigments"), "painting consumes the pigment group")
    _check(keys.has("@painting_supports"), "painting consumes the support group")

    _check_group(gdata, "pigments", PIGMENT_LIST)
    var supports: Array = gdata.product_groups.get("painting_supports", [])
    for pid in ["canvas", "planks", "silk"]:
        _check(supports.has(pid), "the supports group holds " + pid)
    _check(supports.size() == 3, "the supports group holds canvas, panels and silk")

    _check(city.can_craft_in("painting", "art_workshop"),
        "the painting craft is craftable in the art workshop")

    _test_fresco_data(gdata, city)

func _test_fresco_data(gdata: Node, city: Node) -> void:
    var craft: Dictionary = {}
    for c in gdata.crafts:
        if str(c.get("id", "")) == "fresco":
            craft = c
            break
    _check(not craft.is_empty(), "the fresco craft exists")
    if craft.is_empty():
        return
    _check(str(craft.get("produced_in", [])).find("art_workshop") != -1,
        "the fresco craft is produced in the art workshop")

    var alternatives: Array = gdata.craft_alternatives(craft)
    _check(alternatives.size() == 2, "fresco needs a pigment and plaster")
    var keys: Array = []
    for term in alternatives:
        for variant in term:
            keys.append(str(variant.get("key", "")))
    _check(keys.has("@fresco_pigments"), "fresco consumes the mineral pigment group")
    _check(keys.has("plaster"), "fresco consumes plaster")

    _check_group(gdata, "fresco_pigments", FRESCO_PIGMENT_LIST)
    _check(city.can_craft_in("fresco", "art_workshop"),
        "the fresco craft is craftable in the art workshop")

func _test_mosaic_data(gdata: Node, city: Node) -> void:
    var craft: Dictionary = {}
    for c in gdata.crafts:
        if str(c.get("id", "")) == "mosaic":
            craft = c
            break
    _check(not craft.is_empty(), "the mosaic craft exists")
    if craft.is_empty():
        return
    _check(str(craft.get("produced_in", [])).find("art_workshop") != -1,
        "the mosaic craft is produced in the art workshop")

    var alternatives: Array = gdata.craft_alternatives(craft)
    _check(alternatives.size() == 2, "mosaic needs tesserae and plaster")
    var keys: Array = []
    for term in alternatives:
        for variant in term:
            keys.append(str(variant.get("key", "")))
    _check(keys.has("@tesserae"), "mosaic consumes the tesserae group")
    _check(keys.has("plaster"), "mosaic consumes plaster")

    _check_group(gdata, "tesserae", TESSERAE_LIST)
    _check(city.can_craft_in("mosaic", "art_workshop"),
        "the mosaic craft is craftable in the art workshop")

func _test_world_crafts_data(gdata: Node, city: Node) -> void:
    _check_group(gdata, "shell_materials", ["oyster", "pearl", "coral"])
    _check_group(gdata, "enamel_metals",
        ["copper", "bronze", "brass", "iron", "cast_iron", "steel", "gold", "silver"])
    _check(gdata.products.has("lacquer"), "the lacquer product exists")
    _check(gdata.products.has("enamel"), "the enamel product exists")
    _check(gdata.products.has("stemalit"), "the enameled glass product exists")
    _check(gdata.raw_resources.has("toxicodendron_tree"), "the lacquer tree exists")

    var resources_expected := {
        "terra_cotta": ["clay"],
        "featherwork": ["feathers", "glue"],
        "shell_inlay": ["@shell_materials", "glue"],
        "lacquerware": ["lacquer", "planks", "@pigments"],
        "enamel_painting": ["@enamel_metals", "enamel", "@pigments"],
    }
    for craft_id in resources_expected:
        var c: Dictionary = {}
        for rec in gdata.crafts:
            if str(rec.get("id", "")) == craft_id:
                c = rec
                break
        _check(not c.is_empty(), craft_id + " exists")
        if c.is_empty():
            continue
        var keys: Array = []
        for term in gdata.craft_alternatives(c):
            for variant in term:
                keys.append(str(variant.get("key", "")))
        for expected_key in resources_expected[craft_id]:
            _check(keys.has(expected_key), craft_id + " consumes " + expected_key)
        _check(city.can_craft_in(craft_id, "art_workshop"),
            craft_id + " is craftable in the art workshop")

func _test_craft(gdata: Node, city: Node) -> void:
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")
    city.food_consumption_enabled = false
    city.total_population = 20
    # The health dynamics is kept neutral for these samples: the consumption of the
    # health is turned off (a field set here would be overwritten by the publish of
    # the next tick, and the sickness tiers would cut the output and start the epidemic).
    root.get_node("GameData").game_balance["health_per_citizen"] = 0.0
    city.idle_population = 4
    city.city_built_buildings = [
        {"id": "art_workshop", "slots": ["sculpture"], "quality_priority": "best"}
    ]
    tm.assigned_buildings.clear()
    _check(tm.assign_townsfolk(0), "a townsfolk must be assignable to the art workshop")

    _run_material(city, "stone", {"marble": 1000, "granite": 1000})
    _run_material(city, "metal", {"bronze": 1000, "steel": 1000})
    _run_material(city, "wood", {"ebony": 1000})

    _check(_set_slot(city, tm, "painting"), "a townsfolk must be assignable to painting")
    _clear_stone(city)
    city.city_storage["ochre"] = 1000
    city.city_storage["canvas"] = 1000
    var before_ochre: int = city.get_storage_amount("ochre")
    var before_canvas: int = city.get_storage_amount("canvas")
    for i in range(30):
        city.do_tick()
    var paint_income: float = 0.0
    for src in city.entertainment_buildings_income:
        paint_income += float(city.entertainment_buildings_income[src])
    _check(paint_income >= 3.0 - 0.001, "the workshop must produce three entertainment from painting")
    _check(city.get_storage_amount("ochre") < before_ochre,
        "painting spends pigment")
    _check(city.get_storage_amount("canvas") < before_canvas,
        "painting spends its ground")

    _check(_set_slot(city, tm, "fresco"), "a townsfolk must be assignable to fresco")
    _clear_stone(city)
    city.city_storage["ochre"] = 1000
    city.city_storage["plaster"] = 1000
    var before_fresco_ochre: int = city.get_storage_amount("ochre")
    var before_plaster: int = city.get_storage_amount("plaster")
    for i in range(30):
        city.do_tick()
    var fresco_income: float = 0.0
    for src in city.entertainment_buildings_income:
        fresco_income += float(city.entertainment_buildings_income[src])
    _check(fresco_income >= 3.0 - 0.001, "the workshop must produce three entertainment from fresco")
    _check(city.get_storage_amount("ochre") < before_fresco_ochre,
        "fresco spends mineral pigment")
    _check(city.get_storage_amount("plaster") < before_plaster,
        "fresco spends plaster")

    _check(_set_slot(city, tm, "mosaic"), "a townsfolk must be assignable to mosaic")
    _clear_stone(city)
    city.city_storage["smalt"] = 1000
    city.city_storage["plaster"] = 1000
    var before_mosaic_smalt: int = city.get_storage_amount("smalt")
    var before_plaster2: int = city.get_storage_amount("plaster")
    for i in range(30):
        city.do_tick()
    var mosaic_income: float = 0.0
    for src in city.entertainment_buildings_income:
        mosaic_income += float(city.entertainment_buildings_income[src])
    _check(mosaic_income >= 3.0 - 0.001, "the workshop must produce three entertainment from mosaic")
    _check(city.get_storage_amount("smalt") < before_mosaic_smalt,
        "mosaic spends tesserae")
    _check(city.get_storage_amount("plaster") < before_plaster2,
        "mosaic spends plaster")

    _check(_set_slot(city, tm, "terra_cotta"), "a townsfolk must be assignable to terra cotta")
    _clear_stone(city)
    city.city_storage["clay"] = 1000
    var before_clay: int = city.get_storage_amount("clay")
    for i in range(30):
        city.do_tick()
    var terra_income: float = 0.0
    for src in city.entertainment_buildings_income:
        terra_income += float(city.entertainment_buildings_income[src])
    _check(terra_income >= 3.0 - 0.001,
        "the workshop must produce three entertainment from terra cotta")
    _check(city.get_storage_amount("clay") < before_clay, "terra cotta spends clay")

    _check(_set_slot(city, tm, "sculpture"), "the sculpture slot must be reassignable")
    _clear_stone(city)
    for i in range(20):
        city.do_tick()
    var income_empty: float = 0.0
    for src in city.entertainment_buildings_income:
        income_empty += float(city.entertainment_buildings_income[src])
    _check(income_empty >= 1.0 - 0.001 and income_empty <= 1.0 + 0.001,
        "a material-starved art workshop still yields its base entertainment")

    # A cultural building still yields its base entertainment without a professional: the
    # dwellers use it as amateurs.
    city.city_built_buildings = [
        {"id": "art_workshop", "slots": ["sculpture"], "quality_priority": "best"}
    ]
    tm.assigned_buildings.clear()
    _clear_stone(city)
    for i in range(5):
        city.do_tick()
    var base_income: float = 0.0
    for src in city.entertainment_buildings_income:
        base_income += float(city.entertainment_buildings_income[src])
    _check(base_income >= 1.0 - 0.001,
        "a workerless art workshop still yields its base entertainment")

    main_map.free()

func _set_slot(city: Node, tm: Node, slot: String) -> bool:
    city.city_built_buildings = [
        {"id": "art_workshop", "slots": [slot], "quality_priority": "best"}
    ]
    # Release the previous assignment so the same townsfolk is reused and the idle pool
    # is not drained by the repeated re-assignments of this test.
    if tm.assigned_buildings.has("0"):
        tm.remove_townsfolk(0)
    return tm.assign_townsfolk(0)

func _run_material(city: Node, label: String, stock: Dictionary) -> void:
    _clear_stone(city)
    var before: Dictionary = {}
    for pid in stock:
        city.city_storage[pid] = stock[pid]
        before[pid] = city.get_storage_amount(pid)
    for i in range(30):
        city.do_tick()

    var income: float = 0.0
    for src in city.entertainment_buildings_income:
        income += float(city.entertainment_buildings_income[src])
    _check(income >= 3.0 - 0.001,
        "the workshop must produce three entertainment from " + label)

    var spent := false
    for pid in stock:
        if city.get_storage_amount(pid) < int(before[pid]):
            spent = true
    _check(spent, "the workshop must spend " + label + " in the craft")

func _clear_stone(city: Node) -> void:
    for pid in ["marble", "granite", "soapstone", "limestone", "sandstone",
            "bronze", "brass", "copper", "cast_iron", "iron", "steel", "ebony",
            "plaster"]:
        city.city_storage[pid] = 0

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

# Headless test for the additional ingredients of a recipe — the generated result
# (see GameData.gd, "Additional ingredients of a recipe"):
#   godot --headless --path . --script res://tests/test_craft_extras.gd
#
# Checks:
#   1) the generated id round-trips: one addition per kind is accepted, an unknown one and a
#      second one of the same kind are rejected;
#   2) the recipe built on the fly keeps the ingredients of the base, adds the chosen good as
#      an AND-term and yields the generated good;
#   3) the generated good is materialised: category, icon and technology of the base, the price
#      formula, membership in the goods groups of the base;
#   4) a full cycle through do_tick spends the addition and produces the generated good;
#   5) a re-read of the data drops the generated records, and the rebuild brings them back;
#   6) the price of a generated good against its base — the row of the tooltips;
#   7) the radio buttons follow the warehouse: a good that is not there cannot be picked, while
#      the chosen one stays clickable so that the choice can be taken back;
#   8) the quality of the addition raises the quality of the result by one level at most;
#   9) an open window of the additions refreshes its amounts and availability in place.
#  10) Escape closes an open list.
#  11) pressing the button of an already open list of recipes closes it instead of
#      re-opening and re-fitting it.
#  12) a list that does not fit to the right of its opener moves to its left side.
#  13) a radio without a stock row ("no addition") builds no tooltip at all.
#  14) re-selecting the base recipe from the list resets the "+1" mark of the additions
#      button, and selecting a generated recipe from the list brings the mark back.
#  15) a goods group in the registry stands for its members, and an explicit record of a
#      good wins over the group;
#  16) clothing recipes accept fur as an addition alongside baleen;
#  17) several kinds combine in one canonical id, at most one good per kind;
#  18) a multi-kind recipe spends every addition, shows the compact name ("+3") and the full
#      name in the tooltips, and prices the sum of all parts;
#  19) a full cycle of a multi-kind recipe spends every addition and applies the quality rule;
#  20) the additions popup has one radio group per kind, and a pick replaces only its own kind;
#  21) the "Resources" tab shows the compact name in the row and the full list of additions
#      in its tooltip;
#  22) the additions button is always visible for a recipe that accepts them, even before any
#      technology is researched: locked goods stay listed as disabled with the required
#      technology in the tooltip;
#  23) the additions list closes on a second press of "+" and on its "Done" button;
#  24) tradeable additions (fur, baleen, ivory) have no technology gate — a bought good is
#      selectable without hunting or whaling, while a dye still requires dyeing.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _done := false

func _initialize() -> void:
    WATCHDOG.arm(self)

func _process(_delta) -> bool:
    if _done:
        return true
    _done = true
    _run()
    return true

func _run() -> void:
    var state = {"failed": false}

    # The names are asserted as the source text: the machine may run in another language, and
    # the autoloads choose it on the first frame — after this test has started.
    TranslationServer.set_locale("en")

    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var city = get_root().get_node("CityData")

    if WATCHDOG.wants_case("id_roundtrip"):
        _test_id_roundtrip(gd, state)
    if WATCHDOG.wants_case("recipe_built"):
        _test_recipe_built(gd, city, state)
    if WATCHDOG.wants_case("product_materialised"):
        _test_product_materialised(gd, state)
    if WATCHDOG.wants_case("cycle"):
        _test_cycle(gd, city, state)
    if WATCHDOG.wants_case("rebuild"):
        _test_rebuild(gd, city, state)
    if WATCHDOG.wants_case("extra_price"):
        _test_extra_price(gd, state)
    if WATCHDOG.wants_case("extra_options_stock"):
        _test_extra_options_stock(gd, city, state)
    if WATCHDOG.wants_case("popup_stock_refresh"):
        _test_popup_stock_refresh(city, state)
    if WATCHDOG.wants_case("close_open_popup"):
        _test_close_open_popup(state)
    if WATCHDOG.wants_case("press_open_list"):
        _test_press_open_list(state)
    if WATCHDOG.wants_case("popup_flip"):
        _test_popup_flip(state)
    if WATCHDOG.wants_case("radio_tooltip"):
        _test_radio_tooltip(state)
    if WATCHDOG.wants_case("base_reselect"):
        _test_base_reselect(gd, city, state)
    if WATCHDOG.wants_case("quality_rule"):
        _test_quality_rule(gd, city, state)
    if WATCHDOG.wants_case("groups_expanded"):
        _test_groups_expanded(gd, state)
    if WATCHDOG.wants_case("clothing_extras"):
        _test_clothing_extras(gd, state)
    if WATCHDOG.wants_case("multi_kind_id"):
        _test_multi_kind_id(gd, state)
    if WATCHDOG.wants_case("multi_kind_recipe"):
        _test_multi_kind_recipe(gd, state)
    if WATCHDOG.wants_case("multi_kind_cycle"):
        _test_multi_kind_cycle(gd, city, state)
    if WATCHDOG.wants_case("multi_kind_ui"):
        _test_multi_kind_ui(gd, city, state)
    if WATCHDOG.wants_case("resources_tooltip"):
        _test_resources_tooltip(gd, state)
    if WATCHDOG.wants_case("always_visible_button"):
        _test_always_visible_button(gd, city, state)
    if WATCHDOG.wants_case("extras_toggle_done"):
        _test_extras_toggle_done(gd, city, state)
    if WATCHDOG.wants_case("tradeable_additions_no_gate"):
        _test_tradeable_additions_no_gate(gd, city, state)

    WATCHDOG.report_skipped()
    if state["failed"]:
        print("CRAFT EXTRAS TEST FAILED")
        quit(1)
    else:
        print("CRAFT EXTRAS TEST OK")
        quit(0)


func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true


# Every recipe yielding a clothing-group product can make a baleen or a fur variant.
# Derive the products and recipes from the data rather than a fixed list.
func _test_clothing_extras(gd, state: Dictionary) -> void:
    var clothing: Array = gd.product_groups.get("clothes", []).duplicate()
    var checked := 0
    for craft in gd.crafts:
        var results = craft.get("result", {})
        if not (results is Dictionary):
            continue
        for product in results:
            if not (product in clothing):
                continue
            checked += 1
            for extra in ["baleen", "fur"]:
                var extra_id := str(extra)
                var craft_id := str(craft.get("id", ""))
                check(extra_id in craft.get("extra_kinds", []),
                        "clothing recipe must accept %s: %s" % [extra_id, craft_id], state)
                var generated_id := craft_id + "+" + extra_id
                var generated: Dictionary = gd.get_craft(generated_id)
                check(not generated.is_empty(), "extra recipe must resolve: %s" % generated_id, state)
                check(generated.get("result", {}).has(str(product) + "+" + extra_id),
                        "extra recipe must produce its clothing variant: %s" % generated_id, state)
                check(str(product) + "+" + extra_id in gd.product_groups.get("clothes", []),
                        "the variant must remain in the clothing consumption group: %s" % generated_id, state)
    check(checked > 0, "the clothing group must have craft recipes", state)


# --- 1. The id of a generated good ---
func _test_id_roundtrip(gd, state: Dictionary) -> void:
    check(gd.parse_generated_id("gold_jewelry").is_empty(),
        "an id without the separator is not generated", state)

    var parsed: Dictionary = gd.parse_generated_id("gold_jewelry+lazurite_ore")
    check(str(parsed.get("base", "")) == "gold_jewelry", "the base is split off the id", state)
    check(str(parsed.get("extra", "")) == "lazurite_ore",
        "the addition is split off the id", state)

    check(gd.make_generated_id("gold_jewelry", "pearl") == "gold_jewelry+pearl",
        "the addition is the tail of the id", state)
    check(gd.make_generated_id("gold_jewelry", "") == "gold_jewelry",
        "no addition — the base id itself", state)
    check(gd.make_generated_id("gold_jewelry", "onyx") == "gold_jewelry",
        "an addition that does not exist is dropped", state)

    check(gd.parse_generated_id("gold_jewelry+onyx").is_empty(),
        "an unknown addition makes the id not generated", state)
    # One good per kind: "with lazurite and with pearl" (two gemstones) does not exist.
    check(gd.parse_generated_id("gold_jewelry+pearl+lazurite_ore").is_empty(),
        "a second addition of the same kind makes the id not generated", state)
    check(gd.parse_generated_id("+pearl").is_empty(), "an empty base is not generated", state)


# --- 2. The recipe built on the fly ---
func _test_recipe_built(gd, city, state: Dictionary) -> void:
    var base: Dictionary = gd.find_craft("gold_jewelry")
    check(not base.is_empty(), "the base recipe exists in the data", state)

    var recipe: Dictionary = gd.get_craft("gold_jewelry+lazurite_ore")
    check(not recipe.is_empty(), "the generated recipe is resolved", state)
    check(str(recipe.get("id", "")) == "gold_jewelry+lazurite_ore",
        "the generated recipe keeps the full id", state)
    check(is_equal_approx(float(recipe.get("time", 0.0)), float(base.get("time", 0.0))),
        "the addition does not change the time of the cycle", state)

    # The ingredients: the two of the base plus the stone, as three AND-terms.
    var groups: Array = gd.craft_alternatives(recipe)
    check(groups.size() == 3, "the base ingredients and the stone give three terms", state)
    var keys: Array = []
    for group in groups:
        for variant in group:
            keys.append(str(variant.get("key", "")))
    check("gold" in keys and "@smelting_fuel" in keys and "lazurite_ore" in keys,
        "the stone is an ordinary ingredient of the generated recipe", state)
    var amount := 0
    for variant in groups[2]:
        if str(variant.get("key", "")) == "lazurite_ore":
            amount = int(variant.get("amount", 0))
    check(amount == int(gd.craft_extras["lazurite_ore"].get("amount", 0)),
        "the stone is taken in the amount declared by the registry", state)

    # The result is the generated good, in the amount of the base.
    var result: Dictionary = recipe.get("result", {})
    check(result.has("gold_jewelry+lazurite_ore"),
        "the result is the generated good", state)
    check(int(result.get("gold_jewelry+lazurite_ore", 0)) == int(base["result"]["gold_jewelry"]),
        "the output amount is the one of the base recipe", state)

    check(str(recipe.get("name", "")) == "Gold Jewelry (+Lazurite)",
        "the name carries the addition in the nominative case: " + str(recipe.get("name", "")),
        state)

    # The recipe of a building slot is resolved by the same call, and the building accepts it.
    check(city.can_craft_in("gold_jewelry+lazurite_ore", "jeweler_house"),
        "a recipe with an addition is still craftable in the jeweler's house", state)
    check(not city.can_craft_in("gold_jewelry+lazurite_ore", "bakery"),
        "a recipe with an addition is not craftable in an unrelated building", state)

    var carpet_base: Dictionary = gd.find_craft("carpet")
    check("dye" in carpet_base.get("extra_kinds", []),
        "carpets accept dyes as additional ingredients", state)
    var carpet_dye_options: Array = gd.get_recipe_extra_options("carpet")
    var carpet_dyes: Array = []
    for option_group in carpet_dye_options:
        if str(option_group.get("kind", "")) == "dye":
            carpet_dyes = option_group.get("items", [])
            break
    var carpet_offers_woad := false
    for item in carpet_dyes:
        if str(item.get("product", "")) == "woad":
            carpet_offers_woad = true
            break
    check(carpet_offers_woad, "carpets offer woad as a colorant", state)

    var dyed_carpet: Dictionary = gd.get_craft("carpet+woad")
    var carpet_terms: Array = gd.craft_alternatives(dyed_carpet)
    check(carpet_terms.size() == 2, "a dyed carpet retains its fiber term and adds a dye term", state)
    if carpet_terms.size() == 2:
        var fiber_keys: Array = []
        for variant in carpet_terms[0]:
            fiber_keys.append(str(variant.get("key", "")))
        check(fiber_keys.has("wool") and fiber_keys.has("@textile_crops")
            and fiber_keys.has("silk"), "a dyed carpet retains every fiber alternative", state)
        check(str(carpet_terms[1][0].get("key", "")) == "woad"
            and int(carpet_terms[1][0].get("amount", 0)) == int(gd.craft_extras["woad"].get("amount", 0)),
            "the generated carpet recipe includes the dye amount from the registry", state)
    check(dyed_carpet.get("result", {}).has("carpet+woad"),
        "the dyed carpet recipe produces the generated carpet", state)


# --- 3. The generated good ---
func _test_product_materialised(gd, state: Dictionary) -> void:
    var pid := "gold_jewelry+lazurite_ore"
    gd.materialise_generated(pid)
    check(gd.products.has(pid), "the generated good is materialised", state)
    var good: Dictionary = gd.products.get(pid, {})
    var base: Dictionary = gd.products.get("gold_jewelry", {})
    check(str(good.get("category", "")) == str(base.get("category", "")),
        "the generated good inherits the category of the base", state)
    check(str(good.get("icon", "")) == str(base.get("icon", "")),
        "the generated good inherits the icon of the base", state)
    check(str(good.get("unlock_tech", "")) == str(base.get("unlock_tech", "")),
        "the generated good inherits the unlock technology of the base", state)

    # The price: the base and the addition at their own price, the addition being spent per
    # craft cycle, and the synergy coefficient over the sum.
    var batch := float(int(gd.find_craft("gold_jewelry")["result"]["gold_jewelry"]))
    var expected := float(base["price"])
    var record: Dictionary = gd.craft_extras["lazurite_ore"]
    expected += gd.get_base_price("lazurite_ore") * float(record["amount"]) / batch
    expected = round(expected * (1.0 + float(gd.game_balance.get("craft_extra_synergy", 0.0))))
    check(int(good.get("price", 0)) == int(expected),
        "the price is the sum of the parts and the synergy (expected %d, got %d)"
                % [int(expected), int(good.get("price", 0))], state)
    check(int(good.get("price", 0)) > int(base.get("price", 0)),
        "a good with an addition is worth more than the plain one", state)

    # The goods groups of the base are what the population and the trade address.
    var members: Array = gd.product_groups.get("jewelry", [])
    check("gold_jewelry" in members and pid in members,
        "the generated good joins the goods group of its base", state)
    check(int(gd.get_storage_amount("@jewelry", {pid: 5})) == 5,
        "the group amount counts the generated good", state)


# --- 4. A full cycle through the simulation ---
func _test_cycle(gd, city, state: Dictionary) -> void:
    var main_map := Node.new()
    main_map.name = "MainMap"
    get_root().add_child(main_map)
    var tm = load("res://scripts/townsfolk_manager.gd").new()
    tm.name = "TownsfolkManager"
    main_map.add_child(tm)

    var recipe_id := "gold_jewelry+lazurite_ore"
    city.city_built_buildings = [ {"id": "jeweler_house", "slots": [recipe_id], "quality_priority": "best"}]
    city.total_population = 1
    city.idle_population = 0
    tm.assigned_buildings = {"0": true}

    # gold_jewelry: 10 gold + 10 charcoal + 10 stones per 20 sec.
    city.city_storage.clear()
    city.add_to_storage("gold", 10, "common")
    city.add_to_storage("charcoal", 10, "common")
    city.add_to_storage("lazurite_ore", 10, "common")
    # A few ticks of margin: the fractional accumulators of the ingredients do not divide the
    # 20 seconds evenly (10 stones per cycle = 0.5 per tick).
    for _i in range(24):
        city.do_tick()

    check(int(city.get_storage_amount("gold")) == 0,
        "the metal of the base recipe is spent", state)
    check(int(city.get_storage_amount("lazurite_ore")) == 0,
        "the additional ingredient is spent", state)
    var pid := "gold_jewelry+lazurite_ore"
    check(int(city.get_storage_amount(pid)) == 10,
        "the cycle yields 10 generated goods (got %d)" % int(city.get_storage_amount(pid)), state)
    check(gd.products.has(pid),
        "the good that reached the storage has a record", state)

    # The plan of the building counts the addition as its demand: the Resources tab and the
    # "Consumes" section read the same numbers.
    var demand: Dictionary = city.get_building_planned_consumption()
    var by_source: Dictionary = demand.get("lazurite_ore", {})
    var planned := 0
    for source in by_source:
        planned += int(by_source[source].get("amount", 0))
    check(planned == 10,
        "the additional ingredient is part of the planned demand (got %d)" % planned, state)

    main_map.queue_free()


# --- 5. The quality of the result against the quality of the addition ---
# The addition is a minority of the mass (10 units of dye against 100 of wool), so a plain
# weighted average over everything would never move the level. The addition raises the base
# by ONE level at most, and never lowers it.
# The units keep BOTH levels apart — the base and the addition — because the price is the sum of
# the two parts, each at its own level; the level of the good itself is a reading of that pair.
func _test_quality_rule(gd, city, state: Dictionary) -> void:
    var main_map := Node.new()
    main_map.name = "MainMap"
    get_root().add_child(main_map)
    var tm = load("res://scripts/townsfolk_manager.gd").new()
    tm.name = "TownsfolkManager"
    main_map.add_child(tm)

    var pid: String = gd.make_generated_id("wool_clothes", "woad")
    city.city_built_buildings = [ {"id": "weaver_house", "slots": [pid], "quality_priority": "best"}]
    city.total_population = 1
    city.idle_population = 0
    tm.assigned_buildings = {"0": true}

    var cases := [
        ["common", "exceptional", "fine"],
        ["common", "common", "common"],
        ["exceptional", "common", "exceptional"],
        ["fine", "exceptional", "exceptional"],
        ["perfect", "perfect", "perfect"],
    ]
    for entry in cases:
        var got := _run_wool_cycle(city, pid, str(entry[0]), str(entry[1]))
        var levels: Dictionary = gd.quality_level_totals(got)
        check(levels == {str(entry[2]): 10},
            "wool %s + dye %s must give %s (got %s)"
                % [entry[0], entry[1], entry[2], str(levels)], state)
        var key: String = gd.make_quality_key(str(entry[0]), str(entry[1]))
        check(got.has(key),
            "the units must keep the levels of both parts (key \"%s\", got %s)" % [key, str(got)],
            state)

    main_map.queue_free()


# One full cycle of wool clothes with the given qualities of the base and the addition. The
# result is the breakdown by quality of what has reached the storage.
func _run_wool_cycle(city, pid: String, base_q: String, extra_q: String) -> Dictionary:
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("wool", 20, base_q)
    city.add_to_storage("woad", 10, extra_q)
    for _i in range(6):
        city.do_tick()
    return city.city_quality_detail.get(pid, {}).duplicate()


# --- 6. The rebuild after a re-read of the data ---
func _test_rebuild(gd, city, state: Dictionary) -> void:
    var pid := "gold_jewelry+pearl"
    city.city_storage.clear()
    city.add_to_storage(pid, 4, "common")
    check(gd.products.has(pid), "the good is materialised on the way into the storage", state)

    # A re-read of the data rebuilds `products` from the files: the generated record is gone.
    gd.load_all_data()
    check(not gd.products.has(pid), "a re-read of the data drops the generated record", state)

    city.rebuild_generated_products()
    check(gd.products.has(pid), "the rebuild restores the record from the storage", state)
    var members: Array = gd.product_groups.get("jewelry", [])
    check(pid in members, "the rebuilt good is back in the goods group", state)


# --- 6. The price of a generated good against its base (the tooltip row) ---
# The row of the tooltips of the "Resources" and "Trade" tabs: " + = x1.30 = 26" — the same shape
# as the row of the quality ladder, and the plus of the addition in the name.
func _test_extra_price(gd, state: Dictionary) -> void:
    var base_pid := "wool_clothes"
    check(gd.format_extra_price_row(base_pid).is_empty(),
        "a plain good has nothing to explain about its price", state)

    var pid: String = gd.make_generated_id(base_pid, "woad")
    # The good has to exist before it has a price: the recipe is what materialises the record.
    gd.get_craft(pid)
    var row: Dictionary = gd.format_extra_price_row(pid)
    check(not row.is_empty(), "a good with an addition explains its price", state)
    check(str(row.get("glyph", "")) == "+", "the row carries the plus of the name", state)

    var price: float = gd.get_price_for_quality(pid, "")
    var ratio: float = price / gd.get_price(base_pid)
    check(ratio > 1.0,
        "a good with an addition must be dearer than the plain one (x%.2f)" % ratio, state)
    # The row quotes the two BASE prices, not the price of a level: the coefficient is the same at
    # every level, so a single price here would contradict the quality ladder above the row.
    var base_price: float = gd.get_price(base_pid)
    check(str(row.get("tail", "")) == " = x%.2f (%d → %d)" % [
            ratio, int(round(base_price)), int(round(price))],
        "the row shows the coefficient and both prices, got \"%s\""
            % str(row.get("tail", "")), state)
    check(str(row.get("text", "")) == "+" + str(row.get("tail", "")),
        "the row is glued from the glyph and the tail", state)

    # The coefficient follows the price of the addition — it is not a constant of the mechanic.
    var dearer: String = gd.make_generated_id(base_pid, "purple")
    gd.get_craft(dearer)
    check(gd.get_generated_price_multiplier(dearer) > gd.get_generated_price_multiplier(pid),
        "a dearer addition raises the coefficient", state)


# --- 7. The radio buttons follow the warehouse ---
# A good that is not in the warehouse cannot be picked: the cycle would only stall waiting for
# it. It stays in the list, so that the player sees what the recipe accepts and what is missing.
func _test_extra_options_stock(gd, city, state: Dictionary) -> void:
    var recipe_id := "wool_clothes"
    city.city_storage.clear()
    city.add_to_storage("woad", 5, "common")
    var options := _options_by_product(gd, recipe_id)
    check(options.has("woad"), "the recipe offers the good of its kind", state)
    check(int(options.get("woad", {}).get("in_stock", 0)) == 5,
        "the radio button carries the amount in the warehouse", state)
    check(bool(options.get("woad", {}).get("selectable", false)),
        "a good in the warehouse can be chosen", state)

    var other := ""
    for product_id in options:
        if str(product_id) != "woad":
            other = str(product_id)
            break
    check(other != "", "the recipe offers more than one good of the kind", state)
    check(int(options.get(other, {}).get("in_stock", -1)) == 0,
        "the other good is not in the warehouse", state)
    check(not bool(options.get(other, {}).get("selectable", true)),
        "a good that is not in the warehouse cannot be chosen", state)

    # The chosen addition stays clickable with an empty shelf: otherwise the player could not
    # take back a good that has run out and the slot would be stuck with it.
    city.city_storage.clear()
    var chosen_recipe: String = gd.make_generated_id(recipe_id, other)
    var chosen_options := _options_by_product(gd, chosen_recipe)
    check(int(chosen_options.get(other, {}).get("in_stock", -1)) == 0,
        "the chosen good has run out", state)
    check(bool(chosen_options.get(other, {}).get("selectable", false)),
        "the chosen good stays clickable so that the choice can be taken back", state)


# The items of all the kinds of a recipe by the product id — the shape the radio buttons are
# built from.
func _options_by_product(gd, recipe_id: String) -> Dictionary:
    var out := {}
    for group in gd.get_recipe_extra_options(recipe_id):
        for item in group.get("items", []):
            out[str(item["product"])] = item
    return out


# --- 9. The stock row of an open popup ---
# The list of the additions is built once and is not rebuilt on a tick (a rebuild would
# close it under the cursor), so the amounts of its radios are refreshed in place.
func _test_popup_stock_refresh(city, state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    # The radios of the panel are the ones the technology has opened.
    city.unlocked_technologies.append("dyeing")
    city.city_storage.clear()
    city.add_to_storage("woad", 5, "common")
    city.city_built_buildings = [ {"id": "weaver_house", "slots": ["wool_clothes"],
            "quality_priority": "best"}]

    var popup := Panel.new()
    popup.set_meta("extras_slot", [0, 0])
    var radio = (load("res://scripts/extras_radio.gd") as Script).new()
    radio.set_meta("extra_product", "woad")
    popup.add_child(radio)
    panel.open_popup = popup

    panel._refresh_extras_popup()
    check(radio.tooltip_text == TranslationServer.translate("In storage: %d") % 5,
        "an open popup shows the amount in the warehouse, got \"%s\"" % radio.tooltip_text,
        state)
    check(not radio.disabled, "a good in the warehouse stays selectable", state)

    city.city_storage.clear()
    panel._refresh_extras_popup()
    check(radio.tooltip_text == TranslationServer.translate("Not in storage"),
        "the amount of an open popup follows the warehouse, got \"%s\"" % radio.tooltip_text,
        state)
    check(radio.disabled, "a good that has run out cannot be picked", state)

    # The chosen addition stays clickable with an empty shelf even after a refresh: otherwise
    # the choice could not be taken back.
    city.city_built_buildings[0]["slots"] = ["wool_clothes+woad"]
    panel._refresh_extras_popup()
    check(not radio.disabled,
        "the chosen good stays clickable after a refresh so that the choice can be taken back",
        state)

    panel.open_popup = null
    panel.free()
    popup.free()


# --- 10. Escape closes an open list ---
# The lists are Controls, so the key is taken from the interface underneath by
# InputHandler, which asks the panel whether a list is open.
func _test_close_open_popup(state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()

    check(not panel.close_open_popup(), "with no list open the key is not used", state)

    var recipe_popup := Panel.new()
    recipe_popup.set_meta("popup_key", "0:0")
    recipe_popup.show()
    panel.open_popup = recipe_popup
    check(panel.close_open_popup(), "an open list uses the key", state)
    check(not recipe_popup.visible, "the list is hidden by the key", state)
    check(panel.open_popup == null, "the panel forgets the list it closed", state)
    check(not recipe_popup.is_queued_for_deletion(),
        "the list of recipes is kept for the next opening", state)

    var extras_popup := Panel.new()
    extras_popup.set_meta("extras_popup", true)
    extras_popup.show()
    panel.open_popup = extras_popup
    check(panel.close_open_popup(), "the list of the additions uses the key too", state)
    check(extras_popup.is_queued_for_deletion(),
        "the list of the additions is freed on close, as it is rebuilt on every opening",
        state)

    panel.open_popup = null
    panel.free()
    recipe_popup.free()


# --- 11. Pressing the button of an already open list ---
# The click on the opener reaches the pressed signal (_input leaves the opener
# out so that the list does not blink). The handler must close the list, not
# show and re-fit it again.
func _test_press_open_list(state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()

    var popup := Panel.new()
    popup.show()
    popup.custom_minimum_size = Vector2(300, 120)
    panel.popups_list.append(popup)
    panel.open_popup = popup

    panel._on_slot_button_pressed(0, 0, popup, null)
    check(not popup.visible, "a press on the button of an open list closes it", state)
    check(panel.open_popup == null, "the panel forgets the list closed by the press", state)
    check(popup.custom_minimum_size == Vector2(300, 120),
        "the press does not re-fit the list, so its width does not grow", state)
    check(not popup.is_queued_for_deletion(),
        "the list of recipes is kept for the next opening", state)

    panel.free()
    popup.free()


# --- 12. A list near the right edge of the screen ---
# The opener of the additions sits at the right end of the recipe row, so with a long
# recipe name the list opened under it would leave the screen. Like a tooltip, it moves
# to the left side of the opener instead.
func _test_popup_flip(state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    var viewport_width: float = panel.get_viewport_rect().size.x

    var opener := Button.new()
    panel.add_child(opener)
    opener.size = Vector2(28, 28)

    var popup := Panel.new()
    popup.custom_minimum_size = Vector2(400, 100)
    panel.add_child(popup)

    # Room on the right: the list opens under the opener, aligned to its left edge.
    opener.global_position = Vector2(100, 100)
    panel._fit_popup_size(popup, opener.global_position + Vector2(0, opener.size.y), opener)
    check(popup.global_position == Vector2(100, 128),
        "a list with room on the right opens under its opener, got %s" % popup.global_position,
        state)

    # No room on the right: the list moves to the left side of the opener.
    opener.global_position = Vector2(viewport_width - 40, 100)
    panel._fit_popup_size(popup, opener.global_position + Vector2(0, opener.size.y), opener)
    check(popup.global_position.x == viewport_width - 40 - popup.size.x,
        "a list that overflows moves to the left of its opener, got %s" % popup.global_position,
        state)
    check(popup.global_position.x + popup.size.x <= viewport_width,
        "the moved list stays inside the screen", state)

    # An opener near BOTH edges: even the left side does not fit, so the list is
    # clamped to the screen instead of leaving it through the left edge.
    popup.custom_minimum_size = Vector2(viewport_width + 100, 100)
    opener.global_position = Vector2(viewport_width - 40, 100)
    panel._fit_popup_size(popup, opener.global_position + Vector2(0, opener.size.y), opener)
    check(popup.global_position.x == 0.0,
        "a list wider than both sides is clamped to the left edge, got %s" % popup.global_position,
        state)

    panel.free()


# --- 13. The tooltip of a radio without a stock row ---
# The engine asks _make_custom_tooltip even for an empty tooltip_text; returning a
# label there would show an empty box over the "no addition" radio.
func _test_radio_tooltip(state: Dictionary) -> void:
    var radio = (load("res://scripts/extras_radio.gd") as Script).new()

    check(radio._make_custom_tooltip("") == null,
        "a radio with no tooltip text builds no tooltip", state)

    radio.set_tooltip_amount(TranslationServer.translate("In storage: %d") % 5)
    var tip = radio._make_custom_tooltip("")
    check(tip is Label and tip.text == radio.tooltip_text,
        "a radio with a stock row builds a label carrying the amount", state)
    if tip is Label:
        tip.free()
    radio.free()


# --- 14. The "+1" mark follows a recipe chosen from the list ---
# The selection handler used to emit city_updated while the recipe list was still
# open; _on_assignments_changed skips the rebuild with an open popup, so the row kept
# the additions mark of the previous recipe.
func _test_base_reselect(gd, city, state: Dictionary) -> void:
    if not city.unlocked_technologies.has("jewelry"):
        city.unlocked_technologies.append("jewelry")
    city.city_storage.clear()
    city.add_to_storage("pearl", 5, "common")
    city.city_built_buildings = [{"id": "jeweler_house", "slots": ["copper_jewelry+pearl"],
            "quality_priority": "best"}]
    var generated: Dictionary = gd.get_craft("copper_jewelry+pearl")
    check(not generated.is_empty(), "the recipe with pearl is materialised for the test", state)
    if generated.is_empty():
        return

    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    var helpers = (load("res://scripts/ui_helpers.gd") as Script).new()
    get_root().add_child(helpers)
    var host := Control.new()
    get_root().add_child(host)
    helpers.setup(host, Label.new())
    panel.ui_helpers = helpers
    panel.building_id = "jeweler_house"
    panel._setup_assignments_listener()
    panel._refresh()

    var extras_btn = _find_extras_button(panel)
    check(extras_btn != null and extras_btn.text == "+1",
        "a slot with an addition shows the +1 mark", state)

    # Re-select the base recipe through the real list handler.
    var popup = panel.popup_map.get("0:0")
    check(popup != null, "the recipe list of the slot exists", state)
    if popup != null and extras_btn != null:
        popup.show()
        panel.open_popup = popup
        panel._on_craft_item_selected(0, 0, "copper_jewelry", popup, _find_recipe_button(panel))
        check(str(city.city_built_buildings[0]["slots"][0]) == "copper_jewelry",
            "the slot falls back to the base recipe", state)
        var new_btn = _find_extras_button(panel)
        check(new_btn != null and new_btn.text == "+",
            "the additions mark returns to + after the base recipe is re-selected, got \"%s\""
                % (new_btn.text if new_btn != null else "<no button>"), state)

        # And back: a generated recipe chosen from the list brings the mark back.
        popup = panel.popup_map.get("0:0")
        popup.show()
        panel.open_popup = popup
        panel._on_craft_item_selected(0, 0, "copper_jewelry+pearl", popup,
                _find_recipe_button(panel))
        new_btn = _find_extras_button(panel)
        check(new_btn != null and new_btn.text == "+1",
            "a generated recipe chosen from the list shows the +1 mark", state)

    if city.city_updated.is_connected(panel._on_assignments_changed):
        city.city_updated.disconnect(panel._on_assignments_changed)
    panel.free()
    host.free()
    helpers.free()


# A group declaration stands for every member, and the registry the player picks from is
# keyed by concrete goods: a group id must not survive in it. An explicit record of a good
# wins over the group wherever it stands, and a group's name override is not a good's name.
func _test_groups_expanded(gd, state: Dictionary) -> void:
    var loader = (load("res://scripts/data_loader.gd") as Script).new()
    var declarations := [
        { "id": "@sweet_fruits", "kind": "fruit", "amount": 10, "name": "Sweet" },
        { "id": "grapes", "kind": "special", "amount": 5, "name": "Grapes" },
    ]
    var expanded: Dictionary = loader._expand_craft_extras(declarations, gd.product_groups)

    check(not expanded.has("@sweet_fruits"), "a group is not a good of its own", state)
    for member in gd.product_groups.get("sweet_fruits", []):
        check(expanded.has(str(member)), "every member of the group is described", state)
    check(str(expanded.get("grapes", {}).get("kind", "")) == "special",
        "an explicit record wins over the group", state)
    check(int(expanded.get("grapes", {}).get("amount", 0)) == 5,
        "the amount of the explicit record is kept", state)
    check(str(expanded.get("figs", {}).get("kind", "")) == "fruit",
        "a member without a record of its own takes the kind of the group", state)
    check(not expanded.get("figs", {}).has("name"),
        "the name override of a group is dropped", state)

    loader.free()


# --- 17. Several kinds in one canonical id ---
# One good of each kind, in the order of data/craft_extras.json regardless of the order of picks.
func _test_multi_kind_id(gd, state: Dictionary) -> void:
    var canonical := "wool_clothes+woad+baleen+fur"
    check(str(gd.make_generated_id("wool_clothes", ["fur", "woad", "baleen"])) == canonical,
        "the additions are ordered by kind (got %s)"
                % str(gd.make_generated_id("wool_clothes", ["fur", "woad", "baleen"])), state)
    check(str(gd.make_generated_id("wool_clothes", ["baleen", "fur", "woad"])) == canonical,
        "the order of picks does not change the id", state)
    var parsed: Dictionary = gd.parse_generated_id(canonical)
    check(str(parsed.get("base", "")) == "wool_clothes", "the base is split off", state)
    check(parsed.get("extras", []) == ["woad", "baleen", "fur"],
        "all the additions are split off in canonical order", state)
    check(str(parsed.get("extra", "")) == "woad", "the first addition is kept for single readers", state)

    check(str(gd.make_generated_id("wool_clothes", "woad")) == "wool_clothes+woad",
        "a single addition keeps the plain form", state)
    var collapsed: Dictionary = gd.parse_generated_id(
            str(gd.make_generated_id("wool_clothes", ["woad", "purple"])))
    var collapsed_extras: Array = collapsed.get("extras", [])
    check(collapsed_extras.size() == 1
            and str(gd.craft_extras.get(str(collapsed_extras[0]), {}).get("kind", "")) == "dye",
        "two goods of the same kind collapse into one", state)
    check(str(gd.make_generated_id("wool_clothes", ["onyx", ""])) == "wool_clothes",
        "unknown additions are dropped", state)

    check(gd.parse_generated_id("wool_clothes+fur+woad").is_empty(),
        "a non-canonical order is not a valid generated id", state)
    check(gd.parse_generated_id("wool_clothes+woad+purple").is_empty(),
        "two additions of one kind are not a valid generated id", state)
    check(gd.parse_generated_id("wool_clothes+woad+onyx").is_empty(),
        "an unknown addition invalidates the id", state)


# --- 18. A multi-kind recipe, its names and its price ---
func _test_multi_kind_recipe(gd, state: Dictionary) -> void:
    var extras := ["woad", "baleen", "fur"]
    var pid := str(gd.make_generated_id("wool_clothes", extras))
    var recipe: Dictionary = gd.get_craft(pid)
    check(not recipe.is_empty(), "a multi-kind recipe is built on the fly", state)
    check(recipe.get("extras", []) == extras, "the recipe carries all its additions", state)
    check(recipe.get("name", "") == "Wool Clothes (+3)",
        "the name of a multi-kind good shows the number of kinds: %s"
                % str(recipe.get("name", "")), state)
    check(gd.get_product_name(pid) == "Wool Clothes (+3)",
        "the display name is compact", state)
    check(gd.get_full_product_name(pid) == "Wool Clothes (+Woad, Baleen, Fur)",
        "the full name spells out every addition: %s" % gd.get_full_product_name(pid), state)

    var single := str(gd.make_generated_id("wool_clothes", "woad"))
    gd.get_craft(single)
    check(gd.get_product_name(single) == "Wool Clothes (+Woad)",
        "a single-kind good keeps the full display", state)
    check(gd.get_full_product_name(single) == "Wool Clothes (+Woad)",
        "the full name of a single-kind good is unchanged", state)

    # The base resource plus one AND-term per addition.
    var terms: Array = gd.craft_alternatives(recipe)
    check(terms.size() == 4, "the recipe has its base term and three addition terms (got %d)"
            % terms.size(), state)
    var amounts := {}
    for group in terms:
        for variant in group:
            amounts[str(variant.get("key", ""))] = int(variant.get("amount", 0))
    check(amounts.has("wool"), "the base term is kept", state)
    for extra in extras:
        check(int(amounts.get(str(extra), 0)) == int(gd.craft_extras[str(extra)].get("amount", 0)),
                "the recipe spends the declared amount of %s" % str(extra), state)
    check(recipe.get("result", {}).has(pid), "the result is the multi-kind good", state)
    check(pid in gd.product_groups.get("clothes", []),
        "the generated good joins the goods group of its base", state)

    # The price pays for the base and EVERY addition, times the synergy.
    var expected: float = gd.get_price("wool_clothes")
    var extras_base := 0.0
    for extra in extras:
        var part: float = gd.get_extra_base_price_part("wool_clothes", str(extra))
        extras_base += part
        expected += part
    expected *= 1.0 + float(gd.game_balance.get("craft_extra_synergy", 0.0))
    check(int(gd.products[pid].get("price", 0)) == int(round(expected)),
        "the price sums all the additions (expected %d, got %d)"
                % [int(round(expected)), int(gd.products[pid].get("price", 0))], state)
    var stages: Dictionary = gd.get_price_stages(pid, gd.make_quality_key("fine", "common"))
    check(is_equal_approx(float(stages["additions"]["base"]), extras_base),
        "the additions stage sums every addition per unit of the result", state)


# --- 19. A full cycle of a multi-kind recipe ---
func _test_multi_kind_cycle(gd, city, state: Dictionary) -> void:
    var main_map := Node.new()
    main_map.name = "MainMap"
    get_root().add_child(main_map)
    var tm = load("res://scripts/townsfolk_manager.gd").new()
    tm.name = "TownsfolkManager"
    main_map.add_child(tm)

    var pid := str(gd.make_generated_id("wool_clothes", ["woad", "baleen", "fur"]))
    city.city_built_buildings = [ {"id": "weaver_house", "slots": [pid],
            "quality_priority": "best"}]
    city.total_population = 1
    city.idle_population = 0
    tm.assigned_buildings = {"0": true}

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("wool", 20, "common")
    city.add_to_storage("woad", 10, "exceptional")
    city.add_to_storage("baleen", 10, "fine")
    city.add_to_storage("fur", 10, "common")
    for _i in range(6):
        city.do_tick()

    for extra in ["woad", "baleen", "fur"]:
        check(int(city.get_storage_amount(str(extra))) == 0,
                "every addition is spent: %s" % str(extra), state)
    check(int(city.get_storage_amount(pid)) == 10,
        "the cycle yields 10 multi-kind goods (got %d)" % int(city.get_storage_amount(pid)), state)
    var detail: Dictionary = city.city_quality_detail.get(pid, {})
    var key: String = gd.make_quality_key("common", "exceptional")
    check(detail == {key: 10},
        "the units keep the base level and the best addition level (got %s)" % str(detail), state)
    check(gd.quality_key_level(key) == "fine",
        "the best addition raises the base by one level at most", state)

    main_map.queue_free()


# --- 20. The additions popup: one radio group per kind ---
func _test_multi_kind_ui(gd, city, state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    for tech in ["dyeing", "deep_sea_fishing", "hunting"]:
        if not city.unlocked_technologies.has(tech):
            city.unlocked_technologies.append(tech)
    city.city_storage.clear()
    for extra in ["woad", "purple", "baleen", "fur"]:
        city.add_to_storage(str(extra), 10, "common")
    city.city_built_buildings = [ {"id": "weaver_house", "slots": ["wool_clothes"],
            "quality_priority": "best"} ]

    check(panel._extras_button_text("wool_clothes") == "+",
        "no addition shows +", state)
    check(panel._extras_button_text("wool_clothes+woad+baleen+fur") == "+3",
        "three kinds show +3", state)

    var extras_btn := Button.new()
    panel._on_extras_pressed(0, 0, null, extras_btn)
    var popup = panel.open_popup
    check(popup != null, "the additions popup opens", state)
    if popup != null:
        var groups := {}
        for radio in popup.find_children("*", "CheckBox", true, false):
            groups[radio.button_group] = true
        var expected_kinds: Array = gd.find_craft("wool_clothes").get("extra_kinds", [])
        check(groups.size() == expected_kinds.size(),
            "each kind has its own radio group (got %d, expected %d)"
                    % [groups.size(), expected_kinds.size()], state)

    # Picking one good of each kind accumulates; replacing a kind keeps the other two.
    panel._on_extra_toggled(true, 0, 0, "dye", "woad", null, extras_btn)
    panel._on_extra_toggled(true, 0, 0, "baleen", "baleen", null, extras_btn)
    panel._on_extra_toggled(true, 0, 0, "fur", "fur", null, extras_btn)
    check(str(city.city_built_buildings[0]["slots"][0]) == "wool_clothes+woad+baleen+fur",
        "picking one good per kind combines them (got %s)"
                % str(city.city_built_buildings[0]["slots"][0]), state)
    check(extras_btn.text == "+3", "the button counts the kinds, got \"%s\"" % extras_btn.text, state)

    panel._on_extra_toggled(true, 0, 0, "dye", "purple", null, extras_btn)
    check(str(city.city_built_buildings[0]["slots"][0]) == "wool_clothes+purple+baleen+fur",
        "a new pick replaces only its own kind (got %s)"
                % str(city.city_built_buildings[0]["slots"][0]), state)

    panel._on_extra_toggled(true, 0, 0, "baleen", "", null, extras_btn)
    check(str(city.city_built_buildings[0]["slots"][0]) == "wool_clothes+purple+fur",
        "\"No addition\" of a kind removes only that kind (got %s)"
                % str(city.city_built_buildings[0]["slots"][0]), state)
    check(extras_btn.text == "+2", "the button counts the remaining kinds, got \"%s\""
            % extras_btn.text, state)

    # Chosen additions stay selectable even when the shelf runs out.
    city.city_storage.clear()
    var options := _options_by_product(gd, str(city.city_built_buildings[0]["slots"][0]))
    check(bool(options.get("purple", {}).get("selectable", false))
            and bool(options.get("fur", {}).get("selectable", false)),
        "chosen additions of every kind stay clickable with an empty shelf", state)

    panel.free()


# --- 21. The "Resources" tab: compact row, full tooltip ---
func _test_resources_tooltip(gd, state: Dictionary) -> void:
    var pid := str(gd.make_generated_id("wool_clothes", ["woad", "baleen", "fur"]))
    gd.get_craft(pid)

    var parent := Node.new()
    get_root().add_child(parent)
    var panel := Control.new()
    parent.add_child(panel)
    var storage_section := VBoxContainer.new()
    storage_section.name = "StorageSection"
    panel.add_child(storage_section)
    var scroll := ScrollContainer.new()
    scroll.name = "ScrollContainer"
    storage_section.add_child(scroll)
    var list := VBoxContainer.new()
    list.name = "StorageList"
    scroll.add_child(list)

    var tab = (load("res://scripts/resources_tab.gd") as Script).new()
    tab.setup(panel, null)
    parent.add_child(tab)
    tab.products = gd.products
    tab.city_storage = {pid: 10}
    tab.city_quality_detail = {}
    tab.refresh()

    check(tab.amount_labels.has(pid), "the generated good has a row", state)
    if tab.amount_labels.has(pid):
        check(str(tab.amount_labels[pid].text).begins_with("Wool Clothes (+3)"),
            "the row shows the compact name, got \"%s\"" % str(tab.amount_labels[pid].text), state)
    var labels: Array = tab.row_flow_labels.get(pid, [])
    check(labels.size() == 4, "the row wires its hover labels", state)
    if not labels.is_empty():
        labels[0].mouse_entered.emit()
        check(tab.active_flow_name == "Wool Clothes (+Woad, Baleen, Fur)",
            "the tooltip of the Resources tab shows every addition, got \"%s\""
                    % tab.active_flow_name, state)

    parent.free()


# --- 22. The additions button is always visible ---
# Even before any technology has opened a good of the kind, the player sees the button and the
# full list of additions (disabled, with the required technology named in the tooltip), so that
# a recipe's potential is discoverable and research can be planned.
func _test_always_visible_button(gd, city, state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    var helpers = (load("res://scripts/ui_helpers.gd") as Script).new()
    get_root().add_child(helpers)
    var host := Control.new()
    get_root().add_child(host)
    helpers.setup(host, Label.new())
    panel.ui_helpers = helpers
    panel.crafts_data = gd.crafts
    panel.products = gd.products
    panel.raw_resources = gd.raw_resources
    panel.building_id = "weaver_house"
    panel._setup_assignments_listener()

    city.unlocked_technologies.clear()
    city.city_storage.clear()
    for extra in ["woad", "baleen", "fur"]:
        city.add_to_storage(str(extra), 10, "common")
    city.city_built_buildings = [{"id": "weaver_house", "slots": ["wool_clothes"],
            "quality_priority": "best"}]
    panel._refresh()

    var extras_btn := _find_extras_button(panel)
    check(extras_btn != null and extras_btn.text == "+",
        "the additions button is visible with no technology unlocked", state)
    if extras_btn == null:
        _finish_always_visible(city, panel, host, helpers)
        return

    extras_btn.pressed.emit()
    var popup = panel.open_popup
    check(popup != null, "the additions popup opens with no technology unlocked", state)
    if popup != null:
        var radios: Array = popup.find_children("*", "CheckBox", true, false)
        var groups := {}
        for radio in radios:
            groups[radio.button_group] = true
        var expected_kinds: Array = gd.find_craft("wool_clothes").get("extra_kinds", [])
        check(groups.size() == expected_kinds.size(),
            "every kind of the recipe has its radio group (got %d, expected %d)"
                    % [groups.size(), expected_kinds.size()], state)
        var woad_radio = null
        for radio in radios:
            if str(radio.get_meta("extra_product", "")) == "woad":
                woad_radio = radio
                break
        check(woad_radio != null,
            "a good whose technology is not unlocked is still listed", state)
        check(woad_radio != null and woad_radio.disabled,
            "a locked good cannot be chosen", state)
        if woad_radio != null:
            var expected_tip: String = (TranslationServer.translate("Requires research: %s")
                    % city.get_tech_name("dyeing")) + " — " + (
                    TranslationServer.translate("In storage: %d") % 10)
            check(woad_radio.tooltip_text == expected_tip,
                "the tooltip names the technology needed for the addition, got \"%s\""
                    % woad_radio.tooltip_text, state)

            # Unlocking the technology enables the good in place and clears the requirement.
            city.unlocked_technologies.append("dyeing")
            panel._refresh_extras_popup()
            check(not woad_radio.disabled,
                "an addition becomes selectable once its technology is researched", state)
            check(woad_radio.tooltip_text == TranslationServer.translate("In storage: %d") % 10,
                "the requirement disappears from the tooltip once researched, got \"%s\""
                    % woad_radio.tooltip_text, state)

            # A chosen addition stays clickable even if its technology no longer counts as
            # unlocked, so that the choice can be taken back.
            panel._on_extra_toggled(true, 0, 0, "dye", "woad", null, extras_btn)
            city.unlocked_technologies.clear()
            panel._refresh_extras_popup()
            check(not woad_radio.disabled,
                "the chosen addition stays clickable to be unchosen", state)

    _finish_always_visible(city, panel, host, helpers)


func _finish_always_visible(city, panel, host, helpers) -> void:
    if city.city_updated.is_connected(panel._on_assignments_changed):
        city.city_updated.disconnect(panel._on_assignments_changed)
    panel.free()
    host.free()
    helpers.free()


# --- 23. Closing the additions list ---
# The list of additions is a toggle: pressing "+" again closes it (as the recipe list already
# does), and a "Done" button inside the list confirms the choice explicitly.
func _test_extras_toggle_done(gd, city, state: Dictionary) -> void:
    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    city.city_built_buildings = [{"id": "weaver_house",
            "slots": ["wool_clothes", "fabric"], "quality_priority": "best"}]
    var opener := Button.new()
    panel.add_child(opener)

    # First press opens the list of this slot.
    panel._on_extras_pressed(0, 0, null, opener)
    var popup = panel.open_popup
    check(popup != null and popup.visible, "the first press opens the additions list", state)
    if popup == null:
        panel.free()
        return

    # A second press on the same "+" closes it instead of rebuilding it.
    panel._on_extras_pressed(0, 0, null, opener)
    check(panel.open_popup == null, "a second press closes the list", state)
    check(popup.is_queued_for_deletion(),
        "the closed list of additions is freed", state)

    # "Done" closes the list too.
    panel._on_extras_pressed(0, 0, null, opener)
    popup = panel.open_popup
    check(popup != null and popup.visible, "the list opens again", state)
    if popup != null:
        var done_btn = null
        for b in popup.find_children("*", "Button", true, false):
            if b.text == TranslationServer.translate("Done"):
                done_btn = b
                break
        check(done_btn != null, "the list has a \"Done\" button", state)
        if done_btn != null:
            done_btn.pressed.emit()
            check(panel.open_popup == null, "\"Done\" closes the list", state)
            check(popup.is_queued_for_deletion(),
                "the list closed by \"Done\" is freed", state)

    panel.free()


# --- 24. Tradeable additions carry no technology gate ---
# Fur, baleen and ivory can be bought from a town, and the recipes that spend them are gated by
# their own unlock_tech (weaving, wood_processing, jewelry, ...). Their own unlock_tech must not
# be the extraction technology: a bought pelt, plate or tusk is usable with no research.
func _test_tradeable_additions_no_gate(gd, city, state: Dictionary) -> void:
    for extra in ["fur", "baleen", "ivory"]:
        check(str(gd.craft_extras.get(extra, {}).get("unlock_tech", "")) == "",
            "the addition \"%s\" has no technology gate" % extra, state)
    # A dye still names the craft that works it.
    check(str(gd.craft_extras["woad"].get("unlock_tech", "")) == "dyeing",
        "a dye keeps the technology of its craft", state)

    var panel = (load("res://scripts/building_panel.gd") as Script).new()
    get_root().add_child(panel)
    city.unlocked_technologies.clear()
    city.city_storage.clear()
    for extra in ["woad", "baleen", "fur"]:
        city.add_to_storage(str(extra), 10, "common")
    city.city_built_buildings = [{"id": "weaver_house", "slots": ["wool_clothes"],
            "quality_priority": "best"}]

    # With no technology researched, the bought fur and baleen are selectable, while the dye
    # is locked behind dyeing.
    var options := _options_by_product(gd, "wool_clothes")
    check(panel._extra_item_selectable(options["fur"], [])
            and panel._extra_item_selectable(options["baleen"], []),
        "bought fur and baleen are selectable without hunting or whaling", state)
    check(not panel._extra_item_selectable(options["woad"], [])
            and panel._extra_item_locked(options["woad"]),
        "a dye stays locked behind its craft technology", state)

    panel.free()


# The rows of a rebuild are freed with queue_free, so within one frame the container
# holds both the old and the new buttons: a button whose row is on its way out is skipped.
func _find_extras_button(panel) -> Button:
    for b in panel.slots_container.find_children("*", "Button", true, false):
        if _button_live(b) \
                and b.tooltip_text == TranslationServer.translate("Additional ingredients"):
            return b
    return null


func _find_recipe_button(panel) -> Button:
    for b in panel.slots_container.find_children("*", "Button", true, false):
        if _button_live(b) and b.tooltip_text == "" and b.custom_minimum_size.y >= 32:
            return b
    return null


func _button_live(b: Button) -> bool:
    return not b.is_queued_for_deletion() and not b.get_parent().is_queued_for_deletion()

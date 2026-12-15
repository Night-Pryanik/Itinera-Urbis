# Fame, the city-named carpet and the specialization of carpets.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const CARPET_GOODS := ["carpet", "branded_carpet"]

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(main_map)
    await process_frame
    await process_frame
    var gd = root.get_node("GameData")
    var city = root.get_node("CityData")
    var fame = main_map.challenge_manager
    var trade = main_map.town_trade_manager

    city.total_population = 0
    city.specialization_claimed = 0
    city.specialization_challenge_picks = 0
    city.chosen_specialization_ids.clear()
    city.city_storage.clear()
    city.city_quality_detail.clear()
    if not city.is_tech_unlocked("weaving"):
        city.unlocked_technologies.append("weaving")

    var town_economy = load("res://scripts/town_economy.gd")
    var pools: Dictionary = town_economy.build_pools("carpet_test", [])
    var buy_pool: Array = pools.get("buy_pool", [])
    _check(not buy_pool.has("@carpet_goods"),
        "the purchase pool must show concrete carpet choices")
    for member in gd.product_groups.get("carpet_goods", []):
        if pools.get("sell_pool", []).has(str(member)):
            continue
        _check(buy_pool.has(str(member)),
            "the town must offer the concrete carpet choice \"%s\"" % member)
    main_map.town_manager.towns.append({"id": "carpet_test", "name": "Testville",
        "treasury": 1000000, "buy_pool": buy_pool})

    var group: Dictionary = _fame_group(gd, "carpet")
    var reputation: Dictionary = group.get("reputation", {})
    var brand: Dictionary = group.get("brand", {})
    var challenge: Dictionary = group.get("challenge", {})
    var carpet_recipe: Dictionary = gd.find_craft("carpet")
    var brand_recipe: Dictionary = gd.find_craft("branded_carpet")
    var brand_product: Dictionary = gd.products.get("branded_carpet", {})
    var specialization: Dictionary = city.get_specialization("carpet_specialization")

    _check(gd.product_groups.get("carpet_goods", []) == CARPET_GOODS,
        "the carpet group contains the ordinary and city-named carpets")
    _check(str(group.get("product_group", "")) == "carpet_goods",
        "all carpet fame tiers count the carpet group")
    _check(int(reputation.get("threshold", 0)) == 200
        and str(reputation.get("trigger", "")) == "sell"
        and str(reputation.get("reward", {}).get("type", "")) == "trade_price"
        and is_equal_approx(float(reputation.get("reward", {}).get("value", 0.0)), 0.10),
        "200 carpet sales grant the standard 10 percent reputation bonus")
    _check(int(brand.get("threshold", 0)) == 500
        and str(brand.get("trigger", "")) == "sell"
        and str(brand.get("min_quality", "")) == "fine"
        and str(brand.get("reward", {}).get("product", "")) == "branded_carpet",
        "500 fine carpet sales unlock the city-named carpet")
    _check(int(challenge.get("threshold", 0)) == 1000
        and str(challenge.get("trigger", "")) == "sell"
        and str(challenge.get("min_quality", "")) == "exceptional"
        and str(challenge.get("reward", {}).get("id", "")) == "carpet_specialization",
        "1000 exceptional carpet sales grant the carpet specialization")
    _check(fame.challenge_id(group, challenge) == "carpet_challenge",
        "the carpet challenge has its stable specialization id")
    _check(str(brand_product.get("brand_of", "")) == "carpet"
        and str(brand_product.get("name", "")).contains("<city_name>"),
        "the prestige product is a city-named carpet of the ordinary carpet")
    _check(carpet_recipe.get("extra_kinds", []).has("dye"),
        "the ordinary carpet recipe still accepts dye")
    _check(int(brand_recipe.get("result", {}).get("branded_carpet", 0)) == 10,
        "the branded carpet recipe makes the prestige good")
    var brand_resources := JSON.stringify(brand_recipe.get("resources", {}))
    _check(brand_resources.contains("wool") and brand_resources.contains("silk"),
        "the branded carpet recipe is woven from wool, plant fibres or silk")
    _check(not brand_recipe.is_empty() and not city.is_craft_available(brand_recipe),
        "the city-named carpet recipe starts locked")
    _check(not specialization.is_empty()
        and str(specialization.get("unlock", {}).get("id", "")) == "carpet_challenge",
        "the carpet specialization waits for the carpet challenge")

    var original_locale := TranslationServer.get_locale()
    var original_city_name := str(city.city_name)
    TranslationServer.set_locale("ru")
    var translated_name := str(TranslationServer.translate(
        str(brand_product.get("name", "")), "resources.name"))
    city.city_name = "Тестоград"
    _check(gd.resolve_display_tags(translated_name) == "Ковёр «Тестоград»",
        "the prestige carpet carries the city name in Russian")
    city.city_name = ""
    _check(gd.resolve_display_tags(translated_name) == "Ковёр",
        "an unnamed city does not leave empty quotation marks")
    city.city_name = original_city_name
    TranslationServer.set_locale(original_locale)

    _sell(city, trade, "carpet", 199, "common")
    _check(fame.tier_counter(group, reputation) == 199,
        "common carpet sales count toward reputation")
    _check(is_zero_approx(fame.get_fame_trade_price_share("carpet")),
        "carpet reputation waits for 200 sales")
    _sell(city, trade, "carpet", 1, "common")
    for pid in CARPET_GOODS:
        _check(is_equal_approx(fame.get_fame_trade_price_share(pid), 0.10),
            pid + " receives the carpet reputation bonus")

    _sell(city, trade, "carpet", 499, "fine")
    _check(fame.tier_counter(group, brand) == 499,
        "fine carpet sales count toward the brand")
    _check(not city.is_craft_available(brand_recipe),
        "the city-named carpet stays locked below 500 fine sales")
    _sell(city, trade, "carpet", 1, "fine")
    _check(city.is_craft_available(brand_recipe),
        "500 fine carpet sales unlock the city-named carpet")

    fame.record_production("carpet", 1000, "exceptional")
    fame.record_production("branded_carpet", 1000, "exceptional")
    _check(fame.tier_counter(group, challenge) == 0,
        "production does not count toward the sale challenge")
    _sell(city, trade, "carpet", 250, "exceptional")
    _sell(city, trade, "branded_carpet", 250, "exceptional")
    var dyed_carpet: String = gd.make_generated_id("carpet", "woad")
    gd.materialise_generated(dyed_carpet)
    _sell(city, trade, dyed_carpet, 499, gd.make_quality_key("exceptional", "common"))
    _check(fame.tier_counter(group, challenge) == 999,
        "ordinary, branded and dyed carpets all count toward the challenge")
    _check(not fame.is_challenge_completed("carpet_challenge"),
        "the carpet challenge waits for its 1000th exceptional sale")
    _sell(city, trade, "branded_carpet", 1, "exceptional")
    _check(fame.is_challenge_completed("carpet_challenge"),
        "the 1000th exceptional carpet sale completes the challenge")
    _check(city.get_pending_specialization_picks() == 1,
        "the challenge grants one specialization pick")

    var saved: Dictionary = fame.serialize()
    fame.deserialize(saved)
    _check(fame.tier_counter(group, challenge) == 1000
        and fame.is_challenge_completed("carpet_challenge"),
        "carpet challenge progress survives save")
    _check(city.choose_specialization("carpet_specialization"),
        "the carpet specialization can be chosen")

    var multipliers: Dictionary = city.get_production_product_multipliers()
    for pid in CARPET_GOODS + [dyed_carpet]:
        _check(is_equal_approx(city.get_specialization_product_share("trade_sell_price", pid), 0.15),
            pid + " receives the carpet specialization sale bonus")
        _check(is_equal_approx(gd.product_output_multiplier(multipliers, pid), 1.20),
            pid + " receives the carpet specialization production bonus")
    for pid in ["wool", "silk", "woad"]:
        _check(is_zero_approx(city.get_specialization_product_share("trade_sell_price", pid)),
            pid + " is not covered by the carpet sale bonus")
        _check(is_equal_approx(gd.product_output_multiplier(multipliers, pid), 1.0),
            pid + " is not covered by the carpet production bonus")

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("wool", 20, "common")
    var carpet_container = load("res://scripts/craft_container.gd").new(gd.find_craft("carpet"))
    var carpet_result: Dictionary = carpet_container.tick(
        float(gd.find_craft("carpet").get("time", 1)), true, "best", 1.0, multipliers)
    _check(_released_amount(carpet_result, "carpet") == 12,
        "carpet production receives the 20 percent specialization bonus")

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("wool", 20, "common")
    var branded_container = load("res://scripts/craft_container.gd").new(brand_recipe)
    var branded_result: Dictionary = branded_container.tick(
        float(brand_recipe.get("time", 1)), true, "best", 1.0, multipliers)
    _check(_released_amount(branded_result, "branded_carpet") == 12,
        "branded carpet production receives the 20 percent specialization bonus")

    city.city_name = original_city_name
    main_map.queue_free()
    WATCHDOG.report_skipped()
    print("CARPET SPECIALIZATION TEST FAILED" if _failed else "CARPET SPECIALIZATION TEST OK")
    quit(1 if _failed else 0)

func _fame_group(gd: Node, id: String) -> Dictionary:
    for group in gd.fame_groups:
        if str(group.get("id", "")) == id:
            return group
    _check(false, "missing fame group: " + id)
    return {}

func _sell(city: Node, trade: Node, pid: String, amount: int, quality: String) -> void:
    city.add_to_storage(pid, amount, quality)
    var result: Dictionary = trade.submit_order({"town_id": "carpet_test", "side": "buy",
        "product_id": pid, "amount": amount, "unit_price": 1, "permanent": false})
    _check(bool(result.get("ok", false)), pid + " sale to the town succeeds")

func _released_amount(result: Dictionary, pid: String) -> int:
    var total := 0
    for release in result.get("releases", []):
        if str(release.get("pid", "")) == pid:
            total += int(release.get("amount", 0))
    return total

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

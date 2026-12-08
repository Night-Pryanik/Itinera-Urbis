# Fame, the city-named tea and the specialization of tea.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const TEA_GOODS := ["tea", "branded_tea"]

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
    if not city.is_tech_unlocked("fermentation"):
        city.unlocked_technologies.append("fermentation")

    var group: Dictionary = _fame_group(gd, "tea")
    var reputation: Dictionary = group.get("reputation", {})
    var brand: Dictionary = group.get("brand", {})
    var challenge: Dictionary = group.get("challenge", {})
    var tea_recipe: Dictionary = gd.find_craft("tea")
    var brand_recipe: Dictionary = gd.find_craft("branded_tea")
    var brand_product: Dictionary = gd.products.get("branded_tea", {})
    var specialization: Dictionary = city.get_specialization("tea_specialization")

    _check(gd.product_groups.get("tea_goods", []) == TEA_GOODS,
        "the tea group contains the ordinary and city-named tea")
    _check(str(group.get("product_group", "")) == "tea_goods",
        "all tea fame tiers count the tea group")
    _check(int(reputation.get("threshold", 0)) == 200
        and str(reputation.get("trigger", "")) == "sell"
        and str(reputation.get("reward", {}).get("type", "")) == "trade_price"
        and is_equal_approx(float(reputation.get("reward", {}).get("value", 0.0)), 0.10),
        "200 tea sales grant the standard 10 percent reputation bonus")
    _check(int(brand.get("threshold", 0)) == 500
        and str(brand.get("trigger", "")) == "sell"
        and str(brand.get("min_quality", "")) == "fine"
        and str(brand.get("reward", {}).get("product", "")) == "branded_tea",
        "500 fine tea sales unlock the city-named tea")
    _check(int(challenge.get("threshold", 0)) == 1000
        and str(challenge.get("trigger", "")) == "sell"
        and str(challenge.get("min_quality", "")) == "exceptional"
        and str(challenge.get("reward", {}).get("id", "")) == "tea_specialization",
        "1000 exceptional tea sales grant the tea specialization")
    _check(fame.challenge_id(group, challenge) == "tea_challenge",
        "the tea challenge has its stable specialization id")
    _check(str(brand_product.get("brand_of", "")) == "tea"
        and str(brand_product.get("name", "")).contains("<city_name>"),
        "the prestige product is a city-named tea of the ordinary tea")
    _check(int(brand_recipe.get("result", {}).get("branded_tea", 0)) == 10,
        "the branded tea recipe makes the prestige good")
    _check(JSON.stringify(brand_recipe.get("resources", {})).contains("tea_leaves"),
        "the branded tea recipe is made from tea leaves")
    _check(not brand_recipe.is_empty() and not city.is_craft_available(brand_recipe),
        "the city-named tea recipe starts locked")
    _check(not specialization.is_empty()
        and str(specialization.get("unlock", {}).get("id", "")) == "tea_challenge",
        "the tea specialization waits for the tea challenge")
    _check(gd.product_groups.get("non_alcoholic_beverages", []).has("branded_tea"),
        "the city-named tea is drunk in the beverage demand")

    var original_locale := TranslationServer.get_locale()
    var original_city_name := str(city.city_name)
    TranslationServer.set_locale("ru")
    var translated_name := str(TranslationServer.translate(
        str(brand_product.get("name", "")), "resources.name"))
    city.city_name = "Тестоград"
    _check(gd.resolve_display_tags(translated_name) == "Улун «Тестоград»",
        "the prestige tea carries the city name in Russian")
    city.city_name = ""
    _check(gd.resolve_display_tags(translated_name) == "Улун",
        "an unnamed city does not leave empty quotation marks")
    city.city_name = original_city_name
    TranslationServer.set_locale(original_locale)

    var town := {"id": "tea_test", "name": "Testville", "treasury": 1000000, "buy_pool": ["@tea_goods"]}
    main_map.town_manager.towns.append(town)

    _sell(city, trade, "tea", 199, "common")
    _check(fame.tier_counter(group, reputation) == 199,
        "common tea sales count toward reputation")
    _check(is_zero_approx(fame.get_fame_trade_price_share("tea")),
        "tea reputation waits for 200 sales")
    _sell(city, trade, "tea", 1, "common")
    for pid in TEA_GOODS:
        _check(is_equal_approx(fame.get_fame_trade_price_share(pid), 0.10),
            pid + " receives the tea reputation bonus")

    _sell(city, trade, "tea", 499, "fine")
    _check(fame.tier_counter(group, brand) == 499,
        "fine tea sales count toward the brand")
    _check(not city.is_craft_available(brand_recipe),
        "the city-named tea stays locked below 500 fine sales")
    _sell(city, trade, "tea", 1, "fine")
    _check(city.is_craft_available(brand_recipe),
        "500 fine tea sales unlock the city-named tea")

    fame.record_production("tea", 1000, "exceptional")
    fame.record_production("branded_tea", 1000, "exceptional")
    _check(fame.tier_counter(group, challenge) == 0,
        "production does not count toward the sale challenge")
    _sell(city, trade, "tea", 250, "exceptional")
    _sell(city, trade, "branded_tea", 250, "exceptional")
    _check(fame.tier_counter(group, challenge) == 500,
        "ordinary and branded tea sales both count toward the challenge")
    _check(not fame.is_challenge_completed("tea_challenge"),
        "the tea challenge waits for its 1000th exceptional sale")
    _sell(city, trade, "branded_tea", 499, "exceptional")
    _check(fame.tier_counter(group, challenge) == 999,
        "exceptional tea sales reach 999 before the last one")
    _check(not fame.is_challenge_completed("tea_challenge"),
        "the tea challenge is still open at 999 sales")
    _sell(city, trade, "tea", 1, "exceptional")
    _check(fame.is_challenge_completed("tea_challenge"),
        "the 1000th exceptional tea sale completes the challenge")
    _check(city.get_pending_specialization_picks() == 1,
        "the challenge grants one specialization pick")

    var saved: Dictionary = fame.serialize()
    fame.deserialize(saved)
    _check(fame.tier_counter(group, challenge) == 1000
        and fame.is_challenge_completed("tea_challenge"),
        "tea challenge progress survives save")
    _check(city.choose_specialization("tea_specialization"),
        "the tea specialization can be chosen")

    var multipliers: Dictionary = city.get_production_product_multipliers()
    for pid in TEA_GOODS:
        _check(is_equal_approx(city.get_specialization_product_share("trade_sell_price", pid), 0.15),
            pid + " receives the tea specialization sale bonus")
        _check(is_equal_approx(gd.product_output_multiplier(multipliers, pid), 1.20),
            pid + " receives the tea specialization production bonus")
    for pid in ["coffee", "cocoa", "mate"]:
        _check(is_zero_approx(city.get_specialization_product_share("trade_sell_price", pid)),
            pid + " is not covered by the tea sale bonus")
        _check(is_equal_approx(gd.product_output_multiplier(multipliers, pid), 1.0),
            pid + " is not covered by the tea production bonus")

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("tea_leaves", 20, "common")
    var tea_container = load("res://scripts/craft_container.gd").new(tea_recipe)
    var tea_result: Dictionary = tea_container.tick(
        float(tea_recipe.get("time", 1)), true, "best", 1.0, multipliers)
    _check(_released_amount(tea_result, "tea") == 12,
        "tea production receives the 20 percent specialization bonus")

    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.add_to_storage("tea_leaves", 20, "common")
    var branded_container = load("res://scripts/craft_container.gd").new(brand_recipe)
    var branded_result: Dictionary = branded_container.tick(
        float(brand_recipe.get("time", 1)), true, "best", 1.0, multipliers)
    _check(_released_amount(branded_result, "branded_tea") == 12,
        "branded tea production receives the 20 percent specialization bonus")

    city.city_name = original_city_name
    main_map.queue_free()
    WATCHDOG.report_skipped()
    print("TEA SPECIALIZATION TEST FAILED" if _failed else "TEA SPECIALIZATION TEST OK")
    quit(1 if _failed else 0)

func _fame_group(gd: Node, id: String) -> Dictionary:
    for group in gd.fame_groups:
        if str(group.get("id", "")) == id:
            return group
    _check(false, "missing fame group: " + id)
    return {}

func _sell(city: Node, trade: Node, pid: String, amount: int, quality: String) -> void:
    city.add_to_storage(pid, amount, quality)
    var result: Dictionary = trade.submit_order({"town_id": "tea_test", "side": "buy",
        "product_id": "@tea_goods", "amount": amount, "unit_price": 1, "permanent": false})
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

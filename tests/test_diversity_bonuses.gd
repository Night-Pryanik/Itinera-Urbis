# Test of the diversity bonuses of data/bonuses.json: the tiers count the kinds
# of a product group available during the tick, not the leftovers in the storage
# and not the ration that happened to be eaten. The food-variety bonus is two-level:
# breadth counts the diet categories on the table and depth counts varieties within
# each category; it lowers the health drain.
#   godot --headless --path . --script res://tests/test_diversity_bonuses.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# do_tick() needs get_tree(), which is available only from the first frame on.
var _done := false

func _initialize():
    WATCHDOG.arm(self)

func _process(_delta) -> bool:
    if _done:
        return true
    _done = true
    _run()
    return true

func _run() -> void:
    var state: Dictionary = {"failed": false}
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()

    check(gdata.diversity_bonuses.size() == 3,
        "all three diversity bonuses must be loaded from data/bonuses.json", state)
    var members: Array = gdata.product_groups.get("building_stone", [])
    check(members.size() >= 5,
        "the building stone group must hold at least five kinds", state)
    if members.size() < 5:
        _finish(state)
        return

    # One ration is exactly enough: the bar is food_per_citizen, inclusive.
    city.add_to_storage(str(members[0]), int(city.food_per_citizen) - 1)
    var row: Dictionary = _row(city)
    check(int(row.get("varieties", -1)) == 0,
        "a ration minus one must not count as a variety", state)
    city.add_to_storage(str(members[0]), 1)
    row = _row(city)
    check(int(row.get("varieties", -1)) == 1 and float(row.get("value", -1.0)) == 0.0,
        "one ration of one kind must count, but give no bonus yet", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.0),
        "the construction speed must stay x1.00 without a tier", state)

    # Two kinds: the first tier.
    city.add_to_storage(str(members[1]), 20)
    row = _row(city)
    check(int(row.get("varieties", -1)) == 2 and is_equal_approx(float(row.get("value", 0.0)), 0.05),
        "two kinds must give +5%", state)
    check(int(row.get("next_min", 0)) == 3,
        "the next tier after two kinds must be three", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.05),
        "the construction speed must be x1.05 at the first tier", state)

    # Three kinds: the second tier.
    city.add_to_storage(str(members[2]), 20)
    row = _row(city)
    check(is_equal_approx(float(row.get("value", 0.0)), 0.10),
        "three kinds must give +10%", state)

    # Five kinds: the last tier.
    city.add_to_storage(str(members[3]), 20)
    city.add_to_storage(str(members[4]), 20)
    row = _row(city)
    check(is_equal_approx(float(row.get("value", 0.0)), 0.20),
        "five kinds must give +20%", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.20),
        "the construction speed must be x1.20 at the last tier", state)

    # A good produced and immediately consumed in the same tick still counts.
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.reset_counters()
    for pid in members:
        city.add_to_storage(str(pid), 20)
    for pid in members:
        city.remove_from_storage(str(pid), 20)
    var empty := true
    for pid in members:
        if city.get_storage_amount(str(pid)) > 0:
            empty = false
    check(empty, "the storage must be empty after the write-off", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.20),
        "the kinds present during the tick must count even after the write-off", state)

    # A new tick with an empty storage drops the bonus.
    city.reset_counters()
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.0),
        "an empty storage at the start of a tick must drop the bonus", state)

    # --- The consumer goods bonus feeds happiness at a small rate ---
    var goods: Array = gdata.product_groups.get("consumer_goods", [])
    check(goods.size() >= 5, "the consumer goods group must hold at least five kinds", state)
    if goods.size() < 5:
        _finish(state)
        return
    _clear(city)
    for i in range(2):
        city.add_to_storage(str(goods[i]), 20)
    var goods_row: Dictionary = _row(city, "consumer_goods")
    check(str(goods_row.get("bonus_type", "")) == "happiness",
        "the consumer goods bonus must be declared as happiness", state)
    check(is_equal_approx(float(goods_row.get("value", 0.0)), 0.5) \
            and is_equal_approx(city.get_diversity_happiness_rate(), 0.5),
        "two kinds of consumer goods must give +0.5 happiness/sec", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.0),
        "a happiness bonus must not change the construction speed", state)
    city.add_to_storage(str(goods[2]), 20)
    city.reset_counters()
    check(is_equal_approx(city.get_diversity_happiness_rate(), 1.0),
        "three kinds must give +1.0 happiness/sec", state)
    city.add_to_storage(str(goods[3]), 20)
    city.add_to_storage(str(goods[4]), 20)
    city.reset_counters()
    check(is_equal_approx(city.get_diversity_happiness_rate(), 2.0),
        "five kinds must give +2.0 happiness/sec", state)

    # --- The two-level food-variety bonus ---
    var food_config: Dictionary = _food_bonus(gdata)
    check(not food_config.is_empty(),
        "the food-variety bonus must be declared in data/bonuses.json", state)
    if food_config.is_empty():
        _finish(state)
        return
    var food_row: Dictionary = _row(city, "food_variety")
    check(str(food_row.get("bonus_type", "")) == "food_variety",
        "the food variety must be declared as food_variety", state)

    var categories: Array = []
    for gid in food_config.get("category_groups", []):
        var group_members: Array = gdata.product_groups.get(str(gid), [])
        if not group_members.is_empty():
            categories.append({"id": str(gid), "members": group_members})
    check(categories.size() >= 5,
        "the food variety bonus must watch at least five non-empty diet categories", state)
    if categories.size() < 5:
        _finish(state)
        return

    # Breadth: one variety from each of the first five categories.
    _clear(city)
    var expected_breadth: Array = [0.0, 0.05, 0.10, 0.10, 0.20]
    for i in range(5):
        city.add_to_storage(str(categories[i]["members"][0]), 20)
        food_row = _row(city, "food_variety")
        check(int(food_row.get("categories", -1)) == i + 1,
            "the category count must grow by one with each new category", state)
        check(is_equal_approx(float(food_row.get("breadth_value", -1.0)), float(expected_breadth[i])),
            "the breadth tier at %d categories" % (i + 1), state)
        check(is_equal_approx(float(food_row.get("depth_value", -1.0)), 0.0),
            "one variety per category must not give depth", state)
        check(is_equal_approx(float(food_row.get("value", -1.0)), float(expected_breadth[i])),
            "the relief must equal the breadth value with no depth", state)

    # Depth: within one category, 2 / 3 / 5 varieties give +1% / +2% / +3%.
    var deep: Dictionary = {}
    for category in categories:
        if (category["members"] as Array).size() >= 5:
            deep = category
            break
    check(not deep.is_empty(),
        "the diet must have a category with at least five varieties", state)
    if not deep.is_empty():
        _clear(city)
        var deep_members: Array = deep["members"]
        var expected_depth: Array = [0.0, 0.01, 0.02, 0.02, 0.03]
        for count in range(1, 6):
            city.add_to_storage(str(deep_members[count - 1]), 20)
            food_row = _row(city, "food_variety")
            check(int(food_row.get("categories", -1)) == 1,
                "varieties of one category must stay one category", state)
            check(is_equal_approx(float(food_row.get("breadth_value", -1.0)), 0.0),
                "one category must not give a breadth bonus", state)
            check(is_equal_approx(float(food_row.get("depth_value", -1.0)), float(expected_depth[count - 1])),
                "the depth tier at %d varieties" % count, state)
            var category_row: Dictionary = _category_row(food_row, str(deep["id"]))
            check(is_equal_approx(float(category_row.get("value", -1.0)), float(expected_depth[count - 1])),
                "the category row must report the same depth value", state)

    # Depth sums across categories and is capped by depth_cap.
    var deep_categories: Array = []
    for category in categories:
        if (category["members"] as Array).size() >= 5:
            deep_categories.append(category)
    check(deep_categories.size() >= 4,
        "the diet must have at least four categories with five varieties", state)
    if deep_categories.size() >= 4:
        _clear(city)
        for i in range(4):
            var deep_members: Array = deep_categories[i]["members"]
            for j in range(5):
                city.add_to_storage(str(deep_members[j]), 20)
        food_row = _row(city, "food_variety")
        var cap := float(food_config.get("depth_cap", 0.0))
        check(is_equal_approx(float(food_row.get("depth_cap", -1.0)), cap),
            "the state must report the configured depth cap", state)
        check(is_equal_approx(float(food_row.get("depth_value", -1.0)), cap),
            "the depth sum must be capped at depth_cap", state)
        check(is_equal_approx(float(food_row.get("value", 0.0)),
                float(food_row.get("breadth_value", 0.0)) + float(food_row.get("depth_value", 0.0))),
            "the total relief must be breadth plus capped depth", state)
        check(is_equal_approx(float(food_row.get("value", 0.0)), 0.20),
            "four categories and a capped depth must give 20% relief", state)

    # A branded food resolves to its base and never counts as a second variety.
    var brand_pid := ""
    var brand_base := ""
    for pid in gdata.products:
        var product: Dictionary = gdata.products[pid]
        if str(product.get("category", "")) != "food":
            continue
        var base := str(product.get("brand_of", ""))
        if not base.is_empty():
            brand_pid = str(pid)
            brand_base = base
            break
    check(not brand_pid.is_empty(),
        "the data must hold a branded food product", state)
    if not brand_pid.is_empty():
        var base_group := ""
        for category in categories:
            if (category["members"] as Array).has(brand_base):
                base_group = str(category["id"])
                break
        check(not base_group.is_empty(),
            "the base of a branded food must belong to a diet category", state)
        if not base_group.is_empty():
            _clear(city)
            city.add_to_storage(brand_pid, 20)
            food_row = _row(city, "food_variety")
            check(int(food_row.get("categories", -1)) == 1,
                "a branded food must give its base category", state)
            check(int(food_row.get("varieties", -1)) == 1,
                "a branded food must count as one variety of its base", state)
            check(int(_category_row(food_row, base_group).get("varieties", -1)) == 1,
                "the category row must count the base once for the brand", state)
            city.add_to_storage(brand_base, 20)
            food_row = _row(city, "food_variety")
            check(int(food_row.get("varieties", -1)) == 1,
                "a brand and its base must count as one variety, not two", state)
            check(int(_category_row(food_row, base_group).get("varieties", -1)) == 1,
                "the category row must not count the brand and its base twice", state)

    # The food relief lowers the health expense and multiplies with the quarantine.
    _clear(city)
    city.total_population = 10
    var base_expense: float = city.get_health_expense()
    check(is_equal_approx(city.get_food_variety_relief(), 0.0),
        "without food there must be no food relief", state)
    city.add_to_storage(str(categories[0]["members"][0]), 20)
    city.add_to_storage(str(categories[1]["members"][0]), 20)
    check(is_equal_approx(city.get_food_variety_relief(), 0.05),
        "two diet categories must give 5% food relief", state)
    check(is_equal_approx(city.get_health_expense(), base_expense * 0.95),
        "the food relief must cut the health expense by its value", state)
    check(is_equal_approx(city.get_construction_speed_multiplier(), 1.0),
        "the food variety must not change the construction speed", state)
    check(is_equal_approx(city.get_diversity_happiness_rate(), 0.0),
        "the food variety must not feed the happiness rate", state)
    city.decree_timers["quarantine"] = 10.0
    check(is_equal_approx(city.get_health_expense(), base_expense * 0.95 * 0.5),
        "the food relief and the quarantine must multiply", state)
    city.decree_timers.erase("quarantine")

    # --- The food bonus counts the opportunity to eat a variety, not the ration ---
    var three_category: Dictionary = {}
    for category in categories:
        if (category["members"] as Array).size() >= 3:
            three_category = category
            break
    check(not three_category.is_empty(),
        "the diet must have a category with at least three varieties", state)
    if not three_category.is_empty():
        # do_tick() resolves MainMap/TownsfolkManager for the population change.
        var main_map := Node.new()
        main_map.name = "MainMap"
        get_root().add_child(main_map)
        var townsfolk = load("res://scripts/townsfolk_manager.gd").new()
        townsfolk.name = "TownsfolkManager"
        main_map.add_child(townsfolk)

        _clear(city)
        city.total_population = 11
        var kinds: Array = []
        var three_members: Array = three_category["members"]
        for i in range(3):
            kinds.append(str(three_members[i]))
        var ration: int = max(0, city.total_population - 1) * int(city.food_per_citizen)
        for pid in kinds:
            city.city_food_pool[pid] = true
            city.add_to_storage(pid, ration)
        city.reset_counters()
        food_row = _row(city, "food_variety")
        check(int(food_row.get("varieties", -1)) == 3 and int(food_row.get("categories", -1)) == 1,
            "three kinds of one category must count one category", state)
        check(is_equal_approx(float(food_row.get("value", 0.0)), 0.02),
            "three kinds of one category must give +2% depth", state)

        # Eating the ration must not turn the bonus off: availability during the tick
        # is what counts, not whether a particular kind was on the plate.
        city.do_tick()
        food_row = _row(city, "food_variety")
        check(int(food_row.get("varieties", -1)) == 3 and is_equal_approx(float(food_row.get("value", 0.0)), 0.02),
            "the tier must stay after the ration is eaten", state)
        for pid in kinds:
            check(int(city.get_storage_amount(pid)) < ration,
                "the basket must feed on every kind: %s" % pid, state)

        # A hoard nobody touches is not a variety: once the flow window passes,
        # the bonus drops even though the food is still on the shelves.
        for i in range(city.DIVERSITY_FLOW_WINDOW_TICKS + 1):
            city.reset_counters()
        food_row = _row(city, "food_variety")
        check(int(food_row.get("categories", -1)) == 0 and is_equal_approx(float(food_row.get("value", 0.0)), 0.0),
            "a static hoard must not give a bonus after the flow window", state)
        city.add_to_storage(str(kinds[0]), 1)
        food_row = _row(city, "food_variety")
        check(int(food_row.get("varieties", -1)) == 1,
            "one kind back in circulation must count again", state)
        for pid in kinds:
            city.add_to_storage(str(pid), 1)
        food_row = _row(city, "food_variety")
        check(int(food_row.get("varieties", -1)) == 3 and is_equal_approx(float(food_row.get("value", 0.0)), 0.02),
            "all three kinds in circulation must restore +2%", state)

        main_map.free()
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.city_food_pool.clear()
    _finish(state)

func _clear(city) -> void:
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.city_food_pool.clear()
    city.decree_timers.erase("quarantine")
    city.reset_counters()

func _food_bonus(gdata) -> Dictionary:
    for entry in gdata.diversity_bonuses:
        if entry is Dictionary and str(entry.get("bonus_type", "")) == "food_variety":
            return entry
    return {}

func _category_row(row: Dictionary, group_id: String) -> Dictionary:
    for entry in row.get("category_rows", []):
        if entry is Dictionary and str(entry.get("group_id", "")) == group_id:
            return entry
    return {}

func _row(city, group_id: String = "building_stone") -> Dictionary:
    for entry in city.get_diversity_bonuses():
        if str(entry.get("group_id", "")) == group_id:
            return entry
    return {}

func _finish(state: Dictionary) -> void:
    if state["failed"]:
        print("DIVERSITY BONUSES TEST FAILED")
        quit(1)
    else:
        print("DIVERSITY BONUSES TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("FAIL: " + message)

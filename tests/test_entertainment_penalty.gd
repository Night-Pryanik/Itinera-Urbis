# Test the entertainment production penalty: the tier mapping of the entertainment deficit
# (the net balance of the last tick) and the exemption of the food category. The penalty
# itself is applied per good at the release/planning points of production, which reuse these
# two helpers.
#
#   godot --headless --path . --script res://tests/test_entertainment_penalty.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var state := {"failed": false}
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var city = get_root().get_node("CityData")
    city.setup()

    # The tiers: no penalty above -1, -10% for -1..-5, -25% for -6..-10, -50% below -10.
    city.entertainment_balance = 3.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 1.0),
            "a positive balance carries no penalty", state)
    city.entertainment_balance = -0.5
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 1.0),
            "a mild deficit carries no penalty", state)
    city.entertainment_balance = -1.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 0.9),
            "-1 is a 10% penalty", state)
    city.entertainment_balance = -5.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 0.9),
            "-5 is still a 10% penalty", state)
    city.entertainment_balance = -6.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 0.75),
            "-6 is a 25% penalty", state)
    city.entertainment_balance = -10.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 0.75),
            "-10 is still a 25% penalty", state)
    city.entertainment_balance = -11.0
    check(is_equal_approx(city.get_entertainment_production_multiplier(), 0.5),
            "below -10 is a 50% penalty", state)

    # Food is exempt; every other category is penalized (any product of the data set works).
    var food_pid := ""
    var non_food_pid := ""
    for pid in gd.products:
        if str(gd.products[pid].get("category", "")) == "food":
            if food_pid == "":
                food_pid = pid
        elif non_food_pid == "":
            non_food_pid = pid
        if food_pid != "" and non_food_pid != "":
            break
    check(food_pid != "", "the data set has a food product", state)
    check(non_food_pid != "", "the data set has a non-food product", state)
    check(city.is_food_product(food_pid), "a food product is recognized as food", state)
    check(not city.is_food_product(non_food_pid), "a non-food product is not food", state)

    # The deficit is listed on the Effects tab; a healthy balance has no such row.
    city.entertainment_balance = -8.0
    var seen_penalty := false
    for effect in city.get_city_effects():
        if str(effect.get("group", "")) == "entertainment":
            seen_penalty = true
    check(seen_penalty, "a negative entertainment dynamics appears among the effects", state)
    city.entertainment_balance = 2.0
    var seen_penalty_positive := false
    for effect in city.get_city_effects():
        if str(effect.get("group", "")) == "entertainment":
            seen_penalty_positive = true
    check(not seen_penalty_positive, "a positive entertainment dynamics lists no penalty", state)

    if state["failed"]:
        print("ENTERTAINMENT PENALTY TEST FAILED")
        quit(1)
    else:
        print("ENTERTAINMENT PENALTY TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

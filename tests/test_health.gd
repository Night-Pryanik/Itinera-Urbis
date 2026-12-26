# Headless test of the health mechanics (CityData):
#   godot --headless --path . --script res://tests/test_health.gd
#
# The health of the city is a dynamics like the public order: the base care of the city
# plus the healers' houses, the working healers and the resorts, minus what the citizens
# consume. The test covers the tiers of the deficit and their penalties (the production
# multiplier, the happiness deduction, the stop of the growth and of the celebrations),
# the epidemic deaths, the birth cooldown and the income of the map improvements.
extends SceneTree

# Without the watchdog a broken coroutine inside _run() looks like a silent hang
# from the outside. See tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _check(ok: bool, message: String) -> void:
    if ok:
        return
    _failed = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: ", message)

func _run() -> void:
    root.get_node("GameData").load_all_data()
    var city = root.get_node("CityData")
    city.setup()
    city.entertainment_balance = 10.0

    _check(not city.is_tech_unlocked("herbalism"),
            "a new city must research herbalism itself")

    # --- 1. The dynamics: base care minus a unit per citizen ---
    city.total_population = 1
    _check(is_equal_approx(city.get_health_balance(), 9.0),
            "one citizen must leave the dynamics of +9")
    city.total_population = 10
    _check(is_equal_approx(city.get_health_balance(), 0.0),
            "ten citizens must balance the base care exactly")

    # --- 1a. The crowding: above the reference the drain per citizen grows ---
    for n in [1, 5, 10]:
        city.total_population = n
        _check(is_equal_approx(city.get_health_crowding_multiplier(), 1.0),
                "the drain must stay linear up to the reference population (%d)" % n)
    city.total_population = 20
    _check(is_equal_approx(city.get_health_crowding_multiplier(), pow(2.0, 0.35)),
            "twenty citizens must raise the drain by the crowding factor")
    city.total_population = 30
    _check(is_equal_approx(city.get_health_crowding_multiplier(), pow(3.0, 0.35)),
            "thirty citizens must raise the drain by the crowding factor")
    city.total_population = 100
    _check(is_equal_approx(city.get_health_crowding_multiplier(), pow(10.0, 0.35)),
            "a hundred citizens must raise the drain by the crowding factor")
    _check(is_equal_approx(city.get_health_population_expense(),
            100.0 * pow(10.0, 0.35)),
            "the crowding must multiply the population drain")
    # A technology lowers the crowding excess, not the linear part of the drain.
    city.total_population = 20
    var modifiers: Array = root.get_node("GameData").modifiers.get("tech_modifiers", [])
    modifiers.append({"tech_id": "farming", "icon": "production_bonus.png",
            "name": "Crowding test", "modifiers": [
                    {"target": "health_crowding", "type": "percent", "value": -30}]})
    _check(is_equal_approx(city.get_health_crowding_relief(), 0.7),
            "a −30% crowding modifier must leave the relief of 0.7")
    _check(is_equal_approx(city.get_health_crowding_multiplier(),
            1.0 + (pow(2.0, 0.35) - 1.0) * 0.7),
            "the crowding relief must cut the excess over the linear drain")
    _check(is_equal_approx(city.get_health_population_expense(),
            20.0 * (1.0 + (pow(2.0, 0.35) - 1.0) * 0.7)),
            "the relieved crowding must show in the expense")
    modifiers.pop_back()
    _check(is_equal_approx(city.get_health_crowding_relief(), 1.0),
            "without a crowding technology the full excess must apply")
    # The quarantine halves the crowded drain as a whole.
    city.total_population = 20
    city.decree_timers["quarantine"] = 10.0
    _check(is_equal_approx(city.get_health_expense(),
            city.get_health_population_expense() * 0.5),
            "the quarantine must halve the crowded drain")
    city.decree_timers.clear()
    city.total_population = 10

    # The food variety lowers the health drain and multiplies with the quarantine.
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.city_food_pool.clear()
    city.reset_counters()
    city.total_population = 20
    var base_expense: float = city.get_health_expense()
    var food_bonus: Dictionary = {}
    var gdata = root.get_node("GameData")
    for entry in gdata.diversity_bonuses:
        if entry is Dictionary and str(entry.get("bonus_type", "")) == "food_variety":
            food_bonus = entry
            break
    var food_groups: Array = food_bonus.get("category_groups", [])
    _check(food_groups.size() >= 2,
            "the food-variety bonus must declare at least two diet categories")
    if food_groups.size() >= 2:
        for i in range(2):
            var group_members: Array = gdata.product_groups.get(str(food_groups[i]), [])
            if not group_members.is_empty():
                city.add_to_storage(str(group_members[0]), 20)
        _check(is_equal_approx(city.get_food_variety_relief(), 0.05),
                "two diet categories must give 5% food relief")
        _check(is_equal_approx(city.get_health_expense(), base_expense * 0.95),
                "the food relief must cut the health expense")
        city.decree_timers["quarantine"] = 10.0
        _check(is_equal_approx(city.get_health_expense(), base_expense * 0.95 * 0.5),
                "the food relief and the quarantine must multiply")
        city.decree_timers.erase("quarantine")
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.city_food_pool.clear()
    city.reset_counters()
    city.total_population = 10
    _check(is_equal_approx(city.get_food_variety_relief(), 0.0),
            "an empty storage must carry no food relief")

    # --- 2. The tiers of the deficit and the production multiplier ---
    for sample in [[11, 0.9], [13, 0.9], [14, 0.75], [16, 0.75], [17, 0.5], [40, 0.5]]:
        city.total_population = sample[0]
        _check(city.health_tier() >= 1,
                "the deficit must open a tier at population %d" % sample[0])
        _check(is_equal_approx(city.get_health_production_multiplier(), float(sample[1])),
                "the production multiplier at population %d" % sample[0])
    city.total_population = 10
    _check(city.health_tier() == 0 and city.get_health_production_multiplier() == 1.0,
            "a balanced city carries no penalty")

    # --- 3. The surplus feeds the happiness like the public order ---
    city.total_population = 1
    city.health_worker_income = 5.0 # the dynamics +14: the surplus above the threshold of 10
    _check(is_equal_approx(city.get_health_happiness_rate(), 2.0),
            "the surplus above the threshold must cost 2:1")
    var rates: Dictionary = city.get_happiness_source_rates()
    _check(is_equal_approx(float(rates.get("Health", 0.0)), 2.0),
            "the surplus must show up as a happiness source")
    city.health_worker_income = 0.0

    # --- 4. The sickness deducts from the happiness growth ---
    city.total_population = 1
    var base_rate: float = city.get_happiness_rate_per_sec()
    _check(base_rate > 0.0, "the sample must start from a positive growth")
    for sample in [[11, 0.9], [15, 0.75], [20, 0.0]]:
        city.total_population = sample[0]
        city.health_worker_income = 0.0
        _check(is_equal_approx(city.get_happiness_rate_per_sec(), base_rate * float(sample[1])),
                "the happiness growth at population %d" % sample[0])
    city.total_population = 20
    rates = city.get_happiness_source_rates()
    _check(rates.has("Disease"), "the epidemic must show up as a deduction")

    # --- 5. The epidemic blocks and cuts short the celebrations ---
    city._start_celebration()
    _check(not city.is_celebration_active(),
            "the epidemic must block a celebration start")
    city.health_worker_income = 20.0 # the dynamics +10: no deficit
    city._start_celebration()
    _check(city.is_celebration_active(), "the healthy city must celebrate")
    city.health_worker_income = 0.0
    city._tick_happiness()
    _check(not city.is_celebration_active(),
            "the epidemic must cut a running celebration short")

    # --- 6. The sickness stops the growth; the birth waits out the cooldown ---
    await process_frame
    await process_frame
    city.health_worker_income = 8.0 # the dynamics +16 at the population of 2
    city.total_population = 2
    city.idle_population = 2
    city.city_food_pool = {"wheat": true}
    city.city_storage = {"wheat": 5000}
    city.birth_cooldown = 0.0
    city._check_population_change()
    _check(city.total_population == 3, "the first birth must happen at once")
    _check(city.birth_cooldown > 0.0, "the birth must start the cooldown")
    city._check_population_change()
    _check(city.total_population == 3,
            "the second birth must wait out the cooldown however much food there is")
    city.birth_cooldown = 0.0
    city._check_population_change()
    _check(city.total_population == 4, "the birth must resume after the cooldown")
    city.health_worker_income = 0.0 # the dynamics −7.3 at the population of 15
    city.total_population = 15
    city.idle_population = 15
    city.birth_cooldown = 0.0
    city._check_population_change()
    _check(city.total_population == 15, "the sickness must stop the growth")

    # --- 7. The epidemic deaths: slow at the edge, one per tick in the deep collapse ---
    city.health_death_debt = 0.0
    city.total_population = 17 # the dynamics −10.47: a death every few ticks
    city.idle_population = 17
    for i in range(4):
        city._check_population_change()
    _check(city.total_population == 17, "the edge of the epidemic must kill slowly")
    city._check_population_change()
    _check(city.total_population == 16,
            "the fifth tick must take one citizen and stop at the healthier dynamics")
    # A debt piled up over a long collapse must not run past the end of the epidemic:
    # every death shrinks the population and lifts the dynamics, and the next citizen is
    # taken only while the third tier still holds.
    city.health_death_debt = 5.0
    city.total_population = 17
    city.idle_population = 17
    city._check_population_change()
    _check(city.total_population == 16,
            "the big debt must stop at one death once the dynamics leave the epidemic")
    city._check_population_change()
    _check(city.total_population == 16,
            "the leftover debt must not take another citizen")
    city.health_death_debt = 0.0
    city.total_population = 30 # the dynamics −34: the rate reaches the speed of the famine
    city.idle_population = 30
    for i in range(3):
        city._check_population_change()
    _check(city.total_population == 27, "the deep collapse must take one per tick")
    # The floor of the city: even a collapsed care (the dynamics far below zero) must not
    # wipe the last citizen out.
    city.health_death_debt = 0.0
    city.health_worker_income = -30.0
    city.total_population = 2
    city.idle_population = 2
    for i in range(50):
        city._check_population_change()
    _check(city.total_population == 1, "the epidemic must not wipe the city out")
    city.health_worker_income = 0.0

    # --- 8. The income of the map improvements is per tick ---
    city.accumulate_improvement_health("resort", 1.0)
    city._tick_health()
    _check(is_equal_approx(city.get_health_improvement_income(), 1.0),
            "the resort must publish its yield")
    city._tick_health()
    _check(is_equal_approx(city.get_health_improvement_income(), 0.0),
            "the accumulator must reset every tick")

    # --- 9. The tier descriptions name the penalties ---
    city.total_population = 20
    _check(not city.health_description().is_empty(),
            "the sick city must describe its penalties")
    city.total_population = 5
    _check(city.health_description().is_empty(),
            "the healthy city carries no warning")

    if _failed:
        print("HEALTH TEST FAILED")
        quit(1)
    else:
        print("HEALTH TEST OK")
        quit(0)

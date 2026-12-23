extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    root.get_node("GameData").load_all_data()
    var city = root.get_node("CityData")
    city.setup()
    city.total_population = 1
    var baseline: float = city.get_happiness_rate_per_sec()
    for sample in [[0.0, 0.0], [0.5, 0.0], [1.0, 0.25], [8.5, 4.0], [90.5, 45.0]]:
        city.public_order_building_income = sample[0]
        if not is_equal_approx(city.get_happiness_rate_per_sec(), baseline + sample[1]):
            push_error("Incorrect safety bonus at balance %s" % city.get_public_order_balance())
            quit(1)
            return
    city.public_order_building_income = 0.0
    for sample in [[19, 0.5], [20, 0.0], [21, -0.5], [22, -1.0]]:
        city.total_population = sample[0]
        if city.get_public_order_balance() != sample[1]:
            push_error("Unexpected public order at population %d" % sample[0])
            quit(1)
            return

    for row in [[21, 0, 0], [22, 15, 0], [29, 15, 0], [30, 30, 15], [39, 30, 15], [40, 50, 30]]:
        city.total_population = row[0]
        var coins := 0
        var goods := 0
        for i in range(100):
            coins += int(city.credit_income("test", 1))
            goods += int(city.goods_after_crime("planks", 1))
        if coins != 100 - row[1] or goods != 100 - row[2] \
                or city.crime_goods_loss("wheat") != 0 or city.crime_goods_loss("science") != 0:
            push_error("Incorrect crime losses at population %d" % row[0])
            quit(1)
            return
    city.entertainment_balance = 10.0
    city.total_population = 20
    # The health dynamics is kept neutral (income = expense) so the samples isolate the
    # crime: the sickness tiers would otherwise deduct happiness on their own.
    city.health_worker_income = city.get_health_expense() - city.get_health_base_income()
    var growth: float = city.get_happiness_rate_per_sec()
    city.total_population = 30
    city.health_worker_income = city.get_health_expense() - city.get_health_base_income()
    if not is_equal_approx(city.get_happiness_rate_per_sec(), growth * 0.8):
        push_error("Expected reduced happiness growth")
        quit(1)
        return
    city._start_celebration()
    city.total_population = 40
    city.health_worker_income = city.get_health_expense() - city.get_health_base_income()
    city._tick_happiness()
    if city.is_celebration_active() or city.get_happiness_rate_per_sec() > 0:
        push_error("Lawlessness must stop celebrations and happiness growth")
        quit(1)
        return
    city._start_celebration()
    if city.is_celebration_active():
        push_error("Lawlessness must block direct celebration starts")
        quit(1)
        return

    root.get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")
    city.city_built_buildings = [{"id": "courthouse", "slots": ["court_hearing"]}]
    city.total_population = 5
    city.idle_population = 5
    city.unlocked_technologies.append_array(["code_of_laws", "judiciary"])
    tm.assigned_buildings.clear()
    city.remove_from_storage("writing_set", city.get_storage_amount("writing_set"))
    city.add_to_storage("clay_tablets", 20)
    var tablets: int = city.get_storage_amount("clay_tablets")
    var base: float = city.get_public_order_base_income()
    city.do_tick()
    if city.working_lawkeepers != 0 or city.get_public_order_income() != base + 1 or not tm.assign_townsfolk(0):
        push_error("Expected a passive courthouse yield and a vacant lawkeeper position")
        quit(1)
        return
    city.do_tick()
    if city.get_public_order_income() != base + 3 or city.get_storage_amount("clay_tablets") != tablets:
        push_error("Clay tablets should neither be consumed nor boost lawkeeper output")
        quit(1)
        return
    var penalty: float = city.lawkeeper_happiness("extended")
    if penalty >= 0 or city.working_lawkeepers != 1 or city.lawkeeper_happiness("limited") != -penalty:
        push_error("One active lawkeeper should affect happiness in either direction")
        quit(1)
        return
    city.add_to_storage("writing_set", 20)
    city.do_tick()
    if not is_equal_approx(city.get_public_order_income(), base + 3.4) or city.get_storage_amount("writing_set") != 19:
        push_error("Expected one writing set consumed and a 20% lawkeeper bonus from the staffed court")
        quit(1)
        return
    if city.lawkeeper_happiness("extended") != penalty:
        push_error("Writing sets must not change the happiness penalty")
        quit(1)
        return
    print("PUBLIC ORDER TEST OK")
    quit(0)

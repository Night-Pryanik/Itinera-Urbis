extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    root.get_node("GameData").load_all_data()
    var city = root.get_node("CityData")
    city.setup()
    for sample in [[19, 0.5, 0.5], [20, 0.0, 0.5], [21, -0.5, 0.0], [22, -1.0, 0.0]]:
        city.total_population = sample[0]
        city._tick_public_order()
        if city.get_public_order_balance() != sample[1] or city.public_order_amount != sample[2]:
            push_error("Unexpected public order at population %d" % sample[0])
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
    tm.assigned_buildings.clear()
    for pid in root.get_node("GameData").product_groups["writing_materials"]:
        city.remove_from_storage(pid, city.get_storage_amount(pid))
    var base: float = city.get_public_order_base_income()
    city.do_tick()
    if city.get_public_order_income() != base + 1 or not tm.assign_townsfolk(0):
        push_error("Expected a passive courthouse yield and a vacant judge position")
        quit(1)
        return
    city.do_tick()
    if city.get_public_order_income() != base + 1:
        push_error("Judge worked without writing materials")
        quit(1)
        return
    city.add_to_storage("clay_tablets", 5)
    city.do_tick()
    if city.get_public_order_income() != base + 4 or city.get_storage_amount("clay_tablets") != 4:
        push_error("Expected one tablet consumed and four public order from the staffed court")
        quit(1)
        return
    quit(0)

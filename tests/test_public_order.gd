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
    quit(0)

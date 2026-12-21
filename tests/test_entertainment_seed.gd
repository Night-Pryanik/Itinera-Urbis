# The entertainment balance is seeded from the constant display sources before the first tick
# (new game or load on pause) and restored from the save, so the status bar and the production
# penalty see the flow of the last tick instead of zero.
#
#   godot --headless --path . --script res://tests/test_entertainment_seed.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var state := {"failed": false}
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var city = get_root().get_node("CityData")
    await process_frame

    # A new game seeds the flow from the city's base growth and one citizen's consumption.
    var income := 0.0
    for value in city.get_entertainment_income_sources().values():
        income += float(value)
    var expense := 0.0
    for value in city.get_entertainment_expense_sources().values():
        expense += float(value)
    check(income > 0.0 and expense > 0.0, "the display sources are seeded", state)
    check(is_equal_approx(city.get_entertainment_balance(), income - expense),
            "the seeded balance matches the seeded sources", state)
    check(is_equal_approx(city.get_entertainment_balance(), 9.0),
            "a new game starts with +9 entertainment", state)
    var ratio := float(get_root().get_node("GameData").game_balance.get(
            "happiness_entertainment_ratio", 2.0))
    check(is_equal_approx(city.get_happiness_source_rates()["Entertainment"], 9.0 / ratio),
            "the happiness reads the seeded entertainment balance", state)

    # A saved balance wins over the seed; an absent one falls back to the seeded value.
    city.setup()
    save_manager.saved_data = {"entertainment_balance": -7.5}
    save_manager.apply_loaded_data()
    check(is_equal_approx(city.get_entertainment_balance(), -7.5),
            "the saved balance is restored", state)

    city.setup()
    save_manager.saved_data = {}
    save_manager.apply_loaded_data()
    check(is_equal_approx(city.get_entertainment_balance(), 9.0),
            "an absent balance falls back to the seeded flow", state)

    if state["failed"]:
        print("ENTERTAINMENT SEED TEST FAILED")
        quit(1)
    else:
        print("ENTERTAINMENT SEED TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

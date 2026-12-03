# Test that a celebration in progress survives a save and a load: the two fields of
# the running celebration are serialized by _collect_data and restored by
# apply_loaded_data, so a loaded game keeps counting down to the end instead of
# dropping the bonus and the remaining time.
#
#   godot --headless --path . --script res://tests/test_celebration_save.gd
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

    # Start a celebration part-way through its timer.
    city.happiness_amount = 4000.0
    city.happiness_next_threshold = 3000.0
    city._start_celebration()
    city.celebration_timer = 12.5
    check(city.is_celebration_active(), "the celebration runs before the save", state)

    # The load path restores the two fields; the rest of the save is irrelevant here.
    var saved_celebrating := {
        "happiness_amount": city.happiness_amount,
        "happiness_next_threshold": city.happiness_next_threshold,
        "celebration_active": city.celebration_active,
        "celebration_timer": city.celebration_timer,
    }
    city.setup()
    check(not city.is_celebration_active(), "a fresh game carries no celebration", state)
    save_manager.saved_data = saved_celebrating
    save_manager.apply_loaded_data()

    check(city.is_celebration_active(), "the celebration is restored from the save", state)
    check(is_equal_approx(city.get_celebration_timer(), 12.5),
            "the restored countdown keeps its remaining time", state)
    check(is_equal_approx(city.get_happiness_amount(), 4000.0),
            "the happiness pool is restored", state)
    check(is_equal_approx(city.get_happiness_next_threshold(), 3000.0),
            "the upcoming threshold is restored", state)
    check(is_equal_approx(city.get_celebration_production_multiplier(), 1.5),
            "the restored celebration grants the production bonus", state)

    # The restored celebration ends normally: the pool resets and the next threshold grows.
    city.celebration_timer = city.SIMULATION_TICK
    city._tick_happiness()
    check(not city.is_celebration_active(), "the restored celebration ends on its own", state)
    check(city.get_happiness_amount() <= 0.001, "the ended celebration resets the pool", state)
    check(city.get_happiness_next_threshold() > 3000.0,
            "the ended celebration grows the next threshold", state)

    if state["failed"]:
        print("CELEBRATION SAVE TEST FAILED")
        quit(1)
    else:
        print("CELEBRATION SAVE TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

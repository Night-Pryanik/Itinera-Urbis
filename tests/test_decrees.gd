# Headless test of the decrees (the temporary orders) of the city management:
#   godot --headless --path . --script res://tests/test_decrees.gd
#
# A decree is issued for a price from the treasury and is in force for its duration. The
# test covers the lock behind the quarantine technology, the per-citizen price and the
# timer of the "Quarantine" decree, the refusal of a repeated or an unaffordable issue,
# the halved health drain while the decree is in force (the epidemic is lifted) and the
# return of the old dynamics when the decree expires.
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
    var gdata = root.get_node("GameData")
    gdata.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    # --- 1. The decree is locked before its technology ---
    city.total_population = 10
    city.treasury = 100000
    _check(not city.decree_available("quarantine"),
            "the decree must be locked before the recordkeeping and the quarantine")
    _check(not city.issue_decree("quarantine"),
            "a locked decree cannot be issued")
    _check(city.decree_timers.is_empty(),
            "a refused issue must start no timer")

    # --- 2. Recordkeeping unlocks the decrees; the quarantine technology unlocks the decree ---
    city.unlocked_technologies.append("recordkeeping")
    # The health category moved under its own technology: the decree waits for the
    # quarantine of the antiquity, which stands on the public health and the recordkeeping.
    _check(not city.decree_available("quarantine"),
            "the decree must wait for the quarantine technology")
    for id in city.DECREES:
        _check(city.DECREE_CATEGORIES.has(str(city.DECREES[id].get("category", ""))),
                "every decree must belong to a known category")
    var tech: Dictionary = {}
    for t in gdata.technologies:
        if str(t.get("id", "")) == "quarantine":
            tech = t
            break
    _check(not tech.is_empty(), "the quarantine technology must exist")
    _check(str(tech.get("era", "")) == "antiquity",
            "the quarantine must belong to the antiquity")
    var has_both := false
    for group in tech.get("prerequisites", []):
        if "public_health" in group and "recordkeeping" in group:
            has_both = true
    _check(has_both, "the quarantine must require the public health and the recordkeeping")
    city.unlocked_technologies.append("quarantine")
    _check(city.decree_available("quarantine"),
            "the quarantine technology must unlock the decree")
    var cost_small: int = city.decree_cost("quarantine")
    city.total_population = 20
    var cost_big: int = city.decree_cost("quarantine")
    _check(cost_small > 0 and cost_big == 2 * cost_small,
            "the price must count per citizen: twice the citizens, twice the price")

    # --- 3. An emergency measure waits for the crisis ---
    city.total_population = 10
    _check(city.decree_issue_locked("quarantine"),
            "the quarantine must be locked outside a health crisis")
    _check(not city.issue_decree("quarantine"),
            "the decree must be refused outside a health crisis")
    _check(city.decree_timers.is_empty(),
            "a refused issue must start no timer")

    # --- 4. The epidemic before the decree, and the issue ---
    city.total_population = 20
    # Twenty citizens above the crowding reference of ten: the drain is 20 × 2^0.35.
    var crowded_drain := 20.0 * pow(2.0, 0.35)
    _check(is_equal_approx(city.get_health_expense(), crowded_drain),
            "twenty citizens must drain the health of 20 × the crowding factor")
    _check(city.health_tier() == 3,
            "the dynamics of −10 must open the epidemic tier")
    city.celebration_active = true
    city.celebration_timer = 30.0
    var before: int = city.treasury
    _check(city.issue_decree("quarantine"),
            "the decree must be issued when the treasury can pay for it")
    _check(not city.celebration_active,
            "the quarantine must cut a running celebration short: no feast during the plague")
    _check(city.treasury == before - cost_big,
            "the price must be written off from the treasury")
    _check(city.is_decree_active("quarantine"),
            "the issued decree must be in force")
    _check(is_equal_approx(float(city.decree_timers.get("quarantine", 0.0)),
            city.decree_duration("quarantine")),
            "the timer must start at the full duration")

    # --- 5. The quarantine halves the health drain and pulls the city out of the epidemic ---
    _check(is_equal_approx(city.get_health_expense(), crowded_drain * 0.5),
            "the quarantine must halve the health drain")
    _check(is_equal_approx(city.get_health_balance(), 10.0 - crowded_drain * 0.5),
            "the halved drain must lift the dynamics")
    _check(city.health_tier() == 1,
            "the halved drain must pull the city out of the epidemic tier")

    # --- 5a. "No feast during the plague": the city looks healthy again, but under the
    # quarantine the happiness does not accumulate and no celebration may start ---
    city.entertainment_balance = 10.0
    city.health_worker_income = 20.0
    var decree_left: float = float(city.decree_timers.get("quarantine", 0.0))
    city.decree_timers.clear()
    _check(city.health_tier() == 0 and is_equal_approx(city.get_happiness_rate_per_sec(), 5.0),
            "a healthy city without the quarantine must accumulate the happiness")
    city.decree_timers["quarantine"] = decree_left
    city.health_worker_income = 0.0
    _check(is_equal_approx(city.get_happiness_rate_per_sec(), 0.0),
            "the quarantine must stop the happiness accumulation whatever the tier says")
    city._start_celebration()
    _check(not city.celebration_active,
            "no celebration may start under the quarantine")

    # --- 6. A repeated issue is refused while the decree is in force ---
    _check(not city.issue_decree("quarantine"),
            "a decree in force cannot be issued again")

    # --- 7. The decree expires and the old dynamics return ---
    city.decree_timers["quarantine"] = 0.5
    city._tick_decrees()
    _check(not city.is_decree_active("quarantine"),
            "the expired decree must leave the force")
    _check(not city.decree_timers.has("quarantine"),
            "the expired timer must be removed")
    _check(is_equal_approx(city.get_health_expense(), crowded_drain),
            "the health drain must return to the full rate after the expiry")
    _check(city.health_tier() == 3,
            "the dynamics must fall back into the epidemic without the decree")

    # --- 8. An unaffordable decree is refused ---
    city.treasury = 0
    _check(not city.issue_decree("quarantine"),
            "a decree the treasury cannot pay for must be refused")
    _check(not city.is_decree_active("quarantine"),
            "a refused issue must start no timer")
    _check(city.treasury == 0,
            "a refused issue must write off nothing")

    # --- 9. The city tick winds the timer down ---
    # The health worker income forces the crisis at one citizen: the decree is an
    # emergency measure, and a healthy city cannot issue it.
    city.total_population = 1
    city.health_worker_income = -20.0
    city.treasury = 100000
    _check(not city.decree_issue_locked("quarantine"),
            "the epidemic must unlock the decree")
    _check(city.issue_decree("quarantine"),
            "the decree must be issued again after the expiry")
    var left: float = float(city.decree_timers.get("quarantine", 0.0))
    city.do_tick()
    _check(is_equal_approx(float(city.decree_timers.get("quarantine", 0.0)), left - 1.0),
            "the city tick must wind the decree timer down")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

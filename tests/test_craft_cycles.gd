# Headless cycle test for the recipes with plain, concrete inputs:
#   godot --headless --path . --script res://tests/test_craft_cycles.gd
#
# For every recipe whose inputs are a flat dictionary of existing products (no
# @-groups, no OR-alternatives), the test stocks the inputs and runs one craft
# cycle, then checks it completes and consumes its inputs. This covers the
# production turns the one-per-resource chain tests used to repeat, automatically
# for every current and future recipe.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")


func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var city = get_root().get_node("CityData")
    city.setup()

    var products := {}
    for pid in gd.products:
        products[pid] = true

    var tested := 0
    for r in gd.crafts:
        var resources = r.get("resources", {})
        if not resources is Dictionary:
            continue
        var inputs := {}
        var skip := false
        for pid in resources:
            # A live animal is slaughtered through the herd mechanic, not crafted
            # from warehouse stock, so its recipe cannot run a plain storage cycle.
            if pid.begins_with("@") or pid.begins_with("live_") or not products.has(pid):
                skip = true
                break
            inputs[pid] = int(resources[pid])
        if skip or inputs.is_empty():
            continue

        city.city_storage.clear()
        for pid in inputs:
            city.add_to_storage(pid, inputs[pid], "common")
        var container = load("res://scripts/craft_container.gd").new(r)
        var result: Dictionary = container.tick(float(r.get("time", 1)), true, "best")
        _check(bool(result.get("completed", false)),
            "recipe \"%s\" completes" % str(r.get("id", "")))
        for pid in inputs:
            _check(int(city.get_storage_amount(pid)) == 0,
                "recipe \"%s\" consumes %s" % [str(r.get("id", "")), pid])
        tested += 1

    _check(tested > 0, "at least one recipe has plain concrete inputs")

    WATCHDOG.report_skipped()
    print("CRAFT CYCLES TEST FAILED" if _failed else "CRAFT CYCLES TEST OK")
    quit(1 if _failed else 0)


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

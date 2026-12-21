# Headless test of the plain infrastructure buildings that improve the health of the city
# (the well, the sewers and the public baths) and of their "Public Health" technology:
#   godot --headless --path . --script res://tests/test_health_buildings.gd
#
# The buildings have no professions, no recipes and no production slots. The test checks
# their data and the technology gates, and then ticks the city to make sure that the fixed
# yield of a building without production slots still reaches the city: the health of the
# well and the sewers and the entertainment of the baths must be credited all the same.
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

    # --- 1. The data of the buildings ---
    var well: Dictionary = gdata.get_building_data("well")
    var sewers: Dictionary = gdata.get_building_data("sewers")
    var baths: Dictionary = gdata.get_building_data("public_baths")
    _check(not well.is_empty(), "the well must exist")
    _check(not sewers.is_empty(), "the sewers must exist")
    _check(not baths.is_empty(), "the public baths must exist")
    _check(float(well.get("additional_yield", {}).get("health", 0)) == 1.0,
            "the well must give 1 health")
    _check(float(sewers.get("additional_yield", {}).get("health", 0)) == 1.0,
            "the sewers must give 1 health")
    _check(float(baths.get("additional_yield", {}).get("health", 0)) == 1.0,
            "the public baths must give 1 health")
    _check(float(baths.get("additional_yield", {}).get("entertainment", 0)) == 1.0,
            "the public baths must give 1 entertainment")
    for b in [well, sewers, baths]:
        _check(str(b.get("profession", "")) == "" \
                and Array(b.get("default_recipes", [])).is_empty(),
                "an infrastructure building must have no profession and no recipes")
        _check(int(b.get("production_slots", -1)) == 0,
                "an infrastructure building must have no production slots")

    # --- 2. The technology gates ---
    _check(str(well.get("unlock_tech", "")) == "",
            "the well is ancient and needs no technology")
    _check(str(sewers.get("unlock_tech", "")) == "public_health",
            "the sewers must wait for the public health")
    _check(str(baths.get("unlock_tech", "")) == "public_health",
            "the public baths must wait for the public health")
    var tech: Dictionary = {}
    for t in gdata.technologies:
        if str(t.get("id", "")) == "public_health":
            tech = t
            break
    _check(not tech.is_empty(), "the public health technology must exist")
    _check(str(tech.get("era", "")) == "antiquity",
            "the public health must belong to the antiquity")
    var has_canals := false
    for group in tech.get("prerequisites", []):
        if "canals" in group:
            has_canals = true
    _check(has_canals, "the public health must require the canals")

    # --- 3. The fixed yield of a building without production slots ---
    # The bare city at population 1 has no mouths to feed and no sickness to die of;
    # the drain of the health is neutralized so that the income is the whole dynamics.
    gdata.game_balance["health_per_citizen"] = 0.0
    city.total_population = 1
    city.city_built_buildings.append({"id": "well", "slots": []})
    city.city_built_buildings.append({"id": "sewers", "slots": []})
    city.city_built_buildings.append({"id": "public_baths", "slots": []})
    city.do_tick()
    _check(city.health_building_income == 2.0,
            "the well and the sewers must give their health without production slots")
    _check(float(city.entertainment_buildings_income.get(
            gdata.building_source_id("public_baths"), 0)) == 1.0,
            "the public baths must give their entertainment without a recipe")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

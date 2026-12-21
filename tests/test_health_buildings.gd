# Headless test of the plain infrastructure buildings that improve the health of the city
# (the well, the sewers and the public baths) and of their "Public Health" technology:
#   godot --headless --path . --script res://tests/test_health_buildings.gd
#
# The well and the sewers have no professions and no production slots: their fixed yield
# must reach the city anyway. The baths are the other half of the choice: they need the
# attendant of their "Service" recipe and pay with both health and entertainment. The
# resort is staffed by the same attendant — the healer is the medicine of the city only.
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
    for b in [well, sewers]:
        _check(str(b.get("profession", "")) == "" \
                and Array(b.get("default_recipes", [])).is_empty(),
                "an infrastructure building must have no profession and no recipes")
        _check(int(b.get("production_slots", -1)) == 0,
                "an infrastructure building must have no production slots")
    # The baths pay with a worker: their yield lives in the recipe of the attendant.
    _check(baths.get("additional_yield", {}).is_empty(),
            "the baths must carry no free yield of their own")
    _check(str(baths.get("profession", "")) == "attendant",
            "the baths must be worked by the attendant")
    _check(int(baths.get("production_slots", -1)) == 1,
            "the baths must have one working place")

    # Water at the site: the sewers and the baths are made around it and stand
    # only where the city can feed them. The well digs its own water and keeps
    # no such requirement.
    _check(str(sewers.get("additional_req", "")) == "running_water",
            "the sewers must require city access to fresh water")
    _check(str(baths.get("additional_req", "")) == "running_water",
            "the baths must require city access to fresh water")
    _check(str(well.get("additional_req", "")) == "",
            "the well must keep no water requirement of its own")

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

    # --- 3. The recipe of the attendant and the roles of the professions ---
    var service: Dictionary = gdata.get_craft("service")
    _check(not service.is_empty(), "the service recipe must exist")
    _check(service.get("produced_in", []) == ["public_baths"],
            "the service must be worked in the public baths")
    var sr: Dictionary = service.get("display_result", {})
    _check(float(sr.get("health", 0)) == 1.0 and float(sr.get("entertainment", 0)) == 1.0,
            "the service must give 1 health and 1 entertainment")
    _check(not bool(service.get("entertainment", false)),
            "the service must not be a cultural recipe with an amateur base")
    _check(str(gdata.improvements.get("resort", {}).get("profession", "")) == "attendant",
            "the resort must be worked by the attendant")
    _check(str(gdata.improvements.get("resort", {}).get("profession", "")) != "healer",
            "the healer must not hand out towels at the resort")

    # --- 4. The fixed yield of a building without production slots ---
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
            gdata.building_source_id("public_baths"), 0)) == 0.0,
            "the baths must give nothing while the attendant does not work")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

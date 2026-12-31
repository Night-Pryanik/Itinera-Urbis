# Headless test of the fourth step of the medicine branch — the "Medicine"
# technology and its infirmary:
#   godot --headless --path . --script res://tests/test_medicine.gd
#
# Medicine stands on public health and natural philosophy: the disciplined study
# of sickness and nature feeds the house where the healers tend the sick.
extends SceneTree

# Without the watchdog a broken coroutine inside _run() looks like a silent hang.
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
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    # --- 1. The technology ---
    var tech: Dictionary = {}
    for t in gd.technologies:
        if str(t.get("id", "")) == "medicine":
            tech = t
            break
    _check(not tech.is_empty(), "the medicine must exist")
    _check(str(tech.get("era", "")) == "antiquity",
            "the medicine must belong to the antiquity era")
    _check(float(tech.get("science_cost", -1)) == 50.0,
            "the medicine must cost 50 science")
    var groups = tech.get("prerequisites", [])
    _check(groups.size() == 1,
            "the medicine must have one prerequisite group")
    if groups.size() == 1:
        var group = groups[0]
        _check(group.size() == 2 and "public_health" in group and "natural_philosophy" in group,
                "the medicine must require public health and natural philosophy together")

    # --- 2. The infirmary ---
    var infirmary: Dictionary = gd.get_building_data("infirmary")
    _check(not infirmary.is_empty(), "the infirmary must exist")
    _check(str(infirmary.get("profession", "")) == "healer",
            "the infirmary must be worked by the healers")
    _check(int(infirmary.get("production_slots", -1)) == 2,
            "the infirmary must have two working places")
    _check(str(infirmary.get("unlock_tech", "")) == "medicine",
            "the infirmary must wait for the medicine")
    _check("healing" in Array(infirmary.get("default_recipes", [])),
            "the infirmary must heal by default")
    _check(float(Dictionary(infirmary.get("additional_yield", {})).get("health", 0)) == 3.0,
            "the infirmary must provide 3 health per second of its own")
    var house: Dictionary = gd.get_building_data("healer_house")
    _check(str(house.get("upgrades_into", "")) == "infirmary",
            "the herbalist's house must upgrade into the infirmary")

    # --- 3. The recipe of the sick wards ---
    var recipe: Dictionary = gd.find_craft("healing")
    _check(not recipe.is_empty(), "the healing recipe must exist")
    _check("infirmary" in Array(recipe.get("produced_in", [])),
            "the healing must be worked in the infirmary")
    _check(float(recipe.get("display_result", {}).get("health", 0)) == 3.0,
            "a healing cycle must show 3 health")
    _check(float(recipe.get("time", 0)) == 5.0,
            "a healing cycle must take the standard craft time")

    # --- 4. The icons ---
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("medicine.png") != null,
            "the medicine icon must load")
    _check(icons.get_texture("infirmary.png") != null,
            "the infirmary icon must load")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

# Headless test of the first step of the medicine branch — the "Pharmacopoeia"
# technology and its physic garden:
#   godot --headless --path . --script res://tests/test_pharmacopoeia.gd
#
# The pharmacopoeia stands on herbalism and writing: the written list of remedies
# opens the physic garden, where the gardener grows the healing herbs that the
# healers of the herbalists' houses brew into remedies.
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
        if str(t.get("id", "")) == "pharmacopoeia":
            tech = t
            break
    _check(not tech.is_empty(), "the pharmacopoeia must exist")
    _check(str(tech.get("era", "")) == "ancient",
            "the pharmacopoeia must belong to the ancient era")
    _check(float(tech.get("science_cost", -1)) == 30.0,
            "the pharmacopoeia must cost 30 science")
    var groups = tech.get("prerequisites", [])
    _check(groups.size() == 1,
            "the pharmacopoeia must have one prerequisite group")
    if groups.size() == 1:
        var group = groups[0]
        _check(group.size() == 2 and "herbalism" in group and "writing" in group,
                "the pharmacopoeia must require herbalism and writing together")

    # --- 2. The physic garden ---
    var garden: Dictionary = gd.get_building_data("physic_garden")
    _check(not garden.is_empty(), "the physic garden must exist")
    _check(str(garden.get("profession", "")) == "gardener",
            "the physic garden must be worked by the gardener")
    _check(int(garden.get("production_slots", -1)) == 1,
            "the physic garden must have one working place")
    _check(str(garden.get("unlock_tech", "")) == "pharmacopoeia",
            "the physic garden must wait for the pharmacopoeia")
    _check("herb_growing" in Array(garden.get("default_recipes", [])),
            "the physic garden must grow herbs by default")

    # --- 3. The recipe of the garden beds ---
    var recipe: Dictionary = gd.find_craft("herb_growing")
    _check(not recipe.is_empty(), "the herb growing recipe must exist")
    _check(recipe.get("produced_in", []) == ["physic_garden"],
            "the herbs must be grown in the physic garden")
    _check(Dictionary(recipe.get("resources", {})).is_empty(),
            "the garden beds must need no inputs")
    _check(float(recipe.get("result", {}).get("healing_herbs", 0)) == 10.0,
            "a work cycle must gather 10 healing herbs")
    _check(float(recipe.get("time", 0)) == 5.0,
            "a work cycle must take the standard craft time")
    _check(str(recipe.get("unlock_tech", "")) == "pharmacopoeia",
            "the recipe must wait for the pharmacopoeia")

    # --- 4. The profession and the product ---
    _check(gd.professions.has("gardener"), "the gardener profession must exist")
    _check(not gd.products.get("healing_herbs", {}).is_empty(),
            "the healing herbs must remain a known product")

    # --- 5. The icons ---
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("pharmacopoeia.png") != null,
            "the pharmacopoeia icon must load")
    _check(icons.get_texture("physic_garden.png") != null,
            "the physic garden icon must load")
    _check(icons.get_texture("profession_gardener.png") != null,
            "the gardener icon must load")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

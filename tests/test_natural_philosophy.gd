# Headless test of the third step of the medicine branch — the "Natural Philosophy"
# technology, the deliberate stub of the branch:
#   godot --headless --path . --script res://tests/test_natural_philosophy.gd
#
# The natural philosophy stands on the pharmacopoeia alone: the study of nature grows
# from the written knowledge of its remedies. For now it unlocks nothing — it is a
# placeholder for the fundamental science of the physical, biological and chemical
# branches to come, and the test guards exactly that emptiness.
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
        if str(t.get("id", "")) == "natural_philosophy":
            tech = t
            break
    _check(not tech.is_empty(), "the natural philosophy must exist")
    _check(str(tech.get("era", "")) == "antiquity",
            "the natural philosophy must belong to the antiquity")
    _check(float(tech.get("science_cost", -1)) == 4.0,
            "the natural philosophy must cost 4 science")
    var groups = tech.get("prerequisites", [])
    _check(groups.size() == 1,
            "the natural philosophy must have one prerequisite group")
    if groups.size() == 1:
        var group = groups[0]
        _check(group.size() == 1 and str(group[0]) == "pharmacopoeia",
                "the natural philosophy must require the pharmacopoeia alone")

    # --- 2. The stub: no effect yet ---
    _check(Array(tech.get("unlock_effects", [])).is_empty(),
            "the stub must unlock nothing yet")

    # --- 3. The icon ---
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("natural_philosophy.png") != null,
            "the natural philosophy icon must load")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

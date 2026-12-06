# Headless test for the "Clear Flooded Forest" special action:
#   godot --headless --path . --script res://tests/test_clear_flooded_forest.gd
#
# The flooded forests of the floodplains give no timber and cannot be logged,
# but they can be cleared to open the ground for the raised fields. Checks:
#   - the action exists, is a cover action, targets the two flooded-forest
#     covers and turns them into "none";
#   - it is unlocked by the raised_fields technology;
#   - once the cover is cleared, raised fields may be built on the floodplain
#     (before the clear they may not);
#   - the lumberjack's camp still cannot be built there (no logging).
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var mh = load("res://scripts/map_helpers.gd")
    _test_data(gd)
    _test_buildability(gd, mh)
    WATCHDOG.report_skipped()
    print("CLEAR FLOODED FOREST TEST FAILED" if _failed else "CLEAR FLOODED FOREST TEST OK")
    quit(1 if _failed else 0)


func _test_data(gd) -> void:
    var sa: Dictionary = gd.special_actions.get("clear_flooded_forest", {})
    _check(not sa.is_empty(), "the clear_flooded_forest action is declared")
    _check(str(sa.get("action_type", "")) == "cover",
            "the action is a cover action")
    var source: Array = sa.get("source_cover", [])
    _check("flooded_forest" in source and "flooded_forest_sparse" in source,
            "the action targets both flooded-forest covers")
    _check(str(sa.get("result_cover", "")) == "none",
            "the action turns the cover into none")
    _check(str(sa.get("unlock_tech", "")) == "raised_fields",
            "the action is unlocked by the raised_fields technology")
    # Working in the water is harder than felling an ordinary forest: the
    # flooded-forest clear must cost more than clear_forest's 22.
    var plain_clear_cost: float = float(gd.special_actions.get("clear_forest", {}).get("work_cost", 0.0))
    var flooded_clear_cost: float = float(sa.get("work_cost", 0.0))
    _check(flooded_clear_cost > plain_clear_cost,
            "clearing a flooded forest must cost more than clearing an ordinary forest")


func _test_buildability(gd, mh) -> void:
    # A floodplain hex carrying a flooded forest: raised fields must be refused,
    # and so must the lumberjack's camp.
    var tile: Dictionary = {
        "terrain": "temperate_floodplain", "cover": "flooded_forest",
        "resource": null, "crop_bred": null, "improvement": null,
        "has_town": false, "in_town_influence": false,
    }
    var tile_data := [[tile]]
    _check(not mh.can_build_raised_fields(tile_data, 0, 0, 1, 1, tile),
            "raised fields are refused before the clear")
    _check(not mh.can_build_lumberjack_hut(tile),
            "the lumberjack's camp is refused on a flooded forest")

    # After the action's result (the cover is removed), raised fields are allowed.
    tile["cover"] = "none"
    _check(mh.can_build_raised_fields(tile_data, 0, 0, 1, 1, tile),
            "raised fields are allowed after the cover is cleared")


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

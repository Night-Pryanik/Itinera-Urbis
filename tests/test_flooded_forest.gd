# Headless test for the flooded forest covers of the river floodplains:
#   godot --headless --path . --script res://tests/test_flooded_forest.gd
#
# The flooded forests (flooded_forest / flooded_forest_sparse) are the
# vegetation of the floodplains. They must:
#   - exist as covers and carry a description (shown in the tooltip);
#   - give NO wood yield, so the lumberjack's camp is never offered on them;
#   - keep the lumberjack's camp unbuildable on a floodplain hex;
#   - appear in the cover_chance of the floodplain terrains only (not on plains).
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var mh = load("res://scripts/map_helpers.gd")
    _test_data(gd, mh)
    WATCHDOG.report_skipped()
    print("FLOODED FOREST TEST FAILED" if _failed else "FLOODED FOREST TEST OK")
    quit(1 if _failed else 0)


func _test_data(gd, mh) -> void:
    for cover_id in ["flooded_forest", "flooded_forest_sparse"]:
        var cover: Dictionary = gd.covers.get(cover_id, {})
        _check(not cover.is_empty(), "cover %s is declared" % cover_id)
        _check(str(cover.get("description", "")) != "",
                "cover %s has a description" % cover_id)
        _check(float(cover.get("wood_yield", 0.0)) <= 0.0,
                "cover %s gives no wood yield" % cover_id)

    # The lumberjack's camp must be refused on a floodplain hex, even with a
    # flooded-forest cover (no yield, and the hex is a wetland).
    var floodplain_tile := {
        "terrain": "temperate_floodplain", "cover": "flooded_forest",
        "resource": null, "crop_bred": null, "improvement": null,
        "has_town": false, "in_town_influence": false,
    }
    _check(not mh.can_build_lumberjack_hut(floodplain_tile),
            "the lumberjack's camp is refused on a floodplain with a flooded forest")

    # The flooded forests appear only in the cover_chance of the floodplain
    # family, and in none of the plain terrains.
    for t in gd.terrains.values():
        if not (t is Dictionary):
            continue
        var family := str(t.get("family", ""))
        var chance: Dictionary = t.get("cover_chance", {})
        var has_flooded := chance.has("flooded_forest") or chance.has("flooded_forest_sparse")
        if family == "floodplain":
            # A floodplain of any belt may carry a flooded forest (the tundra
            # one has none — no trees grow there — so we allow either).
            continue
        _check(not has_flooded,
                "terrain %s (family %s) must not carry a flooded forest"
                        % [str(t.get("id", "")), family])


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

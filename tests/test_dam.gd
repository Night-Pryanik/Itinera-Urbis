# Headless test for the dams (the second-layer improvements) and the second
# layer of improvements in general:
#   godot --headless --path . --script res://tests/test_dam.gd
#
# Checks:
#   - the three dams exist, are marked layer: 2, unlocked by the right
#     technologies, and their upkeep falls from the earthen to the concrete dam;
#   - GameData.is_second_layer_improvement distinguishes the second layer;
#   - a dam may be built only on a floodplain;
#   - the second layer needs its own slot: a dam can stand beside an ordinary
#     improvement, but two dams cannot share one hex (and an ordinary
#     improvement cannot take the second slot);
#   - the demolition action for the second layer exists and targets layer 2.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var mh = load("res://scripts/map_helpers.gd")
    _test_data(gd)
    _test_placement(gd, mh)
    _test_demolish_action(gd)
    _test_upgrade_data(gd)
    WATCHDOG.report_skipped()
    print("DAM TEST FAILED" if _failed else "DAM TEST OK")
    quit(1 if _failed else 0)


func _test_data(gd) -> void:
    var dams := {
        "earthen_dam": {"tech": "irrigation"},
        "stone_dam": {"tech": "masonry"},
        "concrete_dam": {"tech": "concrete"},
    }
    var prev_maintenance := INF
    for dam_id in dams:
        var imp: Dictionary = gd.improvements.get(dam_id, {})
        _check(not imp.is_empty(), "improvement %s is declared" % dam_id)
        _check(int(imp.get("layer", 1)) == 2, "%s is a second-layer improvement" % dam_id)
        _check(str(imp.get("unlock_tech", "")) == dams[dam_id]["tech"],
                "%s is unlocked by %s" % [dam_id, dams[dam_id]["tech"]])
        _check(bool(imp.get("no_worker", false)), "%s is infrastructure (no worker)" % dam_id)
        var maint: float = float(imp.get("maintenance_cost", 0.0))
        _check(maint > 0.0, "%s has an upkeep" % dam_id)
        _check(maint < prev_maintenance,
                "the upkeep falls from the earthen to the concrete dam (%s: %s)" % [dam_id, maint])
        prev_maintenance = maint
    _check(gd.is_second_layer_improvement("earthen_dam"), "the earthen dam is second layer")
    _check(gd.is_second_layer_improvement("stone_dam"), "the stone dam is second layer")
    _check(gd.is_second_layer_improvement("concrete_dam"), "the concrete dam is second layer")
    _check(not gd.is_second_layer_improvement("farm"), "a farm is not second layer")


func _test_placement(gd, mh) -> void:
    var tile_data := [[{
        "terrain": "temperate_floodplain", "cover": "none",
        "resource": null, "crop_bred": null,
        "improvement": null, "second_improvement": null,
        "has_town": false, "in_town_influence": false, "decorative": false,
    }]]
    var tile: Dictionary = tile_data[0][0]

    # A dam on a floodplain.
    _check(mh.can_build_dam(tile_data, 0, 0, 1, 1, tile),
            "a dam fits a floodplain")
    # A dam is placable on a floodplain.
    _check(mh.is_improvement_placable("earthen_dam", tile, 0, 0, tile_data, 1, 1),
            "the earthen dam is placable on a floodplain")

    # Not on a plain.
    tile["terrain"] = "temperate_plain"
    _check(not mh.can_build_dam(tile_data, 0, 0, 1, 1, tile),
            "a dam does not fit a plain")
    tile["terrain"] = "temperate_floodplain"

    # An ordinary improvement takes the first slot when it is free.
    _check(mh.is_improvement_placable("farm", tile, 0, 0, tile_data, 1, 1),
            "the ordinary improvement is placable on a free first slot")
    # The second layer has its own slot: an ordinary improvement may occupy the
    # first slot and a dam the second.
    tile["improvement"] = "farm"
    _check(mh.is_improvement_placable("earthen_dam", tile, 0, 0, tile_data, 1, 1),
            "a dam can stand beside an ordinary improvement")
    # Once the first slot is taken, a second ordinary improvement is refused.
    _check(not mh.is_improvement_placable("farm", tile, 0, 0, tile_data, 1, 1),
            "a second ordinary improvement is refused on a taken first slot")
    # Two dams cannot share a hex.
    tile["second_improvement"] = "earthen_dam"
    _check(not mh.is_improvement_placable("stone_dam", tile, 0, 0, tile_data, 1, 1),
            "a second dam is refused on a taken second slot")


func _test_demolish_action(gd) -> void:
    var sa: Dictionary = gd.special_actions.get("demolish_second_improvement", {})
    _check(not sa.is_empty(), "the demolish_second_improvement action is declared")
    _check(str(sa.get("action_type", "")) == "demolish",
            "the action is a demolish action")
    _check(int(sa.get("layer", 1)) == 2,
            "the action targets layer 2")
    # The aqueduct is also marked as a second-layer construction.
    var aq: Dictionary = gd.special_actions.get("build_aqueduct", {})
    _check(int(aq.get("layer", 1)) == 2,
            "the aqueduct is marked as layer 2")


func _test_upgrade_data(gd) -> void:
    # The dams form the chain earthen → stone → concrete.
    _check(gd.get_improvement_upgrade_targets("earthen_dam") == ["stone_dam"],
            "the earthen dam upgrades into the stone dam")
    _check(gd.get_improvement_upgrade_targets("stone_dam") == ["concrete_dam"],
            "the stone dam upgrades into the concrete dam")
    _check(gd.get_improvement_upgrade_targets("concrete_dam").is_empty(),
            "the concrete dam has no further upgrade")
    _check(gd.get_improvement_upgrade_targets("farm").is_empty(),
            "a farm has no upgrade")


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

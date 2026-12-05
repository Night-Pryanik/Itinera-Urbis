# Headless regression test for the Chinampa improvement and the Chinampas technology:
#   godot --headless --path . --script res://tests/test_chinampa_chain.gd
#
# Covers the rules of the feature:
#   - the technology exists, belongs to the ancient era, requires Farming;
#   - the improvement exists, is unlocked by the technology, uses the farmer;
#   - farm food crops (wheat, rice) are bred on chinampas; trees, vines and
#     highland plantations are not;
#   - a chinampa only fits an empty dry hex next to a fresh-water lake (not the
#     sea, not a hex with a resource).
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var mh = load("res://scripts/map_helpers.gd")
    var city = get_root().get_node("CityData")
    _test_data(gd)
    _test_placement(gd, mh)
    _test_modifier(city)
    WATCHDOG.report_skipped()
    print("CHINAMPA CHAIN TEST FAILED" if _failed else "CHINAMPA CHAIN TEST OK")
    quit(1 if _failed else 0)


func _test_data(gd) -> void:
    var found_tech := false
    for t in gd.technologies:
        if t.get("id", "") == "chinampas":
            found_tech = true
            _check(t.get("era", "") == "ancient", "Chinampas is an ancient-era technology")
            _check(t.get("prerequisites", []) == [["farming"]], "Chinampas requires Farming")
    _check(found_tech, "the Chinampas technology is declared")

    _check(gd.improvements.has("chinampa"), "the Chinampa improvement is declared")
    _check(gd.improvements["chinampa"].get("unlock_tech", "") == "chinampas",
            "the Chinampa is unlocked by the technology")
    _check(gd.improvements["chinampa"].get("profession", "") == "farmer",
            "the Chinampa uses the farmer profession")
    _check(float(gd.improvements["chinampa"].get("maintenance_cost", 0.0))
            > float(gd.improvements["farm"].get("maintenance_cost", 0.0)),
            "a chinampa costs more to maintain than a farm")

    _check("chinampa" in gd.raw_resources.get("wheat_field", {}).get("improved_by", []),
            "wheat can be bred on a chinampa")
    _check("chinampa" in gd.raw_resources.get("rice_field", {}).get("improved_by", []),
            "rice can be bred on a chinampa")
    _check(not ("chinampa" in gd.raw_resources.get("grapes_plant", {}).get("improved_by", [])),
            "grapes are not grown on chinampas")
    _check(not ("chinampa" in gd.raw_resources.get("olives_plant", {}).get("improved_by", [])),
            "olive trees are not grown on chinampas")
    _check(not ("chinampa" in gd.raw_resources.get("tea_field", {}).get("improved_by", [])),
            "highland tea is not grown on chinampas")


func _test_placement(gd, mh) -> void:
    # A tiny map: the centre is a plain, west is a freshwater lake, north is the sea.
    var tile_data := [
        [
            {"terrain": "sea", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
        ],
        [
            {"terrain": "lake", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
        ],
        [
            {"terrain": "boreal_plain", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
        ],
    ]
    var plain: Dictionary = tile_data[1][1]
    _check(mh.can_build_chinampa(tile_data, 1, 1, 3, 3, plain),
            "a chinampa fits an empty plain next to a lake")
    _check(not mh.can_build_chinampa(tile_data, 0, 0, 3, 3, tile_data[0][0]),
            "the sea shore is not a place for a chinampa")

    var with_resource: Dictionary = plain.duplicate()
    with_resource["resource"] = "wheat_field"
    _check(not mh.can_build_chinampa(tile_data, 1, 1, 3, 3, with_resource),
            "a chinampa needs an empty hex")

    var imps: Array = mh.get_breeding_improvements_for_tile(
            "wheat_field", plain, 1, 1, tile_data, 3, 3)
    _check("farm" in imps and "chinampa" in imps,
            "wheat can be farmed or raised on a chinampa on a lake shore")


func _test_modifier(city) -> void:
    var chinampa: float = city.get_improvement_production_multiplier("chinampa", false, "", "corn_field")
    _check(absf(chinampa - 1.2) < 0.001,
            "a chinampa raises the yield of its crops by 20%")
    var farm: float = city.get_improvement_production_multiplier("farm", false, "", "corn_field")
    _check(absf(farm - 1.0) < 0.001,
            "a plain farm keeps the base yield")


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

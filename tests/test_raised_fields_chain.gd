# Headless regression test for the Raised Fields improvement and the technology:
#   godot --headless --path . --script res://tests/test_raised_fields_chain.gd
#
# Covers the rules of the feature:
#   - the technology exists, belongs to the ancient era, requires Farming;
#   - the improvement exists, is unlocked by the technology, uses the farmer;
#   - farm food crops (wheat, rice) are bred on raised fields; trees, vines and
#     highland plantations are not;
#   - raised fields only fit an empty floodplain hex (not dry land, not a hex
#     with a resource, not a plain).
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
    print("RAISED FIELDS CHAIN TEST FAILED" if _failed else "RAISED FIELDS CHAIN TEST OK")
    quit(1 if _failed else 0)


func _test_data(gd) -> void:
    var found_tech := false
    for t in gd.technologies:
        if t.get("id", "") == "raised_fields":
            found_tech = true
            _check(t.get("era", "") == "ancient", "Raised Fields is an ancient-era technology")
            _check(t.get("prerequisites", []) == [["farming"]], "Raised Fields requires Farming")
    _check(found_tech, "the Raised Fields technology is declared")

    _check(gd.improvements.has("raised_fields"), "the Raised Fields improvement is declared")
    _check(gd.improvements["raised_fields"].get("unlock_tech", "") == "raised_fields",
            "the Raised Fields is unlocked by the technology")
    _check(gd.improvements["raised_fields"].get("profession", "") == "farmer",
            "the Raised Fields uses the farmer profession")
    _check(float(gd.improvements["raised_fields"].get("maintenance_cost", 0.0))
            > float(gd.improvements["farm"].get("maintenance_cost", 0.0)),
            "raised fields cost more to maintain than a farm")

    _check("raised_fields" in gd.raw_resources.get("wheat_field", {}).get("improved_by", []),
            "wheat can be bred on raised fields")
    _check("raised_fields" in gd.raw_resources.get("rice_field", {}).get("improved_by", []),
            "rice can be bred on raised fields")
    _check(not ("raised_fields" in gd.raw_resources.get("grapes_plant", {}).get("improved_by", [])),
            "grapes are not grown on raised fields")
    _check(not ("raised_fields" in gd.raw_resources.get("olives_plant", {}).get("improved_by", [])),
            "olive trees are not grown on raised fields")
    _check(not ("raised_fields" in gd.raw_resources.get("tea_field", {}).get("improved_by", [])),
            "highland tea is not grown on raised fields")


func _test_placement(gd, mh) -> void:
    # A tiny map: a floodplain of the temperate belt, a plain, a lake and a
    # swamp. Only the empty floodplain may hold raised fields.
    var tile_data := [
        [
            {"terrain": "temperate_floodplain", "cover": "none"},
            {"terrain": "temperate_plain", "cover": "none"},
            {"terrain": "lake", "cover": "none"},
            {"terrain": "temperate_swamp", "cover": "none"},
        ],
        [
            {"terrain": "temperate_floodplain", "cover": "none"},
            {"terrain": "temperate_plain", "cover": "none"},
            {"terrain": "sea", "cover": "none"},
            {"terrain": "sea", "cover": "none"},
        ],
        [
            {"terrain": "temperate_floodplain", "cover": "none"},
            {"terrain": "boreal_plain", "cover": "none"},
            {"terrain": "sea", "cover": "none"},
            {"terrain": "sea", "cover": "none"},
        ],
    ]
    var floodplain: Dictionary = tile_data[0][0]
    _check(mh.can_build_raised_fields(tile_data, 0, 0, 3, 4, floodplain),
            "raised fields fit an empty floodplain hex")

    var plain: Dictionary = tile_data[0][1]
    _check(not mh.can_build_raised_fields(tile_data, 0, 1, 3, 4, plain),
            "a plain is not a place for raised fields")

    var lake: Dictionary = tile_data[0][2]
    _check(not mh.can_build_raised_fields(tile_data, 0, 2, 3, 4, lake),
            "a lake is not a place for raised fields")

    var swamp: Dictionary = tile_data[0][3]
    _check(not mh.can_build_raised_fields(tile_data, 0, 3, 3, 4, swamp),
            "a swamp is not a place for raised fields")

    var with_resource: Dictionary = floodplain.duplicate()
    with_resource["resource"] = "wheat_field"
    _check(not mh.can_build_raised_fields(tile_data, 0, 0, 3, 4, with_resource),
            "raised fields need an empty hex")

    # A flooded forest or sparse flooded forest blocks the ground: the trees
    # stand in the water and cannot be cleared for a field.
    var with_forest: Dictionary = floodplain.duplicate()
    with_forest["cover"] = "flooded_forest"
    _check(not mh.can_build_raised_fields(tile_data, 0, 0, 3, 4, with_forest),
            "raised fields must not be built on a flooded forest")
    var with_sparse_forest: Dictionary = floodplain.duplicate()
    with_sparse_forest["cover"] = "flooded_forest_sparse"
    _check(not mh.can_build_raised_fields(tile_data, 0, 0, 3, 4, with_sparse_forest),
            "raised fields must not be built on a sparse flooded forest")
    # Reeds are low vegetation, not trees: they do not block a field.
    var with_reeds: Dictionary = floodplain.duplicate()
    with_reeds["cover"] = "reeds"
    _check(mh.can_build_raised_fields(tile_data, 0, 0, 3, 4, with_reeds),
            "raised fields fit a floodplain with reeds")

    var imps: Array = mh.get_breeding_improvements_for_tile(
            "wheat_field", floodplain, 0, 0, tile_data, 3, 4)
    _check("raised_fields" in imps and not ("farm" in imps),
            "on a floodplain wheat is raised on raised fields, not a farm")


func _test_modifier(city) -> void:
    var raised: float = city.get_improvement_production_multiplier("raised_fields", false, "", "corn_field")
    _check(absf(raised - 1.15) < 0.001,
            "raised fields raise the yield of their crops by 15%")
    var farm: float = city.get_improvement_production_multiplier("farm", false, "", "corn_field")
    _check(absf(farm - 1.0) < 0.001,
            "a plain farm keeps the base yield")


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

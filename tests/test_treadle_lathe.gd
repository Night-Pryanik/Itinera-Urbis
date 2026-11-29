# Headless regression test for the carpenter's house and the treadle lathe technology.
# The house is the wood_processing building; the lathe unlocks a two-slot workshop
# that the house upgrades into. Every carpentry recipe is available in both.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const RECIPES := [ "planks", "wax_tablets", "writing_set" ]

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    _test_technology(gd)
    _test_buildings(gd)
    _test_recipes(city)
    _test_upgrade(city)

    WATCHDOG.report_skipped()
    print("TREADLE LATHE TEST FAILED" if _failed else "TREADLE LATHE TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, "treadle_lathe")
    _check(not tech.is_empty(), "treadle lathe is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "medieval", "treadle lathe belongs to the medieval era")
    _check(str(tech.get("icon", "")) != "", "treadle lathe names an icon")
    # Prerequisites are OR groups of AND elements; both trades must be in one group.
    var both_required := false
    for group in tech.get("prerequisites", []):
        if group is Array and group.has("wood_processing") and group.has("mechanics"):
            both_required = true
    _check(both_required, "treadle lathe requires wood processing and mechanics together")

func _test_buildings(gd: Node) -> void:
    var house := _record(gd.buildings, "carpenter_house")
    _check(not house.is_empty(), "the carpenter's house exists")
    if not house.is_empty():
        _check(str(house.get("name", "")) == tr("Carpenter's House", "buildings.name"),
            "the base building is named the carpenter's house")
        _check(int(house.get("production_slots", 0)) == 1, "the carpenter's house has one slot")
        _check(str(house.get("unlock_tech", "")) == "wood_processing", "wood processing unlocks the house")
        _check(str(house.get("upgrades_into", "")) == "carpenter_workshop", "the house upgrades into the workshop")

    var workshop := _record(gd.buildings, "carpenter_workshop")
    _check(not workshop.is_empty(), "the carpenter's workshop exists")
    if not workshop.is_empty():
        _check(str(workshop.get("name", "")) == tr("Carpenter's Workshop", "buildings.name"),
            "the upgrade is named the carpenter's workshop")
        _check(int(workshop.get("production_slots", 0)) == 2, "the carpenter's workshop has two slots")
        _check(str(workshop.get("unlock_tech", "")) == "treadle_lathe", "treadle lathe unlocks the workshop")

func _test_recipes(city: Node) -> void:
    for recipe_id in RECIPES:
        _check(city.can_craft_in(recipe_id, "carpenter_house"), recipe_id + " is made in the house")
        _check(city.can_craft_in(recipe_id, "carpenter_workshop"), recipe_id + " is made in the workshop")

func _test_upgrade(city: Node) -> void:
    _check(city.get_building_upgrade_target("carpenter_house") == "carpenter_workshop",
        "the house can be upgraded into the workshop")
    _check(city.get_production_slot_count("carpenter_workshop") == 2,
        "the upgrade keeps its two production slots")

func _record(records: Array, id: String) -> Dictionary:
    for record in records:
        if str(record.get("id", "")) == id:
            return record
    return {}

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

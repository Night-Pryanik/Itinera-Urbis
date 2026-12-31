# Headless regression test for the hospitals technology and the hospital building.
#
# Hospitals is the medieval institution of care, grown from medicine alone: it
# opens the hospital and the upgrade of the infirmary into it — the same step the
# university takes above the scriptorium. The hospital is the third tier of the
# healing house: three healers under one roof, five health of its own, worked by
# the same healer as the herbalist's house and the infirmary. This test pins the
# technology, the building, the upgrade bound and the healing recipe.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()

    _test_technology(gd)
    _test_building(gd)
    _test_upgrade_bound(gd)
    _test_healing(gd)

    WATCHDOG.report_skipped()
    print("HOSPITAL TEST FAILED" if _failed else "HOSPITAL TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, "hospitals")
    _check(not tech.is_empty(), "hospitals is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "medieval", "hospitals belongs to the medieval era")
    _check(float(tech.get("science_cost", 0)) == 55.0, "hospitals keeps its science cost")
    var prereqs: Array = tech.get("prerequisites", [])
    _check(prereqs == [["medicine"]], "hospitals grows from medicine alone")
    _check(str(tech.get("icon", "")) == "hospitals.png", "hospitals names its icon")
    _check(root.get_node("IconRegistry").get_texture("hospitals.png") != null,
        "the hospitals icon loads")
    _check("hospital" in str(tech.get("description", "")),
        "the description announces the hospital")

func _test_building(gd: Node) -> void:
    var building := _record(gd.buildings, "hospital")
    _check(not building.is_empty(), "the hospital is a building")
    if building.is_empty():
        return
    _check(str(building.get("name", "")) == "Hospital", "the hospital keeps its name")
    _check(str(building.get("profession", "")) == "healer",
        "the hospital is worked by the healer")
    _check(float(building.get("production_slots", 0)) == 3.0,
        "the hospital keeps its three production slots")
    _check(str(building.get("unlock_tech", "")) == "hospitals",
        "the hospital opens with the hospitals technology")
    var defaults: Array = building.get("default_recipes", [])
    _check(defaults == ["healing"], "the hospital starts with the healing recipe")
    var extra: Dictionary = building.get("additional_yield", {})
    _check(float(extra.get("health", 0)) == 5.0, "the hospital gives five health of its own")
    _check(float(building.get("work_cost", 0)) == 80.0, "the hospital keeps its work cost")
    _check(float(building.get("maintenance_cost", 0)) == 1.0,
        "the hospital keeps its maintenance")
    var cost: Array = building.get("additional_cost", [])
    var planks := 0.0
    var materials := 0.0
    for entry in cost:
        if entry is Dictionary:
            planks += float(entry.get("planks", 0))
            materials += float(entry.get("@processed_construction_materials", 0))
    _check(planks == 200.0 and materials == 150.0,
        "the hospital is built of two hundred planks and a hundred fifty processed materials")
    _check(str(building.get("icon", "")) == "hospital.png", "the hospital names its icon")
    _check(root.get_node("IconRegistry").get_texture("hospital.png") != null,
        "the hospital icon loads")

func _test_upgrade_bound(gd: Node) -> void:
    # The infirmary grows into the hospital, as the scriptorium grows into the
    # university; the hospital itself is the last step and upgrades no further.
    var infirmary := _record(gd.buildings, "infirmary")
    _check(str(infirmary.get("upgrades_into", "")) == "hospital",
        "the infirmary upgrades into the hospital")
    var hospital := _record(gd.buildings, "hospital")
    _check(str(hospital.get("upgrades_into", "")) == "",
        "the hospital is the last step of the healing house")

func _test_healing(gd: Node) -> void:
    # The healing of the healer is worked in all three houses of the chain.
    var recipe: Dictionary = gd.find_craft("healing")
    _check(not recipe.is_empty(), "the healing recipe exists")
    if recipe.is_empty():
        return
    var places: Array = recipe.get("produced_in", [])
    _check(places.has("healer_house") and places.has("infirmary") and places.has("hospital"),
        "the healing is worked in the herbalist's house, the infirmary and the hospital")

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

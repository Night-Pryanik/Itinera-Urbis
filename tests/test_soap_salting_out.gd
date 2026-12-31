# Headless regression test for the salting-out soap chain.
#
# Salting out is the medieval soapmaker's step: a technology that needs
# soap making and alchemy, a soap workshop that upgrades the soapmaker's
# house (2 slots), so every recipe of the house stays craftable in its
# upgrade.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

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
    _test_building(gd, city)
    _test_house_recipes_remain(gd)

    WATCHDOG.report_skipped()
    print("SOAP SALTING OUT TEST FAILED" if _failed else "SOAP SALTING OUT TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, "soap_salting_out")
    _check(not tech.is_empty(), "the salting-out of soap is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "medieval", "the salting-out of soap belongs to the medieval era")
    _check(float(tech.get("science_cost", 0)) == 50.0, "the salting-out of soap keeps its science cost")
    _check(_option_has(tech, ["soap_making", "alchemy"]),
        "the salting-out of soap needs soap making and alchemy")
    _check(str(tech.get("icon", "")) != "", "the salting-out of soap names an icon")

func _test_building(gd: Node, city: Node) -> void:
    var workshop := _record(gd.buildings, "soap_workshop")
    _check(not workshop.is_empty(), "the soap workshop is a building")
    if workshop.is_empty():
        return
    _check(float(workshop.get("production_slots", 0)) == 2.0,
        "the soap workshop has two production slots")
    _check(str(workshop.get("unlock_tech", "")) == "soap_salting_out",
        "the soap workshop is unlocked by the salting-out of soap")
    _check(str(workshop.get("profession", "")) == "soap_maker",
        "the soap workshop is worked by the soapmaker")
    _check(str(workshop.get("icon", "")) != "", "the soap workshop names an icon")

    var house := _record(gd.buildings, "soap_maker_house")
    _check(not house.is_empty(), "the soapmaker's house is a building")
    if not house.is_empty():
        _check(str(house.get("upgrades_into", "")) == "soap_workshop",
            "the soapmaker's house upgrades into the soap workshop")

    _check(str(city.get_building_upgrade_target("soap_maker_house")) == "soap_workshop",
        "the upgrade target of the soapmaker's house is the soap workshop")

func _test_house_recipes_remain(gd: Node) -> void:
    # Every recipe the house produces must also run in its upgrade, the workshop:
    # an upgrade must not silently strand the recipes the house worked.
    var checked := 0
    for craft in gd.crafts:
        var produced_in: Array = craft.get("produced_in", [])
        if not produced_in.has("soap_maker_house"):
            continue
        checked += 1
        _check(produced_in.has("soap_workshop"),
            "the recipe \"%s\" of the soapmaker's house stays craftable in its workshop" %
                str(craft.get("id", "")))
    _check(checked > 0, "the soapmaker's house has recipes to carry over")

func _option_has(tech: Dictionary, ids: Array) -> bool:
    for option in tech.get("prerequisites", []):
        if not option is Array:
            continue
        var matches := true
        for id in ids:
            if not option.has(id):
                matches = false
        if matches:
            return true
    return false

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

# Headless regression test for the pharmacy technology, the apothecary building and
# the apothecary profession.
#
# Pharmacy is the medieval craft grown from pharmacopoeia and distillation: it
# opens the apothecary's shop and moves the brewing of the elixir there from the
# alchemist's house — the medieval edicts set the apothecary apart from both the
# healer and the alchemist. The apothecary is a production building and gives no
# health of its own. This test pins the technology, the building, the profession
# and the bound between the shop and its remedy.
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
    _test_profession(gd)
    _test_remedy(gd)

    WATCHDOG.report_skipped()
    print("APOTHECARY TEST FAILED" if _failed else "APOTHECARY TEST OK")
    quit(1 if _failed else 0)

func _test_technology(gd: Node) -> void:
    var tech := _record(gd.technologies, "pharmacy")
    _check(not tech.is_empty(), "pharmacy is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "medieval", "pharmacy belongs to the medieval era")
    _check(float(tech.get("science_cost", 0)) == 50.0, "pharmacy keeps its science cost")
    _check(_option_has(tech, ["pharmacopoeia", "distillation"]),
        "pharmacy grows from the pharmacopoeia and the distillation together")
    _check(str(tech.get("icon", "")) == "pharmacy.png", "pharmacy names its icon")
    _check(root.get_node("IconRegistry").get_texture("pharmacy.png") != null,
        "the pharmacy icon loads")
    _check("apothecary" in str(tech.get("description", "")),
        "the description announces the apothecary")

func _test_building(gd: Node) -> void:
    var building := _record(gd.buildings, "apothecary")
    _check(not building.is_empty(), "the apothecary is a building")
    if building.is_empty():
        return
    _check(str(building.get("name", "")) == "Apothecary", "the apothecary keeps its name")
    _check(str(building.get("profession", "")) == "apothecary",
        "the shop is worked by the apothecary")
    _check(float(building.get("production_slots", 0)) == 1.0,
        "the apothecary keeps its single production slot")
    _check(str(building.get("unlock_tech", "")) == "pharmacy",
        "the shop opens with the pharmacy")
    var defaults: Array = building.get("default_recipes", [])
    _check(defaults == ["elixir"], "the shop starts with the elixir recipe")
    _check(str(building.get("icon", "")) == "apothecary.png", "the apothecary names its icon")
    _check(root.get_node("IconRegistry").get_texture("apothecary.png") != null,
        "the apothecary icon loads")

func _test_profession(gd: Node) -> void:
    _check(gd.professions.has("apothecary"), "the apothecary is a profession")
    var profession: Dictionary = gd.professions.get("apothecary", {})
    if profession.is_empty():
        return
    _check(str(profession.get("name", "")) == "Apothecary", "the profession keeps its name")
    _check(str(profession.get("icon", "")) == "profession_apothecary.png",
        "the profession names its icon")
    _check(root.get_node("IconRegistry").get_texture("profession_apothecary.png") != null,
        "the profession icon loads")

func _test_remedy(gd: Node) -> void:
    # The remedy is bound to the shop: the recipe is produced there and nowhere else,
    # and waits for the same technology that opens the shop.
    var recipe: Dictionary = gd.find_craft("elixir")
    _check(not recipe.is_empty(), "the elixir recipe exists")
    if recipe.is_empty():
        return
    var places: Array = recipe.get("produced_in", [])
    _check(places == ["apothecary"], "the elixir is compounded in the apothecary alone")
    _check(str(recipe.get("unlock_tech", "")) == "pharmacy",
        "the elixir waits for the pharmacy like the shop itself")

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

# Headless regression test for the microscope and the microscopy technology.
#
# The microscope is the crown of the optical workshop and the fourth rung of the
# scholar's optical ladder: the microscopy technology (biology and optics together)
# unlocks the craft, and a supplied microscope carries the scholar's work further
# than the magnifier, the spectacles or the prism.
# The test follows the whole chain: technology, gate, product, recipe, cycle,
# group and the scholar's tiered bonus.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const INPUTS := { "fine_clear_glass": 20, "brass_precision_instruments": 5 }

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()
    var city = root.get_node("CityData")
    city.setup()

    _test_microscopy(gd)
    _test_product(gd, city)
    _test_recipe(gd, city)
    _test_group(gd)
    _test_consumption(gd)

    var wm = load("res://scripts/worker_manager.gd").new()
    root.add_child(wm)
    _test_stacking(gd, city, wm)

    WATCHDOG.report_skipped()
    print("MICROSCOPE TEST FAILED" if _failed else "MICROSCOPE TEST OK")
    quit(1 if _failed else 0)

func _test_microscopy(gd: Node) -> void:
    var tech := _record(gd.technologies, "microscopy")
    _check(not tech.is_empty(), "microscopy is a technology")
    if tech.is_empty():
        return
    _check(str(tech.get("era", "")) == "renaissance", "microscopy belongs to the renaissance era")
    _check(float(tech.get("science_cost", 0)) == 8.0, "microscopy keeps its science cost")
    _check(_option_has(tech, ["biology", "optics"]),
        "microscopy needs both biology and optics")
    _check(str(tech.get("icon", "")) == "microscopy.png", "microscopy names its icon")
    _check(root.get_node("IconRegistry").get_texture("microscopy.png") != null,
        "the microscopy icon loads")
    _check("[ref:products:microscope" in str(tech.get("description", "")),
        "microscopy announces the microscope it unlocks")
    var optics := _record(gd.technologies, "optics")
    _check("[ref:products:microscope" in str(optics.get("description", "")),
        "optics narrates the microscope as the crown of the series")

func _test_product(gd: Node, city: Node) -> void:
    var product: Dictionary = gd.products.get("microscope", {})
    _check(not product.is_empty(), "product exists: microscope")
    if product.is_empty():
        return
    _check(str(product.get("type", "")) == "product", "the microscope is a product")
    _check(str(product.get("category", "")) == "tools", "the microscope is a tool, like the lenses")
    _check(int(product.get("price", 0)) == 130, "the microscope keeps its price")
    _check(str(product.get("unlock_tech", "")) == "microscopy",
        "the microscope is opened by microscopy, not by biology alone")
    _check(str(product.get("icon", "")) == "microscope.png", "the microscope names its icon")
    _check(root.get_node("IconRegistry").get_texture("microscope.png") != null,
        "the microscope icon loads")

    var saved_techs: Array = city.unlocked_technologies.duplicate()
    var saved_ignore: bool = city.ignore_tech_requirements
    city.ignore_tech_requirements = false
    city.unlocked_technologies = []
    _check(not city.is_product_available("microscope"), "the microscope is locked before microscopy")
    city.unlocked_technologies.append("biology")
    _check(not city.is_product_available("microscope"), "biology alone does not unlock the microscope")
    city.unlocked_technologies.append("microscopy")
    _check(city.is_product_available("microscope"), "microscopy unlocks the microscope")
    city.unlocked_technologies = saved_techs
    city.ignore_tech_requirements = saved_ignore

func _test_recipe(gd: Node, city: Node) -> void:
    var recipe: Dictionary = gd.find_craft("microscope")
    _check(not recipe.is_empty(), "recipe exists: microscope")
    if recipe.is_empty():
        return
    _check(recipe.get("produced_in", []) == ["optical_workshop"],
        "the microscope is assembled in the optical workshop")
    _check(str(recipe.get("unlock_tech", "")) == "microscopy", "the microscope recipe keeps its gate")
    _check(float(recipe.get("time", 0)) == 20.0, "the microscope keeps its time")
    _check(int(recipe.get("result", {}).get("microscope", 0)) == 5,
        "the recipe yields five microscopes")
    var resources = recipe.get("resources", {})
    _check(resources is Dictionary and resources.size() == 2
        and int(resources.get("fine_clear_glass", 0)) == 20
        and int(resources.get("brass_precision_instruments", 0)) == 5,
        "the microscope is assembled from clear glass and brass precision instruments, and nothing else")

    city.city_storage.clear()
    city.city_quality_detail.clear()
    for pid in INPUTS:
        city.add_to_storage(pid, INPUTS[pid], "common")
    var container = load("res://scripts/craft_container.gd").new(recipe)
    var result: Dictionary = container.tick(float(recipe.get("time", 1)), true, "best")
    _check(bool(result.get("completed", false)), "a microscope cycle completes")
    var quantity := 0
    for release in result.get("releases", []):
        if str(release.get("pid", "")) == "microscope":
            quantity += int(release.get("amount", 0))
    _check(quantity == 5, "the cycle yields five microscopes")
    for pid in INPUTS:
        _check(int(city.get_storage_amount(pid)) == 0, "the cycle consumes " + str(pid))

    for missing in INPUTS:
        var partial: Dictionary = INPUTS.duplicate()
        partial.erase(missing)
        city.city_storage.clear()
        city.city_quality_detail.clear()
        for ingredient in partial:
            city.add_to_storage(ingredient, partial[ingredient], "common")
        var short_container = load("res://scripts/craft_container.gd").new(recipe)
        var short_result: Dictionary = short_container.tick(float(recipe.get("time", 1)), true, "best")
        _check(not bool(short_result.get("completed", false)),
            "the microscope needs " + str(missing))

func _test_group(gd: Node) -> void:
    var group: Array = gd.product_groups.get("optical_instruments", [])
    _check(group == ["magnifying_glass", "spectacles", "prism", "microscope"],
        "the microscope closes the optical ladder: magnifier, spectacles, prism, microscope")

func _test_consumption(gd: Node) -> void:
    var rule := _find_rule(gd.get_profession_consumption("scientist"), "@optical_instruments")
    _check(not rule.is_empty(), "the scholar consumes optical instruments")
    if rule.is_empty():
        return
    _check(float(rule.get("interval", 0)) == 20.0, "the rule keeps its wear interval")
    _check(absf(gd.get_entry_member_bonus(rule, "microscope") - 0.6) < 0.0001,
        "the microscope grants the scholar +60%")
    _check(absf(gd.get_entry_member_bonus(rule, "prism") - 0.45) < 0.0001,
        "the prism keeps its +45%")

func _test_stacking(gd: Node, city: Node, wm: Node) -> void:
    var optical := _find_rule(gd.get_profession_consumption("scientist"), "@optical_instruments")
    var precision := _find_rule(gd.get_profession_consumption("scientist"), "@precision_instruments")
    if optical.is_empty() or precision.is_empty():
        _check(false, "the scholar's instrument rules exist")
        return
    city.city_storage.clear()
    city.add_to_storage("magnifying_glass", 30, "common")
    city.add_to_storage("prism", 30, "common")
    city.add_to_storage("microscope", 30, "common")
    _check(absf(wm._entry_effective_bonus(optical) - 0.6) < 0.0001,
        "the microscope wins the optical group (+0.60), got +%f" % wm._entry_effective_bonus(optical))
    city.add_to_storage("copper_precision_instruments", 30, "common")
    var stacked: float = wm._aggregate_production_bonus([precision, optical])
    _check(absf(stacked - 0.7) < 0.0001,
        "metal and optical instruments stack (+0.10 + +0.60), got +%f" % stacked)

func _find_rule(rules: Array, key: String) -> Dictionary:
    for entry in rules:
        if str(entry.get("display_key", "")) == key:
            return entry
    return {}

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

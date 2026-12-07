# Headless regression test for the alchemists' vessel supply.
#
# The chemical workshop no longer demands glassware at construction. The alchemists
# draw the shared "@tableware" group instead, and every kind of vessel earns the
# same bonus: a crucible, a flask and a metal coil are tools of equal importance.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    var gd = root.get_node("GameData")
    gd.load_all_data()

    _test_building(gd)
    _test_consumption(gd)

    WATCHDOG.report_skipped()
    print("ALCHEMIST VESSELS TEST FAILED" if _failed else "ALCHEMIST VESSELS TEST OK")
    quit(1 if _failed else 0)

func _test_building(gd: Node) -> void:
    var workshop := _record(gd.buildings, "chemical_workshop")
    _check(not workshop.is_empty(), "the chemical workshop is a building")
    if workshop.is_empty():
        return
    _check(str(workshop.get("profession", "")) == "alchemist",
        "the workshop keeps the alchemist profession and its supplies")
    for term in gd.parse_additional_cost(workshop.get("additional_cost", [])):
        _check(not term.has("glassware"),
            "glassware is not demanded by the workshop construction")
        _check(not term.has("@tableware"),
            "the construction does not spend the alchemists' vessels either")

func _test_consumption(gd: Node) -> void:
    var group: Array = gd.product_groups.get("tableware", [])
    _check(not group.is_empty(), "the vessels group exists")
    _check(group.has("branded_glassware"), "the vessels group includes branded glassware")
    if group.is_empty():
        return

    var found := false
    for rule in gd.consumption_rules:
        if str(rule.get("resource", "")) != "@tableware":
            continue
        if not ("alchemist" in (rule.get("profession", []) as Array)):
            continue
        found = true
        _check((rule.get("buildings", []) as Array).is_empty(),
            "the rule reaches every alchemist building, including future upgrades")
        var members = rule.get("members", null)
        _check(members is Dictionary, "every kind of vessel has its own bonus")
        if not (members is Dictionary):
            continue
        var common := -1.0
        for pid in group:
            var key := str(pid)
            _check(members.has(key), "the rule covers " + key)
            if not members.has(key):
                continue
            var bonus := float((members[key] as Dictionary).get("production_bonus", -1.0))
            _check(bonus > 0.0, key + " grants a production bonus")
            if common < 0.0:
                common = bonus
            elif absf(bonus - common) > 0.0001:
                _check(false, key + " keeps the same bonus as the other vessels")
    _check(found, "the alchemists consume the vessels group")
    _check(gd.get_resource_consumer_professions("@tableware").has("alchemist"),
        "the alchemists take priority over the citizens' rule for the same goods")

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

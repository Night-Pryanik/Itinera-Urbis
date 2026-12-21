# Headless test of the population limit of the buildings without workers:
#   godot --headless --path . --script res://tests/test_infrastructure_population_limit.gd
#
# The well and the sewers have no production slots: they serve the residents instead of
# employing them. One building per 10 residents (a fraction still gets one) is both a
# construction condition and a row of the "Requirement:" line of the details tooltip.
# The test checks the threshold, the count of the queued and the in-progress buildings,
# the debug bypass and the live text of the tooltip.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _check(ok: bool, message: String) -> void:
    if ok:
        return
    _failed = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: ", message)

func _collect_texts(node: Node) -> Array:
    var out: Array = []
    _append_texts(node, out)
    return out

func _append_texts(node: Node, out: Array) -> void:
    if node is Label or node is RichTextLabel:
        out.append(str(node.text))
    for child in node.get_children():
        _append_texts(child, out)

func _run() -> void:
    await process_frame
    get_root().get_node("SaveManager").new_game()
    var gdata = get_root().get_node("GameData")
    var city = get_root().get_node("CityData")
    city.total_population = 1
    city.city_built_buildings.clear()
    city.building_construction.clear()
    city.ignore_build_requirements = false

    # --- 1. The data and the threshold ---
    _check(city.is_infrastructure_building("well"), "the well must be infrastructure")
    _check(city.is_infrastructure_building("sewers"), "the sewers must be infrastructure")
    _check(not city.is_infrastructure_building("bakery"),
            "a building with a profession must not be infrastructure")
    for sample in [[1, 1], [10, 1], [11, 2], [20, 2], [21, 3]]:
        city.total_population = int(sample[0])
        _check(city.get_infrastructure_building_limit("well") == int(sample[1]),
                "population %d must allow %d wells (got %d)" % [
                        sample[0], sample[1], city.get_infrastructure_building_limit("well")])

    # --- 2. The check of the construction ---
    city.total_population = 1
    _check(bool(city.check_building_additional_req("well").get("ok", false)),
            "a city of one resident must be able to dig its first well")
    city.city_built_buildings.append({"id": "well", "slots": []})
    var refused: Dictionary = city.check_building_additional_req("well")
    _check(not bool(refused.get("ok", true)),
            "the second well must be refused in a city of one resident")
    _check(str(refused.get("reason", "")).contains(
            tr("At most one building per %d residents") % 10),
            "the refusal must name the population limit (got: %s)" % str(refused))

    city.total_population = 11
    _check(bool(city.check_building_additional_req("well").get("ok", false)),
            "the same well must be allowed again when the eleventh resident arrives")
    city.city_built_buildings.append({"id": "well", "slots": []})
    _check(not bool(city.check_building_additional_req("well").get("ok", true)),
            "two wells must be the limit at eleven residents")

    # A building under construction occupies the place already; otherwise the player
    # could start the whole street of wells in one tick.
    city.city_built_buildings.clear()
    city.total_population = 1
    city.building_construction["test_well"] = {
        "building_id": "well", "build_key": "test_well", "slots": []}
    _check(city.get_building_count("well") == 1,
            "a building under construction must be counted")
    _check(not bool(city.check_building_additional_req("well").get("ok", true)),
            "a second well must be refused while the first one is under construction")
    city.building_construction.clear()

    # The same for a building waiting for the resume of the simulation: nothing has
    # been spent yet, but the place in the limit is already taken.
    var stub_map := Node.new()
    stub_map.name = "MainMap"
    get_root().add_child(stub_map)
    var ap = load("res://scripts/active_pause.gd").new()
    ap.name = "ActivePause"
    stub_map.add_child(ap)
    ap.set("_active", true)
    _check(ap.intercept({"key": "building:well", "subject": "well", "label": "Well"}),
            "the test action must enter the active-pause queue")
    _check(city.get_building_count("well") == 1,
            "a queued building must be counted")
    _check(not bool(city.check_building_additional_req("well").get("ok", true)),
            "a second well must be refused while the first one waits in the queue")
    ap.cancel_by_key("building:well")
    _check(city.get_building_count("well") == 0
            and bool(city.check_building_additional_req("well").get("ok", false)),
            "cancelling the queued well must free its place")
    stub_map.free()
    city.set("_active_pause_ref", null)

    city.ignore_build_requirements = true
    city.city_built_buildings.append({"id": "well", "slots": []})
    _check(bool(city.check_building_additional_req("well").get("ok", false)),
            "the debug bypass must ignore the population limit")
    city.ignore_build_requirements = false
    city.city_built_buildings.clear()

    # --- 3. The requirement row and its live refresh ---
    var req_text := tr("1 building per %d residents (%d/%d)") % [
            city.RESIDENTS_PER_INFRASTRUCTURE_BUILDING, 0, 1]
    _check(city.get_building_requirement_text("well") == req_text,
            "the requirement text must show the limit and the count (got: %s)"
                    % city.get_building_requirement_text("well"))
    _check(city.get_building_requirement_text("sewers").contains(
            tr("city access to fresh water"))
            and city.get_building_requirement_text("sewers").contains(req_text),
            "the sewers must show the water requirement together with the population limit")

    var holder := Control.new()
    get_root().add_child(holder)
    var ui = load("res://scripts/ui_helpers.gd").new()
    ui.setup(holder, Label.new())
    holder.add_child(ui)
    await process_frame
    await process_frame

    var tab = load("res://scripts/buildings_tab.gd").new()
    get_root().add_child(tab)
    tab.ui_helpers = ui
    tab.build_button = Button.new()
    tab.crafts_data = []
    tab.products = {}
    tab.raw_resources = {}
    var well_data: Dictionary = gdata.get_building_data("well")
    tab.buildings_data = [well_data]
    tab._hovered_building_id = "well"
    tab._show_building_details(well_data)
    ui.detail_tooltip_panel.visible = true

    var texts: Array = _collect_texts(ui.detail_tooltip_content)
    _check(texts.has(tr("Requirement:")),
            "the details tooltip must carry the Requirement row (got: %s)" % str(texts))
    _check(texts.has(req_text),
            "the Requirement row must carry the population limit (got: %s)" % str(texts))

    city.total_population = 11
    tab.refresh_building_detail_tooltip()
    texts = _collect_texts(ui.detail_tooltip_content)
    _check(texts.has(tr("1 building per %d residents (%d/%d)") % [10, 0, 2]),
            "the live refresh must follow the population (got: %s)" % str(texts))

    if _failed:
        print("INFRASTRUCTURE POPULATION LIMIT TEST FAILED")
        quit(1)
        return
    print("INFRASTRUCTURE POPULATION LIMIT TEST OK")
    quit(0)

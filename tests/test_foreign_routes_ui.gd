# Test of the foreign routes in the "Trade deals" column (see scripts/external_trade_tab.gd):
#   godot --headless --path . --script res://tests/test_foreign_routes_ui.gd
#
# The live scene MainMap / CityUI is built, and the column is fed by a stub map with synthetic
# routes. Checks:
#
#   1. A voyage on its way is updated IN PLACE: the row is the same node, the bar and the status
#      follow the progress and the time left; the list is not rebuilt.
#   2. The signature of the list does not depend on the progress or the time left of a voyage.
#   3. A change of the structure rebuilds the row: a voyage that is ready has no bar.
#   4. A change of the language rebuilds the form with the new wordings, and an open form stays
#      open.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# A stub of the map: the column reads its routes through get_foreign_routes and nothing else
# that matters here.
class RouteMap extends Node:
    var routes: Array = []
    func get_town_contracts() -> Array:
        return []
    func get_town_deliveries() -> Array:
        return []
    func get_foreign_routes() -> Array:
        return routes
    func get_foreign_partner_options() -> Array:
        return []
    func remove_foreign_route(_route_id: String) -> void:
        pass

var _failed := false


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func check(cond: bool, msg: String) -> void:
    if not cond:
        print("ASSERT FAILED: ", msg)
        _failed = true


func _route(route_id: String, state: String, progress: float, remaining: float) -> Dictionary:
    return {
        "kind": "route",
        "id": route_id,
        "name": "Testpartner",
        "type": "route",
        "price": 0,
        "state": state,
        "progress": progress,
        "remaining": remaining,
        "retiring": false,
        "summary": "wheat ×10",
    }


func _run() -> void:
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is built inside MainMap")
    if city_ui == null:
        _finish()
        return
    var tab = city_ui.external_trade_tab
    var stub := RouteMap.new()
    get_root().add_child(stub)
    tab.set_map(stub)

    # ---- 1. The voyage is updated in place ----
    stub.routes = [_route("r1", "sailing", 0.1, 60.0)]
    tab.refresh()
    await process_frame
    check(tab._route_rows.has("r1"), "the sailing route has its row")
    var status_before = tab._route_rows["r1"]["status"]
    var bar_before = tab._route_rows["r1"]["bar"]
    check(bar_before != null, "a sailing route has a progress bar")

    stub.routes = [_route("r1", "sailing", 0.5, 30.0)]
    tab.update_values()
    await process_frame
    check(is_same(tab._route_rows["r1"]["status"], status_before),
            "the status label of the voyage is the same node after the progress changed")
    check(is_same(tab._route_rows["r1"]["bar"], bar_before),
            "the progress bar of the voyage is the same node after the progress changed")
    check(absf(float(bar_before.value) - 50.0) < 0.01,
            "the bar follows the progress: %s" % str(bar_before.value))
    check(status_before.text == tab._route_status_text(_route("r1", "sailing", 0.5, 30.0)),
            "the status follows the time left: %s" % status_before.text)

    # ---- 2. The signature ignores the progress and the time left ----
    var sig_a: String = tab._deals_signature_of([_route("r1", "sailing", 0.1, 60.0)])
    var sig_b: String = tab._deals_signature_of([_route("r1", "sailing", 0.9, 5.0)])
    check(sig_a == sig_b, "the progress of a voyage is not in the signature of the list")

    # ---- 3. A change of the structure rebuilds the row ----
    var sig_ready: String = tab._deals_signature_of([_route("r1", "ready", 0.0, 0.0)])
    check(sig_ready != sig_a, "a voyage that is ready is a change of the list")
    stub.routes = [_route("r1", "ready", 0.0, 0.0)]
    tab.update_values()
    await process_frame
    check(tab._route_rows.has("r1") and tab._route_rows["r1"]["bar"] == null,
            "a ready route has no progress bar after the rebuild")
    stub.routes = []
    tab.update_values()
    await process_frame
    check(not tab._route_rows.has("r1"), "a route that is gone has no row")

    # ---- 4. A change of the language rebuilds the form, and an open form stays open ----
    tab._ensure_route_form()
    tab._route_form.visible = true
    var localization = get_root().get_node("LocalizationManager")
    var switched: bool = localization.set_locale("ru")
    check(switched, "the language can be switched to ru")
    await process_frame
    var button_text := str(tab._route_button.text) if tab._route_button != null else "none"
    check(button_text == "Новый внешний маршрут",
            "the route button is in the new language: %s" % button_text)
    check(tab._route_form != null and tab._route_form.visible,
            "the open form stays open after the change of the language")
    localization.set_locale("en")
    await process_frame
    check(tab._route_button != null and tab._route_button.text == "New foreign route",
            "the route button is back in English")

    _finish()


func _finish() -> void:
    if _failed:
        print("FOREIGN ROUTES UI TEST FAILED")
        quit(1)
    else:
        print("FOREIGN ROUTES UI TEST OK")
        quit(0)

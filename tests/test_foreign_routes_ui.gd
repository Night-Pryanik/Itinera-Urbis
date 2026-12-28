# Test of the foreign routes in the "Trade deals" column (see scripts/external_trade_tab.gd):
#   godot --headless --path . --script res://tests/test_foreign_routes_ui.gd
#
# The live scene MainMap / CityUI is built, and the column is fed by a stub map with synthetic
# routes. Checks:
#
#   1. Route capacity appears after its technology is unlocked and counts free slots.
#   2. A voyage on its way is updated IN PLACE: its row is not rebuilt as progress changes.
#   3. The list signature does not depend on voyage progress or time remaining.
#   4. A structural change rebuilds the row: a voyage that is ready has no bar.
#   5. The new-route action opens the shared trade window in foreign-partner mode.
#   6. The shared window uses route-specific confirmation and follows localization.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# A stub of the map: the column reads its routes through get_foreign_routes and nothing else
# that matters here.
class RouteMap extends Node:
    var routes: Array = []
    var capacity := 3
    func get_town_contracts() -> Array:
        return []
    func get_town_deliveries() -> Array:
        return []
    func get_foreign_routes() -> Array:
        return routes
    func get_foreign_route_capacity() -> int:
        return capacity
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
    var game_data = get_root().get_node("GameData")
    var city_data = get_root().get_node("CityData")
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

    # ---- 1. Route capacity is shown only after the technology is unlocked ----
    check(not tab.route_capacity_label.visible,
            "route capacity is hidden before Long-Distance Trade is researched")
    city_data.unlocked_technologies.append("long_distance_trade")
    stub.routes = [_route("r1", "ready", 0.0, 0.0), _route("r2", "ready", 0.0, 0.0)]
    tab.update_values()
    check(tab.route_capacity_label.visible,
            "route capacity appears after Long-Distance Trade is researched")
    check(tab.route_capacity_label.text == "Available trade routes: 1 / 3",
            "route capacity shows free slots out of the total capacity: "
                    + tab.route_capacity_label.text)
    check(not tab._route_button.disabled,
            "the new-route button is active while a free slot exists")
    check(tab._route_button.tooltip_text
            == "A route to a partner beyond the map. It needs a trader on the foreign trade recipe in the market.",
            "the active new-route button keeps its explanation: " + tab._route_button.tooltip_text)
    stub.capacity = 0
    stub.routes = []
    tab.update_values()
    check(tab._route_button.disabled
            and tab._route_button.tooltip_text
                    == "No trader runs a foreign route: put a trader on the foreign trade recipe.",
            "the new-route button is disabled without a staffed market: "
                    + tab._route_button.tooltip_text)
    stub.capacity = 3
    stub.routes = [_route("r1", "ready", 0.0, 0.0), _route("r2", "ready", 0.0, 0.0),
            _route("r3", "ready", 0.0, 0.0)]
    tab.update_values()
    check(tab._route_button.disabled
            and tab._route_button.tooltip_text
                    == "No free trade route slots: recall a route or put another trader on the foreign trade recipe.",
            "the new-route button is disabled when every slot is busy: "
                    + tab._route_button.tooltip_text)
    stub.capacity = 1
    var leaving := _route("r1", "sailing", 0.2, 50.0)
    leaving["retiring"] = true
    stub.routes = [leaving]
    tab.update_values()
    check(tab._route_button.disabled
            and tab._route_button.tooltip_text
                    == "The trader's last route is still at sea: the next one starts after it.",
            "the new-route button explains that a leaving route still holds the slot: "
                    + tab._route_button.tooltip_text)
    stub.capacity = 3
    city_data.unlocked_technologies.erase("long_distance_trade")
    stub.routes = []
    tab.update_values()

    # ---- 2. The voyage is updated in place ----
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
    check(tab._route_status_text(_route("r1", "sailing", 0.5, 338.95)) == "At sea, 339 sec left",
            "the remaining time is shown in whole seconds: %s"
                    % tab._route_status_text(_route("r1", "sailing", 0.5, 338.95)))

    # ---- 3. The signature ignores the progress and the time left ----
    var sig_a: String = tab._deals_signature_of([_route("r1", "sailing", 0.1, 60.0)])
    var sig_b: String = tab._deals_signature_of([_route("r1", "sailing", 0.9, 5.0)])
    check(sig_a == sig_b, "the progress of a voyage is not in the signature of the list")

    # ---- 4. A change of the structure rebuilds the row ----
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

    # ---- 5. The route action opens the shared trade window ----
    tab._ensure_route_button()
    var route_request_state := {"requested": false}
    tab.foreign_route_requested.connect(func(): route_request_state["requested"] = true)
    tab._route_button.emit_signal("pressed")
    await process_frame
    check(bool(route_request_state["requested"]),
            "the new-route button requests the shared trade window")
    var town_ui = main_map.town_ui
    check(town_ui.visible and town_ui._foreign_mode,
            "the route action opens TownUI in foreign-partner mode")
    check(town_ui._foreign_partner_option.item_count == main_map.get_foreign_partner_options().size(),
            "the shared trade window lets the player choose a remote partner")
    check(town_ui._foreign_partner_option.item_count > 0,
            "the shared trade window has remote partners available")
    var columns_rect: Rect2 = town_ui.columns_hbox.get_global_rect()
    var plan_panel_rect: Rect2 = town_ui._route_plan_panel.get_global_rect()
    check(columns_rect.end.y <= plan_panel_rect.position.y,
            "the route-plan panel does not overlap the partner goods columns")
    if town_ui._foreign_partner_option.item_count > 0:
        var partner: Dictionary = town_ui._foreign_partner
        check(town_ui._foreign_partner_option.get_item_text(0)
                == "%s — voyage %s" % [str(partner.get("name", "")),
                        town_ui._format_voyage_time(float(partner.get("voyage_minutes", 0.0)))],
                "the partner dropdown shows the voyage time before the route is created: "
                        + town_ui._foreign_partner_option.get_item_text(0))
        check(town_ui._format_voyage_time(7.3) == "7 min 18 sec"
                and town_ui._format_voyage_time(5.0) == "5 min",
                "the voyage time is shown in minutes and whole seconds")
        if town_ui._foreign_partner_option.item_count > 1:
            var second_partner: Dictionary = town_ui._foreign_partners[1]
            check(town_ui._foreign_partner_option.get_item_text(1)
                    == "%s — voyage %s" % [str(second_partner.get("name", "")),
                            town_ui._format_voyage_time(
                                    float(second_partner.get("voyage_minutes", 0.0)))],
                    "every partner entry carries its own voyage time")
            town_ui._on_foreign_partner_selected(1)
            check(town_ui._foreign_partner_option.selected == 1
                    and str(town_ui._foreign_partner.get("id", ""))
                            == str(second_partner.get("id", "")),
                    "choosing another partner selects its entry with its voyage time")
            town_ui._on_foreign_partner_selected(0)
        var candidates: Array = []
        var partner_sells: Array = partner.get("sell_pool", [])
        var partner_buys: Array = partner.get("buy_pool", [])
        if not partner_buys.is_empty():
            var unavailable_id := str(partner_buys[0])
            var prior_stock: int = city_data.get_storage_amount(unavailable_id)
            if prior_stock > 0:
                city_data.remove_from_storage(unavailable_id, prior_stock)
            town_ui.refresh_storage()
            var unavailable_row: Control = town_ui._row_nodes.get("sell:" + unavailable_id)
            check(unavailable_row != null and not town_ui._is_row_active(unavailable_row),
                    "a good the partner buys is unavailable when the city has no stock")
            town_ui._toggle_selection(town_ui.SIDE_SELL, unavailable_id,
                    game_data.get_product_name(unavailable_id))
            check(town_ui._trade_panel == null,
                    "an unavailable sale good cannot open the amount panel")
            city_data.add_to_storage(unavailable_id, 20, "common")
            town_ui.refresh_storage()
            check(town_ui._is_row_active(unavailable_row),
                    "a sale good becomes selectable when it enters the city warehouse")
        if not partner_sells.is_empty():
            candidates.append({"product_id": str(partner_sells[0]), "direction": "buy",
                    "side": town_ui.SIDE_BUY})
        if not partner_buys.is_empty():
            candidates.append({"product_id": str(partner_buys[0]), "direction": "sell",
                    "side": town_ui.SIDE_SELL})
        for index in range(1, partner_sells.size()):
            candidates.append({"product_id": str(partner_sells[index]), "direction": "buy",
                    "side": town_ui.SIDE_BUY})
        for index in range(1, partner_buys.size()):
            candidates.append({"product_id": str(partner_buys[index]), "direction": "sell",
                    "side": town_ui.SIDE_SELL})
        var expected_lines: Array = []
        var expected_product_ids := {}
        var submission := {}
        town_ui.foreign_route_submitted.connect(func(id: String, lines: Array):
            submission["partner_id"] = id
            submission["lines"] = lines.duplicate(true))
        for candidate in candidates:
            if expected_lines.size() >= 2:
                break
            var product_id := str(candidate["product_id"])
            if expected_product_ids.has(product_id):
                continue
            town_ui._toggle_selection(str(candidate["side"]), product_id,
                    game_data.get_product_name(product_id))
            var expected_money_label := "Cost:" if str(candidate["direction"]) == "buy" \
                    else "Income:"
            check(str(town_ui._total_label.text).begins_with(expected_money_label),
                    "the total is shown from the city's perspective: "
                            + str(town_ui._total_label.text))
            if expected_lines.is_empty():
                check(town_ui._trade_panel != null and is_instance_valid(town_ui._trade_panel),
                        "selecting a partner's good opens the shared amount panel")
                check(town_ui._permanent_row != null and not town_ui._permanent_row.visible,
                        "foreign routes omit the standing-contract option")
                check(town_ui._confirm_button.tooltip_text == "Add to route plan",
                        "item confirmation adds it to the route plan")
            town_ui._confirm_button.emit_signal("pressed")
            expected_product_ids[product_id] = true
            expected_lines.append({"product_id": product_id,
                    "direction": str(candidate["direction"]), "amount": 10})
            check(submission.is_empty(),
                    "adding a good to the plan does not send the vessel")
            check(town_ui._foreign_route_plan.size() == expected_lines.size()
                    and str(town_ui.status_label.text) == "Ready to sail"
                    and town_ui._departure_button.visible,
                    "staged goods show the departure-ready status and confirmation button")
            check(town_ui._route_plan_panel.visible,
                    "the separate route-plan panel is visible")
            check(town_ui._route_capacity_label.text == "Cargo capacity: %d / %d units" \
                            % [town_ui._foreign_route_plan_used_capacity(),
                                    town_ui._foreign_route_capacity()],
                    "the plan panel shows loaded units against vessel capacity")
        town_ui._departure_button.emit_signal("pressed")
        var submitted_lines: Array = submission.get("lines", [])
        var lines_match := submitted_lines.size() == expected_lines.size()
        for index in range(mini(submitted_lines.size(), expected_lines.size())):
            lines_match = lines_match \
                    and str(submitted_lines[index].get("product_id", "")) \
                            == str(expected_lines[index]["product_id"]) \
                    and str(submitted_lines[index].get("direction", "")) \
                            == str(expected_lines[index]["direction"])
        check(str(submission.get("partner_id", "")) == str(partner.get("id", ""))
                and lines_match,
                "departure confirmation submits the partner and all planned lines")

    # ---- 6. The route button follows a language change ----
    var localization = get_root().get_node("LocalizationManager")
    localization.set_locale("en")
    var switched: bool = localization.set_locale("ru")
    check(switched, "the language can be switched to ru")
    await process_frame
    var button_text := str(tab._route_button.text) if tab._route_button != null else "none"
    check(button_text == "Новый внешний маршрут",
            "the route button is in the new language: %s" % button_text)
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

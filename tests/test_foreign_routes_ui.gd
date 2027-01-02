# Test of the foreign routes in the "Distant trade partners" section (see
# scripts/external_trade_tab.gd):
#   godot --headless --path . --script res://tests/test_foreign_routes_ui.gd
#
# The live scene MainMap / CityUI is built, and the column is fed by a stub map with synthetic
# routes. Checks:
#
#   1. Route capacity appears after its technology is unlocked and counts free slots; the
#      section of the distant partners and its action live in their own section; the carrier
#      label shows the cargo after the capacity bonus and the tooltip names the unlocked road
#      level.
#   2. A voyage on its way is updated IN PLACE: its row is not rebuilt as progress changes.
#   3. The list signature does not depend on voyage progress or time remaining.
#   4. A structural change rebuilds the row: a voyage that is ready has no bar.
#   5. The row shows the cargo of the route, and the routes stay out of the "Trade deals" list.
#   6. The recall action follows the half of the voyage: turn back in the first half, close on
#      arrival in the second half, disabled once the route is already recalled or closing.
#   7. The new-route action opens the shared trade window in foreign-partner mode.
#   8. The shared window uses route-specific confirmation and follows localization.
#   9. A confirmed departure and the close button return to the city interface on the Distant
#      trade partners section; a window opened outside the city closes back to the map.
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


func _route(route_id: String, state: String, progress: float, remaining: float,
        mode: String = "sea") -> Dictionary:
    return {
        "kind": "route",
        "id": route_id,
        "name": "Testpartner",
        "mode": mode,
        "carrier": "Galley" if mode == "sea" else "Pack train",
        "type": "route",
        "price": 0,
        "state": state,
        "progress": progress,
        "remaining": remaining,
        "phase": "outbound" if state == "sailing" else "",
        "retiring": false,
        "recalled": false,
        "summary": "wheat ×10",
    }


func _run() -> void:
    var game_data = get_root().get_node("GameData")
    var city_data = get_root().get_node("CityData")
    # The world generation re-seeds the global RNG from this field: a fixed seed makes the
    # map, the partners and their modes the same on every run.
    city_data.world_seed = 31415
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

    # ---- 1. Route capacity is shown only after the technology is unlocked ----
    var distant_button: Button = tab._button_of(tab.section_buttons, tab.SECTION_DISTANT)
    check(distant_button != null, "the column has the button of the distant trade partners")
    check(not distant_button.visible,
            "the distant trade partners are hidden before Foreign Trade is researched")
    check(not tab.route_capacity_label.visible,
            "route capacity is hidden before Foreign Trade is researched")
    check(not tab.carrier_label.visible,
            "the carrier is hidden before Foreign Trade is researched")
    check(tab.route_capacity_label.get_parent() == tab.distant_section,
            "the route capacity belongs to the distant trade partners section")
    check(tab._route_button == null or tab._route_button.get_parent() == tab.distant_section,
            "the new-route button belongs to the distant trade partners section")
    city_data.unlocked_technologies.append("long_distance_trade")
    stub.routes = [_route("r1", "ready", 0.0, 0.0), _route("r2", "ready", 0.0, 0.0)]
    tab.update_values()
    check(distant_button.visible,
            "the distant trade partners appear after Foreign Trade is researched")
    check(tab.route_capacity_label.visible,
            "route capacity appears after Foreign Trade is researched")
    check(tab._route_button.get_parent() == tab.distant_section,
            "the new-route button lives in the distant trade partners section")
    check(tab.route_capacity_label.text == "Available trade routes: 1 / 3",
            "route capacity shows free slots out of the total capacity: "
                    + tab.route_capacity_label.text)
    check(tab.carrier_label.visible
            and tab.carrier_label.text
                    == "Sea: Galley — 100 units per voyage\nLand: Pack train — 60 units per voyage",
            "the section names the carrier of each mode and its cargo: " + tab.carrier_label.text)
    check(tab.carrier_label.tooltip_text
            == "Sea: voyage time 100% of the partner's round trip\n"
                    + "Land: voyage time 130% of the partner's round trip\n"
                    + "Research new technologies to move larger, faster carriers.",
            "the tooltip gives the voyage time of each carrier: "
                    + tab.carrier_label.tooltip_text)
    # The cog is a good of the city: the technology alone keeps the galley in service until
    # the warehouse holds a cog to sail.
    city_data.unlocked_technologies.append("merchant_hulls")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Galley — 100 units per voyage\nLand: Pack train — 60 units per voyage",
            "Seagoing Hulls without a cog leaves the galley in service: " + tab.carrier_label.text)
    city_data.add_to_storage("cog", 10, "common")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Cog — 180 units per voyage\nLand: Pack train — 60 units per voyage"
            and tab.carrier_label.tooltip_text
                    .begins_with("Sea: voyage time 90% of the partner's round trip\n"
                            + "Sea: spends 1 Cog per completed voyage"),
            "Seagoing Hulls with a cog switches the sea carrier to the cog: "
                    + tab.carrier_label.text)
    city_data.unlocked_technologies.append("ocean_galleons")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Galleon — 320 units per voyage\nLand: Pack train — 60 units per voyage"
            and tab.carrier_label.tooltip_text
                    .begins_with("Sea: voyage time 85% of the partner's round trip"),
            "Ocean Galleons switches the sea carrier to the galleon: " + tab.carrier_label.text)
    city_data.unlocked_technologies.append("horse_collar")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Galleon — 320 units per voyage\nLand: Pack train — 60 units per voyage",
            "Horse Collar without a draft wagon leaves the pack train in service: "
                    + tab.carrier_label.text)
    city_data.add_to_storage("draft_wagon", 10, "common")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Galleon — 320 units per voyage\nLand: Draft wagon — 160 units per voyage",
            "Horse Collar with a draft wagon switches the land carrier: " + tab.carrier_label.text)
    city_data.unlocked_technologies.append("rolling_mill")
    tab.update_values()
    check(tab.carrier_label.text
            == "Sea: Galleon — 320 units per voyage\nLand: Draft wagon — 200 units per voyage"
            and tab.carrier_label.tooltip_text
                    .contains("\nLand: voyage time 105% of the partner's round trip\n"),
            "the Rolling Mill raises the cargo of the land carrier only: "
                    + tab.carrier_label.text)
    # An unlocked road level adds its voyage effect line to the tooltip.
    city_data.unlocked_technologies.append("wheel")
    tab.update_values()
    check(tab.carrier_label.tooltip_text
            == "Sea: voyage time 85% of the partner's round trip\n"
                    + "Land: voyage time 105% of the partner's round trip\n"
                    + "Land: spends 1 Draft Wagon per completed voyage\n"
                    + "Land roads (Cart Road): -4% voyage time, -0.02 delay chance\n"
                    + "Research new technologies to move larger, faster carriers.",
            "the land carrier tooltip names the unlocked road level: "
                    + tab.carrier_label.tooltip_text)
    city_data.unlocked_technologies.erase("wheel")
    city_data.unlocked_technologies.erase("rolling_mill")
    city_data.unlocked_technologies.erase("horse_collar")
    city_data.unlocked_technologies.erase("merchant_hulls")
    city_data.unlocked_technologies.erase("ocean_galleons")
    tab.update_values()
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
    var cargo_before = tab._route_rows["r1"].get("cargo", null)
    check(bar_before != null, "a sailing route has a progress bar")
    check(cargo_before != null and cargo_before.visible
            and cargo_before.text == "wheat ×10",
            "the route row shows the cargo the carrier carries: %s"
                    % (cargo_before.text if cargo_before != null else "<no label>"))
    check(cargo_before != null and cargo_before.get_parent().get_parent() == tab.distant_list,
            "the route row lives in the list of the distant trade partners")
    check(tab._collect_deals().is_empty(),
            "the foreign routes are not mixed into the list of the trade deals")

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
    check(tab._route_status_text(_route("r1", "sailing", 0.5, 338.95)) == "To partner, 339 sec left",
            "the remaining time is shown in whole seconds: %s"
                    % tab._route_status_text(_route("r1", "sailing", 0.5, 338.95)))
    var homeward_status := _route("r1", "sailing", 0.7, 90.0)
    homeward_status["phase"] = "homeward"
    check(tab._route_status_text(homeward_status) == "Homeward, 90 sec left",
            "the homeward half is named in the status: %s"
                    % tab._route_status_text(homeward_status))
    var recalled_status := _route("r1", "sailing", 0.5, 60.0)
    recalled_status["phase"] = "homeward"
    recalled_status["recalled"] = true
    recalled_status["retiring"] = true
    check(tab._route_status_text(recalled_status) == "Recalled: returning home, 60 sec left",
            "a recalled voyage shows that it is returning home: %s"
                    % tab._route_status_text(recalled_status))
    var sea_repair := _route("r1", "sailing", 0.5, 60.0, "sea")
    sea_repair["repairing"] = true
    sea_repair["incident_hits"] = 1
    check(tab._route_status_text(sea_repair) == "Storm damage: under repair, 60 sec left",
            "a sea carrier under repair shows storm damage: %s"
                    % tab._route_status_text(sea_repair))
    var sea_hits := _route("r1", "sailing", 0.5, 60.0, "sea")
    sea_hits["incident_hits"] = 2
    check(tab._route_status_text(sea_hits) == "To partner, 60 sec left (storms survived: 2)",
            "a sea voyage counts the storms it survived: %s"
                    % tab._route_status_text(sea_hits))
    var land_repair := _route("r1", "sailing", 0.5, 60.0, "land")
    land_repair["repairing"] = true
    land_repair["incident_hits"] = 1
    check(tab._route_status_text(land_repair) == "Delayed on the way, 60 sec left",
            "a land carrier under repair is delayed on the way: %s"
                    % tab._route_status_text(land_repair))
    var land_hits := _route("r1", "sailing", 0.5, 60.0, "land")
    land_hits["incident_hits"] = 2
    check(tab._route_status_text(land_hits) == "To partner, 60 sec left (delays on the way: 2)",
            "a land voyage counts its delays: %s"
                    % tab._route_status_text(land_hits))

    # ---- 3. The signature ignores the progress and the time left ----
    var sig_a: String = tab._routes_signature_of([_route("r1", "sailing", 0.1, 60.0)])
    var sig_b: String = tab._routes_signature_of([_route("r1", "sailing", 0.9, 5.0)])
    check(sig_a == sig_b, "the progress of a voyage is not in the signature of the routes list")
    var changed_cargo := _route("r1", "sailing", 0.1, 60.0)
    changed_cargo["summary"] = "wheat ×5"
    check(tab._routes_signature_of([changed_cargo]) != sig_a,
            "the cargo of a route is in the signature of the routes list")
    var changed_phase := _route("r1", "sailing", 0.1, 60.0)
    changed_phase["phase"] = "homeward"
    check(tab._routes_signature_of([changed_phase]) != sig_a,
            "the phase of a voyage is in the signature of the routes list")
    var changed_recall := _route("r1", "sailing", 0.1, 60.0)
    changed_recall["recalled"] = true
    check(tab._routes_signature_of([changed_recall]) != sig_a,
            "the recall of a route is in the signature of the routes list")

    # ---- 4. A change of the structure rebuilds the row ----
    var sig_ready: String = tab._routes_signature_of([_route("r1", "ready", 0.0, 0.0)])
    check(sig_ready != sig_a, "a voyage that is ready is a change of the list")
    stub.routes = [_route("r1", "ready", 0.0, 0.0)]
    tab.update_values()
    await process_frame
    check(tab._route_rows.has("r1") and tab._route_rows["r1"]["bar"] == null,
            "a ready route has no progress bar after the rebuild")
    check(tab._route_rows["r1"]["cargo"].text == "wheat ×10",
            "a route in port still shows the cargo it will carry")
    stub.routes = []
    tab.update_values()
    await process_frame
    check(not tab._route_rows.has("r1"), "a route that is gone has no row")
    var distant_list: Node = tab.distant_list
    check(distant_list.get_child_count() == 1 and distant_list.get_child(0) is Label,
            "with no routes the distant trade partners section shows the empty state")

    # ---- 4b. The recall action follows the half of the voyage ----
    stub.routes = [_route("r1", "sailing", 0.2, 240.0)]
    tab.update_values()
    await process_frame
    var recall_button: Button = tab._route_rows["r1"].get("recall", null)
    check(recall_button != null and not recall_button.disabled
            and recall_button.tooltip_text
                    == "Turn the carrier around: it returns home in the time it has already sailed, and the route is cancelled.",
            "the recall in the first half turns the carrier around: %s"
                    % (recall_button.tooltip_text if recall_button != null else "<none>"))
    var homeward_route := _route("r1", "sailing", 0.7, 90.0)
    homeward_route["phase"] = "homeward"
    stub.routes = [homeward_route]
    tab.update_values()
    await process_frame
    recall_button = tab._route_rows["r1"].get("recall", null)
    check(recall_button != null and not recall_button.disabled
            and recall_button.tooltip_text
                    == "The carrier is already returning home: the route is cancelled when it arrives.",
            "the recall in the second half only closes the route on arrival: %s"
                    % (recall_button.tooltip_text if recall_button != null else "<none>"))
    var recalled_route := _route("r1", "sailing", 0.5, 60.0)
    recalled_route["phase"] = "homeward"
    recalled_route["recalled"] = true
    recalled_route["retiring"] = true
    stub.routes = [recalled_route]
    tab.update_values()
    await process_frame
    recall_button = tab._route_rows["r1"].get("recall", null)
    check(recall_button != null and recall_button.disabled
            and recall_button.tooltip_text
                    == "The route is already cancelled and the carrier is returning home.",
            "an already recalled route cannot be recalled again")
    var closing_route := _route("r1", "sailing", 0.7, 90.0)
    closing_route["phase"] = "homeward"
    closing_route["retiring"] = true
    stub.routes = [closing_route]
    tab.update_values()
    await process_frame
    recall_button = tab._route_rows["r1"].get("recall", null)
    check(recall_button != null and recall_button.disabled
            and recall_button.tooltip_text == "The route is already closing after this voyage.",
            "a route closing after its voyage cannot be recalled in the second half")
    stub.routes = []
    tab.update_values()
    await process_frame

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
        var open_index := -1
        for index in range(town_ui._foreign_partners.size()):
            if bool((town_ui._foreign_partners[index] as Dictionary).get("available", true)):
                open_index = index
                break
        check(open_index >= 0
                and town_ui._foreign_partner_option.selected == open_index
                and str(partner.get("id", ""))
                        == str((town_ui._foreign_partners[open_index] as Dictionary).get("id", "")),
                "the window opens on the first open partner")
        check(town_ui._format_voyage_time(7.3) == "7 min 18 sec"
                and town_ui._format_voyage_time(5.0) == "5 min",
                "the voyage time is shown in minutes and whole seconds")
        for index in range(town_ui._foreign_partners.size()):
            var entry: Dictionary = town_ui._foreign_partners[index]
            var entry_mode := str(entry.get("mode", "sea"))
            check(town_ui._foreign_partner_option.get_item_text(index)
                    == _partner_text(town_ui, entry, city_data),
                    "every partner entry carries its own mode and voyage time: "
                            + town_ui._foreign_partner_option.get_item_text(index))
            check(town_ui._foreign_partner_option.get_item_text(index).contains(
                    " — %s, voyage " % ("sea partner" if entry_mode == "sea"
                            else "land partner")),
                    "the partner dropdown names the mode of the partner: "
                            + town_ui._foreign_partner_option.get_item_text(index))
            check(town_ui._foreign_partner_option.is_item_disabled(index)
                    == not bool(entry.get("available", true)),
                    "a closed partner stays in the list, disabled")
        for index in range(town_ui._foreign_partners.size()):
            if index == open_index or not bool((town_ui._foreign_partners[index]
                    as Dictionary).get("available", true)):
                continue
            town_ui._on_foreign_partner_selected(index)
            check(town_ui._foreign_partner_option.selected == index
                    and str(town_ui._foreign_partner.get("id", ""))
                            == str((town_ui._foreign_partners[index] as Dictionary).get("id", "")),
                    "choosing another partner selects its entry with its voyage time")
            town_ui._on_foreign_partner_selected(open_index)
            check(town_ui._foreign_partner_option.selected == open_index
                    and str(town_ui._foreign_partner.get("id", ""))
                            == str(partner.get("id", "")),
                    "choosing the open partner back restores its plan")
            break
        var partner_mode := str(partner.get("mode", "sea"))
        # Every row of both columns carries the stars of the partner's quality level: the same
        # level its prices are settled at. The buy column used to show the city-warehouse
        # breakdown marker instead, which was empty for goods the city did not hold.
        var partner_quality: Dictionary = partner.get("quality", {})
        check(not partner_quality.is_empty(),
                "the partner options carry the quality level of every traded good")
        var options: Array = main_map.get_foreign_partner_options()
        check(not options.is_empty()
                and options[open_index].get("quality", {}) == partner_quality,
                "get_foreign_partner_options passes the partner quality through")
        # The rows are keyed by display name too (two ids can share a name), so the check walks
        # the rows the player actually sees.
        var default_quality: String = load("res://scripts/town_economy.gd").DEFAULT_QUALITY
        var buy_quality_checked := 0
        for raw_key in town_ui._row_nodes:
            var row_key := str(raw_key)
            if not row_key.begins_with("buy:"):
                continue
            var product_id := row_key.trim_prefix("buy:")
            if town_ui._is_group_id(product_id):
                continue
            var row: Control = town_ui._row_nodes[row_key]
            var label: Label = row.find_child("BuyQualityLabel", true, false) \
                    if row != null and is_instance_valid(row) else null
            check(label != null, "the buy row of %s has a quality label" % product_id)
            if label == null:
                continue
            var quality_id := str(partner_quality.get(product_id, default_quality))
            check(label.visible and label.text == game_data.get_quality_stars(quality_id)
                    and label.tooltip_text
                            == "Quality: " + game_data.get_quality_name(quality_id),
                    "the buy row of %s shows the partner's quality stars: %s / %s (visible %s, expected %s)"
                            % [product_id, label.text, label.tooltip_text, str(label.visible),
                                    quality_id])
            var breakdown_hover := false
            for connection in label.mouse_entered.get_connections():
                if str(connection.get("callable", Callable()).get_method()) \
                        == "_on_buy_quality_hover":
                    breakdown_hover = true
            check(not breakdown_hover,
                    "the buy stars of %s carry no city-warehouse breakdown hover" % product_id)
            buy_quality_checked += 1
        check(buy_quality_checked > 0, "at least one partner good was checked in the buy column")
        var quality_by_name: Dictionary = {}
        for raw_id in partner_quality:
            var product_id := str(raw_id)
            var display_name := str(game_data.get_product_name(product_id))
            if not quality_by_name.has(display_name):
                quality_by_name[display_name] = str(partner_quality[raw_id])
        var sell_quality_checked := 0
        for display_name in town_ui._sell_quality_labels:
            var label: Label = town_ui._sell_quality_labels[display_name]
            if label == null or not is_instance_valid(label):
                continue
            var quality_id := str(quality_by_name.get(str(display_name), default_quality))
            check(label.visible and label.text == game_data.get_quality_stars(quality_id)
                    and label.tooltip_text
                            == "Quality: " + game_data.get_quality_name(quality_id),
                    "the sell row of %s shows the partner's quality stars: %s / %s (visible %s, expected %s)"
                            % [str(display_name), label.text, label.tooltip_text,
                                    str(label.visible), quality_id])
            sell_quality_checked += 1
        check(sell_quality_checked > 0, "at least one partner good was checked in the sell column")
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
                    "adding a good to the plan does not send the carrier")
            check(town_ui._foreign_route_plan.size() == expected_lines.size()
                    and str(town_ui.status_label.text) == "Ready to sail"
                    and town_ui._departure_button.visible,
                    "staged goods show the departure-ready status and confirmation button")
            check(town_ui._route_plan_panel.visible,
                    "the separate route-plan panel is visible")
            check(town_ui._route_capacity_label.text
                            == "Cargo capacity: sell %d / %d, buy %d / %d units" \
                            % [town_ui._foreign_route_plan_used_capacity("sell"),
                                    town_ui._foreign_route_capacity(),
                                    town_ui._foreign_route_plan_used_capacity("buy"),
                                    town_ui._foreign_route_capacity()],
                    "the plan panel shows loaded units against carrier capacity per direction")
            var base_cap := int(city_data.get_foreign_carrier(partner_mode).get("capacity", 100))
            check(town_ui._foreign_route_capacity() == base_cap,
                    "the plan uses the carrier of the partner's mode by default")
            city_data.unlocked_technologies.append("merchant_hulls")
            town_ui._update_foreign_route_plan_summary()
            var hull_cap := 180 if partner_mode == "sea" else base_cap
            check(town_ui._foreign_route_capacity() == hull_cap
                    and town_ui._route_capacity_label.text
                            == "Cargo capacity: sell %d / %d, buy %d / %d units" \
                            % [town_ui._foreign_route_plan_used_capacity("sell"), hull_cap,
                                    town_ui._foreign_route_plan_used_capacity("buy"), hull_cap],
                    "the plan follows the carrier unlocked by Seagoing Hulls")
            city_data.unlocked_technologies.erase("merchant_hulls")
            town_ui._update_foreign_route_plan_summary()
        var saved_plan: Array = (town_ui._foreign_route_plan as Array).duplicate(true)
        var cap: int = int(town_ui._foreign_route_capacity())
        var sell_id: String = str(partner_buys[0])
        var buy_id: String = str(partner_sells[0])
        city_data.add_to_storage(sell_id, cap, "common")
        town_ui._foreign_route_plan = [
            {"product_id": sell_id, "direction": "sell", "amount": cap},
            {"product_id": buy_id, "direction": "buy", "amount": cap},
        ]
        town_ui._update_foreign_route_plan_panel()
        check(town_ui._foreign_route_plan_issue() == "",
                "a full hold in each direction is allowed by the route plan")
        town_ui._foreign_route_plan[1]["amount"] = cap + 1
        check(town_ui._foreign_route_plan_issue()
                == "The purchase lines are larger than the cargo of the carrier (%d units)." % cap,
                "the route plan rejects purchase lines over the capacity")
        town_ui._foreign_route_plan[1]["amount"] = cap
        town_ui._foreign_route_plan[0]["amount"] = cap + 1
        check(town_ui._foreign_route_plan_issue()
                == "The sale lines are larger than the cargo of the carrier (%d units)." % cap,
                "the route plan rejects sale lines over the capacity")
        town_ui._foreign_route_plan = saved_plan
        town_ui._update_foreign_route_plan_panel()
        # A trader's slot lets the departure go through: the confirmation closes the window and
        # returns the player to the city interface on the Distant trade partners section.
        city_data.unlocked_technologies.append("long_distance_trade")
        main_map.foreign_trade_manager.set_slot_limit(1)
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
        check(not town_ui.visible,
                "confirming the departure closes the partner trade window")
        check(city_ui.visible and city_ui.active_tab == "trade",
                "confirming the departure opens the city interface on the Trade tab")
        check(tab.active_section == tab.SECTION_DISTANT and tab.distant_section.visible,
                "the city opens on the Distant trade partners section")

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

    # ---- 7. Closing the partner trade window returns to the city interface ----
    main_map.open_city_trade(tab.SECTION_DISTANT)
    check(city_ui.visible and city_ui.active_tab == "trade"
            and tab.active_section == tab.SECTION_DISTANT,
            "the city opens on the Distant trade partners section")
    main_map._on_foreign_route_requested()
    check(not city_ui.visible and town_ui.visible and town_ui._foreign_mode,
            "the new-route action leaves the city for the partner trade window")
    town_ui.close_button.emit_signal("pressed")
    check(not town_ui.visible, "the close button closes the partner trade window")
    check(city_ui.visible and city_ui.active_tab == "trade",
            "closing the partner window returns to the Trade tab of the city")
    check(tab.active_section == tab.SECTION_DISTANT and tab.distant_section.visible,
            "the city returns on the Distant trade partners section")

    # A window opened outside the city closes back to the map.
    city_ui.close_city()
    town_ui.open_foreign_trade(main_map.get_foreign_partner_options())
    town_ui.close_town()
    check(not town_ui.visible and not city_ui.visible,
            "closing a partner window opened outside the city returns to the map")

    # ---- 8. A closed sea partner stays in the list, disabled, with the reason ----
    var closed_sea := {
        "id": "closed_port", "name": "Closedport", "mode": "sea", "available": false,
        "reason": "A sea partner needs a harbor on the sea coast.", "voyage_minutes": 5.0,
        "quality": {}, "sell_pool": ["bread"], "buy_pool": ["wheat"],
    }
    var open_land := {
        "id": "open_port", "name": "Openport", "mode": "land", "available": true,
        "reason": "", "voyage_minutes": 5.0,
        "quality": {}, "sell_pool": ["bread"], "buy_pool": ["wheat"],
    }
    town_ui.open_foreign_trade([closed_sea, open_land])
    await process_frame
    check(town_ui._foreign_partner_option.item_count == 2
            and town_ui._foreign_partner_option.is_item_disabled(0)
            and not town_ui._foreign_partner_option.is_item_disabled(1),
            "a closed sea partner is listed disabled, an open land partner stays selectable")
    check(town_ui._foreign_partner_option.get_popup().get_item_tooltip(0)
            == "A sea partner needs a harbor on the sea coast.",
            "the closed partner carries the reason in its tooltip")
    check(str(town_ui._foreign_partner.get("id", "")) == "open_port",
            "the window opens on the open partner when the first one is closed")
    town_ui._on_foreign_partner_selected(0)
    check(town_ui._foreign_partner_locked()
            and town_ui._foreign_route_plan_issue()
                    == "A sea partner needs a harbor on the sea coast."
            and town_ui._departure_button.disabled,
            "the plan of a closed partner is refused with the reason")
    town_ui.close_town()

    _finish()


# The dropdown text a partner should have: the name, its mode and the effective voyage time of
# the carrier of that mode under the city's voyage effects.
func _partner_text(town_ui, partner: Dictionary, city_data) -> String:
    var mode := str(partner.get("mode", "sea"))
    var carrier: Dictionary = city_data.get_foreign_carrier(mode)
    var factor := clampf(float(carrier.get("time_factor", 1.0)), 0.01, 10.0)
    var effects: Dictionary = city_data.get_voyage_effects(mode)
    var reduction := clampf(float(effects.get("voyage_time_reduction", 0.0)), 0.0, 1.0)
    var kind := "sea partner" if mode == "sea" else "land partner"
    return "%s — %s, voyage %s" % [str(partner.get("name", "")), kind,
            town_ui._format_voyage_time(float(partner.get("voyage_minutes", 0.0)) * factor
                    * (1.0 - reduction))]


func _finish() -> void:
    if _failed:
        print("FOREIGN ROUTES UI TEST FAILED")
        quit(1)
    else:
        print("FOREIGN ROUTES UI TEST OK")
        quit(0)

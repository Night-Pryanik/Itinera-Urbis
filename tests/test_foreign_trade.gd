# Headless test of the foreign routes and voyages (see scripts/foreign_trade_manager.gd):
#   godot --headless --path . --script res://tests/test_foreign_trade.gd
#
# A stub stands in for the partners, so the test does not generate a world. Checks:
#
#   1. A route is refused for a good the partner does not take, a broken line, a sale or purchase
#      line over the capacity, and an empty route; a full hold in each direction is accepted.
#   2. A departure takes the sold goods out of the warehouse.
#   3. The arrival pays the partner's price (twice the local price) and the route goes on by
#      itself: the next voyage starts at once.
#   4. A bought good comes into the warehouse at the arrival, and its coins leave the treasury.
#   5. A storm-delayed voyage still sells its cargo and pays for its purchase at the partner,
#      and the bought goods reach the warehouse: storms cost time, never cargo.
#   6. The reputation counts the units traded.
#   7. The slot limit holds a route back.
#   8. The save round trip keeps the routes and the reputation.
#   9. The partner's prices follow the quality of the good and the modifiers of the city.
#  10. A new route waits while the leaving route of the trader is at sea.
#  11. A route in port is removed by a recall at once.
#  12. A recall in the first half turns the vessel back before the partner: it returns in the
#      time it has already sailed, no trade happens, the cargo comes home.
#  13. A vessel turned back after storms on the way home still brings its cargo home, delayed.
#  14. A recall in the second half does not turn the vessel: the deal is settled and the route
#      is removed when it arrives.
#  15. A purchase voyage caught by storms at every roll still delivers its goods whole.
#  16. Voyage effects: the incident chance and the duration under a supplied profession.
#  17. Astronomy adds its voyage reductions on top of the supply effects.
#  18. The Compass adds its incident reduction alone.
#  19. Storm rolls: each hit stops the vessel under repair (progress frozen), and the
#      roll count follows the balance and the technology roll reduction.
#  20. Joint-Stock Company: each trader runs one more route.
#  21. The modes of the partners: a sea partner needs a harbor on the sea coast, a land
#      partner is always open, and a sea route whose harbor is gone finishes its voyage and
#      is removed.
#  22. The voyage effects belong to the mode: the sea technologies leave a land voyage alone.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var trade_script = null
var _failed := false
var _map_stub: MapStub = null


# A stub of ForeignPartnerManager: one partner with a fixed pools and voyage time.
# Receives the voyage reports of the manager: a plain object, so the test does not depend on how
# a lambda captures an array.
class ReportSink extends RefCounted:
    var reports: Array = []

    func receive(report: Dictionary) -> void:
        reports.append(report)


# A MainMap stub: the city has a harbor on the sea coast, so the sea partners are open.
class MapStub extends Node:
    var tile_data: Array = []
    var map_rows := 0
    var map_cols := 0


class PartnerStub extends RefCounted:
    var partner := {
        "id": "partner_1",
        "name": "Testport",
        "mode": "sea",
        "voyage_minutes": 5.0,
        "sell_pool": ["wheat", "bread"],
        "buy_pool": ["wheat", "bread"],
    }

    func get_partner(partner_id: String) -> Dictionary:
        return partner if partner_id == "partner_1" else {}


func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")


func _run() -> void:
    await process_frame
    trade_script = load("res://scripts/foreign_trade_manager.gd")
    # The prices come from the data: it is loaded first, because loading replaces the balance.
    get_root().get_node("GameData").load_all_data()
    var balance: Dictionary = get_root().get_node("GameData").game_balance
    balance["foreign_base_incident_chance"] = 0.0
    balance["foreign_base_capacity"] = 100
    balance["foreign_reputation_units_per_level"] = 1000

    var city = get_root().get_node("CityData")
    city.world_seed = 777
    city.treasury = 1000000
    city.city_storage.clear()
    city.city_quality_detail.clear()
    _add_sea_harbor_map()

    var partners := PartnerStub.new()

    # 1. Refusals.
    var manager = trade_script.new()
    manager.initialize(partners)
    var sink := ReportSink.new()
    manager.voyage_settled.connect(sink.receive)
    check(not manager.create_route("partner_1", [_line("wheat", "sell", 5)]).ok,
            "no route without a trader's slot")
    manager.set_slot_limit(1)
    check(not manager.create_route("partner_1", [_line("wheat", "sell", 5)]).ok,
            "a sale route is refused when the city has no wheat in storage")
    check(not manager.create_route("partner_1", []).ok, "an empty route is refused")
    check(not manager.create_route("partner_1", [_line("gold_nugget", "sell", 5)]).ok,
            "a good the partner does not buy is refused")
    check(not manager.create_route("partner_1", [_line("wheat", "sell", 150)]).ok,
            "a sale line over the capacity is refused")
    check(not manager.create_route("partner_1", [_line("bread", "buy", 101)]).ok,
            "a purchase line over the capacity is refused")
    city.add_to_storage("wheat", 100, "common")
    var full_hold: Dictionary = manager.create_route("partner_1", [
            _line("wheat", "sell", 100), _line("bread", "buy", 100)])
    check(full_hold.ok, "a full hold of sales and a full hold of purchases fit one voyage")
    manager.remove_route(str(full_hold.route_id))
    city.remove_from_storage("wheat", 100)
    check(not manager.create_route("partner_1", [
            _line("wheat", "sell", 100), _line("bread", "buy", 101)]).ok,
            "a purchase line over the capacity is refused alongside a full sale hold")
    check(not manager.create_route("partner_1", [_line("wheat", "sell", 0)]).ok,
            "a line with no amount is refused")
    check(not manager.create_route("nobody", [_line("wheat", "sell", 5)]).ok,
            "an unknown partner is refused")

    var waiting_manager = trade_script.new()
    waiting_manager.initialize(partners)
    waiting_manager.set_slot_limit(1)
    city.add_to_storage("wheat", 5, "common")
    var waiting_route: Dictionary = waiting_manager.create_route(
            "partner_1", [_line("wheat", "sell", 5)])
    city.remove_from_storage("wheat", 5)
    waiting_manager.advance(0.1)
    var waiting_view: Dictionary = waiting_manager.get_route(str(waiting_route.get("route_id", "")))
    check(bool(waiting_route.get("ok", false))
            and str(waiting_view.get("state", "")) == "idle"
            and (waiting_view.get("cargo", {}) as Dictionary).is_empty(),
            "a sale route waits instead of sailing after its stock runs out")

    # 2. A departure takes the sold goods out of the warehouse.
    city.add_to_storage("wheat", 50, "common")
    var created: Dictionary = manager.create_route("partner_1", [_line("wheat", "sell", 20)])
    check(created.ok, "a valid route is created")
    var route_id: String = created.route_id
    manager.advance(0.1)
    check(city.get_storage_amount("wheat") == 30,
            "the departure takes 20 wheat out of the warehouse")
    check(manager.get_route(route_id)["state"] == "sailing", "the route sails after the departure")
    # The view carries the cargo of the voyage: the sale goods actually loaded.
    var gdata = get_root().get_node("GameData")
    var wheat_name := str(gdata.get_product_name("wheat"))
    var sailing_view: Dictionary = manager.get_route_views()[0]
    check(str(sailing_view.get("summary", "")) == "Sell to partner: %s × 20" % wheat_name,
            "the route view carries the cargo of the voyage: %s"
                    % str(sailing_view.get("summary", "")))

    # 3. The arrival pays twice the local price, and the next voyage starts at once.
    # The incident chance is fixed at the departure, so the rigged chance for the SECOND
    # voyage (section 5) is set now: the first voyage sails under the 0.0 it was
    # loaded with, the next one leaves under 1.0 (every storm roll hits).
    balance["foreign_base_incident_chance"] = 1.0
    var coins_before: int = city.treasury
    manager.advance(300.0)
    var price := float(get_root().get_node("GameData").get_price("wheat")) * 2.0
    check(price > 0.0, "the test has a price for wheat (the data is loaded)")
    check(city.treasury - coins_before == int(round(20 * price)),
            "the arrival pays 20 wheat at twice the local price")
    check(manager.get_route(route_id)["state"] == "sailing",
            "the route departs again by itself after the arrival")
    # The second voyage left in the same frame: 30 - 20 = 10 wheat remain.
    check(city.get_storage_amount("wheat") == 10, "the second departure takes the next 20 wheat")

    # 6. The reputation counts the sold units, and a sale is reported with its revenue.
    var sale: Dictionary = sink.reports[0] if not sink.reports.is_empty() else {}
    var sold := not sale.is_empty() and int(sale.get("incident_hits", -1)) == 0
    check(sold and int(sale.get("revenue", 0)) > 0,
            "a sale is reported with its revenue: " + str(sink.reports))
    check(manager.get_reputation_units() == 20, "the sold units count for the reputation")

    # 5. The second voyage leaves under the rigged chance 1.0 (section 3): every storm roll
    # hits, so she stands under repair 4 times and arrives after 300 sailing seconds plus
    # 4 stops of 45 seconds. The sale is still paid and the cargo arrives whole.
    coins_before = city.treasury
    manager.advance(300.0)
    check(city.treasury == coins_before,
            "a storm-delayed voyage has not arrived after the sailing time alone")
    var stormy_view: Dictionary = manager.get_route_views()[0]
    check(int(stormy_view.get("incident_hits", 0)) > 0,
            "the storm-delayed voyage shows its storm stops so far")
    balance["foreign_base_incident_chance"] = 0.0
    manager.advance(180.0)
    check(city.treasury - coins_before == int(round(20 * price)),
            "a storm-delayed voyage still sells its cargo at the partner")
    check(manager.get_reputation_units() == 40,
            "a storm-delayed voyage counts the units traded at the partner")
    check(not sink.reports.is_empty() and int(sink.reports[-1].get("incident_hits", 0)) == 4
            and int(sink.reports[-1].get("revenue", 0)) == int(round(20 * price)),
            "a storm-delayed voyage reports its stops with the settled sale")
    # The third voyage takes the 10 wheat that are left.
    check(city.get_storage_amount("wheat") == 0, "the third departure takes the wheat that is left")
    var short_view: Dictionary = manager.get_route_views()[0]
    check(str(short_view.get("summary", "")) == "Sell to partner: %s × 10" % wheat_name,
            "the cargo shows the amount actually loaded, not the planned line: %s"
                    % str(short_view.get("summary", "")))

    # 4. A bought good comes into the warehouse, and its coins leave the treasury.
    # The sailing voyage still carries its sale lines; the next one buys.
    manager.update_route(route_id, [_line("wheat", "buy", 10)])
    manager.advance(300.0)
    var buy_view: Dictionary = manager.get_route_views()[0]
    check(str(buy_view.get("summary", "")) == "Buy from partner: %s × 10" % wheat_name,
            "the view of a purchase route carries its buy lines: %s"
                    % str(buy_view.get("summary", "")))
    manager.advance(300.0)
    check(city.get_storage_amount("wheat") == 10, "a bought good comes into the warehouse")

    # 7. Without its trader a route is retired: its voyage at sea completes, then it is removed.
    manager.set_slot_limit(0)
    check(manager.get_routes().size() == 1, "the route waits for its voyage to arrive")
    manager.advance(300.0)
    check(manager.get_routes().is_empty(), "a retired route is removed after its voyage")
    check(not manager.create_route("partner_1", [_line("wheat", "sell", 5)]).ok,
            "no route is created without a slot")
    manager.set_slot_limit(1)

    # 8. The save round trip.
    # The trader is back: a route is created again for the round trip (step 7 removed the old one).
    manager.set_slot_limit(1)
    route_id = manager.create_route("partner_1", [_line("wheat", "sell", 5)]).route_id
    manager.advance(0.1)
    # JSON turns the integers into floats, so the check compares the fields, not the text.
    var restored = trade_script.new()
    restored.initialize(partners)
    restored.deserialize(JSON.parse_string(JSON.stringify(manager.serialize())))
    var route: Dictionary = restored.get_route(route_id)
    check(restored.get_routes().size() == 1, "the save round trip keeps the route")
    check(str(route.get("partner_id", "")) == "partner_1", "the save round trip keeps the partner")
    check(int(route.get("voyages_done", -1)) == int(manager.get_route(route_id)["voyages_done"]),
            "the save round trip keeps the voyage count")
    check(restored.get_reputation_units() == manager.get_reputation_units(),
            "the save round trip keeps the reputation")

    # 9. The prices follow the economy: the quality the partner holds the good at, and the
    # modifiers of the city (the same ones the towns use). The expected numbers are built from the
    # same public functions, so the test checks the wiring: each factor is in the price.
    var best_quality := ""
    var best_multiplier := 0.0
    for level in gdata.qualities.get("quality_levels", []):
        if float(level.get("price_multiplier", 1.0)) > best_multiplier:
            best_multiplier = float(level.get("price_multiplier", 1.0))
            best_quality = str(level.get("id", ""))
    check(best_quality != "" and best_multiplier > 1.0,
            "the data has a quality above the plain one")
    partners.partner["quality"] = {"wheat": best_quality}
    var rep_factor: float = manager.get_reputation_bonus()
    var qualified := float(gdata.get_price_for_quality("wheat", best_quality))
    var buy: float = manager.get_partner_buy_price("partner_1", "wheat")
    var sell: float = manager.get_partner_sell_price("partner_1", "wheat")
    var expected_buy := qualified * 2.0 * (1.0 + rep_factor)
    expected_buy *= city.get_trade_sell_price_multiplier("wheat")
    check(absf(buy - expected_buy) < 0.0001,
            "the partner's buy price is the quality price, twice, with the sale modifiers")
    var expected_sell := qualified * (1.0 - rep_factor)
    expected_sell *= city.get_specialization_multiplier("trade_buy_price")
    check(absf(sell - expected_sell) < 0.0001,
            "the partner's sell price is the quality price, lowered by the reputation")
    partners.partner["quality"] = {}
    check(manager.get_partner_buy_price("partner_1", "wheat") < buy,
            "a good of the plain quality is cheaper to the partner than a better one")

    # 10. The trader's slot is busy until the route that is leaving has arrived: the next route
    # waits for it, and it is never created behind it and then cut off by the slot limit.
    balance["foreign_base_incident_chance"] = 0.0
    city.add_to_storage("wheat", 40, "common")
    var slot_manager = trade_script.new()
    slot_manager.initialize(partners)
    slot_manager.set_slot_limit(1)
    var first: Dictionary = slot_manager.create_route("partner_1", [_line("wheat", "sell", 10)])
    check(first.ok, "the first route is created with the trader")
    slot_manager.advance(0.1)
    check(slot_manager.get_route(first.route_id).get("state", "") == "sailing",
            "the first route sails")
    slot_manager.set_slot_limit(0)
    slot_manager.set_slot_limit(1)
    check(bool(slot_manager.get_route(first.route_id).get("retiring", false)),
            "the route of a trader that left is leaving")
    var blocked: Dictionary = slot_manager.create_route("partner_1", [_line("wheat", "sell", 10)])
    check(not blocked.ok, "a new route waits while the leaving route is at sea")
    slot_manager.advance(1000.0)
    check(slot_manager.get_route(first.route_id).is_empty(),
            "the leaving route is removed when its voyage arrives")
    var second: Dictionary = slot_manager.create_route("partner_1", [_line("wheat", "sell", 10)])
    check(second.ok, "the next route is created once the position is free")
    slot_manager.set_slot_limit(1)
    var kept: Dictionary = slot_manager.get_route(second.route_id)
    check(not kept.is_empty() and not bool(kept.get("retiring", false)),
            "the new route keeps its slot")

    # 11. A route in port is removed by a recall at once.
    balance["foreign_base_incident_chance"] = 0.0
    var recall_manager = trade_script.new()
    recall_manager.initialize(partners)
    recall_manager.set_slot_limit(1)
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.treasury = 1000000
    city.add_to_storage("wheat", 10, "common")
    var idle_created: Dictionary = recall_manager.create_route("partner_1", [_line("wheat", "sell", 10)])
    city.remove_from_storage("wheat", 10)
    check(idle_created.ok, "a route waits in port while its stock is short")
    recall_manager.remove_route(str(idle_created.route_id))
    check(recall_manager.get_routes().is_empty(), "a route in port is removed by a recall at once")

    # 12. A voyage recalled in its first half turns back before the partner: it returns in the
    # time it has already sailed, no trade happens, the cargo comes home, and the route is gone.
    city.add_to_storage("wheat", 50, "common")
    var recall_sink := ReportSink.new()
    recall_manager.voyage_settled.connect(recall_sink.receive)
    var first_recall: Dictionary = recall_manager.create_route(
            "partner_1", [_line("wheat", "sell", 10)])
    var first_recall_id := str(first_recall.route_id)
    recall_manager.advance(0.1)
    recall_manager.advance(60.0)
    var outbound_view: Dictionary = recall_manager.get_route_views()[0]
    check(str(outbound_view.get("phase", "")) == "outbound",
            "a voyage before the partner is in the outbound half")
    var treasury_before_recall: int = city.treasury
    recall_manager.remove_route(first_recall_id)
    var turning_view: Dictionary = recall_manager.get_route_views()[0]
    check(str(turning_view.get("state", "")) == "sailing"
            and bool(turning_view.get("recalled", false))
            and bool(turning_view.get("retiring", false))
            and str(turning_view.get("phase", "")) == "homeward",
            "a recall in the first half turns the voyage back and closes the route on arrival")
    check(absf(float(turning_view.get("remaining", 0.0)) - 60.0) < 0.01,
            "the way home takes as long as the vessel has already sailed: %s"
                    % str(turning_view.get("remaining", 0.0)))
    check(city.get_storage_amount("wheat") == 40,
            "the cargo of a vessel turned back stays on board until it docks")
    recall_manager.advance(59.0)
    check(not recall_manager.get_routes().is_empty(),
            "the vessel turned back is still on its way home")
    recall_manager.advance(2.0)
    check(recall_manager.get_routes().is_empty(),
            "the route of a vessel turned back is removed when it docks")
    check(city.get_storage_amount("wheat") == 50,
            "the cargo of a vessel turned back comes back into the warehouse")
    check(city.treasury == treasury_before_recall and recall_sink.reports.is_empty(),
            "a voyage turned back before the partner makes no deal")

    # 13. A vessel turned back after storms on the way home still brings its cargo home,
    # delayed by the repairs, and makes no deal.
    balance["foreign_base_incident_chance"] = 1.0
    var storm_back: Dictionary = recall_manager.create_route(
            "partner_1", [_line("wheat", "sell", 10)])
    var storm_back_id := str(storm_back.route_id)
    recall_manager.advance(0.1)
    recall_manager.advance(10.0)
    recall_manager.remove_route(storm_back_id)
    treasury_before_recall = city.treasury
    recall_manager.advance(300.0)
    check(recall_manager.get_routes().is_empty(),
            "a storm-delayed vessel turned back is removed after the arrival")
    check(city.get_storage_amount("wheat") == 50,
            "the cargo of a storm-delayed vessel turned back comes home")
    check(city.treasury == treasury_before_recall,
            "a vessel turned back makes no deal")
    check(recall_sink.reports.is_empty(), "a voyage turned back reports no trade")
    balance["foreign_base_incident_chance"] = 0.0

    # 14. A recall in the second half does not turn the vessel around: the voyage comes home,
    # the deal is settled, and the route is removed.
    city.add_to_storage("wheat", 50, "common")
    var home_recall: Dictionary = recall_manager.create_route(
            "partner_1", [_line("wheat", "sell", 10)])
    var home_recall_id := str(home_recall.route_id)
    recall_manager.advance(0.1)
    recall_manager.advance(200.0)
    var homeward_view: Dictionary = recall_manager.get_route_views()[0]
    check(str(homeward_view.get("phase", "")) == "homeward",
            "a voyage after the partner is in the homeward half")
    recall_manager.remove_route(home_recall_id)
    var pending_view: Dictionary = recall_manager.get_route_views()[0]
    check(str(pending_view.get("state", "")) == "sailing"
            and bool(pending_view.get("recalled", false))
            and bool(pending_view.get("retiring", false))
            and absf(float(pending_view.get("remaining", 0.0)) - 100.0) < 0.01,
            "a recall in the second half only closes the route on arrival: remaining %s"
                    % str(pending_view.get("remaining", 0.0)))
    treasury_before_recall = city.treasury
    recall_manager.advance(100.0)
    check(recall_manager.get_routes().is_empty(),
            "the route recalled in the second half is removed when the vessel arrives")
    check(city.treasury - treasury_before_recall == int(round(10 * price)),
            "the voyage recalled in the second half still sells its cargo at the partner")
    var home_report: Dictionary = recall_sink.reports[-1] if not recall_sink.reports.is_empty() else {}
    check(not home_report.is_empty() and int(home_report.get("incident_hits", -1)) == 0
            and int(home_report.get("revenue", 0)) == int(round(10 * price)),
            "the second-half recall still reports the settled voyage")

    # 15. A purchase voyage caught by a storm at every roll still delivers: the purchase is
    # paid at the partner and the goods reach the warehouse after the repairs.
    var storm_manager = trade_script.new()
    storm_manager.initialize(partners)
    storm_manager.set_slot_limit(1)
    var storm_sink := ReportSink.new()
    storm_manager.voyage_settled.connect(storm_sink.receive)
    balance["foreign_base_incident_chance"] = 1.0
    var buy_storm: Dictionary = storm_manager.create_route("partner_1", [_line("wheat", "buy", 10)])
    storm_manager.advance(0.1)
    var coins_before_storm: int = city.treasury
    var storage_before_storm: int = city.get_storage_amount("wheat")
    storm_manager.advance(480.0)
    balance["foreign_base_incident_chance"] = 0.0
    var expected_cost := int(round(10 * storm_manager.get_partner_sell_price("partner_1", "wheat")))
    check(city.treasury == coins_before_storm - expected_cost,
            "a storm-delayed voyage still pays for the purchase at the partner")
    check(city.get_storage_amount("wheat") == storage_before_storm + 10,
            "the bought goods of a storm-delayed voyage reach the warehouse")
    var storm_report: Dictionary = storm_sink.reports[-1] if not storm_sink.reports.is_empty() else {}
    check(not storm_report.is_empty() and int(storm_report.get("incident_hits", 0)) == 4
            and int(storm_report.get("cost", 0)) == expected_cost
            and not (storm_report.get("bought", {}) as Dictionary).is_empty(),
            "a storm-delayed voyage reports its stops with the settled purchase")

    # 16. Voyage effects (see CityData.get_voyage_effects): the effective incident chance,
    # the storm roll count and the duration under a supplied profession, and their clamps.
    balance["foreign_base_incident_chance"] = 0.2
    check(is_equal_approx(manager._effective_incident_chance({}), 0.2),
            "without effects the incident chance is the base chance")
    check(is_equal_approx(manager._effective_incident_chance({"voyage_incident_reduction": 0.1}), 0.1),
            "the incident reduction lowers the chance by its absolute value")
    check(is_equal_approx(manager._effective_incident_chance({"voyage_incident_reduction": 5.0}), 0.0),
            "the incident chance never drops below zero")
    check(manager._effective_incident_rolls({})
            == maxi(1, int(balance.get("foreign_incident_rolls", 4))),
            "without effects the voyage carries the balance number of storm rolls")
    check(manager._effective_incident_rolls({"voyage_incident_rolls_reduction": 2.0})
            == maxi(1, int(balance.get("foreign_incident_rolls", 4)) - 2),
            "the roll reduction cuts the storm rolls by its count")


    check(manager._effective_incident_rolls({"voyage_incident_rolls_reduction": 99.0}) == 1,
            "the storm rolls never drop below one")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}), 300.0),
            "without effects the duration is the partner's round trip")
    check(is_equal_approx(manager._effective_duration(partners.partner,
            {"voyage_time_reduction": 0.25}), 225.0),
            "the time reduction shortens the voyage by its fraction")
    check(manager._effective_duration(partners.partner, {"voyage_time_reduction": 2.0}) >= 1.0,
            "the duration never drops below one second")

    # 17. Astronomy (a technology, data/modifiers.json) adds its voyage reductions
    # on top of the consumption supply. The expectations come from its record.
    balance["foreign_base_incident_chance"] = 0.2
    var astro_storm := 0.0
    var astro_time := 0.0
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) != "astronomy":
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "voyage_incident_reduction":
                astro_storm += float(mod.get("value", 0)) / 100.0
            elif str(mod.get("target", "")) == "voyage_time_reduction":
                astro_time += float(mod.get("value", 0)) / 100.0
    check(astro_storm > 0.0 and astro_time > 0.0,
            "astronomy must carry both voyage reductions in data/modifiers.json")
    if astro_storm > 0.0 and astro_time > 0.0:
        var dry: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(dry.get("voyage_incident_reduction", 0.0)), 0.0)
                and is_equal_approx(float(dry.get("voyage_time_reduction", 0.0)), 0.0),
                "without astronomy there is no technology voyage effect (got: %s)" % str(dry))
        city.unlocked_technologies.append("astronomy")
        var tech_effects: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(tech_effects.get("voyage_incident_reduction", 0.0)), astro_storm)
                and is_equal_approx(float(tech_effects.get("voyage_time_reduction", 0.0)), astro_time),
                "astronomy adds its voyage reductions (got: %s)" % str(tech_effects))
        var astro_manager = trade_script.new()
        astro_manager.initialize(partners)
        astro_manager.set_slot_limit(1)
        city.add_to_storage("wheat", 20, "common")
        var astro_created: Dictionary = astro_manager.create_route(
                "partner_1", [_line("wheat", "sell", 5)])
        check(bool(astro_created.get("ok", false)), "a route is created under astronomy")
        if bool(astro_created.get("ok", false)):
            astro_manager.advance(0.1)
            var astro_route: Dictionary = astro_manager.get_route(str(astro_created.get("route_id", "")))
            check(is_equal_approx(float(astro_route.get("duration", 0.0)), 300.0 * (1.0 - astro_time)),
                    "the departure duration carries the astronomy time reduction")
            check(is_equal_approx(float(astro_route.get("incident_chance", -1.0)),
                    clampf(0.2 - astro_storm, 0.0, 1.0)),
                    "the departure incident chance carries the astronomy reduction")
        city.unlocked_technologies.erase("astronomy")

    # 18. The Compass (medieval, researched after Foreign Trade) cuts only the
    # incident chance. The expectation comes from its modifiers record, as in 17.
    var compass_storm := 0.0
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) != "compass":
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "voyage_incident_reduction":
                compass_storm += float(mod.get("value", 0)) / 100.0
    check(compass_storm > 0.0,
            "the compass must carry a voyage incident reduction in data/modifiers.json")
    if compass_storm > 0.0:
        city.unlocked_technologies.append("compass")
        var compass_effects: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(compass_effects.get("voyage_incident_reduction", 0.0)), compass_storm)
                and is_equal_approx(float(compass_effects.get("voyage_time_reduction", 0.0)), 0.0),
                "the compass adds only the incident reduction (got: %s)" % str(compass_effects))
        var compass_manager = trade_script.new()
        compass_manager.initialize(partners)
        compass_manager.set_slot_limit(1)
        city.add_to_storage("wheat", 20, "common")
        var compass_created: Dictionary = compass_manager.create_route(
                "partner_1", [_line("wheat", "sell", 5)])
        check(bool(compass_created.get("ok", false)), "a route is created under the compass")
        if bool(compass_created.get("ok", false)):
            compass_manager.advance(0.1)
            var compass_route: Dictionary = compass_manager.get_route(str(compass_created.get("route_id", "")))
            check(is_equal_approx(float(compass_route.get("duration", 0.0)), 300.0),
                    "the departure duration is unchanged under the compass")
            check(is_equal_approx(float(compass_route.get("incident_chance", -1.0)),
                    clampf(0.2 - compass_storm, 0.0, 1.0)),
                    "the departure incident chance carries the compass reduction")
        city.unlocked_technologies.erase("compass")

    # 19. Storm rolls over one voyage: with every roll hitting, the vessel sails the
    # duration in segments and stands under repair at each boundary — the progress
    # (elapsed) is frozen while the repair runs out, and the cargo arrives whole.
    var rolls_manager = trade_script.new()
    rolls_manager.initialize(partners)
    rolls_manager.set_slot_limit(1)
    var rolls_sink := ReportSink.new()
    rolls_manager.voyage_settled.connect(rolls_sink.receive)
    balance["foreign_base_incident_chance"] = 1.0
    var rolls_created: Dictionary = rolls_manager.create_route(
            "partner_1", [_line("wheat", "sell", 5)])
    check(bool(rolls_created.get("ok", false)), "a route is created for the storm rolls")
    if bool(rolls_created.get("ok", false)):
        rolls_manager.advance(0.1)
        var rolls_id := str(rolls_created.get("route_id", ""))
        var rolls_route: Dictionary = rolls_manager.get_route(rolls_id)
        var rolls_count: int = (rolls_route.get("incident_rolls", []) as Array).size()
        var stop: float = float(rolls_route.get("stop_duration", 0.0))
        check(rolls_count == maxi(1, int(balance.get("foreign_incident_rolls", 4)))
                and stop > 0.0,
                "the departure carries the balance number of storm rolls and a repair stop")
        rolls_manager.advance(75.0)
        var at_boundary: Dictionary = rolls_manager.get_route(rolls_id)
        check(int(at_boundary.get("incident_hits", 0)) == 1
                and float(at_boundary.get("repair_remaining", 0.0)) > 0.0
                and is_equal_approx(float(at_boundary.get("elapsed", 0.0)), 75.0),
                "the first storm stops the vessel at its boundary")
        rolls_manager.advance(stop * 0.5)
        var mid_repair: Dictionary = rolls_manager.get_route(rolls_id)
        check(is_equal_approx(float(mid_repair.get("elapsed", 0.0)), 75.0),
                "the sailing progress stands still under repair")
        rolls_manager.advance(stop * 0.5 + 345.0)
        var late_route: Dictionary = rolls_manager.get_route(rolls_id)
        check(int(late_route.get("incident_hits", 0)) == rolls_count,
                "every roll of the voyage was spent")
        rolls_manager.advance(stop + 30.0)
        check(not rolls_sink.reports.is_empty()
                and int(rolls_sink.reports[-1].get("incident_hits", 0)) == rolls_count,
                "the settled voyage reports all its storm stops")

    # 20. Joint-Stock Company: each trader runs one more route. The bonus comes
    # from its modifiers record.
    var stock_bonus := 0
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) != "joint_stock_company":
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "foreign_trade_slots_per_trader":
                stock_bonus += int(round(float(mod.get("value", 0))))
    check(stock_bonus > 0,
            "the joint-stock company must carry the slots-per-trader bonus in data/modifiers.json")
    var traders_before: int = city.foreign_trade_slots
    city.foreign_trade_slots = 2
    check(city.get_foreign_trade_slots() == 2,
            "without the company each trader runs one route")
    if stock_bonus > 0:
        city.unlocked_technologies.append("joint_stock_company")
        check(city.get_foreign_trade_slots() == 2 * (1 + stock_bonus),
                "the company adds its routes per trader (got: %d)" % city.get_foreign_trade_slots())
        city.unlocked_technologies.erase("joint_stock_company")
    city.foreign_trade_slots = traders_before
    balance["foreign_base_incident_chance"] = 0.0

    # 21. The modes of the partners and the harbor of the city.
    _set_sea_harbor("")
    check(not city.has_sea_harbor(), "without the harbor the city has no sea coast harbor")
    var gate_manager = trade_script.new()
    gate_manager.initialize(partners)
    gate_manager.set_slot_limit(1)
    city.add_to_storage("wheat", 100, "common")
    var refused: Dictionary = gate_manager.create_route("partner_1", [_line("wheat", "sell", 5)])
    check(not bool(refused.get("ok", true))
            and str(refused.get("message", "")) == "A sea partner needs a harbor on the sea coast.",
            "a sea partner is refused without a harbor on the sea coast")
    partners.partner["mode"] = "land"
    var land_created: Dictionary = gate_manager.create_route("partner_1", [_line("wheat", "sell", 5)])
    check(bool(land_created.get("ok", false)), "a land partner is open without any harbor")
    gate_manager.remove_route(str(land_created.get("route_id", "")))
    partners.partner["mode"] = "sea"
    _set_sea_harbor("harbor")
    check(city.has_sea_harbor(), "the harbor on the sea coast opens the sea partners")
    var sail_sink := ReportSink.new()
    gate_manager.voyage_settled.connect(sail_sink.receive)
    var sail_created: Dictionary = gate_manager.create_route("partner_1", [_line("wheat", "sell", 5)])
    check(bool(sail_created.get("ok", false)), "a sea route is created with the harbor")
    var sail_id := str(sail_created.get("route_id", ""))
    gate_manager.advance(0.1)
    check(str(gate_manager.get_route(sail_id).get("state", "")) == "sailing",
            "the sea route sails with the harbor")
    _set_sea_harbor("")
    gate_manager.advance(400.0)
    check(gate_manager.get_route(sail_id).is_empty(),
            "a sea route whose harbor is gone is removed when its voyage is over")
    check(sail_sink.reports.size() >= 2
            and not (sail_sink.reports[0].get("sold", {}) as Dictionary).is_empty()
            and str(sail_sink.reports[-1].get("closed", "")) == "no_harbor"
            and str(sail_sink.reports[-1].get("partner_name", "")) == "Testport"
            and str(sail_sink.reports[-1].get("mode", "")) == "sea",
            "the voyage in flight settles its trade, and then the route reports the lost harbor")
    _set_sea_harbor("harbor")
    city.remove_from_storage("wheat", city.get_storage_amount("wheat"))
    city.add_to_storage("wheat", 5, "common")
    var waiting_created: Dictionary = gate_manager.create_route("partner_1", [_line("wheat", "sell", 5)])
    check(bool(waiting_created.get("ok", false)), "a second sea route is created")
    var idle_id := str(waiting_created.get("route_id", ""))
    city.remove_from_storage("wheat", city.get_storage_amount("wheat"))
    gate_manager.advance(0.1)
    check(str(gate_manager.get_route(idle_id).get("state", "")) == "idle",
            "a sea route without stock waits in port")
    _set_sea_harbor("")
    gate_manager.advance(2.0)
    check(gate_manager.get_route(idle_id).is_empty(),
            "a sea route in port is removed at once when the harbor is gone")

    # 22. The voyage effects belong to the mode.
    _set_sea_harbor("harbor")
    city.unlocked_technologies.append("astronomy")
    city.unlocked_technologies.append("compass")
    partners.partner["mode"] = "land"
    var land_carrier: Dictionary = city.get_foreign_carrier("land")
    var land_factor := float(land_carrier.get("time_factor", 1.0))
    var land_incident := float(land_carrier.get("incident_chance_factor", 1.0))
    balance["foreign_base_incident_chance"] = 0.3
    var mode_manager = trade_script.new()
    mode_manager.initialize(partners)
    mode_manager.set_slot_limit(1)
    city.add_to_storage("wheat", 20, "common")
    var land_mode_created: Dictionary = mode_manager.create_route("partner_1",
            [_line("wheat", "sell", 5)])
    check(bool(land_mode_created.get("ok", false)),
            "a land route is created under the sea technologies")
    mode_manager.advance(0.1)
    var land_mode_route: Dictionary = mode_manager.get_route(
            str(land_mode_created.get("route_id", "")))
    check(is_equal_approx(float(land_mode_route.get("duration", 0.0)), 300.0 * land_factor),
            "the sea time reduction does not shorten a land voyage")
    check(is_equal_approx(float(land_mode_route.get("incident_chance", -1.0)),
            0.3 * land_incident),
            "the sea incident reduction does not calm a land voyage")
    partners.partner["mode"] = "sea"
    var sea_effects: Dictionary = city.get_voyage_effects("sea")
    var land_effects: Dictionary = city.get_voyage_effects("land")
    check(float(sea_effects.get("voyage_time_reduction", 0.0)) > 0.0
            and float(sea_effects.get("voyage_incident_reduction", 0.0)) > 0.0
            and is_equal_approx(float(land_effects.get("voyage_time_reduction", 0.0)), 0.0)
            and is_equal_approx(float(land_effects.get("voyage_incident_reduction", 0.0)), 0.0),
            "the sea technologies act on a sea voyage only")
    city.unlocked_technologies.erase("astronomy")
    city.unlocked_technologies.erase("compass")
    balance["foreign_base_incident_chance"] = 0.0

    _finish()


# A 3x3 map: the city's harbor stands on the coast of a sea hex.
func _add_sea_harbor_map() -> void:
    _map_stub = MapStub.new()
    _map_stub.name = "MainMap"
    _map_stub.map_rows = 3
    _map_stub.map_cols = 3
    _map_stub.tile_data = []
    for row in range(3):
        var line: Array = []
        for col in range(3):
            line.append({"terrain": "plain"})
        _map_stub.tile_data.append(line)
    _map_stub.tile_data[1][2]["terrain"] = "sea"
    _map_stub.tile_data[1][1]["improvement"] = "harbor"
    get_root().add_child(_map_stub)


# Puts the given improvement on the coastal hex of the stub map ("" clears it).
func _set_sea_harbor(improvement_id: String) -> void:
    _map_stub.tile_data[1][1]["improvement"] = improvement_id


func _line(product_id: String, direction: String, amount: int) -> Dictionary:
    return {"product_id": product_id, "direction": direction, "amount": amount}


func check(cond: bool, msg: String) -> void:
    if not cond:
        print("ASSERT FAILED: ", msg)
        _failed = true


func _finish() -> void:
    if _failed:
        print("FOREIGN TRADE TEST FAILED")
        quit(1)
    else:
        print("FOREIGN TRADE TEST OK")
        quit(0)

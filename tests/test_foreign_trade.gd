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
#   5. A lost voyage still sells its cargo and pays for its purchase at the partner, but the
#      bought goods never reach the warehouse.
#   6. The reputation counts the units traded.
#   7. The slot limit holds a route back.
#   8. The save round trip keeps the routes and the reputation.
#   9. The partner's prices follow the quality of the good and the modifiers of the city.
#  10. A new route waits while the leaving route of the trader is at sea.
#  11. A route in port is removed by a recall at once.
#  12. A recall in the first half turns the vessel back before the partner: it returns in the
#      time it has already sailed, no trade happens, the cargo comes home.
#  13. A vessel turned back can be lost on the way home: its cargo is lost, no trade happens.
#  14. A recall in the second half does not turn the vessel: the deal is settled and the route
#      is removed when it arrives.
#  15. A voyage lost on the way home still pays for its purchase, but the bought goods are lost.
#  16. Voyage effects: the loss chance and the duration under a supplied profession.
#  17. Astronomy adds its voyage reductions on top of the supply effects.
#  18. The Compass adds its loss reduction alone.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var trade_script = null
var _failed := false


# A stub of ForeignPartnerManager: one partner with a fixed pools and voyage time.
# Receives the voyage reports of the manager: a plain object, so the test does not depend on how
# a lambda captures an array.
class ReportSink extends RefCounted:
    var reports: Array = []

    func receive(report: Dictionary) -> void:
        reports.append(report)


class PartnerStub extends RefCounted:
    var partner := {
        "id": "partner_1",
        "voyage_minutes": 5.0,
        "sell_pool": ["wheat", "bread"],
        "buy_pool": ["wheat", "bread"],
    }

    func get_partner(partner_id: String) -> Dictionary:
        return partner if partner_id == "partner_1" else {}


func _initialize() -> void:
    WATCHDOG.arm(self)
    trade_script = load("res://scripts/foreign_trade_manager.gd")
    # The prices come from the data: it is loaded first, because loading replaces the balance.
    get_root().get_node("GameData").load_all_data()
    var balance: Dictionary = get_root().get_node("GameData").game_balance
    balance["foreign_base_loss_chance"] = 0.0
    balance["foreign_base_capacity"] = 100
    balance["foreign_reputation_units_per_level"] = 1000

    var city = get_root().get_node("CityData")
    city.world_seed = 777
    city.treasury = 1000000
    city.city_storage.clear()
    city.city_quality_detail.clear()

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
    # The loss chance is fixed at the departure, so the rigged chance for the SECOND
    # voyage (section 5) is set now: the first voyage sails under the 0.0 it was
    # loaded with, the next one leaves under 1.0.
    balance["foreign_base_loss_chance"] = 1.0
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
    var sold := not sale.is_empty() and not bool(sale.get("lost", true))
    check(sold and int(sale.get("revenue", 0)) > 0,
            "a sale is reported with its revenue: " + str(sink.reports))
    check(manager.get_reputation_units() == 20, "the sold units count for the reputation")

    # 5. A lost voyage is lost on the way home, after the deal at the partner: the sale is still
    # paid, and the bought goods never reach the city. This arrival uses the chance rigged
    # at its departure in section 3.
    coins_before = city.treasury
    manager.advance(300.0)
    check(city.treasury - coins_before == int(round(20 * price)),
            "a lost voyage still sells its cargo at the partner")
    check(manager.get_reputation_units() == 40,
            "a lost voyage counts the units traded at the partner")
    check(not sink.reports.is_empty() and bool(sink.reports[-1]["lost"])
            and int(sink.reports[-1].get("revenue", 0)) == int(round(20 * price)),
            "a lost voyage reports the loss with the settled sale")
    # The third voyage takes the 10 wheat that are left; the lost cargo of the second one is gone.
    check(city.get_storage_amount("wheat") == 0, "the cargo of a lost voyage is not returned")
    balance["foreign_base_loss_chance"] = 0.0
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
    balance["foreign_base_loss_chance"] = 0.0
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
    balance["foreign_base_loss_chance"] = 0.0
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

    # 13. A recalled vessel can still be lost on the way home: the cargo from the city is lost
    # and the route is removed, with no trade.
    balance["foreign_base_loss_chance"] = 1.0
    var lost_back: Dictionary = recall_manager.create_route(
            "partner_1", [_line("wheat", "sell", 10)])
    var lost_back_id := str(lost_back.route_id)
    recall_manager.advance(0.1)
    recall_manager.advance(50.0)
    recall_manager.remove_route(lost_back_id)
    treasury_before_recall = city.treasury
    recall_manager.advance(51.0)
    check(recall_manager.get_routes().is_empty(),
            "a lost vessel turned back is removed after the arrival")
    check(city.get_storage_amount("wheat") == 40,
            "the cargo of a lost vessel turned back is gone")
    check(city.treasury == treasury_before_recall, "a lost vessel turned back makes no deal")
    var lost_back_report: Dictionary = recall_sink.reports[-1] if not recall_sink.reports.is_empty() else {}
    check(not lost_back_report.is_empty() and bool(lost_back_report.get("lost", false))
            and int(lost_back_report.get("revenue", 0)) == 0
            and (lost_back_report.get("sold", {}) as Dictionary).is_empty(),
            "a lost vessel turned back reports the loss with no trade")
    balance["foreign_base_loss_chance"] = 0.0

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
    check(not home_report.is_empty() and not bool(home_report.get("lost", true))
            and int(home_report.get("revenue", 0)) == int(round(10 * price)),
            "the second-half recall still reports the settled voyage")

    # 15. A voyage lost on the way home still pays for its purchase, but the bought goods never
    # reach the city.
    var loss_manager = trade_script.new()
    loss_manager.initialize(partners)
    loss_manager.set_slot_limit(1)
    var loss_sink := ReportSink.new()
    loss_manager.voyage_settled.connect(loss_sink.receive)
    balance["foreign_base_loss_chance"] = 1.0
    var buy_lost: Dictionary = loss_manager.create_route("partner_1", [_line("wheat", "buy", 10)])
    var buy_lost_id := str(buy_lost.route_id)
    loss_manager.advance(0.1)
    loss_manager.advance(200.0)
    loss_manager.remove_route(buy_lost_id)
    var coins_before_lost: int = city.treasury
    var storage_before_lost: int = city.get_storage_amount("wheat")
    loss_manager.advance(100.0)
    var expected_cost := int(round(10 * loss_manager.get_partner_sell_price("partner_1", "wheat")))
    check(city.treasury == coins_before_lost - expected_cost,
            "a lost voyage still pays for the purchase at the partner")
    check(city.get_storage_amount("wheat") == storage_before_lost,
            "the bought goods of a lost voyage never reach the warehouse")
    var loss_report: Dictionary = loss_sink.reports[-1] if not loss_sink.reports.is_empty() else {}
    check(not loss_report.is_empty() and bool(loss_report.get("lost", false))
            and int(loss_report.get("cost", 0)) == expected_cost
            and not (loss_report.get("bought", {}) as Dictionary).is_empty(),
            "a lost voyage reports the purchase it paid for and lost")

    # 16. Voyage effects (see CityData.get_voyage_effects): the effective chance and
    # duration under a supplied profession, and their clamps.
    balance["foreign_base_loss_chance"] = 0.2
    check(is_equal_approx(manager._effective_loss_chance({}), 0.2),
            "without effects the loss chance is the base chance")
    check(is_equal_approx(manager._effective_loss_chance({"voyage_loss_reduction": 0.1}), 0.1),
            "the loss reduction lowers the chance by its absolute value")
    check(is_equal_approx(manager._effective_loss_chance({"voyage_loss_reduction": 5.0}), 0.0),
            "the loss chance never drops below zero")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}), 300.0),
            "without effects the duration is the partner's round trip")
    check(is_equal_approx(manager._effective_duration(partners.partner,
            {"voyage_time_reduction": 0.25}), 225.0),
            "the time reduction shortens the voyage by its fraction")
    check(manager._effective_duration(partners.partner, {"voyage_time_reduction": 2.0}) >= 1.0,
            "the duration never drops below one second")

    # 17. Astronomy (a technology, data/modifiers.json) adds its voyage reductions
    # on top of the consumption supply. The expectations come from its record.
    balance["foreign_base_loss_chance"] = 0.2
    var astro_loss := 0.0
    var astro_time := 0.0
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) != "astronomy":
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "voyage_loss_reduction":
                astro_loss += float(mod.get("value", 0)) / 100.0
            elif str(mod.get("target", "")) == "voyage_time_reduction":
                astro_time += float(mod.get("value", 0)) / 100.0
    check(astro_loss > 0.0 and astro_time > 0.0,
            "astronomy must carry both voyage reductions in data/modifiers.json")
    if astro_loss > 0.0 and astro_time > 0.0:
        var dry: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(dry.get("voyage_loss_reduction", 0.0)), 0.0)
                and is_equal_approx(float(dry.get("voyage_time_reduction", 0.0)), 0.0),
                "without astronomy there is no technology voyage effect (got: %s)" % str(dry))
        city.unlocked_technologies.append("astronomy")
        var tech_effects: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(tech_effects.get("voyage_loss_reduction", 0.0)), astro_loss)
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
            check(is_equal_approx(float(astro_route.get("loss_chance", -1.0)),
                    clampf(0.2 - astro_loss, 0.0, 1.0)),
                    "the departure loss chance carries the astronomy reduction")
        city.unlocked_technologies.erase("astronomy")

    # 18. The Compass (medieval, researched after Foreign Trade) cuts only the
    # loss chance. The expectation comes from its modifiers record, as in 17.
    var compass_loss := 0.0
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) != "compass":
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "voyage_loss_reduction":
                compass_loss += float(mod.get("value", 0)) / 100.0
    check(compass_loss > 0.0,
            "the compass must carry a voyage loss reduction in data/modifiers.json")
    if compass_loss > 0.0:
        city.unlocked_technologies.append("compass")
        var compass_effects: Dictionary = city.get_voyage_effects()
        check(is_equal_approx(float(compass_effects.get("voyage_loss_reduction", 0.0)), compass_loss)
                and is_equal_approx(float(compass_effects.get("voyage_time_reduction", 0.0)), 0.0),
                "the compass adds only the loss reduction (got: %s)" % str(compass_effects))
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
            check(is_equal_approx(float(compass_route.get("loss_chance", -1.0)),
                    clampf(0.2 - compass_loss, 0.0, 1.0)),
                    "the departure loss chance carries the compass reduction")
        city.unlocked_technologies.erase("compass")
    balance["foreign_base_loss_chance"] = 0.0

    _finish()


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

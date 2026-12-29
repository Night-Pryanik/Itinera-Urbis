# Headless test of the progression of the distant-trade vessels
# (see data/game_balance.json "foreign_vessels" and scripts/CityData.gd):
#   godot --headless --path . --script res://tests/test_foreign_vessels.gd
#
# Checks:
#   1. The data is a progression: every tier carries more and crosses faster than the previous
#      one, and its technology exists.
#   2. The city uses the highest tier whose technology is unlocked; the first tier is the baseline.
#   3. Cargo capacity and voyage duration follow the current vessel, and stacking with the
#      technology voyage effects (Astronomy) multiplies both factors.
#   4. A voyage fixes its vessel at departure: unlocking a new technology at sea does not change
#      the voyage already sailing, but the next departure uses the new hull.
#   5. The vessel of a voyage survives the save round trip.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

class PartnerStub extends RefCounted:
    var partner := {
        "id": "partner_1",
        "voyage_minutes": 5.0,
        "sell_pool": ["wheat"],
        "buy_pool": ["wheat"],
    }

    func get_partner(partner_id: String) -> Dictionary:
        return partner if partner_id == "partner_1" else {}


var _failed := false
var gdata = null
var city = null
var balance: Dictionary = {}


func _initialize() -> void:
    WATCHDOG.arm(self)
    gdata = get_root().get_node("GameData")
    city = get_root().get_node("CityData")
    gdata.load_all_data()
    balance = gdata.game_balance
    balance["foreign_base_incident_chance"] = 0.0
    city.world_seed = 777
    city.treasury = 1000000
    city.city_storage.clear()
    city.city_quality_detail.clear()
    city.unlocked_technologies.clear()

    var vessels: Array = balance.get("foreign_vessels", [])
    check(vessels.size() >= 2, "the balance declares a vessel progression")
    var previous_capacity := 0
    var previous_factor := 2.0
    for vessel in vessels:
        check(vessel is Dictionary, "a vessel is a record")
        var capacity := int(vessel.get("capacity", 0))
        var factor := clampf(float(vessel.get("time_factor", 0.0)), 0.01, 1.0)
        check(capacity > previous_capacity, "every vessel carries more than the previous one")
        check(factor < previous_factor, "every vessel crosses faster than the previous one")
        check(not str(vessel.get("name", "")).is_empty(), "every vessel has a name")
        check(_has_tech(str(vessel.get("tech", ""))),
                "every vessel is unlocked by an existing technology")
        previous_capacity = capacity
        previous_factor = factor

    var partners := PartnerStub.new()
    var manager = load("res://scripts/foreign_trade_manager.gd").new()
    manager.initialize(partners)
    manager.set_slot_limit(1)
    city.add_to_storage("wheat", 2000, "common")

    # 1. The baseline vessel (before any tier technology is unlocked).
    var first: Dictionary = city.get_foreign_vessel()
    var first_capacity := int(first.get("capacity", 100))
    var first_factor := float(first.get("time_factor", 1.0))
    check(first.get("tech", "") == "shipbuilding",
            "the first vessel is unlocked by Shipbuilding")
    check(is_equal_approx(first_factor, 1.0), "the first vessel sets the baseline voyage time")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}), 300.0),
            "the baseline partner round trip is unchanged")
    check(manager._check_lines(partners.partner, [_line("wheat", first_capacity)]).is_empty(),
            "the baseline cargo fits the first vessel")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", first_capacity + 1)]).is_empty(),
            "one unit over the baseline cargo is refused")
    var created: Dictionary = manager.create_route("partner_1", [_line("wheat", first_capacity)])
    check(bool(created.get("ok", false)), "the baseline route is created")
    manager.advance(0.1)
    var route: Dictionary = manager.get_route(str(created.get("route_id", "")))
    check(is_equal_approx(float(route.get("duration", 0.0)), 300.0)
            and str(route.get("vessel_id", "")) == str(first.get("id", "")),
            "the first voyage fixes the baseline vessel and duration")
    var views: Array = manager.get_route_views()
    check(not views.is_empty() and str((views[0] as Dictionary).get("vessel", ""))
            == str(first.get("name", "")),
            "the route view names the vessel that sails")

    # 2. The second tier: unlock while the first voyage is at sea.
    city.unlocked_technologies.append("merchant_hulls")
    var second: Dictionary = city.get_foreign_vessel()
    var second_capacity := int(second.get("capacity", 0))
    var second_factor := float(second.get("time_factor", 1.0))
    check(second.get("id", "") != first.get("id", "")
            and second_capacity > first_capacity and second_factor < first_factor,
            "Seagoing Hulls replaces the galley with a larger, faster hull")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}),
            300.0 * second_factor), "the second vessel shortens the voyage")
    check(manager._check_lines(partners.partner, [_line("wheat", second_capacity)]).is_empty(),
            "the second vessel's cargo fits")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", second_capacity + 1)]).is_empty(),
            "one unit over the second vessel's cargo is refused")
    check(is_equal_approx(float(manager.get_route(str(created.get("route_id", "")))
            .get("duration", 0.0)), 300.0),
            "a voyage already at sea keeps the hull and duration it departed with")
    check(str((manager.get_route_views()[0] as Dictionary).get("vessel", ""))
            == str(first.get("name", "")),
            "the sailing route still names its original vessel")

    # The next voyage after arrival uses the new vessel.
    manager.advance(300.0)
    route = manager.get_route(str(created.get("route_id", "")))
    check(is_equal_approx(float(route.get("duration", 0.0)), 300.0 * second_factor)
            and str(route.get("vessel_id", "")) == str(second.get("id", "")),
            "the next departure sails on the newly unlocked vessel")
    check(str((manager.get_route_views()[0] as Dictionary).get("vessel", ""))
            == str(second.get("name", "")),
            "the route view names the new vessel")

    # 3. The third tier and its stacking with the Astronomy voyage effect.
    city.unlocked_technologies.append("ocean_galleons")
    var third: Dictionary = city.get_foreign_vessel()
    var third_capacity := int(third.get("capacity", 0))
    var third_factor := float(third.get("time_factor", 1.0))
    check(third.get("id", "") != second.get("id", "")
            and third_capacity > second_capacity and third_factor < second_factor,
            "Ocean Galleons replaces the cog with a larger, faster hull")
    check(manager._check_lines(partners.partner, [_line("wheat", third_capacity)]).is_empty(),
            "the third vessel's cargo fits")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", third_capacity + 1)]).is_empty(),
            "one unit over the third vessel's cargo is refused")
    var third_manager = load("res://scripts/foreign_trade_manager.gd").new()
    third_manager.initialize(partners)
    third_manager.set_slot_limit(1)
    var third_created: Dictionary = third_manager.create_route(
            "partner_1", [_line("wheat", third_capacity)])
    check(bool(third_created.get("ok", false)), "the third-tier route is created")
    third_manager.advance(0.1)
    var third_route: Dictionary = third_manager.get_route(
            str(third_created.get("route_id", "")))
    check(is_equal_approx(float(third_route.get("duration", 0.0)), 300.0 * third_factor)
            and str(third_route.get("vessel_id", "")) == str(third.get("id", "")),
            "the third-tier departure applies its vessel's time factor")

    city.unlocked_technologies.append("astronomy")
    var effects: Dictionary = city.get_voyage_effects()
    var astro_time := clampf(float(effects.get("voyage_time_reduction", 0.0)), 0.0, 1.0)
    check(astro_time > 0.0, "Astronomy contributes a time reduction")
    check(is_equal_approx(manager._effective_duration(partners.partner, effects),
            300.0 * third_factor * (1.0 - astro_time)),
            "the vessel's time factor multiplies the technology voyage effects")

    # 4. The vessel of a voyage survives the save round trip.
    var saved: Dictionary = third_manager.serialize()
    var loaded = load("res://scripts/foreign_trade_manager.gd").new()
    loaded.initialize(partners)
    loaded.deserialize(saved)
    var restored: Dictionary = loaded.get_route(str(third_created.get("route_id", "")))
    check(str(restored.get("vessel_id", "")) == str(third.get("id", ""))
            and is_equal_approx(float(restored.get("duration", 0.0)), 300.0 * third_factor),
            "the save round trip keeps the vessel and duration of a voyage")

    # 5. The vessel names come from the localized balance records.
    var localization = get_root().get_node("LocalizationManager")
    localization.set_locale("ru")
    check(str(city.get_foreign_vessel().get("name", "")) == "Галеон"
            and str(manager._vessel_name("galley")) == "Галера"
            and str(manager._vessel_name("cog")) == "Когг",
            "the vessel names are translated from their contextual data entries")
    localization.set_locale("en")

    _finish()


func _has_tech(tech_id: String) -> bool:
    for tech in gdata.technologies:
        if tech is Dictionary and str(tech.get("id", "")) == tech_id:
            return true
    return false


func _line(product_id: String, amount: int) -> Dictionary:
    return {"product_id": product_id, "direction": "sell", "amount": amount}


func check(cond: bool, msg: String) -> void:
    if not cond:
        print("ASSERT FAILED: ", msg)
        _failed = true


func _finish() -> void:
    if _failed:
        print("FOREIGN VESSELS TEST FAILED")
        quit(1)
    else:
        print("FOREIGN VESSELS TEST OK")
        quit(0)

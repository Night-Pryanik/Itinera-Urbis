# Headless test of the progression of the distant-trade carriers
# (see data/game_balance.json "foreign_carriers" and scripts/CityData.gd):
#   godot --headless --path . --script res://tests/test_foreign_carriers.gd
#
# Checks:
#   1. The data is a progression within each mode: every tier carries more and moves faster
#      than the previous one of the same mode, and its technology exists (empty is the
#      baseline of the mode).
#   2. The city uses the highest tier of the mode whose technology is unlocked; the first
#      record of the mode is the baseline.
#   3. Cargo capacity and voyage duration follow the current carrier of the partner's mode,
#      and stack with the technology voyage effects (Astronomy).
#   4. A voyage fixes its carrier at departure: unlocking a new technology at sea does not
#      change the voyage already sailing, but the next departure uses the new carrier.
#   5. The carrier of a voyage survives the save round trip.
#   6. The land carrier is slower, carries less and meets trouble less often than the sea
#      one, and a land route uses it without any harbor.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

class PartnerStub extends RefCounted:
    var partner := {
        "id": "partner_1",
        "mode": "sea",
        "voyage_minutes": 5.0,
        "sell_pool": ["wheat"],
        "buy_pool": ["wheat"],
    }

    func get_partner(partner_id: String) -> Dictionary:
        return partner if partner_id == "partner_1" else {}


# A MainMap stub: the city has a harbor on the sea coast, so the sea partners are open.
class MapStub extends Node:
    var tile_data: Array = []
    var map_rows := 0
    var map_cols := 0


var _failed := false
var gdata = null
var city = null
var balance: Dictionary = {}


func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")


func _run() -> void:
    await process_frame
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

    _add_sea_harbor_map()

    var carriers: Array = balance.get("foreign_carriers", [])
    check(carriers.size() >= 3, "the balance declares a carrier progression")
    var previous_capacity := {}
    var previous_factor := {}
    var modes := {}
    for carrier in carriers:
        check(carrier is Dictionary, "a carrier is a record")
        var mode := str(carrier.get("mode", ""))
        check(mode == "sea" or mode == "land", "a carrier has a mode of sea or land")
        modes[mode] = true
        var capacity := int(carrier.get("capacity", 0))
        var factor := clampf(float(carrier.get("time_factor", 0.0)), 0.01, 10.0)
        check(capacity > int(previous_capacity.get(mode, 0)),
                "every carrier carries more than the previous one of its mode")
        check(factor < float(previous_factor.get(mode, INF)),
                "every carrier moves faster than the previous one of its mode")
        check(not str(carrier.get("name", "")).is_empty(), "every carrier has a name")
        var tech := str(carrier.get("tech", ""))
        check(tech.is_empty() or _has_tech(tech),
                "every carrier is unlocked by an existing technology or is a baseline")
        previous_capacity[mode] = capacity
        previous_factor[mode] = factor
    check(modes.has("sea") and modes.has("land"), "the balance has carriers of both modes")

    var partners := PartnerStub.new()
    var manager = load("res://scripts/foreign_trade_manager.gd").new()
    manager.initialize(partners)
    manager.set_slot_limit(1)
    city.add_to_storage("wheat", 2000, "common")

    # 1. The baseline carrier (before any tier technology is unlocked).
    var first: Dictionary = city.get_foreign_carrier("sea")
    var first_capacity := int(first.get("capacity", 100))
    var first_factor := float(first.get("time_factor", 1.0))
    check(first.get("tech", "") == "shipbuilding",
            "the first sea carrier is unlocked by Shipbuilding")
    check(is_equal_approx(first_factor, 1.0), "the first sea carrier sets the baseline voyage time")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}), 300.0),
            "the baseline partner round trip is unchanged")
    check(manager._check_lines(partners.partner, [_line("wheat", first_capacity)]).is_empty(),
            "the baseline cargo fits the first carrier")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", first_capacity + 1)]).is_empty(),
            "one unit over the baseline cargo is refused")
    var created: Dictionary = manager.create_route("partner_1", [_line("wheat", first_capacity)])
    check(bool(created.get("ok", false)), "the baseline route is created")
    manager.advance(0.1)
    var route: Dictionary = manager.get_route(str(created.get("route_id", "")))
    check(is_equal_approx(float(route.get("duration", 0.0)), 300.0)
            and str(route.get("carrier_id", "")) == str(first.get("id", "")),
            "the first voyage fixes the baseline carrier and duration")
    var views: Array = manager.get_route_views()
    check(not views.is_empty() and str((views[0] as Dictionary).get("carrier", ""))
            == str(first.get("name", "")),
            "the route view names the carrier that moves")

    # 2. The second tier: unlock while the first voyage is at sea.
    city.unlocked_technologies.append("merchant_hulls")
    var second: Dictionary = city.get_foreign_carrier("sea")
    var second_capacity := int(second.get("capacity", 0))
    var second_factor := float(second.get("time_factor", 1.0))
    check(second.get("id", "") != first.get("id", "")
            and second_capacity > first_capacity and second_factor < first_factor,
            "Seagoing Hulls replaces the galley with a larger, faster hull")
    check(is_equal_approx(manager._effective_duration(partners.partner, {}),
            300.0 * second_factor), "the second carrier shortens the voyage")
    check(manager._check_lines(partners.partner, [_line("wheat", second_capacity)]).is_empty(),
            "the second carrier's cargo fits")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", second_capacity + 1)]).is_empty(),
            "one unit over the second carrier's cargo is refused")
    check(is_equal_approx(float(manager.get_route(str(created.get("route_id", "")))
            .get("duration", 0.0)), 300.0),
            "a voyage already on its way keeps the carrier and duration it departed with")
    check(str((manager.get_route_views()[0] as Dictionary).get("carrier", ""))
            == str(first.get("name", "")),
            "the sailing route still names its original carrier")

    # The next voyage after arrival uses the new carrier.
    manager.advance(300.0)
    route = manager.get_route(str(created.get("route_id", "")))
    check(is_equal_approx(float(route.get("duration", 0.0)), 300.0 * second_factor)
            and str(route.get("carrier_id", "")) == str(second.get("id", "")),
            "the next departure uses the newly unlocked carrier")
    check(str((manager.get_route_views()[0] as Dictionary).get("carrier", ""))
            == str(second.get("name", "")),
            "the route view names the new carrier")

    # 3. The third tier and its stacking with the Astronomy voyage effect.
    city.unlocked_technologies.append("ocean_galleons")
    var third: Dictionary = city.get_foreign_carrier("sea")
    var third_capacity := int(third.get("capacity", 0))
    var third_factor := float(third.get("time_factor", 1.0))
    check(third.get("id", "") != second.get("id", "")
            and third_capacity > second_capacity and third_factor < second_factor,
            "Ocean Galleons replaces the cog with a larger, faster hull")
    check(manager._check_lines(partners.partner, [_line("wheat", third_capacity)]).is_empty(),
            "the third carrier's cargo fits")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", third_capacity + 1)]).is_empty(),
            "one unit over the third carrier's cargo is refused")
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
            and str(third_route.get("carrier_id", "")) == str(third.get("id", "")),
            "the third-tier departure applies its carrier's time factor")

    city.unlocked_technologies.append("astronomy")
    var effects: Dictionary = city.get_voyage_effects("sea")
    var astro_time := clampf(float(effects.get("voyage_time_reduction", 0.0)), 0.0, 1.0)
    check(astro_time > 0.0, "Astronomy contributes a time reduction to a sea voyage")
    check(is_equal_approx(manager._effective_duration(partners.partner, effects),
            300.0 * third_factor * (1.0 - astro_time)),
            "the carrier's time factor multiplies the technology voyage effects")
    var land_effects: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(land_effects.get("voyage_time_reduction", 0.0)), 0.0)
            and is_equal_approx(float(land_effects.get("voyage_incident_reduction", 0.0)), 0.0),
            "the sea technologies leave a land voyage without effects")

    # 4. The carrier of a voyage survives the save round trip.
    var saved: Dictionary = third_manager.serialize()
    var loaded = load("res://scripts/foreign_trade_manager.gd").new()
    loaded.initialize(partners)
    loaded.deserialize(saved)
    var restored: Dictionary = loaded.get_route(str(third_created.get("route_id", "")))
    check(str(restored.get("carrier_id", "")) == str(third.get("id", ""))
            and is_equal_approx(float(restored.get("duration", 0.0)), 300.0 * third_factor),
            "the save round trip keeps the carrier and duration of a voyage")

    # 5. The carrier names come from the localized balance records. The locale is switched
    # through the TranslationServer and the data is re-read, as the game does on a language
    # change: the watchdog pins the server locale to the source language on its own.
    TranslationServer.set_locale("ru")
    gdata.load_all_data()
    check(str(city.get_foreign_carrier("sea").get("name", "")) == "Галеон"
            and str(manager._carrier_name("galley", "sea")) == "Галера"
            and str(manager._carrier_name("cog", "sea")) == "Когг"
            and str(city.get_foreign_carrier("land").get("name", "")) == "Вьючный обоз",
            "the carrier names are translated from their contextual data entries")
    TranslationServer.set_locale("en")
    gdata.load_all_data()

    # 6. The land carrier: slower, smaller and safer than the sea one.
    var land: Dictionary = city.get_foreign_carrier("land")
    var land_capacity := int(land.get("capacity", 0))
    var land_factor := float(land.get("time_factor", 1.0))
    check(not land.is_empty() and str(land.get("tech", "")) == "",
            "the baseline land carrier needs no technology")
    check(land_capacity > 0 and land_capacity < first_capacity,
            "the land carrier carries less than the sea one")
    check(land_factor > 1.0, "the land carrier is slower than the partner's round trip")
    var land_incident := float(land.get("incident_chance_factor", 1.0))
    check(land_incident > 0.0 and land_incident < float(first.get("incident_chance_factor", 1.0)),
            "the land carrier meets trouble less often than the sea one")
    partners.partner["mode"] = "land"
    check(is_equal_approx(manager._effective_duration(partners.partner, {}), 300.0 * land_factor),
            "a land partner's voyage is scaled by the land carrier")
    check(manager._check_lines(partners.partner, [_line("wheat", land_capacity)]).is_empty(),
            "the land carrier's cargo fits")
    check(not manager._check_lines(partners.partner,
            [_line("wheat", land_capacity + 1)]).is_empty(),
            "one unit over the land carrier's cargo is refused")
    gdata.game_balance["foreign_base_incident_chance"] = 0.4
    check(is_equal_approx(manager._effective_incident_chance({}, "sea"), 0.4),
            "the sea carrier keeps the base incident chance")
    check(is_equal_approx(manager._effective_incident_chance({}, "land"), 0.4 * land_incident),
            "the land carrier scales the base incident chance down")
    gdata.game_balance["foreign_base_incident_chance"] = 0.0
    var land_manager = load("res://scripts/foreign_trade_manager.gd").new()
    land_manager.initialize(partners)
    land_manager.set_slot_limit(1)
    city.add_to_storage("wheat", land_capacity, "common")
    var land_created: Dictionary = land_manager.create_route("partner_1",
            [_line("wheat", land_capacity)])
    check(bool(land_created.get("ok", false)), "a land route is created")
    land_manager.advance(0.1)
    var land_route: Dictionary = land_manager.get_route(str(land_created.get("route_id", "")))
    check(is_equal_approx(float(land_route.get("duration", 0.0)), 300.0 * land_factor)
            and str(land_route.get("carrier_id", "")) == str(land.get("id", "")),
            "a land route is moved by the land carrier")
    check(str((land_manager.get_route_views()[0] as Dictionary).get("mode", "")) == "land"
            and str((land_manager.get_route_views()[0] as Dictionary).get("carrier", ""))
                    == str(land.get("name", "")),
            "the route view names the land mode and its carrier")

    _finish()


# A 3x3 map: the city's harbor stands on the coast of a sea hex.
func _add_sea_harbor_map() -> void:
    var map := MapStub.new()
    map.name = "MainMap"
    map.map_rows = 3
    map.map_cols = 3
    map.tile_data = []
    for row in range(3):
        var line: Array = []
        for col in range(3):
            line.append({"terrain": "plain"})
        map.tile_data.append(line)
    map.tile_data[1][2]["terrain"] = "sea"
    map.tile_data[1][1]["improvement"] = "harbor"
    get_root().add_child(map)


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
        print("FOREIGN CARRIERS TEST FAILED")
        quit(1)
    else:
        print("FOREIGN CARRIERS TEST OK")
        quit(0)

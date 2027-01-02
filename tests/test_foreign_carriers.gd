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
#   7. Horse Collar brings the horse wagon, Rolling Mill raises the cargo capacity of the
#      land carriers (a land-only capacity bonus).
#   8. The unlocked road level gives a land voyage its time and incident effects, fixed at
#      the departure; a sea voyage does not see the roads.
#   9. Vulcanization gives its time and incident effects to the wheeled, animal-drawn land
#      carrier only; the wheel-less pack train and the steam freight train do not get the
#      rubber tyres, and the sea is left alone.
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
    var city_row := 1
    var city_col := 1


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

    # 2. The second tier: unlock while the first voyage is at sea. The cog is a good of the
    # city, so the technology alone does not bring it: the ship must be in the warehouse.
    city.unlocked_technologies.append("merchant_hulls")
    check(str(city.get_foreign_carrier("sea").get("id", "")) == str(first.get("id", "")),
            "Seagoing Hulls without a cog in the warehouse leaves the galley in service")
    city.add_to_storage("cog", 10, "common")
    var second: Dictionary = city.get_foreign_carrier("sea")
    var second_capacity := int(second.get("capacity", 0))
    var second_factor := float(second.get("time_factor", 1.0))
    check(second.get("id", "") != first.get("id", "")
            and second_capacity > first_capacity and second_factor < first_factor,
            "Seagoing Hulls with a cog in the warehouse replaces the galley with a larger, faster hull")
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

    # The next voyage after arrival uses the new carrier and spends one unit of the cog.
    manager.advance(300.0)
    route = manager.get_route(str(created.get("route_id", "")))
    check(is_equal_approx(float(route.get("duration", 0.0)), 300.0 * second_factor)
            and str(route.get("carrier_id", "")) == str(second.get("id", "")),
            "the next departure uses the newly unlocked carrier")
    check(city.get_storage_amount("cog") == 9,
            "the departing cog puts one unit of its wear aside")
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

    # 7. The medieval land tier: Horse Collar brings the draft wagon; Rolling Mill raises the
    # cargo capacity of the land carriers (a land-only voyage capacity bonus). The wagon is a
    # good of the city, so the technology alone leaves the pack train in service.
    city.unlocked_technologies.append("horse_collar")
    check(str(city.get_foreign_carrier("land").get("id", "")) == str(land.get("id", "")),
            "Horse Collar without a draft wagon in the warehouse leaves the pack train in service")
    city.add_to_storage("draft_wagon", 10, "common")
    var wagon: Dictionary = city.get_foreign_carrier("land")
    var wagon_capacity := int(wagon.get("capacity", 0))
    var wagon_factor := float(wagon.get("time_factor", 1.0))
    check(str(wagon.get("id", "")) == "draft_wagon" and wagon_capacity > land_capacity
            and wagon_factor < land_factor,
            "Horse Collar with a draft wagon in the warehouse replaces the pack train with a larger, faster wagon")
    check(float(wagon.get("incident_chance_factor", 1.0)) > 0.0
            and float(wagon.get("incident_chance_factor", 1.0))
                    < float(first.get("incident_chance_factor", 1.0)),
            "the draft wagon meets trouble less often than a ship")
    check(int(city.get_foreign_carrier_capacity("land")) == wagon_capacity,
            "without the capacity bonus the land capacity is the carrier's own")
    city.unlocked_technologies.append("rolling_mill")
    var land_bonus := float(city.get_voyage_effects("land").get("voyage_capacity_bonus", 0.0))
    check(is_equal_approx(land_bonus, 0.25),
            "Rolling Mill adds a 25% capacity bonus to a land voyage")
    var boosted := int(city.get_foreign_carrier_capacity("land"))
    check(boosted == int(floor(wagon_capacity * 1.25)),
            "the capacity bonus raises the land carrier's cargo")
    check(int(city.get_foreign_carrier_capacity("sea")) == third_capacity,
            "the land capacity bonus leaves a sea carrier alone")
    var wagon_manager = load("res://scripts/foreign_trade_manager.gd").new()
    wagon_manager.initialize(partners)
    wagon_manager.set_slot_limit(1)
    check(wagon_manager._check_lines(partners.partner, [_line("wheat", boosted)]).is_empty(),
            "the boosted land cargo fits the lines")
    check(not wagon_manager._check_lines(partners.partner,
            [_line("wheat", boosted + 1)]).is_empty(),
            "one unit over the boosted land cargo is refused")
    city.add_to_storage("wheat", boosted, "common")
    var wagon_created: Dictionary = wagon_manager.create_route("partner_1",
            [_line("wheat", boosted)])
    check(bool(wagon_created.get("ok", false)), "a route with the boosted cargo is created")
    wagon_manager.advance(0.1)
    var wagon_route: Dictionary = wagon_manager.get_route(str(wagon_created.get("route_id", "")))
    check(is_equal_approx(float(wagon_route.get("duration", 0.0)), 300.0 * wagon_factor)
            and str(wagon_route.get("carrier_id", "")) == "draft_wagon",
            "a land route is moved by the draft wagon")
    check(city.get_storage_amount("draft_wagon") == 9,
            "the departing draft wagon puts one unit of its wear aside")
    TranslationServer.set_locale("ru")
    gdata.load_all_data()
    check(str(city.get_foreign_carrier("land").get("name", "")) == "Гужевая повозка",
            "the draft wagon name is translated from its contextual data entry")
    TranslationServer.set_locale("en")
    gdata.load_all_data()

    # 8. The road level the city has reached: the highest road level unlocked by the
    # technologies gives a land voyage its time and incident effects. The road does not have
    # to be built — the land voyage is abstract, like the rest of the distant trade.
    var road_levels: Array = gdata.get_road_levels()
    var trail_effects: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(trail_effects.get("voyage_time_reduction", 0.0)), 0.0)
            and is_equal_approx(float(trail_effects.get("voyage_incident_reduction", 0.0)), 0.0),
            "the trail gives a land voyage no road effect")
    city.unlocked_technologies.append(str(gdata.get_road_by_level(2).get("unlock_tech", "")))
    var cart_road: Dictionary = gdata.get_road_by_level(2)
    var cart_effects: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(cart_effects.get("voyage_time_reduction", 0.0)),
            float(cart_road.get("voyage_time_reduction", 0.0)))
            and is_equal_approx(float(cart_effects.get("voyage_incident_reduction", 0.0)),
                    float(cart_road.get("voyage_incident_reduction", 0.0))),
            "the unlocked cart road gives its time and incident effects to a land voyage")
    var slow_manager = load("res://scripts/foreign_trade_manager.gd").new()
    slow_manager.initialize(partners)
    slow_manager.set_slot_limit(1)
    city.add_to_storage("wheat", boosted, "common")
    var road_created: Dictionary = slow_manager.create_route("partner_1",
            [_line("wheat", boosted)])
    check(bool(road_created.get("ok", false)), "a land route under a cart road is created")
    slow_manager.advance(0.1)
    var cart_duration := 300.0 * wagon_factor \
            * (1.0 - float(cart_road.get("voyage_time_reduction", 0.0)))
    var road_route: Dictionary = slow_manager.get_route(str(road_created.get("route_id", "")))
    check(is_equal_approx(float(road_route.get("duration", 0.0)), cart_duration),
            "the departure fixes the road effect of the voyage")
    # The rest of the road levels are unlocked while the wagon is on the way.
    for level in range(3, road_levels.size() + 1):
        var unlock_tech := str(gdata.get_road_by_level(level).get("unlock_tech", ""))
        if not unlock_tech.is_empty():
            city.unlocked_technologies.append(unlock_tech)
    var best_level := int(road_levels.back())
    check(gdata.get_max_unlocked_road_level() == best_level,
            "the road level of the city is the highest unlocked one")
    var best_effects: Dictionary = city.get_voyage_effects("land")
    var best_time := float(best_effects.get("voyage_time_reduction", 0.0))
    var best_incident := float(best_effects.get("voyage_incident_reduction", 0.0))
    check(best_time > float(cart_road.get("voyage_time_reduction", 0.0))
            and best_incident > float(cart_road.get("voyage_incident_reduction", 0.0)),
            "a better road shortens a land voyage and makes it safer")
    check(is_equal_approx(wagon_manager._effective_duration(partners.partner, best_effects),
            300.0 * wagon_factor * (1.0 - best_time)),
            "the road time reduction multiplies the land carrier's duration")
    gdata.game_balance["foreign_base_incident_chance"] = 0.4
    check(is_equal_approx(wagon_manager._effective_incident_chance(best_effects, "land"),
            (0.4 - best_incident) * float(wagon.get("incident_chance_factor", 1.0))),
            "the road incident reduction cuts the land incident chance")
    gdata.game_balance["foreign_base_incident_chance"] = 0.0
    var sea_with_roads: Dictionary = city.get_voyage_effects("sea")
    check(is_equal_approx(float(sea_with_roads.get("voyage_incident_reduction", 0.0)),
            astro_time)
            and is_equal_approx(float(sea_with_roads.get("voyage_time_reduction", 0.0)),
                    astro_time),
            "the roads leave a sea voyage to its own technology effects")
    # The effects are fixed at the departure: a road level unlocked while the wagon is on the
    # way does not change the voyage already sailing, and the next departure takes the new road.
    slow_manager.advance(cart_duration)
    check(is_equal_approx(float(slow_manager.get_route(str(road_created.get("route_id", "")))
            .get("duration", 0.0)), cart_duration),
            "a road level unlocked on the way leaves the voyage on its way unchanged")
    city.add_to_storage("wheat", boosted, "common")
    slow_manager.advance(0.1)
    road_route = slow_manager.get_route(str(road_created.get("route_id", "")))
    check(is_equal_approx(float(road_route.get("duration", 0.0)),
            300.0 * wagon_factor * (1.0 - best_time)),
            "the next departure takes the newly unlocked road level")

    # 9. Vulcanization: solid rubber tyres need wheels. The wheeled horse wagon gets them,
    # the pack train (no wheels) and the steam freight train on iron rails do not, and the
    # sea is left alone.
    var before_vulcan: Dictionary = city.get_voyage_effects("land")
    var before_time := float(before_vulcan.get("voyage_time_reduction", 0.0))
    var before_incident := float(before_vulcan.get("voyage_incident_reduction", 0.0))
    var sea_before_vulcan: Dictionary = city.get_voyage_effects("sea")
    # While Horse Collar is not researched the land carrier stays the pack train, which has
    # no wheels: Vulcanization gives it nothing.
    city.unlocked_technologies.erase("horse_collar")
    if not city.unlocked_technologies.has("chemistry"):
        city.unlocked_technologies.append("chemistry")
    city.unlocked_technologies.append("vulcanization")
    check(str(city.get_foreign_carrier("land").get("id", "")) == "pack_train",
            "without Horse Collar the land carrier is the pack train")
    var pack_vulcan: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(pack_vulcan.get("voyage_time_reduction", 0.0)), before_time)
            and is_equal_approx(float(pack_vulcan.get("voyage_incident_reduction", 0.0)),
                    before_incident),
            "Vulcanization gives the wheel-less pack train nothing")
    city.unlocked_technologies.erase("vulcanization")
    city.unlocked_technologies.append("horse_collar")
    city.unlocked_technologies.append("vulcanization")
    var with_vulcan: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(with_vulcan.get("voyage_time_reduction", 0.0)) - before_time,
            0.06)
            and is_equal_approx(float(with_vulcan.get("voyage_incident_reduction", 0.0))
                    - before_incident, 0.02),
            "Vulcanization adds -6% time and -0.02 incident chance to the wheeled draft wagon")
    check(is_equal_approx(float(with_vulcan.get("voyage_capacity_bonus", 0.0)), 0.25),
            "Vulcanization leaves the cargo capacity bonus alone")
    check(is_equal_approx(wagon_manager._effective_duration(partners.partner, with_vulcan),
            300.0 * wagon_factor * (1.0 - before_time - 0.06)),
            "the rubber tyres shorten the draft wagon's voyage")
    gdata.game_balance["foreign_base_incident_chance"] = 0.4
    check(is_equal_approx(wagon_manager._effective_incident_chance(with_vulcan, "land"),
            (0.4 - before_incident - 0.02) * float(wagon.get("incident_chance_factor", 1.0))),
            "the rubber tyres cut the draft wagon's incident chance")
    gdata.game_balance["foreign_base_incident_chance"] = 0.0
    var sea_with_vulcan: Dictionary = city.get_voyage_effects("sea")
    check(is_equal_approx(float(sea_with_vulcan.get("voyage_time_reduction", 0.0)),
            float(sea_before_vulcan.get("voyage_time_reduction", 0.0)))
            and is_equal_approx(float(sea_with_vulcan.get("voyage_incident_reduction", 0.0)),
                    float(sea_before_vulcan.get("voyage_incident_reduction", 0.0))),
            "Vulcanization leaves a sea voyage alone")
    # The departure fixes the rubber tyres: the wagon on its way keeps its duration, and the
    # freight train unlocked later departs without the tyres' bonus.
    var vulcan_manager = load("res://scripts/foreign_trade_manager.gd").new()
    vulcan_manager.initialize(partners)
    vulcan_manager.set_slot_limit(1)
    city.add_to_storage("wheat", boosted, "common")
    var vulcan_created: Dictionary = vulcan_manager.create_route("partner_1",
            [_line("wheat", boosted)])
    check(bool(vulcan_created.get("ok", false)), "a land route with the rubber tyres is created")
    vulcan_manager.advance(0.1)
    var vulcan_duration := 300.0 * wagon_factor * (1.0 - before_time - 0.06)
    var vulcan_route: Dictionary = vulcan_manager.get_route(str(vulcan_created.get("route_id", "")))
    check(is_equal_approx(float(vulcan_route.get("duration", 0.0)), vulcan_duration),
            "the draft wagon's departure takes the rubber tyres' time reduction")
    city.unlocked_technologies.append("steam_power")
    var train: Dictionary = city.get_foreign_carrier("land")
    var train_factor := float(train.get("time_factor", 1.0))
    check(str(train.get("id", "")) == "freight_train",
            "Steam Power brings the freight train")
    var train_effects: Dictionary = city.get_voyage_effects("land")
    check(is_equal_approx(float(train_effects.get("voyage_time_reduction", 0.0)), before_time)
            and is_equal_approx(float(train_effects.get("voyage_incident_reduction", 0.0)),
                    before_incident),
            "the steam freight train does not get the rubber tyres' voyage effects")
    check(int(city.get_foreign_carrier_capacity("land"))
            == int(floor(float(train.get("capacity", 0)) * 1.25)),
            "the Rolling Mill capacity bonus still applies to the freight train")
    city.add_to_storage("wheat", boosted, "common")
    vulcan_manager.advance(vulcan_duration + 0.01)
    var train_route: Dictionary = vulcan_manager.get_route(str(vulcan_created.get("route_id", "")))
    check(is_equal_approx(float(train_route.get("duration", 0.0)),
            300.0 * train_factor * (1.0 - before_time))
            and str(train_route.get("carrier_id", "")) == "freight_train",
            "the next departure uses the freight train without the rubber tyres' bonus")

    # 10. The carrier good: a tier that is a good of the city (the cog, the draft wagon) is
    # used only while the warehouse holds one voyage's wear of the good, the baseline carrier
    # is always available and costs nothing, a completed voyage spends the wear, a voyage
    # recalled before the partner gives it back, and one good moves one route at a time.
    city.unlocked_technologies.clear()
    city.unlocked_technologies.append("shipbuilding")
    city.remove_from_storage("cog", city.get_storage_amount("cog"))
    city.remove_from_storage("draft_wagon", city.get_storage_amount("draft_wagon"))
    check(str(city.get_foreign_carrier("sea").get("id", "")) == "galley",
            "the baseline galley needs no carrier good")
    check(str(city.get_foreign_carrier("land").get("id", "")) == "pack_train",
            "the baseline pack train needs no carrier good")
    city.unlocked_technologies.append("merchant_hulls")
    check(str(city.get_foreign_carrier("sea").get("id", "")) == "galley",
            "without a cog in the warehouse the sea carrier stays the galley")
    city.unlocked_technologies.append("horse_collar")
    check(str(city.get_foreign_carrier("land").get("id", "")) == "pack_train",
            "without a draft wagon in the warehouse the land carrier stays the pack train")

    # A voyage recalled in the first half never reached the partner: the cog comes back whole.
    partners.partner["mode"] = "sea"
    city.add_to_storage("cog", 1, "common")
    check(str(city.get_foreign_carrier("sea").get("id", "")) == "cog",
            "one cog in the warehouse brings the cog carrier")
    city.add_to_storage("wheat", 500, "common")
    var recall_manager = load("res://scripts/foreign_trade_manager.gd").new()
    recall_manager.initialize(partners)
    recall_manager.set_slot_limit(1)
    var recall_created: Dictionary = recall_manager.create_route("partner_1", [_line("wheat", 180)])
    check(bool(recall_created.get("ok", false)), "a cog route is created")
    recall_manager.advance(0.1)
    check(city.get_storage_amount("cog") == 0,
            "the departing cog puts its wear aside for the voyage")
    check(str(city.get_foreign_carrier("sea").get("id", "")) == "galley",
            "the city sends the galley while its only cog is at sea")
    recall_manager.remove_route(str(recall_created.get("route_id", "")))
    recall_manager.advance(1000.0)
    check(city.get_storage_amount("cog") == 1 and recall_manager.get_routes().is_empty(),
            "a voyage recalled before the partner returns the cog whole")

    # One cog moves one route at a time: the second route falls back to the galley, and its
    # cargo is bounded by the galley's capacity even though the route was planned for the cog.
    city.add_to_storage("wheat", 500, "common")
    var pair_manager = load("res://scripts/foreign_trade_manager.gd").new()
    pair_manager.initialize(partners)
    pair_manager.set_slot_limit(2)
    var pair_first: Dictionary = pair_manager.create_route("partner_1", [_line("wheat", 180)])
    var pair_second: Dictionary = pair_manager.create_route("partner_1", [_line("wheat", 180)])
    check(bool(pair_first.get("ok", false)) and bool(pair_second.get("ok", false)),
            "two routes planned for the cog are created while one cog is in stock")
    pair_manager.advance(0.1)
    var first_route: Dictionary = pair_manager.get_route(str(pair_first.get("route_id", "")))
    var second_route: Dictionary = pair_manager.get_route(str(pair_second.get("route_id", "")))
    check(str(first_route.get("carrier_id", "")) == "cog"
            and int(first_route.get("capacity", 0)) == 180
            and int((first_route.get("cargo", {}) as Dictionary).get("wheat", 0)) == 180,
            "the one cog takes the first route with the cog's full cargo")
    check(str(second_route.get("carrier_id", "")) == "galley"
            and int(second_route.get("capacity", 0)) == 100
            and int((second_route.get("cargo", {}) as Dictionary).get("wheat", 0)) == 100,
            "the second route falls back to the galley and loads only the galley's cargo")
    check(city.get_storage_amount("cog") == 0,
            "the second route spends no cog that is not there")

    # A completed voyage spends the cog: the next departure of the route uses the galley.
    var done_manager = load("res://scripts/foreign_trade_manager.gd").new()
    done_manager.initialize(partners)
    done_manager.set_slot_limit(1)
    city.add_to_storage("cog", 1, "common")
    city.add_to_storage("wheat", 500, "common")
    var done_created: Dictionary = done_manager.create_route("partner_1", [_line("wheat", 180)])
    check(bool(done_created.get("ok", false)), "a second cog route is created")
    done_manager.advance(0.1)
    check(str(done_manager.get_route(str(done_created.get("route_id", ""))).get("carrier_id", "")) == "cog"
            and city.get_storage_amount("cog") == 0,
            "the cog route departs with the cog")
    done_manager.advance(300.0)
    var done_route: Dictionary = done_manager.get_route(str(done_created.get("route_id", "")))
    check(city.get_storage_amount("cog") == 0 and str(done_route.get("carrier_id", "")) == "galley"
            and int(done_route.get("capacity", 0)) == 100,
            "a completed voyage spends the cog and the next departure falls back to the galley")

    # The same for the land wagon: the pack train needs no good, the wagon spends its wear.
    partners.partner["mode"] = "land"
    city.add_to_storage("wheat", 500, "common")
    city.add_to_storage("draft_wagon", 1, "common")
    check(str(city.get_foreign_carrier("land").get("id", "")) == "draft_wagon",
            "one draft wagon in the warehouse brings the draft wagon carrier")
    var wagon_wear_manager = load("res://scripts/foreign_trade_manager.gd").new()
    wagon_wear_manager.initialize(partners)
    wagon_wear_manager.set_slot_limit(1)
    var wagon_wear_created: Dictionary = wagon_wear_manager.create_route("partner_1",
            [_line("wheat", 160)])
    check(bool(wagon_wear_created.get("ok", false)), "a draft wagon route is created")
    wagon_wear_manager.advance(0.1)
    var wagon_wear_route: Dictionary = wagon_wear_manager.get_route(
            str(wagon_wear_created.get("route_id", "")))
    check(str(wagon_wear_route.get("carrier_id", "")) == "draft_wagon"
            and int((wagon_wear_route.get("cargo", {}) as Dictionary).get("wheat", 0)) == 160
            and city.get_storage_amount("draft_wagon") == 0,
            "the draft wagon route departs with the wagon and puts its wear aside")
    check(str(city.get_foreign_carrier("land").get("id", "")) == "pack_train",
            "the land carrier falls back to the pack train while its only wagon is on the road")

    # 11. Local sea trade uses the best sea carrier available: the baseline galley gives the
    # base sea_trade_flow_rate, a better carrier scales the throughput of a sea route by its
    # throughput (capacity / time_factor) relative to the galley, and a carrier good must be
    # in the warehouse to serve, as in the distant trade.
    var mh = load("res://scripts/map_helpers.gd")
    city.unlocked_technologies.clear()
    city.unlocked_technologies.append("shipbuilding")
    city.remove_from_storage("cog", city.get_storage_amount("cog"))
    var base_rate := float(balance.get("sea_trade_flow_rate", 0.0))
    check(base_rate > 0.0 and is_equal_approx(float(mh.get_sea_trade_flow_rate()), base_rate),
            "the baseline galley sets the base local sea throughput")
    city.unlocked_technologies.append("merchant_hulls")
    check(is_equal_approx(float(mh.get_sea_trade_flow_rate()), base_rate),
            "Seagoing Hulls without a cog in stock keeps the galley throughput")
    city.add_to_storage("cog", 1, "common")
    check(is_equal_approx(float(mh.get_sea_trade_flow_rate()),
            base_rate * _carrier_throughput_mult("cog")),
            "a cog in the warehouse scales local sea throughput by the cog's throughput")
    city.unlocked_technologies.append("ocean_galleons")
    check(is_equal_approx(float(mh.get_sea_trade_flow_rate()),
            base_rate * _carrier_throughput_mult("galleon")),
            "Ocean Galleons raises local sea throughput to the galleon")
    city.unlocked_technologies.append("steam_power")
    check(is_equal_approx(float(mh.get_sea_trade_flow_rate()),
            base_rate * _carrier_throughput_mult("steamship")),
            "Steam Power raises local sea throughput to the steamship")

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


# The throughput of a sea carrier relative to the baseline sea carrier of the balance:
# (capacity / time_factor) of the carrier over that of the first sea record.
func _carrier_throughput_mult(carrier_id: String) -> float:
    var baseline: Dictionary = {}
    var carrier: Dictionary = {}
    for record in balance.get("foreign_carriers", []):
        if not (record is Dictionary) or str(record.get("mode", "")) != "sea":
            continue
        if baseline.is_empty():
            baseline = record
        if str(record.get("id", "")) == carrier_id:
            carrier = record
    if baseline.is_empty() or carrier.is_empty():
        return 1.0
    var base_throughput := float(baseline.get("capacity", 0.0)) / maxf(0.01, float(baseline.get("time_factor", 1.0)))
    if base_throughput <= 0.0:
        return 1.0
    return float(carrier.get("capacity", 0.0)) / maxf(0.01, float(carrier.get("time_factor", 1.0))) / base_throughput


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

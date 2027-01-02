# foreign_trade_manager.gd
# The routes to the foreign partners and their voyages (see docs/foreign_trade_design.md).
#
# A route is a standing deal with one partner: a list of lines, each a good with an amount and
# a direction. A line "sell" takes the good out of the city warehouse at the departure and sells
# it to the partner at the arrival; a line "buy" buys the good from the partner at the arrival
# and puts it into the warehouse. The sale lines and the purchase lines each have the full
# capacity of the carrier: the hold is emptied at the partner before the bought goods are loaded.
#
# The transport of a route is the mode of its partner ("sea" or "land"): the carrier, the
# voyage effects and the incident chance come from that mode. A sea partner is open only
# while the city has a harbor on the sea coast; a route to a sea partner whose harbor is gone
# finishes its voyage and is removed when the carrier is back in port.
#
# The carrier of a voyage is the best the city can send at the departure (CityData
# .get_foreign_carrier). A carrier that is a good of the city — the cog, the draft wagon —
# needs enough of that good in the warehouse for one voyage's wear and spends it when the
# voyage sails; the baseline carrier of the mode is always available and costs nothing. The
# wear is put aside at the departure, so the same ship does not move two routes at once, and
# a voyage recalled before the partner gives it back. The capacity of the voyage is fixed at
# the departure with its carrier, and the sale and purchase cargo of the voyage never
# exceeds it, even when the route was planned for a larger carrier.
#
# A voyage is a batch: nothing is settled while the carrier is on the way, and the whole result
# comes at the arrival. A round trip has two halves of equal length: the carrier goes to the
# partner (the first half) and comes home (the second half). Incidents hit a voyage several
# times over: each of the voyage's rolls (see _depart) may catch the carrier in trouble, and
# then it lies stopped under repair for a while — the progress stands still, but the cargo and
# the deal are never lost. The route goes on by itself, and the next voyage starts at once
# when a slot is free.
#
# A recall of a route in port removes it at once. A voyage in its first half turns back before
# the partner: it returns home in the time it has already sailed, no trade happens, and the
# route is removed when it docks. A voyage in its second half is not turned around: it is
# already on its way home, so the recall only closes the route after this voyage arrives.
#
# The number of routes that run at the same time is the slot limit: one slot per staffed
# market on the foreign market recipe (CityData.get_foreign_trade_slots). With no slot no route
# can be created. A route over the limit is retired: the voyage at sea completes, then the route
# is removed (see the design document).
#
# Routes and the reputation are saved with the game (serialize / deserialize). The incident
# rolls do not keep a random state: each is seeded from the world seed, the route, the number
# of its voyages and the roll, so a reload rolls the same weather.
class_name ForeignTradeManager
extends RefCounted

# Emitted when a voyage arrives and has something to report: an incident delay, a sale or a
# purchase. The report: {route_id, partner_name, mode, incident_hits, repair_time,
# sold {product: units}, bought {product: units}, revenue (coins in), cost (coins out)}.
# A route removed because its sea partner is no longer open reports {route_id, partner_name,
# mode, closed: "no_harbor"}.
signal voyage_settled(report: Dictionary)

# The bonus of the city's specialization on its purchases (CityData.SPEC_TRADE_BUY_PRICE).
const SPEC_TRADE_BUY_PRICE := "trade_buy_price"
const DIRECTION_SELL := "sell"
const DIRECTION_BUY := "buy"
const STATE_IDLE := "idle"
const STATE_SAILING := "sailing"
const PHASE_OUTBOUND := "outbound"
const PHASE_HOMEWARD := "homeward"
# How often advance refreshes the state of the sea harbor, in game seconds.
const HARBOR_CHECK_INTERVAL := 1.0

var _partners = null
var _routes: Array = []
var _route_counter := 0
var _reputation_units := 0
var _slot_limit := 0
var _sea_open := true
var _harbor_check_left := 0.0


# partners is the ForeignPartnerManager of the world.

# The autoloads are looked up at run time: a headless test compiles this script before the
# autoloads exist, and a bare GameData or CityData identifier would fail to compile there.
func _game_data():
    return (Engine.get_main_loop() as SceneTree).root.get_node("GameData")


func _city_data():
    return (Engine.get_main_loop() as SceneTree).root.get_node("CityData")

func initialize(partners) -> void:
    _partners = partners


func get_routes() -> Array:
    return _routes


func get_route(route_id: String) -> Dictionary:
    for route in _routes:
        if str(route.get("id", "")) == route_id:
            return route
    return {}


func get_reputation_units() -> int:
    return _reputation_units


# The level of reputation: one level for every foreign_reputation_units_per_level units.
func get_reputation_level() -> int:
    var per_level := maxi(1, _balance_int("foreign_reputation_units_per_level", 1000))
    return floori(float(_reputation_units) / float(per_level))


# The share by which the reputation moves the prices: positive means the partner pays more
# for what the city sells, and asks less for what the city buys.
func get_reputation_bonus() -> float:
    var step := float(_game_data().game_balance.get("foreign_reputation_price_step", 0.02))
    var cap := float(_game_data().game_balance.get("foreign_reputation_price_cap", 0.5))
    return minf(float(get_reputation_level()) * step, cap)


# Sets the number of slots. Routes over the limit are retired from the end of the list: an idle
# route is removed at once, a route at sea is removed when its voyage arrives.
func set_slot_limit(limit: int) -> void:
    _slot_limit = maxi(0, limit)
    var index := _routes.size() - 1
    while index >= _slot_limit and index >= 0:
        var route: Dictionary = _routes[index]
        if str(route["state"]) == STATE_SAILING:
            route["retiring"] = true
        else:
            _return_cargo(route)
            _routes.remove_at(index)
        index -= 1
    # A route kept at index >= the limit cannot depart; the list is pruned after the arrivals.


# Creates a route. lines is an Array of {product_id, direction, amount}. Returns
# {ok, message, route_id}; a refused route is not created.
func create_route(partner_id: String, lines: Array) -> Dictionary:
    var partner: Dictionary = _partners.get_partner(partner_id) if _partners != null else {}
    if partner.is_empty():
        return {"ok": false, "message": tr("Unknown partner."), "route_id": ""}
    var unavailable := get_partner_unavailable_reason(partner)
    if not unavailable.is_empty():
        return {"ok": false, "message": unavailable, "route_id": ""}
    # The check above read the harbor of the city directly, so the cached state is brought in
    # line with it: the new route must not be closed by the next advance as if the harbor were
    # still gone.
    _sea_open = _sea_partner_open()
    # The route takes the next position of the list, and the position is the slot (see
    # set_slot_limit). A route that is leaving still holds its position until it has arrived, so a
    # new route waits for it: the list is never longer than the slots.
    if _routes.size() >= _slot_limit:
        if _has_leaving_route():
            return {"ok": false, "route_id": "", "message":
                    tr("The trader's last route is still at sea: the next one starts after it.")}
        return {"ok": false, "route_id": "", "message":
                tr("No trader runs a foreign route: put a trader on the foreign trade recipe.")}
    var check := _check_lines(partner, lines)
    if not check.is_empty():
        return {"ok": false, "message": check, "route_id": ""}
    check = _check_departure_stock(lines)
    if not check.is_empty():
        return {"ok": false, "message": check, "route_id": ""}
    _route_counter += 1
    var route_id := "route_%d" % _route_counter
    _routes.append({
        "id": route_id,
        "partner_id": partner_id,
        "lines": _copy_lines(lines),
        "state": STATE_IDLE,
        "elapsed": 0.0,
        "duration": 0.0,
        "incident_chance": -1.0,
        "incident_rolls": [],
        "roll_index": 0,
        "repair_remaining": 0.0,
        "stop_duration": 0.0,
        "incident_hits": 0,
        "repair_time": 0.0,
        "cargo": {},
        "sailing_lines": [],
        "voyages_done": 0,
    })
    return {"ok": true, "message": "", "route_id": route_id}


# Replaces the lines of a route. A voyage on the sea keeps the lines it sailed with; the new
# lines are used from the next departure.
func update_route(route_id: String, lines: Array) -> Dictionary:
    var route := get_route(route_id)
    if route.is_empty():
        return {"ok": false, "message": tr("Unknown route.")}
    var partner: Dictionary = _partners.get_partner(str(route["partner_id"]))
    var check := _check_lines(partner, lines)
    if not check.is_empty():
        return {"ok": false, "message": check}
    route["lines"] = _copy_lines(lines)
    return {"ok": true, "message": ""}


# Recalls a route. A route in port is removed at once: its goods are not loaded yet. A voyage in
# its first half turns back before the partner: the carrier returns in the time it has already
# sailed, no trade happens, and the route is removed when it docks. A voyage in its second half
# is already on its way home, so the recall only closes the route after this voyage arrives.
func remove_route(route_id: String) -> void:
    for i in range(_routes.size()):
        var route: Dictionary = _routes[i]
        if str(route.get("id", "")) != route_id:
            continue
        if str(route.get("state", "")) != STATE_SAILING:
            _return_cargo(route)
            _routes.remove_at(i)
            return
        if bool(route.get("recalled", false)):
            return
        var elapsed := float(route.get("elapsed", 0.0))
        var duration := float(route.get("duration", 0.0))
        if elapsed < duration * 0.5:
            route["recalled"] = true
            route["turned_back"] = true
            route["retiring"] = true
            route["duration"] = maxf(elapsed * 2.0, elapsed)
        elif not bool(route.get("retiring", false)):
            route["recalled"] = true
            route["retiring"] = true
        return


# Advances the voyages by delta game seconds. Called on every frame, like the deliveries.
# An idle route is removed at once when its partner is no longer open (the sea harbor is
# gone); a voyage already on its way finishes and is removed on the frame it arrives.
func advance(delta: float) -> void:
    if delta <= 0.0:
        return
    # The harbor of the city is read from the map, so it is refreshed on a timer rather
    # than on every frame: a route closes within a second of the harbor's loss.
    _harbor_check_left -= delta
    if _harbor_check_left <= 0.0:
        _sea_open = _sea_partner_open()
        _harbor_check_left = HARBOR_CHECK_INTERVAL
    var index := 0
    while index < _routes.size():
        var route: Dictionary = _routes[index]
        if str(route["state"]) == STATE_SAILING:
            _advance_route(route, delta)
        if str(route["state"]) == STATE_IDLE:
            if bool(route.get("retiring", false)):
                _return_cargo(route)
                _routes.remove_at(index)
                continue
            if not _route_accessible(route):
                _return_cargo(route)
                _report_closed(route)
                _routes.remove_at(index)
                continue
            if _has_slot(index):
                _depart(route)
        index += 1


# Moves one sailing route by delta seconds. The sailing progress (elapsed) advances toward
# the duration; at each roll's boundary the precomputed incident roll is spent: a hit stops the
# carrier under repair for the stop duration (the progress stands still while the repair time
# runs out), then the sailing resumes. A hit on the last boundary repairs in the partner's
# port before the arrival settles the voyage.
func _advance_route(route: Dictionary, delta: float) -> void:
    var left := delta
    var duration := float(route["duration"])
    var rolls: Array = route.get("incident_rolls", [])
    while left > 0.0:
        var repair := float(route.get("repair_remaining", 0.0))
        if repair > 0.0:
            var spent := minf(left, repair)
            route["repair_remaining"] = repair - spent
            route["repair_time"] = float(route.get("repair_time", 0.0)) + spent
            left -= spent
            continue
        var roll_index := int(route.get("roll_index", 0))
        var target := duration
        if roll_index < rolls.size():
            target = duration * float(roll_index + 1) / float(rolls.size())
        var distance := target - float(route["elapsed"])
        if distance > left:
            route["elapsed"] = float(route["elapsed"]) + left
            left = 0.0
            break
        # A recall may have shortened the duration so the elapsed is already past this
        # boundary: the roll is spent now, without moving the progress back.
        if distance > 0.0:
            route["elapsed"] = target
            left -= distance
        if roll_index < rolls.size():
            route["roll_index"] = roll_index + 1
            if bool(rolls[roll_index]):
                route["incident_hits"] = int(route.get("incident_hits", 0)) + 1
                route["repair_remaining"] = float(route.get("stop_duration", 0.0))
                continue
        if float(route["elapsed"]) >= duration and int(route.get("roll_index", 0)) >= rolls.size() \
                and float(route.get("repair_remaining", 0.0)) <= 0.0:
            _arrive(route)
            return
    # The last repair may have run out exactly as the delta did: the carrier is at the partner
    # all the same, so the voyage settles now instead of one tick later.
    if float(route["elapsed"]) >= duration and int(route.get("roll_index", 0)) >= rolls.size() \
            and float(route.get("repair_remaining", 0.0)) <= 0.0:
        _arrive(route)


# True when the route may run now: its partner is open to the city. A route whose partner is
# gone from the list is not judged here (it is left as it is). The state of the sea harbor
# is the one refreshed by advance.
func _route_accessible(route: Dictionary) -> bool:
    var partner: Dictionary = _partners.get_partner(str(route["partner_id"])) if _partners != null else {}
    if partner.is_empty():
        return true
    return _partner_mode(partner) != ForeignPartnerManager.MODE_SEA or _sea_open


# Tells the city that a route was removed because its partner is no longer open.
func _report_closed(route: Dictionary) -> void:
    var partner: Dictionary = _partners.get_partner(str(route["partner_id"])) if _partners != null else {}
    voyage_settled.emit({
        "route_id": str(route["id"]),
        "partner_name": str(partner.get("name", "")),
        "mode": _partner_mode(partner),
        "closed": "no_harbor",
    })


# Whether the city may trade with the partner now. A land partner is always open; a sea
# partner only while the city has a harbor on the sea coast.
func is_partner_accessible(partner: Dictionary) -> bool:
    return get_partner_unavailable_reason(partner).is_empty()


# Why the partner is closed to the city now, or an empty string when it is open.
func get_partner_unavailable_reason(partner: Dictionary) -> String:
    if _partner_mode(partner) != ForeignPartnerManager.MODE_SEA:
        return ""
    if _sea_partner_open():
        return ""
    return tr("A sea partner needs a harbor on the sea coast.")


# Whether the city has a harbor on the sea coast now (CityData.has_sea_harbor).
func _sea_partner_open() -> bool:
    var city_data = _city_data()
    if city_data != null and city_data.has_method("has_sea_harbor"):
        return city_data.has_sea_harbor()
    return true


# The mode of the partner: "sea" or "land".
func _partner_mode(partner: Dictionary) -> String:
    return str(partner.get("mode", ForeignPartnerManager.MODE_SEA))


# True when a route is on its way out: it still holds a position and blocks the next one.
func _has_leaving_route() -> bool:
    for route in _routes:
        if route.get("retiring", false):
            return true
    return false


# --- The voyage ----------------------------------------------------------------------------------

func _depart(route: Dictionary) -> void:
    var partner: Dictionary = _partners.get_partner(str(route["partner_id"]))
    if partner.is_empty():
        return
    var city_data = _city_data()
    var has_sale_line := false
    var available_cargo := 0
    for line in route["lines"]:
        if str(line["direction"]) != DIRECTION_SELL:
            continue
        has_sale_line = true
        var product_id := str(line["product_id"])
        available_cargo += mini(int(line["amount"]), city_data.get_storage_amount(product_id))
    # A configured sale route waits for stock rather than sailing with no cargo to sell.
    if has_sale_line and available_cargo <= 0:
        return
    var mode := _partner_mode(partner)
    var carrier := _carrier(mode)
    # The capacity is fixed at the departure with the carrier, before its wear is put aside:
    # a route planned for a larger carrier than the one that sails loads only what the
    # carrier of the voyage can take.
    var capacity := _effective_capacity(mode)
    _spend_carrier(str(carrier.get("id", "")))
    var cargo: Dictionary = {}
    var loaded := 0
    for line in route["lines"]:
        if str(line["direction"]) != DIRECTION_SELL:
            continue
        var room := capacity - loaded
        if room <= 0:
            break
        var product_id := str(line["product_id"])
        var amount := mini(mini(int(line["amount"]), city_data.get_storage_amount(product_id)), room)
        if amount <= 0:
            continue
        city_data.remove_from_storage(product_id, amount)
        cargo[product_id] = amount
        loaded += amount
    route["cargo"] = cargo
    # The voyage settles by the lines it sailed with, even if the route is changed at sea.
    route["sailing_lines"] = _copy_lines(route["lines"])
    route["state"] = STATE_SAILING
    route["elapsed"] = 0.0
    route["carrier_id"] = str(carrier.get("id", ""))
    route["capacity"] = capacity
    # The supply effects are fixed at departure, like the duration: the supply may
    # run out while the carrier is on the way, but it has already left.
    var effects := _voyage_effects(mode)
    route["duration"] = _effective_duration(partner, effects)
    route["incident_chance"] = _effective_incident_chance(effects, mode)
    route["stop_duration"] = _repair_stop_duration(float(route["duration"]))
    route["incident_rolls"] = _roll_incidents(str(route["id"]), int(route["voyages_done"]),
            _effective_incident_rolls(effects), float(route["incident_chance"]))
    route["roll_index"] = 0
    route["repair_remaining"] = 0.0
    route["incident_hits"] = 0
    route["repair_time"] = 0.0


func _arrive(route: Dictionary) -> void:
    route["state"] = STATE_IDLE
    route["elapsed"] = 0.0
    var voyage_number := int(route["voyages_done"])
    route["voyages_done"] = voyage_number + 1
    var cargo: Dictionary = route["cargo"]
    route["cargo"] = {}
    var partner: Dictionary = _partners.get_partner(str(route["partner_id"]))
    var report := {
        "route_id": str(route["id"]),
        "partner_name": str(partner.get("name", "")),
        "mode": _partner_mode(partner),
        "incident_hits": int(route.get("incident_hits", 0)),
        "repair_time": float(route.get("repair_time", 0.0)),
        "sold": {},
        "bought": {},
        "revenue": 0,
        "cost": 0,
    }
    # A carrier recalled in the first half never reached the partner: no trade happens, and the
    # cargo loaded from the city comes back (incidents on the way home only delayed it).
    if bool(route.get("turned_back", false)):
        route["turned_back"] = false
        route["recalled"] = false
        for product_id in cargo:
            _city_data().add_to_storage(str(product_id), int(cargo[product_id]), "common")
        _return_carrier(str(route.get("carrier_id", "")))
        return
    route["recalled"] = false
    # The deal is made at the partner before the return leg: the sale and the purchase count
    # even when incidents delayed the carrier, and the bought goods always reach the city.
    var units := 0
    var sold_units: Dictionary = {}
    var bought_units: Dictionary = {}
    var revenue_total := 0
    var cost_total := 0
    var lines: Array = route.get("sailing_lines", [])
    # The sale comes first, so the coins it brings can pay for the purchases of the same voyage.
    for line in lines:
        if str(line["direction"]) != DIRECTION_SELL:
            continue
        var product_id := str(line["product_id"])
        var sold := int(cargo.get(product_id, 0))
        if sold <= 0 or not _partner_buys(partner, product_id):
            continue
        var revenue := int(round(sold * _partner_buy_price(partner, product_id)))
        _city_data().add_treasury(revenue)
        sold_units[product_id] = sold
        revenue_total += revenue
        units += sold
    var capacity := int(route.get("capacity", 0))
    if capacity <= 0:
        capacity = _effective_capacity(_partner_mode(partner))
    var bought_total := 0
    for line in lines:
        if str(line["direction"]) != DIRECTION_BUY:
            continue
        var room := capacity - bought_total
        if room <= 0:
            break
        var product_id := str(line["product_id"])
        var amount := mini(int(line["amount"]), room)
        if amount <= 0 or not _partner_sells(partner, product_id):
            continue
        var cost := int(round(amount * _partner_sell_price(partner, product_id)))
        if not _city_data().spend_treasury(cost):
            continue
        bought_units[product_id] = amount
        cost_total += cost
        units += amount
        bought_total += amount
        _city_data().add_to_storage(product_id, amount, "common")
    _reputation_units += units
    report["sold"] = sold_units
    report["bought"] = bought_units
    report["revenue"] = revenue_total
    report["cost"] = cost_total
    if int(report["incident_hits"]) > 0 or not sold_units.is_empty() \
            or not bought_units.is_empty():
        voyage_settled.emit(report)


# The routes as the interface shows them: one dictionary per route, in the shape of a deal row.
# progress is the share of the voyage at sea (0 when the route is in port; it stands still while
# the carrier lies under repair after an incident, see repairing), remaining the seconds left of it
# (the sailing left plus the repair still running), phase the half of the voyage ("outbound"
# before the partner, "homeward" after the turn or after a recall), incident_hits how many
# incidents have caught the carrier on this voyage so far. summary is the cargo of the route as a
# line of text: the lines of the voyage at sea (the sale goods with the amounts actually
# loaded, the purchase lines it will settle by), or the planned lines of a route in port.
func get_route_views() -> Array:
    var views: Array = []
    for route in _routes:
        var partner: Dictionary = {}
        if _partners != null:
            partner = _partners.get_partner(str(route["partner_id"]))
        var sailing := str(route["state"]) == STATE_SAILING
        var duration := float(route["duration"])
        var progress := 0.0
        var remaining := 0.0
        if sailing and duration > 0.0:
            progress = clampf(float(route["elapsed"]) / duration, 0.0, 1.0)
            remaining = maxf(0.0, duration - float(route["elapsed"])) \
                    + float(route.get("repair_remaining", 0.0))
        var phase := ""
        if sailing:
            phase = _phase_of(route)
        var carrier_id := str(route.get("carrier_id", ""))
        var mode := _partner_mode(partner)
        views.append({
            "kind": "route",
            "id": str(route["id"]),
            "name": str(partner.get("name", "")),
            "mode": mode,
            "carrier": _carrier_name(carrier_id, mode),
            "type": "route",
            "price": 0,
            "state": str(route["state"]),
            "progress": progress,
            "remaining": remaining,
            "phase": phase,
            "retiring": bool(route.get("retiring", false)),
            "recalled": bool(route.get("recalled", false)),
            "repairing": float(route.get("repair_remaining", 0.0)) > 0.0,
            "incident_hits": int(route.get("incident_hits", 0)),
            "summary": _lines_summary(_route_cargo_lines(route)),
        })
    return views


# The half of the voyage the carrier is in: "outbound" before it reaches the partner, "homeward"
# after the turn. A recalled voyage is always homeward.
func _phase_of(route: Dictionary) -> String:
    if bool(route.get("turned_back", false)):
        return PHASE_HOMEWARD
    if float(route.get("elapsed", 0.0)) < float(route.get("duration", 0.0)) * 0.5:
        return PHASE_OUTBOUND
    return PHASE_HOMEWARD


# The lines the route carries now. A voyage at sea keeps the lines it sailed with, and its sale
# goods are counted by what was actually loaded: the city stock may have been short of the line.
# A route in port carries nothing yet, so its planned lines are shown.
func _route_cargo_lines(route: Dictionary) -> Array:
    if str(route["state"]) != STATE_SAILING:
        return route.get("lines", [])
    var cargo: Dictionary = route.get("cargo", {})
    var result: Array = []
    for line in route.get("sailing_lines", []):
        var product_id := str(line["product_id"])
        if str(line["direction"]) == DIRECTION_SELL:
            var loaded := int(cargo.get(product_id, 0))
            if loaded <= 0:
                continue
            result.append({"product_id": product_id, "direction": DIRECTION_SELL, "amount": loaded})
        else:
            result.append(line)
    return result


func _lines_summary(lines: Array) -> String:
    var parts: Array = []
    for line in lines:
        var good := str(_game_data().get_product_name(str(line["product_id"])))
        var amount := int(line["amount"])
        if str(line["direction"]) == DIRECTION_SELL:
            parts.append(tr("Sell to partner: %s × %d") % [good, amount])
        else:
            parts.append(tr("Buy from partner: %s × %d") % [good, amount])
    return "; ".join(PackedStringArray(parts))


func _has_slot(index: int) -> bool:
    return index < _slot_limit


func _return_cargo(route: Dictionary) -> void:
    var cargo: Dictionary = route.get("cargo", {})
    for product_id in cargo:
        _city_data().add_to_storage(str(product_id), int(cargo[product_id]), "common")
    route["cargo"] = {}


# The carrier that moves the routes of one mode now (CityData.get_foreign_carrier). The
# balance table holds the progression of carriers of each mode; an empty result means a
# test without loaded data.
func _carrier(mode: String) -> Dictionary:
    var city_data = _city_data()
    if city_data != null and city_data.has_method("get_foreign_carrier"):
        var carrier = city_data.get_foreign_carrier(mode)
        if carrier is Dictionary:
            return carrier
    return {}


# The localized name of a carrier by id; an empty id names the carrier of the mode now.
func _carrier_name(carrier_id: String, mode: String) -> String:
    if carrier_id.is_empty():
        return str(_carrier(mode).get("name", ""))
    var carriers = _game_data().game_balance.get("foreign_carriers", [])
    if carriers is Array:
        for carrier in carriers:
            if carrier is Dictionary and str(carrier.get("id", "")) == carrier_id:
                return str(carrier.get("name", ""))
    return ""


# The carrier good and the wear of one completed voyage of the carrier: {item, amount}
# from the carrier record of the balance (CityData.get_foreign_carrier_record). Empty for
# a carrier that is not a good of the city — the baseline of its mode.
func _carrier_wear(carrier_id: String) -> Dictionary:
    var city_data = _city_data()
    if carrier_id.is_empty() or city_data == null \
            or not city_data.has_method("get_foreign_carrier_record"):
        return {}
    var record: Dictionary = city_data.get_foreign_carrier_record(carrier_id)
    var item := str(record.get("item", ""))
    if item.is_empty():
        return {}
    return {"item": item, "amount": maxi(1, int(record.get("wear", 1)))}


# Puts aside the wear of the carrier good when the voyage sails: the ship or the wagon is
# out of the warehouse for the voyage, so no other route can send it at the same time.
func _spend_carrier(carrier_id: String) -> void:
    var wear := _carrier_wear(carrier_id)
    if wear.is_empty():
        return
    var item := str(wear["item"])
    var amount := mini(int(wear["amount"]), _city_data().get_storage_amount(item))
    if amount > 0:
        _city_data().remove_from_storage(item, amount)


# Gives the wear of the carrier back: a voyage recalled before the partner never made its
# trade and returns the ship or the wagon whole.
func _return_carrier(carrier_id: String) -> void:
    var wear := _carrier_wear(carrier_id)
    if wear.is_empty():
        return
    _city_data().add_to_storage(str(wear["item"]), int(wear["amount"]), "common")


# The voyage effects of the city for one mode (CityData.get_voyage_effects):
# { "voyage_incident_reduction": float, "voyage_time_reduction": float,
# "voyage_incident_rolls_reduction": float, "voyage_capacity_bonus": float }. Empty when
# the city has no such supply (or no WorkerManager to report it).
func _voyage_effects(mode: String) -> Dictionary:
    var city_data = _city_data()
    if city_data != null and city_data.has_method("get_voyage_effects"):
        var effects = city_data.get_voyage_effects(mode)
        if effects is Dictionary:
            return effects
    return {}


# The cargo capacity of the carrier of one mode per direction of a voyage, with the
# voyage capacity bonus of the city already applied (CityData.get_foreign_carrier_capacity).
func _effective_capacity(mode: String) -> int:
    var city_data = _city_data()
    if city_data != null and city_data.has_method("get_foreign_carrier_capacity"):
        return maxi(1, int(city_data.get_foreign_carrier_capacity(mode)))
    return maxi(1, int(_carrier(mode).get("capacity", 100)))


# The chance that one incident roll of a voyage catches the carrier under the given effects
# and the carrier of the mode: the balance base chance less the absolute reduction, scaled
# by the carrier's incident_chance_factor (a land carrier meets trouble less often),
# clamped to a probability.
func _effective_incident_chance(effects: Dictionary, mode: String = ForeignPartnerManager.MODE_SEA) -> float:
    var base := float(_game_data().game_balance.get("foreign_base_incident_chance", 0.35))
    var reduction := clampf(float(effects.get("voyage_incident_reduction", 0.0)), 0.0, 1.0)
    var factor := clampf(float(_carrier(mode).get("incident_chance_factor", 1.0)), 0.0, 1.0)
    return clampf((base - reduction) * factor, 0.0, 1.0)


# The number of incident rolls of a voyage under the given effects: the balance count less
# the technology roll reduction (forecasts that warn the carrier early), never below one.
func _effective_incident_rolls(effects: Dictionary) -> int:
    var base := _balance_int("foreign_incident_rolls", 4)
    var reduction := int(round(float(effects.get("voyage_incident_rolls_reduction", 0.0))))
    return maxi(1, base - reduction)


# How long one incident repair stops the carrier: the given share of the sailing duration.
func _repair_stop_duration(duration: float) -> float:
    var fraction := clampf(float(_game_data().game_balance.get(
            "foreign_repair_stop_fraction", 0.15)), 0.0, 1.0)
    return duration * fraction


# The duration of a voyage to the partner under the given effects and the carrier of the
# partner's mode: the partner's round trip less the fractional time reduction, scaled by the
# carrier's time_factor (below 1 is faster, above 1 is slower; never below one second).
func _effective_duration(partner: Dictionary, effects: Dictionary) -> float:
    var base := float(partner.get("voyage_minutes", 5.0)) * 60.0
    var reduction := clampf(float(effects.get("voyage_time_reduction", 0.0)), 0.0, 1.0)
    var time_factor := clampf(float(_carrier(_partner_mode(partner)).get("time_factor", 1.0)), 0.01, 10.0)
    return maxf(base * (1.0 - reduction) * time_factor, 1.0)


# The incident rolls of one voyage, precomputed at the departure: roll i is spent when the
# sailing passes its i-th boundary (see _advance_route). Each roll is a pure function of
# the world seed, the route, the number of the voyage and its index, so the weather is
# the same after a reload. The chance is the one fixed at the departure (see _depart).
func _roll_incidents(route_id: String, voyage_number: int, count: int, chance: float) -> Array:
    var rolls: Array = []
    var probability := clampf(chance, 0.0, 1.0)
    for index in range(maxi(count, 0)):
        var rng := RandomNumberGenerator.new()
        rng.seed = ("%d|%s|%d|%d" % [_city_data().world_seed, route_id, voyage_number, index]).hash()
        rolls.append(rng.randf() < probability)
    return rolls


# --- Prices ---------------------------------------------------------------------------------------

# The price of one unit of the good at this partner, with the quality the partner holds it at
# (the same rule the towns use: GameData.get_price_for_quality). An unknown quality is the
# plain market price.
func _partner_quality_price(partner: Dictionary, product_id: String) -> float:
    var quality: Dictionary = partner.get("quality", {})
    var quality_id := str(quality.get(product_id, ""))
    if quality_id == "<null>":
        quality_id = ""
    return _game_data().get_price_for_quality(product_id, quality_id)


# What the partner pays the city for a unit: twice the price of the partner's quality, raised by
# the reputation, and scaled by the city's sale modifiers
# (CityData.get_trade_sell_price_multiplier): the trade specialization, the fame of the good and
# the Banking bonus to the external trade income.
func _partner_buy_price(partner: Dictionary, product_id: String) -> float:
    var multiplier := float(_game_data().game_balance.get("foreign_buy_price_multiplier", 2.0))
    return (_partner_quality_price(partner, product_id) * multiplier
            * (1.0 + get_reputation_bonus())
            * _city_data().get_trade_sell_price_multiplier(product_id))


# What the city pays the partner for a unit: the price of the partner's quality, lowered by the
# reputation, and scaled by the trade specialization that acts on the purchases of the city
# (the same bonus as the towns' sale column).
func _partner_sell_price(partner: Dictionary, product_id: String) -> float:
    return (_partner_quality_price(partner, product_id) * (1.0 - get_reputation_bonus())
            * _city_data().get_specialization_multiplier(SPEC_TRADE_BUY_PRICE))


# The public prices of a partner, by its id (the prices a route is settled at).
func get_partner_buy_price(partner_id: String, product_id: String) -> float:
    return _partner_buy_price(_partner_by_id(partner_id), product_id)


func get_partner_sell_price(partner_id: String, product_id: String) -> float:
    return _partner_sell_price(_partner_by_id(partner_id), product_id)


func _partner_by_id(partner_id: String) -> Dictionary:
    if _partners == null:
        return {}
    return _partners.get_partner(partner_id)


# --- Validation -----------------------------------------------------------------------------------

func _partner_buys(partner: Dictionary, product_id: String) -> bool:
    return (partner.get("buy_pool", []) as Array).has(product_id)


func _partner_sells(partner: Dictionary, product_id: String) -> bool:
    return (partner.get("sell_pool", []) as Array).has(product_id)


# Returns the reason of the refusal, or an empty string when the lines are valid.
func _check_lines(partner: Dictionary, lines: Array) -> String:
    if partner.is_empty():
        return tr("Unknown partner.")
    if lines.is_empty():
        return tr("A route needs at least one line.")
    var capacity := _effective_capacity(_partner_mode(partner))
    var total_sell := 0
    var total_buy := 0
    var seen: Dictionary = {}
    for line in lines:
        var reason := _check_line(partner, line, seen)
        if not reason.is_empty():
            return reason
        seen[str(line["product_id"])] = true
        if str(line["direction"]) == DIRECTION_SELL:
            total_sell += int(line["amount"])
        else:
            total_buy += int(line["amount"])
    if total_sell > capacity:
        return tr("The sale lines are larger than the cargo of the carrier (%d units).") % capacity
    if total_buy > capacity:
        return tr("The purchase lines are larger than the cargo of the carrier (%d units).") % capacity
    return ""


func _check_departure_stock(lines: Array) -> String:
    for line in lines:
        if str(line.get("direction", "")) != DIRECTION_SELL:
            continue
        var product_id := str(line.get("product_id", ""))
        var requested := int(line.get("amount", 0))
        var available: int = _city_data().get_storage_amount(product_id)
        if available < requested:
            return tr("The city has only %d of %d units of %s in storage.") \
                    % [available, requested, _game_data().get_product_name(product_id)]
    return ""


# The reason of the refusal of one line, or an empty string. seen holds the goods already
# in the route.
func _check_line(partner: Dictionary, line: Variant, seen: Dictionary) -> String:
    if not (line is Dictionary):
        return tr("A broken line.")
    var product_id := str(line.get("product_id", ""))
    var direction := str(line.get("direction", ""))
    var amount := int(line.get("amount", 0))
    if product_id.is_empty() or amount <= 0:
        return tr("A line needs a good and a positive amount.")
    if seen.has(product_id):
        return tr("A good can be in the route only once.")
    if direction != DIRECTION_SELL and direction != DIRECTION_BUY:
        return tr("A line has an unknown direction.")
    var offered := _partner_buys(partner, product_id) if direction == DIRECTION_SELL \
            else _partner_sells(partner, product_id)
    if not offered:
        return tr("The partner does not trade this good in this direction.")
    return ""


func _copy_lines(lines: Array) -> Array:
    var result: Array = []
    for line in lines:
        result.append({
            "product_id": str(line["product_id"]),
            "direction": str(line["direction"]),
            "amount": int(line["amount"]),
        })
    return result


func _balance_int(key: String, fallback: int) -> int:
    return int(_game_data().game_balance.get(key, fallback))


# --- Save -----------------------------------------------------------------------------------------

func serialize() -> Dictionary:
    return {
        "routes": _routes.duplicate(true),
        "route_counter": _route_counter,
        "reputation_units": _reputation_units,
    }


func deserialize(data: Variant) -> void:
    _routes = []
    _route_counter = 0
    _reputation_units = 0
    if not (data is Dictionary):
        return
    _routes = (data.get("routes", []) as Array).duplicate(true)
    _route_counter = int(data.get("route_counter", 0))
    _reputation_units = int(data.get("reputation_units", 0))

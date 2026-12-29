# worker_manager.gd
extends Node

signal assignment_changed()

var assigned_hexes = {}

# The sub-unit accumulator for the CONTINUOUS professional consumption,
# the key is "row,col". The value: { "fractional": { dkey: float, ... } } -
# the fractional remains of the consumption by each record of the consumption of a profession (dkey is
# the id of a product or "@id_of_the_group"). Earlier there was a packet timer
# { "elapsed", "interval" } here, which wrote off amount units once per interval seconds;
# in the continuous model every tick takes amount / interval units (with
# a fractional remains for the integer accuracy), see tick_consumption().
var consumption_timers: Dictionary = {}

# The same for the professions of the URBAN BUILDINGS (the field "profession" in buildings.json):
# the key is "b<index of the building>". The indices of the buildings are stable (there is no demolition, an upgrade
# preserves the index), therefore the key does not "drift". A separate dictionary: the format
# of the keys "row,col" of the per-hex timers and their serialization do not change.
# See tick_building_consumption().
var building_consumption_timers: Dictionary = {}

# The timers of the URBAN consumption of the pseudo-profession "all" (all the residents of the city).
# The key is display_key of the record of the consumption ("@fruits" for a group, the id of a product
# for a single one), the value is { "elapsed": float }. These timers live separately
# from consumption_timers (those are bound to the hexes "row,col"): the consumption of "all"
# is not bound to the improvements and is written off per capita by CityData.total_population.
var city_consumption_timers: Dictionary = {}

func find_vacancy() -> Dictionary:
    var main_map = get_parent()
    var tile_data = main_map.tile_data

    var candidates = []
    # The whole map, and not only the Region: an outpost (an improvement outside the Region,
    # see the technology "Emporia") is staffed by the same free residents.
    for row in range(main_map.map_rows):
        for col in range(main_map.map_cols):
            var tile = tile_data[row][col]
            if tile == null:
                continue
            var improvement = tile.get("improvement")
            if improvement == null or bool(tile.get("decorative", false)):
                continue
            # The infrastructure improvements (the field "no_worker" in improvements.json,
            # for example a pier) do not require the workers and must not receive them
            # on the auto-assignment of the free residents.
            if GameData.is_no_worker_improvement(improvement):
                continue
            if assigned_hexes.has(str(row) + "," + str(col)):
                continue

            var priority = 0
            if improvement == "farm" or improvement == "pasture" or improvement == "mine":
                priority = 1
            else:
                priority = 2

            candidates.append({
                "row": row,
                "col": col,
                "priority": priority,
                "improvement": improvement
            })

    candidates.sort_custom(func(a, b): return a.priority < b.priority)
    if candidates.size() > 0:
        return {"row": candidates[0].row, "col": candidates[0].col}
    return {}

func assign_worker(row: int = -1, col: int = -1) -> bool:
    if row == -1 or col == -1:
        var vacancy = find_vacancy()
        if vacancy.is_empty():
            return false
        row = vacancy.row
        col = vacancy.col

    var key = str(row) + "," + str(col)
    if assigned_hexes.has(key):
        return false
    if CityData.idle_population <= 0:
        return false

    # The protection from the direct calls: the infrastructure improvements (no_worker,
    # for example a pier) do not get a worker under any conditions.
    var mm = get_parent()
    if mm != null and row >= 0 and row < mm.map_rows and col >= 0 and col < mm.map_cols:
        var target_tile = mm.tile_data[row][col]
        if target_tile != null and bool(target_tile.get("decorative", false)):
            return false
        if target_tile != null and target_tile.get("improvement", null) != null \
                and GameData.is_no_worker_improvement(target_tile.improvement):
            return false

    assigned_hexes[key] = true
    # The mark of a profession is set AUTOMATICALLY here. The player does not manage
    # the marks directly: the profession is determined by the improvement to which
    # a worker is assigned (see docs.md, "The professions and the consumption").
    # We do not store any separate data about the mark - it is derived from the
    # improvement and is automatically removed by remove_worker().
    consumption_timers.erase(key) # a fresh start of the timer of the consumption
    CityData.idle_population -= 1
    emit_signal("assignment_changed")
    return true

func remove_worker(row: int, col: int) -> bool:
    var key = str(row) + "," + str(col)
    if not assigned_hexes.has(key):
        return false
    assigned_hexes.erase(key)
    # The mark of a profession is removed AUTOMATICALLY together with the removal of a worker
    # (it was derived from the improvement, see assign_worker).
    # We reset the timer of the consumption, so that on a repeated assignment
    # the countdown starts from scratch, and not from the "remains" of the past shift.
    consumption_timers.erase(key)
    CityData.idle_population += 1
    emit_signal("assignment_changed")
    return true

func has_worker(row: int, col: int) -> bool:
    var key = str(row) + "," + str(col)
    return assigned_hexes.has(key)

func get_assigned_count() -> int:
    return assigned_hexes.size()

# The profession of a worker on the hex (row, col). It returns the id of a profession by the improvement
# to which he is assigned, or "" if there is no worker / the improvement has no profession.
# The mark is derived from the improvement and is not displayed by a separate row "Profession" in the interface:
# it is used by the calculation of the consumption and by the plan map of the tab
# "Resources" (the name of the profession is the source of the expense).
func get_profession(row: int, col: int) -> String:
    if not has_worker(row, col):
        return ""
    var main_map = get_parent()
    if main_map == null:
        return ""
    var tile = main_map.tile_data[row][col]
    if tile == null:
        return ""
    var imp = tile.get("improvement")
    if imp == null:
        return ""
    return GameData.get_profession_for_improvement(imp)

# Advances the timer of the consumption of the hex by delta seconds and returns the final
# multiplier of the production. The core of the logic is common with the buildings -
# _tick_profession_consumption (the details are in it):
#   * If the profession has no consumption - it returns 1.0 (no bonus, no
#     changes for the rest of the system).
#   * On every call it checks whether there is enough of ALL the required
#     products in the storage. While there is enough - the multiplier = 1.0 + production_bonus
#     (for example, 1.5 with a bonus of 0.5). As soon as at least one of them is gone -
#     the multiplier rolls back to 1.0, the improvement continues to work at the base.
#   * The write-off is continuous: amount / interval units per second (the fractional
#     remains accumulate in the sub-unit accumulator). A group is drawn one member
#     per write-off, rotating over the members that have stock, unless the rule sets
#     consume_all, in which case the full amount is taken from every member. If there
#     is no resource - the timer is not reset, on the appearance of the resource the
#     write-off happens at once.
#   * The bonuses of the single records add up, and so do the best bonuses of the
#     group records: each group is a different supply chain, so paying for several
#     of them earns several bonuses (see _aggregate_production_bonus).
# An improvement NEVER "stops": it always gives at least the base
# production. The bonus is an extra for the supply of the profession with the consumables.
func tick_consumption(row: int, col: int, delta: float) -> float:
    if not has_worker(row, col):
        return 1.0
    var prof = get_profession(row, col)
    if prof.is_empty():
        return 1.0
    return _tick_profession_consumption(prof, str(row) + "," + str(col), consumption_timers, delta)

func get_building_id(b_index: int) -> String:
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return ""
    return str(CityData.city_built_buildings[b_index].get("id", ""))

# The profession of a resident in an urban building. A legendary record can
# override the building's declared profession; ordinary residents use that
# declaration. An empty string means that the resident has no profession.
func get_building_profession(b_index: int) -> String:
    var bld_id := get_building_id(b_index)
    if bld_id.is_empty():
        return ""
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null:
        main_map = get_parent()
    var tm = main_map.get_node_or_null("TownsfolkManager") if main_map else null
    if tm and tm.has_townsfolk(b_index):
        var resident_profession: String = tm.get_profession(b_index)
        if not resident_profession.is_empty():
            return resident_profession
    return GameData.get_profession_for_building(bld_id)

# The consumption and the bonus of the profession of a resident in a building: the same mechanic as for a
# hex (tick_consumption), but scoped to the building's id (so rules with "buildings" apply only to
# listed buildings), with timers stored in building_consumption_timers under "b<index>". Building
# indices are stable (no demolition; upgrades preserve the index). Called from CityData.do_tick()
# only for WORKING buildings (an assigned resident and at least one non-empty slot).
func tick_building_consumption(b_index: int, delta: float) -> float:
    var bld_id := get_building_id(b_index)
    if bld_id.is_empty():
        return 1.0
    var prof := get_building_profession(b_index)
    if prof.is_empty():
        return 1.0
    return _tick_profession_consumption(prof, "b" + str(b_index), building_consumption_timers, delta, bld_id)

# The final multiplier of the production of the profession of a resident in a building WITHOUT the expense and
# the movement of the timers - for the planned production
# (CityData.get_building_planned_production), so that the mark "=" coincides with
# the fact. 1.0 - the building has no profession or there are not enough consumables.
func get_building_production_bonus(b_index: int) -> float:
    var bld_id := get_building_id(b_index)
    if bld_id.is_empty():
        return 1.0
    var prof := get_building_profession(b_index)
    if prof.is_empty():
        return 1.0
    return 1.0 + _aggregate_production_bonus(GameData.get_profession_consumption(prof, bld_id))

# The total production_bonus of a profession by the available consumables:
#   * The SINGLE records - every available one adds its bonus:
#     the feathers +25% and the ink +25% -> +50%;
#   * The GROUP records - within ONE group only the best available member counts:
#     the "Boats" group gives the bonus of its best boat, not a sum over the boats.
#     Bonuses of DIFFERENT groups add up: work tools and binders are separate
#     supply chains and both are paid for. Several chains stocked at once are
#     rare, so the combined bonus is earned rather than routine.
# "Available" means that the storage has a full pack of amount (see _can_consume_full).
# A record forbidden on the inner market (the toggle of the "Trade") gives no bonus:
# without a write-off there is also no "supply of the profession with the consumables", and otherwise
# the ban would turn into a free way to keep the multiplier x1.5
# permanently (there is no expense, and the bonus burns).
func _aggregate_production_bonus(cons_list: Array) -> float:
    var group_sum := 0.0
    var single_sum := 0.0
    for entry in cons_list:
        if not CityData.is_market_consumption_enabled(_entry_display_key(entry)):
            continue
        var b := _entry_effective_bonus(entry)
        if b <= 0.0:
            continue
        if entry.get("is_group", false):
            # _entry_effective_bonus already picked the best tier of this group.
            group_sum += b
        else:
            single_sum += b
    return group_sum + single_sum

# The voyage effects (voyage_incident_reduction / voyage_time_reduction) of the currently
# supplied professions for one transport mode: { "voyage_incident_reduction": float,
# "voyage_time_reduction": float }. An entry counts for the mode named by its "mode"
# field ("sea" when absent). An entry counts when a working consumer of its profession
# holds a full pack of the resource and the Trade toggle allows the write-off — the same
# supply condition as a production bonus, but independent of production_bonus: copper
# sheets, for instance, change the ships a yard turns out without speeding the yard
# itself. The strongest active reduction of each kind wins, so several supplied copies
# of one profession do not stack a voyage bonus the way separate production bonuses add up.
func get_voyage_effects(mode: String = "sea") -> Dictionary:
    var result := {"voyage_incident_reduction": 0.0, "voyage_time_reduction": 0.0}
    var profession_counts := _merge_profession_counts(
            count_workers_by_profession(), CityData.get_townsfolk_professions_count())
    var working_buildings: Dictionary = CityData.get_working_buildings_count()
    var working_by_profession: Dictionary = CityData.get_working_buildings_profession_count()
    for prof_id in profession_counts:
        var prof := str(prof_id)
        if prof == "all" or int(profession_counts[prof_id]) <= 0:
            continue
        for entry in GameData.get_profession_consumption(prof):
            _accumulate_voyage_effects(result, entry, mode)
        for entry in GameData.get_profession_building_scoped_consumption(prof):
            var scoped := _scoped_building_consumer_count(prof, entry.get("buildings", []),
                    working_buildings, working_by_profession)
            if scoped > 0:
                _accumulate_voyage_effects(result, entry, mode)
    return result


func _accumulate_voyage_effects(result: Dictionary, entry: Dictionary, mode: String) -> void:
    var incident := float(entry.get("voyage_incident_reduction", 0.0))
    var time_reduction := float(entry.get("voyage_time_reduction", 0.0))
    if incident <= 0.0 and time_reduction <= 0.0:
        return
    if str(entry.get("mode", "sea")) != mode:
        return
    if not CityData.is_market_consumption_enabled(_entry_display_key(entry)):
        return
    var amt := int(entry.get("amount", 0))
    if amt <= 0 or not _can_consume_full(entry, amt):
        return
    result["voyage_incident_reduction"] = maxf(float(result["voyage_incident_reduction"]), incident)
    result["voyage_time_reduction"] = maxf(float(result["voyage_time_reduction"]), time_reduction)

# True when a group entry carries per-member interval/bonus overrides ("members") and
# draws one member at a time rather than a whole basket.
func _has_member_overrides(entry: Dictionary) -> bool:
    if not bool(entry.get("is_group", false)) or bool(entry.get("consume_all", false)):
        return false
    var overrides = entry.get("member_overrides", null)
    return overrides is Dictionary and not overrides.is_empty()

# Highest-tier member of a tiered group with at least min_stock units in storage, or "".
func _best_stocked_tier_member(entry: Dictionary, min_stock: int = 1) -> String:
    for raw_pid in GameData.get_entry_members_ordered_by_tier(entry):
        var pid := str(raw_pid)
        if not pid.is_empty() and CityData.get_storage_amount(pid) >= min_stock:
            return pid
    return ""

# Highest-tier member currently in stock, or (when none is stored yet) highest-tier
# member currently being produced; "" if no member is obtainable.
func _best_available_tier_member(entry: Dictionary, planned_prod: Variant = null) -> String:
    var stocked := _best_stocked_tier_member(entry, 1)
    if not stocked.is_empty():
        return stocked
    var plan: Dictionary = planned_prod if planned_prod is Dictionary else CityData.get_planned_production_map()
    for raw_pid in GameData.get_entry_members_ordered_by_tier(entry):
        var pid := str(raw_pid)
        if pid.is_empty():
            continue
        if int(CityData.production_rates.get(pid, 0)) > 0 or not plan.get(pid, {}).is_empty():
            return pid
    return ""

# Effective consumption interval for an entry: uses the active highest-tier member when
# the rule specifies "members", falling back to the entry's base interval.
func _entry_effective_interval(entry: Dictionary, include_planned: bool = false) -> float:
    if _has_member_overrides(entry):
        # The planned production is shared by all the entries of one calculation (see
        # _planned_production_for): it is the same for every one of them.
        var active := _best_available_tier_member(entry, _planned_production_for()) \
                if include_planned else _best_stocked_tier_member(entry, 1)
        if not active.is_empty():
            return GameData.get_entry_member_interval(entry, active)
    return float(entry.get("interval", 0.0))

# Effective production_bonus granted by an entry given current warehouse stock. For a
# tiered group the highest-tier member with a full pack of `amount` wins; if only a
# mixed stock reaches `amount`, the lowest bonus among stocked members applies so tier
# handovers never dip to zero while a single top-tier unit cannot unlock the top bonus.
func _entry_effective_bonus(entry: Dictionary) -> float:
    var amt := int(entry.get("amount", 0))
    if amt <= 0:
        return 0.0
    if _has_member_overrides(entry):
        var full_pid := _best_stocked_tier_member(entry, amt)
        if not full_pid.is_empty():
            return maxf(0.0, GameData.get_entry_member_bonus(entry, full_pid))
        var total := 0
        var fallback_bonus := INF
        for raw_pid in entry.get("group_members", []):
            var pid := str(raw_pid)
            var stock := CityData.get_storage_amount(pid)
            if stock <= 0:
                continue
            total += stock
            fallback_bonus = minf(fallback_bonus, GameData.get_entry_member_bonus(entry, pid))
        if total >= amt and fallback_bonus < INF:
            return maxf(0.0, fallback_bonus)
        return 0.0
    var b := float(entry.get("production_bonus", 0.0))
    if b <= 0.0:
        return 0.0
    if not _can_consume_full(entry, amt):
        return 0.0
    return b

# The common core of the professional consumption: it advances the sub-unit accumulators
# of the passed dictionary of the timers (timers), writes off the resources from the storage and
# returns the multiplier of the production (1.0 - without a bonus).
#   * On every call it checks whether there is enough of ALL the required
#     products in the storage. While there is enough - the multiplier = 1.0 + production_bonus
#     (see _aggregate_production_bonus). As soon as at least one of them is gone -
#     the multiplier rolls back to 1.0, the object continues to work at the base.
#   * The per-second rate of the consumption = amount / interval: on every tick
#     a fractional remains accumulates, the integer part is written off from the storage.
#     A group is drawn one member at a time, rotating over the members with stock;
#     a rule with consume_all takes the full amount from every member instead. If there
#     is no resource - the timer is NOT reset; on the appearance of the resource the
#     write-off happens at once.
# The object NEVER "stops": it always gives at least the base production.
# The bonus is an extra for the supply of the profession with the consumables.
func _tick_profession_consumption(prof: String, key: String, timers: Dictionary, delta: float, building_id: String = "") -> float:
    var cons_list = GameData.get_profession_consumption(prof, building_id)
    if cons_list.is_empty():
        return 1.0

    # The identifier of the profession is the source of the expense (see GameData
    # .get_source_display_name: the label is resolved in ui_helpers at the drawing).
    var prof_source = GameData.profession_source_id(prof)

    # --- THE CONTINUOUS PROFESSIONAL CONSUMPTION ---
    # Instead of a packet write-off once per `interval` seconds - on every tick we take
    # amount / interval units (with a sub-unit accumulator). Earlier the consumption
    # was discrete: with amount=10, interval=10 the write-off happened once every
    # 10 seconds by a pack of 10 pieces, because of which the inventory of the player could "jump"
    # (on the tick of the write-off -10, all the other time -0). In the continuous model
    # the write-off goes evenly: -1 on every tick - the storage decreases smoothly,
    # the production bonus turns on/off smoothly with the fluctuations
    # of the stocks. This is consistent with the production of the resources (the farms/the mines/the workshops),
    # which are also converted to a continuous output.
    #
    # can_consume is determined by the FULL pack of amount (as before) - the bonus
    # turns on only when there is enough of the resource for a whole cycle. If there is only
    # a partial amount - we write off what there is, the bonus is NOT accrued.
    if not timers.has(key):
        timers[key] = {"fractional": {}, "rotation": {}}
    if not timers[key].has("rotation"):
        timers[key]["rotation"] = {}

    var fractional: Dictionary = timers[key].get("fractional", {})
    var rotation: Dictionary = timers[key].get("rotation", {})

    for entry in cons_list:
        # The toggle of the "Trade": a resource which is forbidden on the inner market is not
        # spent at all. The check is BEFORE the accumulation of the fractional remains,
        # otherwise a forbidden record would accumulate a debt and on the permission write off
        # at once everything accumulated (see the fractional below).
        var entry_key := _entry_display_key(entry)
        if not CityData.is_market_consumption_enabled(entry_key):
            continue
        var amt: int = int(entry.get("amount", 0))
        var interval: float = _entry_effective_interval(entry)
        if amt <= 0 or interval <= 0.0:
            continue

        # The priority of the write-off by the quality is a setting of the player from the tab
        # "Trade" (CityData.consumption_priority, the default from data/qualities.json).
        var priority := CityData.get_consumption_priority(entry_key)

        # The per-second rate of the consumption = amt / interval. On every tick
        # we accumulate a fractional remains.
        var per_tick: float = float(amt) / interval * delta
        var frac_key: String = _fractional_key(entry)
        var cur_frac: float = float(fractional.get(frac_key, 0.0)) + per_tick
        # An empty shelf banks at most one whole unit of debt, so a long absence never
        # turns into a large draw on restock. The sub-unit remainder is kept intact:
        # clipping it would slow rules whose rate is below one unit per tick.
        var whole_cap: float = 1.0 if per_tick <= 1.0 else floorf(per_tick) + 1.0
        var whole_cur: float = floorf(cur_frac)
        if whole_cur > whole_cap:
            cur_frac = whole_cap + cur_frac - whole_cur
        # Repeated fractional ticks can land just below a whole unit.
        var floor_take := floori(cur_frac + 1e-9)
        # The bounded debt is kept while the shelves are empty: the draw happens at once
        # when the resource appears, as with the urban consumption.
        if floor_take <= 0 or not _has_consumable_stock(entry):
            fractional[frac_key] = cur_frac
            continue

        var taken: int = floor_take
        if entry.get("is_group", false):
            if bool(entry.get("consume_all", false)):
                _consume_group_all(entry.get("group_members", []), floor_take, prof_source, priority)
            elif _has_member_overrides(entry):
                taken = _consume_group_tiered(entry, floor_take, prof_source, priority)
            else:
                taken = _consume_group_rotate(entry.get("group_members", []), floor_take,
                        prof_source, priority, rotation, frac_key)
        else:
            var pid: String = str(entry.get("product_id", ""))
            if pid.is_empty():
                continue
            var avail_single: int = CityData.get_storage_amount(pid)
            taken = mini(avail_single, floor_take)
            if taken <= 0:
                fractional[frac_key] = cur_frac
                continue
            var single_consumed: Dictionary = CityData.remove_from_storage(pid, taken, priority)
            CityData.record_consumption_source(pid, prof_source, taken)
            # The fact of the inner market (see above).
            CityData.record_market_consumption(pid, taken)
            # The price is by the quality of each written-off unit (see above).
            var single_take_price: int = CityData.get_internal_market_income(pid, single_consumed)
            CityData.credit_income(prof_source, single_take_price, pid)

        # A partial draw keeps the undrawn units banked instead of losing them.
        fractional[frac_key] = maxf(0.0, cur_frac - float(taken))

    timers[key].fractional = fractional
    return 1.0 + _aggregate_production_bonus(cons_list)

# Whether the record has anything to draw at the moment. For a group it is enough that
# one member has stock; the draw itself decides which members to take from.
func _has_consumable_stock(entry: Dictionary) -> bool:
    if entry.get("is_group", false):
        for raw_pid in entry.get("group_members", []):
            if CityData.get_storage_amount(str(raw_pid)) > 0:
                return true
        return false
    var pid := str(entry.get("product_id", ""))
    return not pid.is_empty() and CityData.get_storage_amount(pid) > 0

# Checks whether there is enough of a resource for a full cycle of the consumption for one record.
# For the groups - in total over all the members of the group.
func _can_consume_full(entry: Dictionary, amt: int) -> bool:
    if amt <= 0:
        return false
    if entry.get("is_group", false):
        var members: Array = entry.get("group_members", [])
        if members.is_empty():
            return false
        if bool(entry.get("consume_all", false)):
            # Every member must cover its own draw for the bonus to apply.
            for pid in members:
                if CityData.get_storage_amount(pid) < amt:
                    return false
            return true
        var total: int = 0
        for pid in members:
            total += CityData.get_storage_amount(pid)
            if total >= amt:
                return true
        return total >= amt
    var pid := str(entry.get("product_id", ""))
    if pid.is_empty():
        return false
    return CityData.get_storage_amount(pid) >= amt

# The basket mode of a group draw: the full amount is taken from EVERY member
# that has stock. The order of the members has no effect; the quality priority
# still applies within each member, because each one is paid for by its own
# quality breakdown.
func _consume_group_all(members: Array, amount: int, source_id: String, priority: String) -> void:
    for raw_pid in members:
        var pid := str(raw_pid)
        if pid.is_empty():
            continue
        var avail: int = CityData.get_storage_amount(pid)
        if avail <= 0:
            continue
        var take: int = mini(avail, amount)
        if take <= 0:
            continue
        var consumed: Dictionary = CityData.remove_from_storage(pid, take, priority)
        CityData.record_consumption_source(pid, source_id, take)
        CityData.record_market_consumption(pid, take)
        var income: int = CityData.get_internal_market_income(pid, consumed)
        CityData.credit_income(source_id, income, pid)

# The other mode of a group draw: one member per write-off, cycling over the
# members that have stock. The index lives in the consumer's timers, so the
# rotation continues after a load. The quality priority still applies within
# the chosen member.
func _consume_group_rotate(members: Array, amount: int, source_id: String,
        priority: String, rotation: Dictionary, rot_key: String) -> int:
    var count: int = members.size()
    if count <= 0:
        return 0
    var start: int = int(rotation.get(rot_key, 0)) % count
    for offset in range(count):
        var idx: int = (start + offset) % count
        var pid := str(members[idx])
        if pid.is_empty():
            continue
        var avail: int = CityData.get_storage_amount(pid)
        if avail <= 0:
            continue
        var take: int = mini(avail, amount)
        if take <= 0:
            continue
        var consumed: Dictionary = CityData.remove_from_storage(pid, take, priority)
        CityData.record_consumption_source(pid, source_id, take)
        CityData.record_market_consumption(pid, take)
        var income: int = CityData.get_internal_market_income(pid, consumed)
        CityData.credit_income(source_id, income, pid)
        rotation[rot_key] = (idx + 1) % count
        return take
    return 0

# Tiered group draw (rules with "members"): spends the highest-tier member in stock first,
# spilling into the next lower tier only when the better one runs dry.
func _consume_group_tiered(entry: Dictionary, amount: int, source_id: String, priority: String) -> int:
    var remaining: int = amount
    var taken: int = 0
    for raw_pid in GameData.get_entry_members_ordered_by_tier(entry):
        if remaining <= 0:
            return taken
        var pid := str(raw_pid)
        if pid.is_empty():
            continue
        var avail: int = CityData.get_storage_amount(pid)
        if avail <= 0:
            continue
        var take: int = mini(avail, remaining)
        if take <= 0:
            continue
        var consumed: Dictionary = CityData.remove_from_storage(pid, take, priority)
        CityData.record_consumption_source(pid, source_id, take)
        CityData.record_market_consumption(pid, take)
        var income: int = CityData.get_internal_market_income(pid, consumed)
        CityData.credit_income(source_id, income, pid)
        remaining -= take
        taken += take
    return taken

# The DISPLAY_KEY of a record of the consumption is the single addressing key of the settings
# of the inner market (CityData.market_consumption_enabled /
# consumption_priority) and of the rows of the tab "Trade". For the group
# records it is the already ready "@<group>", for the single ones - the id of a product.
# The fallback to product_id is needed for the protection from the records without a display_key.
func _entry_display_key(entry: Dictionary) -> String:
    var key := str(entry.get("display_key", ""))
    if key.is_empty():
        key = str(entry.get("product_id", ""))
    return key

# The key for the fractional accumulator by the type of the resource (a single one/a group).
# One accumulator per record of the consumption.
func _fractional_key(entry: Dictionary) -> String:
    if entry.get("is_group", false):
        var key := _entry_display_key(entry)
        if not key.begins_with("@"):
            key = "@" + key
        return key
    return str(entry.get("product_id", entry.get("display_key", "")))

# The serialization of the timers of the consumption for the save.
# The format: [{ "row": int, "col": int, "fractional": { dkey: float, ... },
#                "rotation": { "@group": int, ... } }, ...]
# The fractional remains accumulate by dkey (the id of a product or the @-group); the
# rotation keeps the next member of a group draw. amount/interval are computed from
# the profession on the load.
func serialize_consumption_timers() -> Array:
    var result = []
    for key in consumption_timers.keys():
        var parts = key.split(",", false)
        if parts.size() == 2:
            result.append({
                "row": int(parts[0]),
                "col": int(parts[1]),
                "fractional": (consumption_timers[key].get("fractional", {}) as Dictionary).duplicate(true),
                "rotation": (consumption_timers[key].get("rotation", {}) as Dictionary).duplicate(true)
            })
    return result

func load_consumption_timers(timers: Array):
    consumption_timers.clear()
    for item in timers:
        if item is Dictionary and item.has("row") and item.has("col"):
            var row = int(item.get("row", -1))
            var col = int(item.get("col", -1))
            if row >= 0 and col >= 0:
                var frac_raw = item.get("fractional", {})
                var frac: Dictionary = frac_raw if frac_raw is Dictionary else {}
                var rot_raw = item.get("rotation", {})
                var rot: Dictionary = rot_raw if rot_raw is Dictionary else {}
                consumption_timers[str(row) + "," + str(col)] = {
                    "fractional": frac,
                    "rotation": rot
                }

# The serialization of the timers of the consumption of the buildings (see building_consumption_timers).
# The format: [{ "index": int, "fractional": { dkey: float, ... },
#                "rotation": { "@group": int, ... } }, ...]
func serialize_building_consumption_timers() -> Array:
    var result = []
    for key in building_consumption_timers.keys():
        var k := str(key)
        if not k.begins_with("b"):
            continue
        result.append({
            "index": int(k.substr(1)),
            "fractional": (building_consumption_timers[key].get("fractional", {}) as Dictionary).duplicate(true),
            "rotation": (building_consumption_timers[key].get("rotation", {}) as Dictionary).duplicate(true)
        })
    return result

func load_building_consumption_timers(timers: Array):
    building_consumption_timers.clear()
    for item in timers:
        if item is Dictionary and item.has("index"):
            var idx = int(item.get("index", -1))
            if idx >= 0:
                var frac_raw = item.get("fractional", {})
                var frac: Dictionary = frac_raw if frac_raw is Dictionary else {}
                var rot_raw = item.get("rotation", {})
                var rot: Dictionary = rot_raw if rot_raw is Dictionary else {}
                building_consumption_timers["b" + str(idx)] = {
                    "fractional": frac,
                    "rotation": rot
                }
# --- THE URBAN CONSUMPTION (the pseudo-profession "all", all the residents of the city) ---
# The profession "all" (data/professions.json) is the top of the hierarchy: it covers ALL
# the residents, including those employed at the improvements and in the buildings. Its consumption is not
# bound to the hexes, therefore it ticks with a general urban timer, and the records
# are taken from the same registry: GameData.get_profession_consumption("all").
#
# The semantics of amount for "all": PER ONE resident. The total write-off per tick =
# amount × the headcount of the rule. The citizens of professions with a dedicated rule
# for the same resource are excluded from that headcount (see _resident_consumer_count):
# the professional rule writes the resource off for them instead, so both rules together
# spend it once. The write-off goes BY THE FACT OF THE PRESENCE: per
# attempt min(what is in the storage, the required amount) is written off - there is no waiting for
# a full coverage. If the storage has less than required, everything that
# is there is written off, and the timer is reset; if the storage is empty - the timer is kept
# "hot", and everything which appears is written off on the nearest tick without waiting for
# a full interval. A @-group is written off from every member that has stock
# by default; an explicit "consume_all": false makes it rotate over one member
# per tick instead. production_bonus is ignored: the urban consumption gives no bonuses.
# It is called from main_map._process on a tick of the simulation with the step
# CityData.SIMULATION_TICK (the same accuracy as that of the per-hex consumption).
func tick_city_consumption(delta: float) -> void:
    var cons_list = GameData.get_profession_consumption("all")
    var all_source = GameData.profession_source_id("all")
    if cons_list.is_empty():
        return
    # Legendary people consume through their own professional rule, but they are
    # not part of total_population. The urban "all" headcount therefore subtracts
    # only ordinary residents, avoiding a negative/double-counted population.
    var profession_counts := _merge_profession_counts(
            count_workers_by_profession(), CityData.get_townsfolk_professions_count(false))
    var working_buildings: Dictionary = CityData.get_working_buildings_count(false)
    var working_buildings_by_profession: Dictionary = CityData.get_working_buildings_profession_count(false)
    for entry in cons_list:
        var iv = float(entry.get("interval", 0))
        if iv <= 0:
            continue
        var dkey = str(entry.get("display_key", ""))
        if dkey.is_empty():
            continue
        # The toggle of the "Trade": a forbidden resource is not bought by the residents.
        # The return is BEFORE the accumulation of the timer - otherwise the ban would accumulate the time and
        # on the permission it would write off the accumulated amount at once.
        if not CityData.is_market_consumption_enabled(dkey):
            continue
        if not city_consumption_timers.has(dkey):
            city_consumption_timers[dkey] = {"elapsed": 0.0, "rotation": {}}
        var timer: Dictionary = city_consumption_timers[dkey]
        if not timer.has("rotation"):
            timer["rotation"] = {}
        var rotation: Dictionary = timer.get("rotation", {})
        timer.elapsed += delta
        if timer.elapsed < iv:
            continue

        # How much needs to be written off per tick: amount is per one resident.
        # The citizens of a profession with its own rule for this resource are
        # excluded — that rule writes the resource off for them and grants the bonus.
        var residents := _resident_consumer_count(
                dkey, profession_counts, working_buildings, working_buildings_by_profession)
        if residents <= 0:
            continue
        var amt = int(entry.get("amount", 0)) * residents
        if amt <= 0:
            timer.elapsed = 0.0
            continue

        if entry.get("is_group", false):
            var members: Array = entry.get("group_members", [])
            if members.is_empty():
                continue
            var total := 0
            for pid in members:
                total += CityData.get_storage_amount(pid)
            if total <= 0:
                continue # the storage is empty - we do not reset the timer: we will write off at once on the appearance
            var priority := CityData.get_consumption_priority(dkey)
            if bool(entry.get("consume_all", false)):
                # Every member is drawn on its own, so an empty shelf does not stop
                # the other goods of the basket from being written off.
                _consume_group_all(members, amt, all_source, priority)
            else:
                _consume_group_rotate(members, amt, all_source, priority, rotation, dkey)
        else:
            var pid = str(entry.get("product_id", ""))
            if pid.is_empty():
                continue
            var have = CityData.get_storage_amount(pid)
            if have <= 0:
                continue # the storage is empty - we do not reset the timer: we will write off at once on the appearance
            # By the fact of the presence: we write off everything there is, but not more than required.
            var take = min(have, amt)
            var city_consumed: Dictionary = CityData.remove_from_storage(pid, take, CityData.get_consumption_priority(dkey))
            CityData.record_consumption_source(pid, all_source, take)
            # The fact of the inner market for the card of the "Trade".
            CityData.record_market_consumption(pid, take)
            # The residents pay for the consumed goods from the treasury (the inner market).
            # The price is by the quality of each written-off unit.
            var city_take_price: int = CityData.get_internal_market_income(pid, city_consumed)
            CityData.credit_income(all_source, city_take_price, pid)
        timer.elapsed = 0.0

# The serialization of the timers of the urban consumption for the save.
# The format: [{ "resource": String, "elapsed": float, "rotation": { "@group": int, ... } }, ...]
# We do not save interval - it is computed from the data on the load.
func serialize_city_consumption_timers() -> Array:
    var result = []
    for dkey in city_consumption_timers.keys():
        result.append({
            "resource": dkey,
            "elapsed": float(city_consumption_timers[dkey].get("elapsed", 0.0)),
            "rotation": (city_consumption_timers[dkey].get("rotation", {}) as Dictionary).duplicate(true)
        })
    return result

func load_city_consumption_timers(timers: Array):
    city_consumption_timers.clear()
    for item in timers:
        if item is Dictionary and item.has("resource"):
            var dkey = str(item.get("resource", ""))
            if not dkey.is_empty():
                var rot_raw = item.get("rotation", {})
                var rot: Dictionary = rot_raw if rot_raw is Dictionary else {}
                city_consumption_timers[dkey] = {
                    "elapsed": float(item.get("elapsed", 0.0)),
                    "rotation": rot
                }

func serialize_assignments() -> Array:
    var result = []
    for key in assigned_hexes.keys():
        var parts = key.split(",", false)
        if parts.size() == 2:
            result.append({"row": int(parts[0]), "col": int(parts[1])})
    return result

func load_assignments(assignments: Array):
    assigned_hexes.clear()
    var main_map = get_parent()
    for item in assignments:
        if item is Dictionary and item.has("row") and item.has("col"):
            var row = int(item.get("row", -1))
            var col = int(item.get("col", -1))
            if row >= 0 and col >= 0:
                if main_map and row < main_map.map_rows and col < main_map.map_cols:
                    # "no_worker", a worker could have been assigned to a pier.
                    # Such assignments are inadmissible - we drop them (the resident
                    # will return to the free ones at the recalculation of the idle_population).
                    var load_tile = main_map.tile_data[row][col]
                    if load_tile != null and bool(load_tile.get("decorative", false)):
                        continue
                    if load_tile != null and load_tile.get("improvement", null) != null \
                            and GameData.is_no_worker_improvement(load_tile.improvement):
                        continue
                    assigned_hexes[str(row) + "," + str(col)] = true
    emit_signal("assignment_changed")

# --- THE PLANNED CONSUMPTION OF THE RESOURCES ---
# For the tab "Resources": the tooltip (the block "Consumption (planned)") and the dynamics with a
# marker "=". It shows how much of the resource WILL be written off by the current
# consumers, regardless of the phase of the timers of the consumption and the presence in the storage.
# The actual counters (CityData.consumption_rates/sources) live for one
# production tick and are filled only at the moment of the write-off - hence the "blind
# windows" of the interval consumption (the boats: 10 pieces once per 10 seconds).

# The number of the workers by the professions: prof_id -> count. One pass over the assigned
# hexes; the profession is derived from the improvement (see get_profession).
func count_workers_by_profession() -> Dictionary:
    var result: Dictionary = {}
    for key in assigned_hexes.keys():
        var parts = key.split(",", false)
        if parts.size() != 2:
            continue
        var prof = get_profession(int(parts[0]), int(parts[1]))
        if prof.is_empty():
            continue
        result[prof] = int(result.get(prof, 0)) + 1
    return result

# Merges the counts of the two sources of the employed citizens: the improvements of
# the map and the city buildings. The assignments draw from the same population, so a
# citizen is counted once (see CityData.idle_population).
func _merge_profession_counts(improvement_workers: Dictionary, town_workers: Dictionary) -> Dictionary:
    var result: Dictionary = {}
    for prof_id in improvement_workers:
        result[str(prof_id)] = int(result.get(str(prof_id), 0)) + int(improvement_workers[prof_id])
    for prof_id in town_workers:
        result[str(prof_id)] = int(result.get(str(prof_id), 0)) + int(town_workers[prof_id])
    return result

# The headcount of the pseudo-profession "all" for ONE resource. Citizens covered by a
# dedicated professional rule for the same resource are subtracted so the resource is
# written off only once: unrestricted rules subtract the full profession headcount, while
# building-scoped rules subtract only citizens working in the listed buildings.
func _resident_consumer_count(display_key: String, profession_counts: Dictionary,
        working_buildings: Dictionary = {}, working_buildings_by_profession: Dictionary = {}) -> int:
    var count := CityData.total_population
    for prof_id in GameData.get_resource_consumer_professions(display_key):
        count -= int(profession_counts.get(str(prof_id), 0))
    if not working_buildings_by_profession.is_empty():
        var scoped := GameData.get_resource_consumer_building_professions(display_key)
        for bld_id in scoped:
            var counts = working_buildings_by_profession.get(bld_id, {})
            if not (counts is Dictionary):
                continue
            for prof_id in (scoped[bld_id] as Dictionary):
                count -= int(counts.get(str(prof_id), 0))
    elif not working_buildings.is_empty():
        for bld_id in GameData.get_resource_consumer_buildings(display_key):
            count -= int(working_buildings.get(str(bld_id), 0))
    return maxi(count, 0)

# Active working copies of buildings in `buildings` whose assigned profession is prof_id.
func _scoped_building_consumer_count(prof_id: String, buildings: Array,
        working_buildings: Dictionary, working_buildings_by_profession: Dictionary = {}) -> int:
    var total := 0
    if not working_buildings_by_profession.is_empty():
        for bld_id in buildings:
            var counts = working_buildings_by_profession.get(str(bld_id), {})
            if counts is Dictionary:
                total += int(counts.get(prof_id, 0))
        return total
    for bld_id in buildings:
        var bid := str(bld_id)
        if GameData.get_profession_for_building(bid) != prof_id:
            continue
        total += int(working_buildings.get(bid, 0))
    return total

# Collects the full map of the planned consumption:
#   product_id -> { source_id -> { "amount": int, "interval": float,
#                  "count": int, "is_group": bool, "group_name": String,
#                  "is_population": bool } }
# The sources:
#   1) the professional consumption of workers at improvements and residents in working
#      buildings (data/consumption/*.json and legacy products[*].consumption):
#      unrestricted rules scale by total active workers of the profession, while rules
#      with "buildings" scale only by active working copies of those buildings;
#   2) the urban consumption "all": amount × the remaining resident headcount
#      (excluding citizens covered by a dedicated rule for the same resource);
#   3) the demand of built buildings' active craft slots and map improvements' feed.
func get_planned_consumption_map(include_production_inputs: bool = true) -> Dictionary:
    _planned_prod_cache_valid = false
    var result: Dictionary = {}
    var workers: Dictionary = count_workers_by_profession()
    var town_workers: Dictionary = CityData.get_townsfolk_professions_count()
    var working_buildings: Dictionary = CityData.get_working_buildings_count()
    var working_buildings_by_profession: Dictionary = CityData.get_working_buildings_profession_count()
    var profession_counts := _merge_profession_counts(workers, town_workers)
    # The professional rows include legendary people. The pseudo-profession
    # "all" starts from ordinary population only, so its subtraction must use
    # the matching ordinary counts rather than subtracting a non-resident.
    var population_town_workers: Dictionary = CityData.get_townsfolk_professions_count(false)
    var population_working_buildings: Dictionary = CityData.get_working_buildings_count(false)
    var population_working_buildings_by_profession: Dictionary = CityData.get_working_buildings_profession_count(false)
    var population_profession_counts := _merge_profession_counts(workers, population_town_workers)
    for prof_id in profession_counts:
        if prof_id == "all":
            continue
        _record_profession_planned(result, str(prof_id), int(profession_counts[prof_id]), false)
    for prof_id in town_workers:
        if prof_id == "all":
            continue
        _record_scoped_profession_planned(
                result, str(prof_id), working_buildings, working_buildings_by_profession)
    if CityData.total_population > 0:
        _record_profession_planned(result, "all", CityData.total_population, true,
                population_profession_counts, population_working_buildings,
                population_working_buildings_by_profession)
    if not include_production_inputs:
        _planned_prod_cache_valid = false
        return result
    # The demand of the buildings (the recipes): amount is for one craft, interval is the time of the recipe.
    var building_demand = CityData.get_building_planned_consumption()
    for pid in building_demand:
        for source_id in building_demand[pid]:
            var e: Dictionary = building_demand[pid][source_id]
            _record_planned_entry(result, str(pid), str(source_id), int(e.get("amount", 0)), float(e.get("interval", 0.0)), int(e.get("count", 1)), bool(e.get("is_group", false)), str(e.get("group_name", "")), false)
    # The planned consumption of the improvements on the map (the feed of the pastures): amount
    # is the per-second feed rate, interval is 0. The feed is written off continuously
    # (see main_map, the block "THE CONTINUOUS PRODUCTION OF AN IMPROVEMENT"),
    # therefore the records fall into the plan on a par with the demand of the buildings.
    var improvement_demand = CityData.get_improvement_planned_consumption()
    for pid in improvement_demand:
        for source_id in improvement_demand[pid]:
            var e: Dictionary = improvement_demand[pid][source_id]
            _record_planned_entry(result, str(pid), str(source_id), int(e.get("amount", 0)), float(e.get("interval", 0.0)), int(e.get("count", 1)), bool(e.get("is_group", false)), str(e.get("group_name", "")), false)
    _planned_prod_cache_valid = false
    return result

# The planned production of the city (CityData.get_planned_production_map) is the same for
# every entry of one calculation — of the planned consumption or of the consumption by the
# population — and building it costs a full pass over the buildings of the city. It is
# therefore built at the first use and shared by the entries that follow. The cache is
# dropped when the calculation returns, so that a later calculation always sees the current
# state of the city.
var _planned_prod_cache: Dictionary = {}
var _planned_prod_cache_valid: bool = false

func _planned_production_for() -> Dictionary:
    if not _planned_prod_cache_valid:
        _planned_prod_cache = CityData.get_planned_production_map()
        _planned_prod_cache_valid = true
    return _planned_prod_cache

# The consumption BY THE POPULATION, keyed by DISPLAY_KEY, is the source of the data for
# the cards of the tab "Trade" (the left column).
#
# What differs from get_planned_consumption_map(false):
#   * the key of the row is display_key ("feathers" / "@boats"), and not a pid. The plan
#     unfolds an @-group on EACH member, writing the full
#     sum into each - for the card "Fruits" it would give six rows with the full
#     sum instead of one;
#   * the groups are not unfolded: members is a list of the members, the storage and the price
#     are counted over them as a whole;
#   * the resources forbidden by the toggle of the "Trade" are NOT dropped, but
#     they remain with enabled = false - otherwise the player could not turn them
#     back on, seeing that they disappeared from the list.
#
# It returns:
#   display_key -> {
#     "name": String,          - the name of a product or a group,
#     "is_group": bool,
#     "members": Array,        - the pids: [pid] or the members of a group,
#     "icon": String,          - the name of the file of the icon ("" - there is no icon),
#     "enabled": bool,         - whether the consumption on the market is allowed,
#     "priority": String,      - the priority of the write-off by the quality,
#     "sources": { the name of a profession -> {
#         "amount": int,        - the SUM over all the consumers of this profession,
#         "unit_amount": int,   - the NORM PER ONE (amount from consumption.json),
#         "interval": float, "count": int,
#         "is_population": bool } },
#     "consumers_total": int,  - how many residents consume it (see below),
#     "per_sec": float,       - the total planned expense, units/sec.
#     "per_consumer_per_sec": float,   - the norm per one consumer, units/sec;
#     "per_consumer_amount": int,     - amount from consumption.json;
#     "per_consumer_interval": float,
#     "available": bool }     - whether the city can obtain it at all (see
#                             is_resource_obtainable)
#
# consumers_total is the sum of the "All residents" headcount and the professions: the
# "all" headcount of each rule already excludes the citizens of the consuming
# professions, so nobody is counted twice (see _resident_consumer_count).
func get_population_consumption_map() -> Dictionary:
    var result: Dictionary = {}
    # The planned production of the city is needed by every tiered entry and by every row
    # of the map (see is_resource_obtainable). It is built once here and shared by them all.
    _planned_prod_cache_valid = false
    # The professional consumption: the workers at the improvements of the map.
    var workers = count_workers_by_profession()
    for prof_id in workers:
        if prof_id == "all":
            continue # the pseudo-profession is not assigned to the hexes
        _record_population_row(result, str(prof_id), int(workers[prof_id]), false)
    # The professional consumption of the urban buildings (the field "profession").
    var town_workers = CityData.get_townsfolk_professions_count()
    var working_buildings: Dictionary = CityData.get_working_buildings_count()
    var working_buildings_by_profession: Dictionary = CityData.get_working_buildings_profession_count()
    for prof_id in town_workers:
        if prof_id == "all":
            continue
        _record_population_row(result, str(prof_id), int(town_workers[prof_id]), false)
        _record_scoped_population_rows(
                result, str(prof_id), working_buildings, working_buildings_by_profession)
    # The pseudo-profession "all" - always, as long as there is a population. Each of
    # its rules loses the ordinary citizens covered by a dedicated rule for the same
    # resource. Legendary people have their own professional rows and are not in
    # total_population, so they must not be subtracted from this headcount.
    var population_town_workers: Dictionary = CityData.get_townsfolk_professions_count(false)
    var population_working_buildings: Dictionary = CityData.get_working_buildings_count(false)
    var population_working_buildings_by_profession: Dictionary = CityData.get_working_buildings_profession_count(false)
    if CityData.total_population > 0:
        _record_population_row(result, "all", CityData.total_population, true,
                _merge_profession_counts(workers, population_town_workers), population_working_buildings,
                population_working_buildings_by_profession)
    # We count the totals for each row.
    for display_key in result:
        _finalize_population_row(result, display_key)
    # Whether the city can obtain the resource at all: produced, extracted or imported.
    # The tab "Trade" hides the rows that are unavailable right now under a disclosure,
    # so that the working list is not mixed with the resources the city cannot get.
    for display_key in result:
        result[display_key]["available"] = is_resource_obtainable(
                result[display_key], _planned_production_for())
    # The calculation is over: the plan of the production must not outlive it.
    _planned_prod_cache_valid = false
    return result

# Whether the city can obtain a resource or a group right now: it is already in the
# storage, it is produced (an actual or a planned output of a building/improvement) or
# it will be imported. A group is obtainable when at least one of its members is: the
# members are interchangeable.
#
# The only source of truth about the resources the city gets is the current production plan
# (CityData.get_planned_production_map) plus whatever already lies in the storage. A resource
# that is neither stored nor produced is beyond the reach of the city: no improvement extracts
# it, no recipe makes it, and the external trade that could import it is not implemented yet.
#
# The plan is given from the outside when the caller has already built it: the plan is the
# same for every row of the map, and building it costs a full pass over the buildings.
func is_resource_obtainable(row: Dictionary, planned: Variant = null) -> bool:
    var members: Array = row.get("members", [])
    if members.is_empty():
        return true
    var plan: Dictionary = planned if planned is Dictionary else CityData.get_planned_production_map()
    for pid in members:
        var member := str(pid)
        if CityData.get_storage_amount(member) > 0:
            return true
        if plan.has(member):
            return true
    return false

# Adds/complements a row of the card by the profession prof_id with count
# consumers. The same profession can come from two sources
# (the workers on the map and the residents in the buildings) - their amounts add up.
func _record_population_row(result: Dictionary, prof_id: String, count: int, is_population: bool,
        profession_counts: Dictionary = {}, working_buildings: Dictionary = {},
        working_buildings_by_profession: Dictionary = {}) -> void:
    if count <= 0:
        return
    var source_id: String = GameData.profession_source_id(prof_id)
    for entry in GameData.get_profession_consumption(prof_id):
        var consumer_count := count
        if is_population:
            consumer_count = _resident_consumer_count(_entry_display_key(entry), profession_counts,
                    working_buildings, working_buildings_by_profession)
        _append_population_entry(result, source_id, entry, consumer_count, is_population)

# Adds building-scoped consumption rules of prof_id, scaled only by active working
# copies of the buildings named in each rule's "buildings" field.
func _record_scoped_population_rows(result: Dictionary, prof_id: String, working_buildings: Dictionary,
        working_buildings_by_profession: Dictionary = {}) -> void:
    if working_buildings.is_empty() and working_buildings_by_profession.is_empty():
        return
    var source_id: String = GameData.profession_source_id(prof_id)
    for entry in GameData.get_profession_building_scoped_consumption(prof_id):
        var scoped: Array = entry.get("buildings", [])
        var consumer_count := _scoped_building_consumer_count(
                prof_id, scoped, working_buildings, working_buildings_by_profession)
        _append_population_entry(result, source_id, entry, consumer_count, false)

func _append_population_entry(result: Dictionary, source_id: String, entry: Dictionary, consumer_count: int, is_population: bool) -> void:
    if consumer_count <= 0:
        return
    var amount := int(entry.get("amount", 0)) * consumer_count
    if amount <= 0:
        return
    var display_key := _entry_display_key(entry)
    if display_key.is_empty():
        return
    var is_group: bool = bool(entry.get("is_group", false))
    if not result.has(display_key):
        result[display_key] = {
            "name": str(entry.get("product_name", display_key)),
            "is_group": is_group,
            "members": (entry.get("group_members", []) as Array).duplicate() if is_group else [str(entry.get("product_id", ""))],
            "icon": str(entry.get("icon", "")),
            "enabled": CityData.is_market_consumption_enabled(display_key),
            "priority": CityData.get_consumption_priority(display_key),
            "sources": {},
        }
    var row: Dictionary = result[display_key]
    if is_group and (row.get("members", []) as Array).is_empty():
        row["members"] = (entry.get("group_members", []) as Array).duplicate()
    var sources: Dictionary = row["sources"]
    var prev: Dictionary = sources.get(source_id, {})
    var prev_amount: int = int(prev.get("amount", 0))
    sources[source_id] = {
        "amount": prev_amount + amount,
        # The norm PER ONE consumer is declared in data/consumption/*.json without
        # multiplying by the consumer headcount; shown on the Trade card.
        "unit_amount": int(entry.get("amount", 0)),
        "interval": _entry_effective_interval(entry, true),
        "count": int(prev.get("count", 0)) + consumer_count,
        "is_population": is_population,
    }

# Recounts the totals of the row of the card: the number of the consumers and the planned
# rate of the expense per second. The rate is amount × SIMULATION_TICK / interval
# (the same formula as in the planned consumption and in the tooltips): interval = 0
# means "per tick", and a tick of the simulation equals a second.
func _finalize_population_row(result: Dictionary, display_key: String) -> void:
    var row: Dictionary = result[display_key]
    var sources: Dictionary = row["sources"]
    var population_count := 0
    var professions_count := 0
    var per_sec := 0.0
    # The norm per one consumer. A resource can have several buyers with
    # DIFFERENT norms (for example, "All residents" eat the fruits by 10 units/sec, and
    # a scholar - the feathers by 10 units/5 seconds). We show the norm of the most massive
    # buyer: the card has one row "The expense for 1", and the norm of the "main"
    # buyer is the only one which does not lie. The norms of the others are visible in
    # the tooltip of this row (see trade_tab._on_consumption_hover).
    var best_count := -1
    var per_consumer_per_sec := 0.0
    var per_consumer_amount := 0
    var per_consumer_interval := 0.0
    for source_id in sources:
        var entry: Dictionary = sources[source_id]
        var count := int(entry.get("count", 0))
        if bool(entry.get("is_population", false)):
            population_count = maxi(population_count, count)
        else:
            professions_count += count
        var amount := float(entry.get("amount", 0))
        var interval := float(entry.get("interval", 0))
        if interval > 0.0:
            per_sec += amount * CityData.SIMULATION_TICK / interval
        else:
            per_sec += amount * CityData.SIMULATION_TICK
        # The norm of the source per one consumer: unit_amount is the amount from
        # data/consumption.json, already without a multiplication by count (see
        # _record_population_row), therefore there is nothing more to divide by.
        var unit_amount := float(entry.get("unit_amount", 0))
        var unit_per_sec := (unit_amount * CityData.SIMULATION_TICK / interval
            if interval > 0.0 else unit_amount * CityData.SIMULATION_TICK)
        # On an equality of the consumers the one who eats more in the recalculation
        # per one wins: so at 1 fisherman and 1 resident the row does not show the norm
        # of a random profile.
        if count > best_count or (count == best_count and unit_per_sec > per_consumer_per_sec):
            best_count = count
            per_consumer_per_sec = unit_per_sec
            per_consumer_amount = int(unit_amount)
            per_consumer_interval = interval
    # The "all" headcount already excludes the citizens of the consuming
    # professions, therefore the two counts can be added: their sum is the whole
    # number of buyers of this resource, with nobody counted twice.
    row["consumers_total"] = population_count + professions_count
    row["per_sec"] = per_sec
    row["per_consumer_per_sec"] = per_consumer_per_sec
    row["per_consumer_amount"] = per_consumer_amount
    row["per_consumer_interval"] = per_consumer_interval

# The planned rate of the INCOME of the treasury by the TYPES of the profit - for the tooltip "Treasury"
# in the HUD of the map and in the top bar of the interface of the city.
# The analogue of "Production (planned)" on the tab "Resources": an even flow,
# it does not flicker on the ticks without a write-off. It returns a hierarchical structure:
#   {
#     "The consumption of the population": {              # the type of the profit (top level)
#       "All residents": {                       # the source (= the name of a profession/residents)
#         "fruit":  { coins_per_sec: 2.5, product_name: "Fruits" },
#         "salt":   { coins_per_sec: 0.5, product_name: "Salt" }
#       },
#       "Fisherman": {
#         "reed_boat": { coins_per_sec: 1.2, product_name: "Boats" }
#       }
#     }
#     # the future types: "Taxes", "Trade" - are added here by a separate
#     # function, so that the scale of the types is extended without a fix of the tooltip.
#   }
# Within one "source" the products can repeat (for example, for
# `@boats` the group is laid out by the members - each member by a separate
# pid). The tooltip sorts the sources and the products by the descending rate.
#
# The goods without a base price (price <= 0) are excluded: the price of the inner market
# for them = 0 and they do not participate in the profit.
func get_planned_treasury_income_map() -> Dictionary:
    var result: Dictionary = {}
    _fill_consumption_income(result)
    _fill_tax_income(result)
    _fill_seigniorage_income(result, false)
    return result

# The actual rate of the income of the treasury by the sources and the products for the last
# window of the display. If the first window is not yet finished, we use its current
# accumulator, so that the tooltip is not empty right after the start of the game.
# The taxes (the type "Taxes") do not depend on the window: they come every tick, therefore
# they are always added - the row of the tax does not go empty even in the first window after
# the start/load (see _fill_tax_income).
func get_actual_treasury_income_map() -> Dictionary:
    var product_income: Dictionary = CityData.treasury_income_product_snapshot
    var window_sec := CityData.treasury_window_length_sec
    if product_income.is_empty():
        product_income = CityData.treasury_income_product_accum

    var result: Dictionary = {}
    if not product_income.is_empty() and window_sec > 0.0:
        var income_by_source: Dictionary = {}
        for source_id in product_income:
            var source_products: Dictionary = product_income[source_id]
            for pid in source_products:
                var amount: int = int(source_products[pid])
                if amount <= 0:
                    continue
                if not income_by_source.has(source_id):
                    income_by_source[source_id] = {}
                income_by_source[source_id][pid] = {
                    "coins_per_sec": float(amount) / window_sec,
                    "product_name": GameData.get_product_name(pid)
                }
        if not income_by_source.is_empty():
            result[CityData.POPULATION_INCOME_TYPE] = income_by_source
    _fill_tax_income(result)
    _fill_seigniorage_income(result, true)
    return result

# The taxes are the second type of the income of the treasury ("The consumption of the population" + "Taxes").
# Each resident pays the base tax every tick once Taxation is learned, therefore the planned and
# the actual rate coincide and are counted by ONE expression from the current
# of the population: CityData.get_tax_income_per_tick() (the single source of truth, there
# is also the rate from data/game_balance.json). A city that has not learned Taxation pays no
# tax at all, and the type is not shown.
# The format of the record is a "flat" type (CityData.TREASURY_FLAT_TYPE_KEY): there is
# nothing to lay the tax out by the sources/products, therefore the tooltip
# draws it by one row "• Taxes: 2 × 3 persons = 6 / sec". "label" is the right
# part before the sign "=" (the rate × the number of payers, Tax Yard share and researched
# technology factor), the rate is formatted and added by the renderer (ui_helpers.show_treasury_tooltip).
func _fill_tax_income(result: Dictionary) -> void:
    var per_tick := CityData.tax_forecast(CityData.tax_percent())
    if per_tick <= 0:
        return
    var label: String = tr("%d × %d people") % [
        CityData.get_base_tax_per_citizen(), CityData.total_population
    ]
    if CityData.tax_percent() != CityData.neutral_tax_percent():
        label = tr("%s × %d people") % [str(CityData.poll_tax_per_person()), CityData.total_population]
    # The share of the working Tax Yards, capped as the collection reads it. The whole
    # phrase is one translatable format, so that every language keeps its own word
    # order around the percent.
    var tax_share: float = CityData.get_tax_collector_share()
    if tax_share > 0.0:
        var pct: float = snappedf(tax_share * 100.0, 0.1)
        var pct_text: String = str(int(pct)) if is_equal_approx(pct, floorf(pct)) else "%.1f" % pct
        label += tr(" + %s%% from the Tax Yard") % pct_text
    var technology_multiplier: float = CityData.get_tax_income_technology_multiplier()
    if not is_equal_approx(technology_multiplier, 1.0):
        label += tr(" × %.2f from researched technologies") % technology_multiplier
    if CityData.crime_income_loss() > 0:
        label += " × %.2f" % (1.0 - CityData.crime_income_loss() / 100.0)
    result[CityData.TAX_INCOME_TYPE] = {
        CityData.TREASURY_FLAT_TYPE_KEY: {
            "rate": float(per_tick) / CityData.SIMULATION_TICK,
            "label": label
        }
    }

# The seigniorage of the Mint is the third type of the income of the treasury. Unlike the tax,
# it is not a rate of its own: the coins arrive with the batches the Mint strikes, so the
# actual row is read from the accumulator of the window (CityData.record_treasury_income
# under the same type), and the plan estimates the rate from the working strikes.
# use_actual — which of the two the caller asks for: the planned map draws the estimate from
# the working strikes, the actual one draws what the treasury really took over the window.
func _fill_seigniorage_income(result: Dictionary, use_actual: bool) -> void:
    var rate: float = 0.0
    if use_actual:
        var window: Dictionary = CityData.treasury_income_snapshot
        if window.is_empty():
            window = CityData.treasury_income_accum
        if CityData.treasury_window_length_sec > 0.0:
            rate = float(window.get(CityData.SEIGNIORAGE_INCOME_TYPE, 0)) \
                    / CityData.treasury_window_length_sec
    else:
        rate = _planned_seigniorage_per_sec() * (1.0 - CityData.crime_income_loss() / 100.0)
    if rate <= 0.0:
        return
    result[CityData.SEIGNIORAGE_INCOME_TYPE] = {
        CityData.TREASURY_FLAT_TYPE_KEY: {
            "rate": rate
        }
    }

# The seigniorage the staffed Mints would bring per second: the yield of every strike recipe in
# the slots of a working Mint over the craft time of that recipe, with the same output
# multiplier the production tick applies (the tools of the worker, the specialization of the
# city, the technology bonuses).
func _planned_seigniorage_per_sec() -> float:
    var planned: float = 0.0
    var tm = CityData._get_townsfolk()
    if tm == null:
        return 0.0
    var city_water := CityData.has_city_fresh_water()
    var wm = CityData._get_worker_manager()
    for i in range(CityData.city_built_buildings.size()):
        var bld: Dictionary = CityData.city_built_buildings[i]
        if not tm.has_townsfolk(i):
            continue
        var prof_multiplier := 1.0
        if wm != null and not CityData.are_all_slots_empty(i):
            prof_multiplier = wm.get_building_production_bonus(i)
        var output_multiplier: float = prof_multiplier * tm.get_efficiency_multiplier(i) \
                * CityData.get_specialization_multiplier(CityData.SPEC_BUILDING_PRODUCTION) \
                * CityData.get_building_production_multiplier(str(bld.get("id", "")), city_water,
                        tm.get_profession(i))
        for recipe_id in bld.get("slots", []):
            var recipe: Dictionary = CityData.get_craft_by_id(str(recipe_id))
            if recipe.is_empty():
                continue
            if not CityData.currency_recipe_allowed(str(recipe.get("id", recipe_id)),
                    str(bld.get("id", ""))):
                continue
            if not recipe.get("display_result", {}).has(CityData.SEIGNIORAGE_YIELD_KEY):
                continue
            var craft_time: float = CityData.get_craft_time(recipe)
            if craft_time <= 0.0:
                continue
            var recipe_output_multiplier := output_multiplier
            if str(bld.get("id", "")) == "mint":
                recipe_output_multiplier = CityData.get_building_production_multiplier_for_recipe(
                        "mint", str(recipe_id), city_water, tm.get_profession(i), output_multiplier)
            planned += float(CityData.get_seigniorage_per_cycle(recipe, recipe_output_multiplier)) / craft_time
    return planned

# The income from the consumption on the inner market: the professional consumption
# of the workers + the urban consumption "all". The inputs of the recipes of the buildings and the improvements
# do not belong here: they are spent by the production, and not sold by the population.
# The market income lives under the type "The consumption of the population"; the other types
# ("Taxes" - see _fill_tax_income, "Trade" and so on) are added
# in parallel without a fix of this function.
# The planned income of the treasury from the market, FOLDED BY THE CARDS of the tab "Trade":
# display_key -> { "coins_per_sec": float, "by_source": { a profession: coins/sec } }.
#
# The key is display_key, and not a pid, exactly as in get_population_consumption_map: the
# card "Fruits" has six members of the group, and summing the income by a pid would mean
# showing six rows instead of one. The records of the plan are marked by display_key
# (see _record_planned_entry), therefore the folding is exact.
#
# The FORMULA is the same as in _fill_consumption_income (the plan "The consumption of the
# population" in the tooltip of the treasury): per_sec × the price, where the price is the market one with
# a correction for the average quality of what really lies in the storage. The general
# formula is moved out into _planned_market_income_per_pid, so that the card and the tooltip
# of the treasury physically could not differ in the number.
# The rows of the planned market income are the COMMON source of truth for the two
# consumers: the rows "Income" of the cards of the "Trade" and the block
# "The consumption of the population" in the tooltip of the treasury. It returns an array:
#   { "pid": String, "source": String, "coins_per_sec": float,
#     "product_name": String }
#
# The formula of the income is per_sec × the price, where the price is taken from
# _planned_market_income_per_pid (the market one, with a correction for the average quality
# of the storage). The formula lives in one place not out of love for the beauty: when the copies
# diverged, the card showed 3570 coins/sec, and the tooltip of the treasury 1260 -
# and neither of them looked broken.
#
# The plan of the consumption and the price of every good are given from the outside: they are
# the same for the whole calculation, and building the plan costs a full walk of the professions.
func _planned_market_income_rows(planned: Dictionary, per_pid: Dictionary) -> Array:
    var rows: Array = []
    for pid in per_pid:
        if not planned.has(pid):
            continue
        # A member of a group without a remainder and without a production is not sold: a group is
        # "any suitable goods", and without a filter all six members of the "Fruits" would fall into the income at once.
        # all six members of the "Fruits" at once.
        if not bool(per_pid[pid]["available"]):
            continue
        var market_price: float = float(per_pid[pid]["price"])
        var product_name: String = GameData.get_product_name(pid)
        for source_id in planned[pid]:
            var entry: Dictionary = planned[pid][source_id]
            if bool(entry.get("tiered_inactive", false)):
                continue
            var amount := float(entry.get("amount", 0))
            var interval := float(entry.get("interval", 0))
            # The per-second consumption of a record (see ui_helpers._planned_per_sec).
            var per_sec: float
            if interval > 0.0:
                per_sec = amount * CityData.SIMULATION_TICK / interval
            else:
                per_sec = amount * CityData.SIMULATION_TICK
            if per_sec <= 0.0:
                continue
            rows.append({
                "pid": str(pid),
                "source": str(source_id),
                "coins_per_sec": per_sec * market_price * (1.0 - CityData.crime_income_loss() / 100.0),
                "product_name": product_name,
            })
    return rows

func get_population_income_map() -> Dictionary:
    var result: Dictionary = {}
    var planned := get_planned_consumption_map(false)
    var per_pid := _planned_market_income_per_pid(planned)
    for row_data in _planned_market_income_rows(planned, per_pid):
        var pid := str(row_data["pid"])
        var entry: Dictionary = planned[pid].get(str(row_data["source"]), {})
        var dkey := str(entry.get("display_key", ""))
        # An empty display_key - the record is not from the consumption of the population (the demand
        # of the buildings, the feed of the improvements): these are the production inputs, they are not
        # sold to the city and do not belong to the market income.
        if dkey.is_empty():
            continue
        var coins := float(row_data["coins_per_sec"])
        if not result.has(dkey):
            result[dkey] = {"coins_per_sec": 0.0, "by_source": {}}
        var row: Dictionary = result[dkey]
        row["coins_per_sec"] = float(row.get("coins_per_sec", 0.0)) + coins
        var by_source: Dictionary = row["by_source"]
        by_source[str(row_data["source"])] = \
            float(by_source.get(str(row_data["source"]), 0.0)) + coins
    return result

# The ACTUAL income of the inner market for the window of the display, folded by
# the cards of the tab "Trade": display_key -> { "coins_per_sec": float,
# "by_source": { a profession: coins/sec } }. The format is the same as in
# get_population_income_map, but there it is the PLAN, and here it is the FACT.
#
# The source is the same records CityData.record_treasury_income(a profession, a price, a pid),
# from which the tooltip of the treasury and the row "Treasury: N [+X]" are collected. Therefore the sum
# of the rows "Income" of the cards is equal to the actual market profit of the treasury: there is
# nothing by which they could differ. But it is the FACT that must be shown: the plan (the whole demand × the price) is not
# limited by the storage and for a half-empty storage gave fantastical thousands
# of coins per second, which never were in the treasury.
#
# The key is computed EXACTLY as in get_population_income_map (the display_key
# of the planned record of the same "source + goods" pair): for a group it is "@<group>", and
# the income of the six members of the "Fruits" falls into one card, and not into six rows.
func get_actual_market_income_map() -> Dictionary:
    var result: Dictionary = {}
    var actual: Dictionary = get_actual_treasury_income_map().get(CityData.POPULATION_INCOME_TYPE, {})
    if actual.is_empty():
        return result
    var planned := get_planned_consumption_map(false)
    for source_id in actual:
        var products: Dictionary = actual[source_id]
        for pid in products:
            var entry: Dictionary = planned.get(str(pid), {}).get(str(source_id), {})
            var dkey := str(entry.get("display_key", ""))
            # An empty display_key - the income is not from the consumption of the population (see above).
            if dkey.is_empty():
                continue
            var coins := float(products[pid].get("coins_per_sec", 0.0))
            if not result.has(dkey):
                result[dkey] = {"coins_per_sec": 0.0, "by_source": {}}
            var row: Dictionary = result[dkey]
            row["coins_per_sec"] = float(row.get("coins_per_sec", 0.0)) + coins
            var by_source: Dictionary = row["by_source"]
            by_source[str(source_id)] = \
                float(by_source.get(str(source_id), 0.0)) + coins
    return result

# The general formula of the planned market income: pid -> { "price": int, "available": bool }.
# price is the price of the inner market with a correction for the average multiplier of the quality
# of the storage (CityData.get_stock_quality_price_multiplier): the quality of the future deal
# is unknown, and the plan at the ordinary quality would understate the fact.
# available is whether the goods have any stock/production at all. For a GROUP
# record a member without a presence is not sold: a group is "any suitable goods",
# and without a filter all six members of the "Fruits" would fall into the income at once.
#
# The plan of the consumption is given from the outside: it is the same for the whole calculation.
func _planned_market_income_per_pid(planned: Dictionary) -> Dictionary:
    var result: Dictionary = {}
    var planned_production := CityData.get_planned_production_map()
    for pid in planned:
        var market_price: int = int(round(
            float(CityData.get_internal_market_price(str(pid)))
            * CityData.get_stock_quality_price_multiplier(str(pid))))
        if market_price <= 0:
            continue
        var available := true
        for source_id in planned[pid]:
            var entry: Dictionary = planned[pid][source_id]
            if not bool(entry.get("is_group", false)):
                continue
            # A member of a group without a remainder and without a production does not go into the income.
            if CityData.get_storage_amount(str(pid)) <= 0 \
                    and int(CityData.production_rates.get(pid, 0)) <= 0 \
                    and planned_production.get(pid, {}).is_empty():
                available = false
                break
        result[str(pid)] = {"price": market_price, "available": available}
    return result

func _fill_consumption_income(result: Dictionary) -> void:
    var income_type := CityData.POPULATION_INCOME_TYPE
    if not result.has(income_type):
        result[income_type] = {}
    var type_dict: Dictionary = result[income_type]
    # Exactly the same rows as in the row "Income" of the cards of the "Trade"
    # (get_population_income_map) - a common helper, therefore a divergence of the numbers
    # between the card and the tooltip is impossible by construction.
    var planned := get_planned_consumption_map(false)
    var per_pid := _planned_market_income_per_pid(planned)
    for row_data in _planned_market_income_rows(planned, per_pid):
        var source_id := str(row_data["source"])
        if not type_dict.has(source_id):
            type_dict[source_id] = {}
        var source_dict: Dictionary = type_dict[source_id]
        source_dict[str(row_data["pid"])] = {
            "coins_per_sec": float(row_data["coins_per_sec"]),
            "product_name": str(row_data["product_name"]),
        }

# Writes the planned consumption of the profession prof_id with count
# consumers into the result. For the pseudo-profession "all" count = the population of the city and
# is_population = true (the tooltip shows "(N persons)"); each of its rules is then
# reduced by the citizens of the professions with a dedicated rule for the same resource.
func _record_profession_planned(result: Dictionary, prof_id: String, count: int, is_population: bool,
        profession_counts: Dictionary = {}, working_buildings: Dictionary = {},
        working_buildings_by_profession: Dictionary = {}):
    if count <= 0:
        return
    var source_id: String = GameData.profession_source_id(prof_id)
    for entry in GameData.get_profession_consumption(prof_id):
        var consumer_count := count
        if is_population:
            consumer_count = _resident_consumer_count(_entry_display_key(entry), profession_counts,
                    working_buildings, working_buildings_by_profession)
        _append_planned_consumption_entry(result, source_id, entry, consumer_count, is_population)

func _record_scoped_profession_planned(result: Dictionary, prof_id: String, working_buildings: Dictionary,
        working_buildings_by_profession: Dictionary = {}) -> void:
    if working_buildings.is_empty() and working_buildings_by_profession.is_empty():
        return
    var source_id: String = GameData.profession_source_id(prof_id)
    for entry in GameData.get_profession_building_scoped_consumption(prof_id):
        var scoped: Array = entry.get("buildings", [])
        var consumer_count := _scoped_building_consumer_count(
                prof_id, scoped, working_buildings, working_buildings_by_profession)
        _append_planned_consumption_entry(result, source_id, entry, consumer_count, false)

func _append_planned_consumption_entry(result: Dictionary, source_id: String, entry: Dictionary, consumer_count: int, is_population: bool) -> void:
    if not CityData.is_market_consumption_enabled(_entry_display_key(entry)):
        return
    if consumer_count <= 0:
        return
    var amount = int(entry.get("amount", 0)) * consumer_count
    if amount <= 0:
        return
    var interval = float(entry.get("interval", 0))
    var is_group: bool = entry.get("is_group", false)
    var tiered := _has_member_overrides(entry)
    var active_tier := ""
    if tiered:
        # The planned production is shared by all the entries of one calculation (see
        # _planned_production_for): it is the same for every one of them.
        active_tier = _best_available_tier_member(entry, _planned_production_for())
    var targets: Array = entry.get("group_members", []) if is_group else [entry.get("product_id", "")]
    var group_name: String = str(entry.get("product_name", "")) if is_group else ""
    for pid in targets:
        var pid_str := str(pid)
        if pid_str.is_empty():
            continue
        var pid_interval: float = GameData.get_entry_member_interval(entry, pid_str) if tiered else float(interval)
        var inactive: bool = tiered and not active_tier.is_empty() and pid_str != active_tier
        _record_planned_entry(result, pid_str, source_id, amount, pid_interval, consumer_count, is_group, group_name, is_population, str(entry.get("display_key", "")), inactive)

# The helper of the recording/aggregation of the planned consumption (see get_planned_consumption_map).
# The key by_source is the identifier of the source (GameData.get_source_display_name).
func _record_planned_entry(result: Dictionary, pid: String, source_id: String, amount: int, interval: float, count: int, is_group: bool, group_name: String, is_population: bool, display_key: String = "", tiered_inactive: bool = false):
    if not result.has(pid):
        result[pid] = {}
    var by_source: Dictionary = result[pid]
    if not by_source.has(source_id):
        by_source[source_id] = {"amount": 0, "interval": interval, "count": 0, "is_group": false, "group_name": "", "is_population": false, "display_key": "", "tiered_inactive": tiered_inactive}
    var entry: Dictionary = by_source[source_id]
    entry["amount"] = int(entry.get("amount", 0)) + amount
    entry["interval"] = minf(float(entry.get("interval", interval)), interval)
    entry["count"] = maxi(int(entry.get("count", 0)), count)
    entry["is_group"] = bool(entry.get("is_group", false)) or is_group
    if str(entry.get("group_name", "")) == "":
        entry["group_name"] = group_name
    entry["is_population"] = bool(entry.get("is_population", false)) or is_population
    entry["tiered_inactive"] = bool(entry.get("tiered_inactive", false)) and tiered_inactive
    # display_key addresses the CARD, and pid - a concrete goods. The same
    # consumption of the "Fruits" is written by the plan into each member of the group, and without
    # display_key it would be impossible to fold these records back into one row
    # of the card (see get_population_income_map). An empty value - the record is not
    # from the consumption of the population (the demand of the buildings, the feed of the improvements), it does not
    # participate in the market income.
    if str(entry.get("display_key", "")) == "" and not display_key.is_empty():
        entry["display_key"] = display_key

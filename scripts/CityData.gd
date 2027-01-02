# CityData.gd (Autoload)
@tool
extends Node

const UI_THEME = preload("res://scripts/ui_theme.gd")

# The storage and the production
var city_storage: Dictionary = {}
# The breakdown of the storage by quality: product_id -> { "common": N, "fine": N, ... }
# The sum over all the levels of the quality is always equal to city_storage[product_id].
var city_quality_detail: Dictionary = {}
# The actual counters of the production/consumption for the current tick of the simulation.
# They are needed to determine the famine (CityData._check_population_change compares
# the sums over the food_pool) and for the TopBar (city_ui._update_food_label — the label
# "Food: N [+Y / -Z]" with the fact per tick, a fallback to the planned at a zero
# fact). The breakdown by the sources (production_sources / consumption_sources)
# has been removed from the tooltip of the tab "Resources", and the sources themselves
# are no longer maintained.
var production_rates: Dictionary = {}
var consumption_rates: Dictionary = {}
var city_food_pool: Dictionary = {}
# The goods available in a meaningful amount during the current tick:
# product_id -> true. Seeded from the stock at the start of the tick (at least
# food_per_citizen units — enough to feed one resident) and extended by arrivals
# that reach that level. A diversity bonus counts the members of its
# group in this set: a good produced and consumed within one tick still counts,
# while a leftover below one resident's ration does not.
var present_this_tick: Dictionary = {}
# Ticks since the last arrival or write-off of a good: product_id -> int. A good
# that only lies in the storage has a growing age and stops counting for a
# diversity bonus — a static hoard is not an opportunity to use a variety.
# Reset to 0 by add_to_storage()/remove_from_storage(), advanced once per tick.
var diversity_flow_age: Dictionary = {}
const DIVERSITY_FLOW_WINDOW_TICKS: int = 10
# --- THE INTERNAL MARKET (the tab "Trade") ---
# The key of the state in all three dictionaries below is the DISPLAY_KEY of the resource: the id
# of a single product ("feathers") or an "@group" ("@boats"). This is exactly the
# key which GameData.get_profession_consumption() puts into the record
# (the field display_key), therefore the addressing is the same both for the single
# resources and for the groups of products.
#
# market_consumption_enabled — whether the city is allowed to buy this resource on the
# internal market (the toggle on the card of "Trade"). The absence of the key =
# allowed (by default the market is open for everything).
var market_consumption_enabled: Dictionary = {}
# consumption_priority — the priority of the write-off BY QUALITY on the internal
# market: "best" | "worst" | "random" (data/qualities.json,
# priority_options). The default — GameData.get_quality_priority_default(),
# exactly as quality_priority of the buildings (see building_panel).
var consumption_priority: Dictionary = {}
# market_consumption_rates — the ACTUAL consumption on the internal market
# for the current tick: product_id -> units. A separate counter, because the
# common consumption_rates is mixed with all the channels (including the production
# inputs of the buildings), and the card of "Trade" needs exactly the market. It lives exactly
# one tick of the simulation, it is cleared in reset_counters() — as the other rates.
var market_consumption_rates: Dictionary = {}
# market_consumption_accum / _snapshot — the same fact, but accumulated over the DISPLAY
# window, and not over one tick. The tick counter is not enough: the display
# interval is configured by the player (1..5 sec), and when it is read once in 2-5 seconds
# the tick counter has almost always already been cleared (reset_counters) — the "fact" in the card
# would either not appear at all, or would jump between the zeroes. The window gives a stable
# value, which is also visible at the refresh rate of 1 sec.
# It is filled in record_market_consumption(), reset into the snapshot in
# rotate_market_consumption_window() (next to rotate_treasury_window).
var market_consumption_accum: Dictionary = {}
var market_consumption_snapshot: Dictionary = {}
var city_built_buildings: Array = []
var domesticated_animals: Array = []
var domesticated_plants: Array = []
var domesticated_resources: Array = []
# The treasury of the city (the coins). It is always a whole number; it is replenished by the consumption of the
# resources on the internal market (see add_treasury / get_internal_market_price and
# docs.md, "The treasury of the city and the internal market").
var treasury: int = 0
# The fractional part of the upkeep due by each source. The charge is made in whole coins,
# so a cheap improvement (0.2 coins/sec) is paid once every several ticks. Saved with the city.
var maintenance_source_accum: Dictionary = {}
# The pause between the warnings about an unpaid upkeep, in seconds (runtime only).
var maintenance_warning_cooldown: float = 0.0

# The construction of the buildings: the key -> the data
var building_construction: Dictionary = {}

# --- THE CURRENCY MODES ---
# There are no physical coin or banknote goods. Coin strikes and paper credit are
# virtual recipes whose seigniorage goes straight to the treasury. The mode is a
# city setting, not a technology bonus: Coins only is the ordinary game.
const CURRENCY_COINS := "coins"
const CURRENCY_PAPER := "paper"
const CURRENCY_MIXED := "mixed"
const CURRENCY_MODES := ["coins", "paper", "mixed"]
const PAPER_MONEY_TECH := "paper_money"
const PAPER_MONEY_RECIPE := "print_paper_money"
const COIN_STRIKE_RECIPES := [
    "strike_copper_coins", "strike_silver_coins", "strike_gold_coins",
]
var currency_mode: String = CURRENCY_COINS

# The technologies
var unlocked_technologies: Array = []
var current_research_tech_id: String = ""
var current_research_science_cost: int = 0
var research_progress: float = 0.0
var research_science_accumulated: float = 0.0
# The banked research progress by technology: tech_id -> {"accumulated": float, "cost": int}.
# Switching the researched technology does not lose the accumulated science; the cost is
# the effective price snapshotted when the technology was first started.
var research_progress_by_tech: Dictionary = {}

# The messages for the HUD after the completion of a research (about the found resources)
var current_era_index: int = 0
# The units the city has PRODUCED IN THE CURRENT ERA: product_id -> units. The requirements of the
# transition into the next era (data/eras.json, advance_requirements) are measured against them,
# therefore the counter is cleared when the era changes. Inside one era it only grows: a good that
# is eaten, sold or spent later still counts, because the requirement measures the work of the city
# and not its shelves. For the first era the count of the era is the count of the whole game.
var produced_in_era: Dictionary = {}
# The coins the city has EARNED IN THE CURRENT ERA. It counts the income only (taxes, the internal
# market, the sales to the towns, the seigniorage of the Mint) and never the coins that merely lie
# in the treasury: a refund of a cancelled build or of a scouting is the player's own money coming
# back, and the starting treasury was never earned at all. Like produced_in_era it is cleared when
# the era changes, because the requirement measures the work of the era and not its savings.
var money_earned_in_era: int = 0

# --- THE POPULATION ---
var last_research_messages: Array = []

# The debug toggle: whether the population consumes the food. It is managed from the
# debug menu (the item "Toggle the consumption of the food"), it is NOT saved to the save —
# this is a runtime bypass toggle for the debugging, and not a game state.
var total_population: int = 1
var idle_population: int = 1 # the free citizens (not busy anywhere)
# The residents served by one building without production slots (a well, the sewers).
# A fraction still gets one, so a living city can always have its first such building.
const RESIDENTS_PER_INFRASTRUCTURE_BUILDING: int = 10
# The name of the city — it is chosen by the player in the dialog at the start of a new game.
# An empty string = the name is not set yet (then it is not drawn on the map).
var city_name: String = ""
# The side of the square world map (in hexes), chosen by the player in the world settings
# of a new game. Applied in main_map._load_map_config; a loaded game restores its own size.
var world_map_size: int = 60
# The number of towns the world is generated with, chosen by the player in the world settings
# of a new game. Read by town_manager.generate_towns; a loaded game restores its own towns.
var world_town_count: int = 16
# The number of foreign partners of a new game, chosen in the world settings (see
# foreign_partner_manager.gd). A loaded game restores its own partners.
var world_partner_count: int = 6
# The multiplier of the number of specimens each resource spawns, chosen by the player in
# the world settings of a new game ("Resource density"). Read by map_generator when it
# resolves spawn_count; the resources are baked into the map at generation time, so the
# setting is not part of the save — a loaded game restores its own map.
var world_resource_density: float = 1.0
# The climate belt the city starts in, chosen by the player in the world settings of a new
# game ("Climate"): "random" rolls the latitude, the other values are the temperature belts
# of the generator. Read by map_generator when it places the equator; the climate is baked
# into the map at generation time, so the setting is not part of the save.
var world_climate: String = "random"
# The seed the world is generated from. The preview of the new game window runs the generator's
# own stages from the seed it shows and hands that seed over, so the map the player saw is the
# map the player gets. Zero means the world was not previewed (a test, a direct scene run) and
# rolls a seed of its own. The map is baked at generation time, so the seed is not part of the
# save.
var world_seed: int = 0

# The sea generation settings a new game starts from. The player changes them in the world
# settings of a new game (the "Seas" section), and SeaManager reads the result from
# world_sea. The meaning of the fields is described in docs.md, "Seas and beaches".
# The field name prefix tells which mode it belongs to: "edge_*" is read only in the "edge"
# mode, "noise_*" only in the "noise" mode, the rest is common to all modes.
const DEFAULT_SEA := {
    "mode": "edge",
    "sides": [1, 2],
    "max_sea_depth": 28,
    "coast_max_depth": 3,
    "edge_width_min": 0,
    "edge_width_max": 45,
    "edge_envelope_strength": 0.5,
    "edge_islands_enabled": true,
    "edge_island_size": [1, 5],
    "edge_island_density": 0.03,
    "edge_island_min_distance": 3,
    "edge_island_max_attempts": 60,
    "noise_sea_level": 0.0,
    "noise_strength": 0.35,
    "noise_edge_gradient": 1.0,
    "noise_city_bump": 0.5,
    "noise_city_bump_radius": 8,
}

# The sea generation settings of the world being generated, chosen by the player in the
# world settings of a new game. The sea is built from them at generation time, so they are
# not part of the save: a loaded game restores its own map.
var world_sea: Dictionary = DEFAULT_SEA.duplicate(true)

# The river generation settings a new game starts from. The player changes them in the world
# settings of a new game (the "Rivers" section), and RiverManager reads the result from
# world_rivers. Main rivers run from a source in the mountains to a lake or the sea;
# tributaries flow into the rivers. The lengths are measured in path points.
#
# The counts are AVERAGES on a standard map, not fixed numbers: when the rivers follow the map
# size, each world rolls its own count around the average (see main_menu.gd). The minimum
# lengths are hard constraints and stay exact. Some of the rivers that reach a lake or the sea
# split into distributaries; the chance of that is rolled per river.
const DEFAULT_RIVERS := {
    "num_main_rivers": 6,
    "num_tributaries": 10,
    "min_river_length": 8,
    "min_tributary_length": 4,
    # A main river that mouths into a lake or the sea may split into distributaries. The roll
    # is per river, whatever the water it reaches.
    "delta_chance": 0.35,
}

# The river generation settings of the world being generated, chosen by the player in the
# world settings of a new game. The rivers are built from them at generation time and are
# saved as geometry, so the settings are not part of the save.
var world_rivers: Dictionary = DEFAULT_RIVERS.duplicate(true)

var food_for_new_settler: int = 1000
var food_per_citizen: int = 10
    # The record of the FACT of the write-off on the internal market for the tick. A separate counter
    # (market_consumption_rates), because the common consumption_rates
    # is mixed with the production inputs of the buildings. It is written from worker_manager
    # exactly at those places where the resource leaves the city for money.
var food_consumption_enabled: bool = true
# The debug toggle: ignore the requirements of the technologies. When it is on —
# the research does not check the prerequisites and the restriction by the eras (it is possible to learn
# the technologies of the next eras). The toggle from the debug menu, is NOT saved to the save.
# Only the selected technology is learned at that time — the predecessors are not
# are added automatically.
var ignore_tech_requirements: bool = false
# The debug toggle: ignore the requirements of the construction. When it is on —
# ALL the actions which spend time or resources are performed instantly and for free:
#   * the buildings in the city and their improvements ( upgrades) — instantly, without the queue of
#     the builds and without the limit of the simultaneously building objects, the additional
#     materials (additional_cost) are not checked and not written off, the additional
#     conditions (additional_req) and the population limits of infrastructure are considered met;
#   * the improvements and all the special actions on the map (the felling of the forest, the gathering of the wild plants,
#     the drainage of the marshes, the demolition of an improvement, the road) — instantly;
#   * the scouting of a chunk — instantly and for free (the coins are not written off from the treasury);
#   * the claiming of the territory (the purchase of a chunk) — instantly and for free.
# The toggle from the debug menu, is NOT saved to the save. The technological requirements
# (unlock_tech) it does NOT cancel — there is a separate toggle for that
# ignore_tech_requirements.
var ignore_build_requirements: bool = false

# --- THE TICK OF THE GAME SIMULATION ---
# The single step of the whole game simulation: the production of the improvements and the buildings (the crafting
# of the slots), the consumption of the food by the population, the occupational and the city consumption,
# the feed of the pastures, the base growth of the science and so on — everything ticks once per SIMULATION_TICK
# seconds (the step in main_map._process). The improvements output the "produces" of their
# resource as a continuous per-second rate, so one tick advances the output by
# produces × SIMULATION_TICK.
const SIMULATION_TICK: float = 1.0

# --- THE DISPLAY INTERVAL OF THE RESOURCES (the setting "Settings → Game → The interval
# of the update of the data about the resources"). The simulation ticks every SIMULATION_TICK
# seconds, and the DISPLAY of the resources (the tab "Resources", the top bar of the city,
# the tooltip of the details of a building, the left column of the control panel, the tooltips with the resources)
# is updated no more often than once per resource_display_interval seconds.
#
# The mechanics is the "era of the display" (epoch): a single counter in the autoload, which
# is advanced by main_map._process (on the pause of the tree _process does not go — the interval
# is counted in the game time). Every UI place stores the last seen
# era and is updated only when it has changed (resource_display_due) —
# in this way all the places are updated simultaneously, by one "jerk" per interval.
# The updates on the explicit actions of the player (opening a window, a click on a hex, a change
# of the assignments, the toggle of the food) do NOT wait for the era — they are called directly and after
# themselves they synchronise the era.
#
# The acceptable values: 1..5 seconds with a step of 1: the data changes only on
# the ticks of 1 second, a fractional interval would give only an uneven rhythm of the
# updates (the updates would fall into a different phase of the ticks) with invariably
# correct whole numbers on the screen.
var resource_display_interval: float = 1.0
var resource_display_epoch: int = 0
var _resource_display_accum: float = 0.0

# Sets the display interval of the resources (step 1, range 1..5 sec).
# A change of the value resets the accumulator and raises the era — all the places
# are updated immediately at the nearest check. The same value is a no-op.
func set_resource_display_interval(value: float) -> void:
    var new_interval := clampf(roundf(value), 1.0, 5.0)
    if is_equal_approx(new_interval, resource_display_interval):
        return
    resource_display_interval = new_interval
    _resource_display_accum = 0.0
    resource_display_epoch += 1

# Accumulates the game time and raises the era, when the interval has passed.
# It is called from main_map._process every frame.
func tick_resource_display(delta: float) -> void:
    if resource_display_interval <= 0.0:
        return
    _resource_display_accum += delta
    if _resource_display_accum >= resource_display_interval:
        # fmod holds the phase instead of accumulating an endless remainder: the interval
        # is a multiple of the tick step (1 sec), the fractional part almost does not accumulate.
        _resource_display_accum = fmod(_resource_display_accum, resource_display_interval)
        resource_display_epoch += 1
        # The display window of the breakdown of the treasury is updated by its own rhythm
        # (treasury_window_length_sec, by default 3 sec — see
        # DEFAULT_TREASURY_WINDOW_SEC). The binding to the era of the resources is convenient
        # for the UI (with one tick "the resources have updated → the breakdown of the
        # treasury has updated"), but the segment is shorter: the era ticks once per
        # resource_display_interval (1..5 sec), and here we count our own ticks
        # with the same delta as the resource era (an even step of 1 sec is not needed —
        # the accuracy requires only "plus or minus a second").
        _treasury_window_accum_sec += float(resource_display_interval)
        if _treasury_window_accum_sec >= treasury_window_length_sec:
            rotate_treasury_window()
            _treasury_window_accum_sec = 0.0
        # The window of the fact of the consumption of the market — by the length of the resource era (1..5 sec):
        # the card of "Trade" is updated exactly then, therefore its "fact"
        # must be accumulated exactly after the same. It has no length of its own
        # deliberately — any other one would cut the card off for an interval, and
        # with an interval of 5 sec a window of 3 sec would be updated more often than the card.
        rotate_market_consumption_window()

# The accumulator of the game time for the window of the breakdown of the treasury. Only here.
var _treasury_window_accum_sec: float = 0.0

# True, if the place has not updated the display of the resources since the last check.
# The caller remembers CityData.resource_display_epoch after the update.
func resource_display_due(last_epoch: int) -> bool:
    return last_epoch != resource_display_epoch

# --- THE ERAS ---
# Returns the index of the era of the technology in GameData.eras.
# If the technology is not found, or its era is absent from the list of the eras — -1.
func get_tech_era_index(tech_id: String) -> int:
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null:
        return -1
    var era_id: String = tech_data.get("era", "")
    for i in range(GameData.eras.size()):
        if GameData.eras[i].get("id", "") == era_id:
            return i
    return -1

# Is it allowed to learn the technology by the eras: only the technologies of the
# current and the previous eras are allowed. The technologies of the next era are inaccessible,
# even if all their prerequisites are met.
func is_tech_era_allowed(tech_id: String) -> bool:
    # Debug: with "do not observe the requirements" enabled the restriction by the eras
    # is removed — it is possible to learn the technologies of any era.
    if ignore_tech_requirements:
        return true
    var era_idx := get_tech_era_index(tech_id)
    # A technology without a known era is not blocked (a protection from incorrect data).
    if era_idx < 0:
        return true
    return era_idx <= current_era_index

# The human-readable name of the era by the index; for an incorrect index — an empty string.
func _get_era_name_by_index(index: int) -> String:
    if index < 0 or index >= GameData.eras.size():
        return ""
    return GameData.eras[index].get("name", "")

# The transition to the next era. It is called from main_map.advance_to_next_era().
func advance_era() -> void:
    if current_era_index < GameData.eras.size() - 1:
        current_era_index += 1
    emit_signal("city_updated")

# --- THE PRODUCTION OF THE ERA AND THE REQUIREMENTS OF THE TRANSITION ---
# The requirements of the transition INTO an era live on the era itself in data/eras.json:
#   "advance_requirements": [ {"category": "food", "amount": 10000, "icon": "wheat.png"},
#                             {"money": true, "amount": 10000} ]
# A record names exactly one thing to count: a category of data/categories.json ("category"),
# a single good ("product") or the coins earned in the era ("money"). The amount is the number
# of units — or of coins — the city must have gained during the CURRENT era. Every record of the
# list has to be met; an era without the field has no goal and is therefore never offered for
# the transition.

# The picture of a requirement on coins, when the record carries no icon of its own.
const MONEY_REQUIREMENT_ICON: String = "coin_stack.png"

# The units of a good the city has produced in the current era.
func get_era_produced(pid: String) -> int:
    return int(produced_in_era.get(pid, 0))

# Records the production of amount units of a good. It is called where the units are made, and
# not where they arrive: a load that is still on the road is already produced.
# A good with an additional ingredient counts as its base, so that the counter of the good and
# the sum of its category agree.
func record_era_production(pid: String, amount: int) -> void:
    if pid.is_empty() or amount <= 0:
        return
    var base := str(GameData.parse_generated_id(pid).get("base", ""))
    var key := base if not base.is_empty() and GameData.products.has(base) else pid
    produced_in_era[key] = int(produced_in_era.get(key, 0)) + amount

# The fractional remainders of the virtual products. Science and entertainment are credited as
# rates (points, units per second), so the units of the era cannot be counted by rounding every
# tick: a rate of 1 point per second counted 60 times a second would round to zero every time.
# The fraction is accumulated here and a whole unit is passed to record_era_production only when
# it is actually due. Less than one unit is never stored, so the remainder needs no save.
var _era_virtual_fractions: Dictionary = {}

func record_era_production_rate(pid: String, amount: float) -> void:
    if pid.is_empty() or amount <= 0.0:
        return
    var acc := float(_era_virtual_fractions.get(pid, 0.0)) + amount
    var whole := int(floor(acc))
    if whole <= 0:
        _era_virtual_fractions[pid] = acc
        return
    _era_virtual_fractions[pid] = acc - float(whole)
    record_era_production(pid, whole)

# The units of every good of a category (data/categories.json) produced in the current era.
func get_era_produced_of_category(category_id: String) -> int:
    if category_id.is_empty():
        return 0
    var total := 0
    for pid in produced_in_era:
        if str(GameData.products.get(pid, {}).get("category", "")) == category_id:
            total += int(produced_in_era[pid])
    return total

# The coins the city has earned in the current era towards a requirement on money.
func get_era_earned_money() -> int:
    return money_earned_in_era

# Records the income of the era. It is called where the coins are EARNED — the taxes, the internal
# market, the sales to the towns and the seigniorage of the Mint all pass through
# record_treasury_income, which is the single place of the call. A refund is not an income: it
# comes back through add_treasury next to a negative record_treasury_expense, and never here.
func record_era_income(amount: int) -> void:
    if amount <= 0:
        return
    money_earned_in_era += amount

# Clears the count of the era. The transition to the next era starts a new count: the requirement
# of the era that has just begun is measured by what that era alone has produced and earned.
func reset_era_counters() -> void:
    produced_in_era.clear()
    _era_virtual_fractions.clear()
    money_earned_in_era = 0

# The requirements of the transition into the era; an empty list for an era without a goal or
# for an index outside the list of the eras.
func get_era_requirements(era_index: int) -> Array:
    if era_index < 0 or era_index >= GameData.eras.size():
        return []
    var raw = GameData.eras[era_index].get("advance_requirements", [])
    return raw if raw is Array else []

# Whether a requirement record counts the coins earned in the era. The flag is read strictly:
# only a real boolean true counts, so a typo like "money": "yes" (or "false") leaves the record
# counting goods instead of silently switching the whole goal to the money.
func is_money_requirement(req: Dictionary) -> bool:
    var flag = req.get("money", false)
    return flag is bool and bool(flag)

# The units the city has gained in the current era towards one requirement record: the produced
# units of a category or of a single good, or the earned coins.
func get_era_requirement_progress(req: Dictionary) -> int:
    if is_money_requirement(req):
        return get_era_earned_money()
    var category := str(req.get("category", ""))
    if not category.is_empty():
        return get_era_produced_of_category(category)
    return get_era_produced(str(req.get("product", "")))

# The units a requirement record asks for.
func get_era_requirement_amount(req: Dictionary) -> int:
    return maxi(0, int(req.get("amount", 0)))

func is_era_requirement_met(req: Dictionary) -> bool:
    return get_era_requirement_progress(req) >= get_era_requirement_amount(req)

# The name of what a requirement counts: the name of the category, of the good or of the coins.
func get_era_requirement_name(req: Dictionary) -> String:
    if is_money_requirement(req):
        return tr("Coins earned")
    var category := str(req.get("category", ""))
    if not category.is_empty():
        return GameData.get_category_name(category)
    return GameData.get_product_name(str(req.get("product", "")))

# The icon of a requirement: its own "icon" field, otherwise the icon of the good — or the coins.
# A category has no picture of its own, and the requirement carries one when it is worth a picture.
func get_era_requirement_icon(req: Dictionary) -> String:
    var icon := str(req.get("icon", ""))
    if not icon.is_empty():
        return icon
    if is_money_requirement(req):
        return MONEY_REQUIREMENT_ICON
    return str(GameData.products.get(str(req.get("product", "")), {}).get("icon", ""))

# Whether the requirements of the transition into the era are met. An era without requirements
# is not ready: there is nothing to measure, and nothing to offer.
func is_era_advance_ready(era_index: int) -> bool:
    var requirements := get_era_requirements(era_index)
    if requirements.is_empty():
        return false
    for req in requirements:
        if not (req is Dictionary) or not is_era_requirement_met(req):
            return false
    return true

# --- THE SCIENCE ---
# The base income of the science of the city (points/sec). The city never produces less than
# this rate, even without the science buildings — so that the early game is not blocked.
const BASE_SCIENCE_PER_SEC: float = 1.0
# The research cost grows with the number of technologies already known: each known
# technology adds RESEARCH_COST_GROWTH_PER_TECH to the multiplier, up to
# RESEARCH_COST_MAX_MULTIPLIER. The price is snapshotted when a research starts (and
# banked with its progress), so learning other technologies in between does not move it.
const RESEARCH_COST_GROWTH_PER_TECH: float = 0.01
const RESEARCH_COST_MAX_MULTIPLIER: float = 2.0
# The cache of the contribution of the working science buildings to the rate of the research (points/sec).
# It is recalculated from scratch once per tick of the simulation in do_tick(). The formula per building:
#   (additional_yield.science + the weighted average of the special_yield of the consumed
#    mixture of the bases) × the bonus of the profession of the scholar (the writing set, ×1.25).
# Neither required nor the craft_time of the recipe "Science" are included in the rate of the science:
# the recipe is only a "pass" (while the raw material is available, the scholars work), its input
# only sets the expense of the fuel. The rate of the work of the scholars is determined by the
# special_yield of the bases themselves (see docs.md, "Science: production and research").
# There is no pool of science — the produced science is not accumulated in the storage, but directly
# is added to the rate of the learning of the technologies (see get_science_rate_per_sec,
# of the display window, and the tooltip of the breakdown (see rotate_treasury_window above):
# the sum accumulated over the window is divided by the length of the window. Both numbers are the FACT by the
# same points where add_treasury/spend_treasury is called; there are no planned maps here
# and none are needed: the treasury has no planned rate of the expenses (the expenses are the event-based
# spendings of the player), and the income is written into the flat accumulator next to the replenishment anyway.
# This is the same data that the tooltip reads, — the rows in the HUD and in the city cannot
# diverge from the breakdown.
# tick_research_science_continuous).
var science_buildings_rate_per_sec: float = 0.0
# The cache of the breakdown of the rate of the science by the sources (for the tooltip on the tab
# "Technologies"). It is filled in once per tick in do_tick() next to
# science_buildings_rate_per_sec from the same values:
#   {
#     "base": 1.0,                  # BASE_SCIENCE_PER_SEC
#     "buildings": [                # for each working science building
#         "name": "Scriptorium",
#         "fixed": 3.0,             # additional_yield.science, WITHOUT the bonus
#         "mediums": 2.0,           # the weighted average of the special_yield of the mixture, WITHOUT the bonus
#         "bonus": 1.25,            # the multiplier of the profession (the writing set)
#         "efficiency_bonus": 1.5,  # the legendary resident's own efficiency
#         "tech_bonus": 1.15,       # the multiplier of Astronomy, kept separate from the consumption
#         "mediums_names": ["Papyrus"],        # what is actually consumed
#         "bonus_names": ["Writing Set"],            # what gives the bonus of the consumption
#       }, ...
#     ],
#     "total": 7.5,                 # = get_science_rate_per_sec()
#   }
# The total of a building = (fixed + academy_bonus + mediums) × bonus × efficiency × tech_bonus
# × (1 + education) — it is assembled in the tooltip. The academy bonus is kept separate from the
# building's own base.
# Before the first tick — an empty dictionary (the tooltip shows only the base).
var science_breakdown: Dictionary = {}

var public_order_building_income := 0.0
var public_order_worker_income := 0.0
var working_lawkeepers := 0

# --- THE HEALTH ---
# The health of the city is a pure dynamics like the public order: the base care of the
# city plus the healers' houses, the working healers and the resorts, minus what the
# citizens consume (get_health_income / get_health_expense). There is no stored pool:
# the balance of the last tick IS the state, and its tiers drive the production penalty,
# the happiness deduction, the stop of the growth and the epidemic (health_tier).
# The need of the citizens is not linear in the headcount: above the reference
# population the crowding raises the drain per citizen (get_health_crowding_multiplier).
var health_building_income := 0.0
var health_worker_income := 0.0
# Published per tick: the merged income of the map improvements (a resort on a mineral
# spring). The improvements accumulate into health_improvements_income during the
# production tick; _tick_health merges and resets it, like the entertainment does.
var health_improvement_income := 0.0
var health_improvements_income: Dictionary = {}
# The epidemic deaths: deaths per second accumulate fractionally until a whole citizen
# is taken. Only the tier 3 of the health dynamics feeds it.
var health_death_debt := 0.0
# The time left until the city may have the next birth. The food for a new settler is
# necessary but not sufficient: see game_balance.population_birth_cooldown_sec.
var birth_cooldown := 0.0

func happiness_per_lawkeeper(policy := "") -> float:
    return -lawkeeper_powers_level(policy) * float(GameData.game_balance.get("lawkeeper_powers_happiness_step", 0.4))

func lawkeeper_happiness(policy := "") -> float:
    return working_lawkeepers * happiness_per_lawkeeper(policy)


func lawkeeper_powers_level(policy := "") -> int:
    if not law_available("lawkeeper_powers"):
        return 0
    return POWER_LEVELS.get(law_value("lawkeeper_powers") if policy.is_empty() else policy, 0)

func lawkeeper_efficiency(policy := "") -> float:
    return 1.0 + lawkeeper_powers_level(policy) * float(GameData.game_balance.get("lawkeeper_powers_efficiency_step", 0.2))

# Keep the raw yield in saves so a change of policy never compounds the multiplier.
func lawkeeper_income(policy := "") -> float:
    return public_order_worker_income * lawkeeper_efficiency(policy)

func get_public_order_income(policy := "") -> float:
    return get_public_order_base_income() + public_order_building_income + lawkeeper_income(policy)

func get_public_order_base_income() -> float:
    return float(GameData.game_balance.get("public_order_base_growth", 10.0))

func get_public_order_expense(rate := -1) -> float:
    var base := total_population * float(GameData.game_balance.get("public_order_per_citizen", 0.5))
    return maxf(0.0, base + _tax_pressure(rate) * float(GameData.game_balance.get("tax_order_per_point", 0.0025)))

func get_public_order_balance(rate := -1, policy := "") -> float:
    return snappedf(get_public_order_income(policy) - get_public_order_expense(rate), 0.000001)

# Uncollected fractions of lost coins and goods, in hundredths of a unit.
var crime_loss_remainders: Dictionary = {}

func crime_tier(rate := -1, policy := "") -> int:
    var balance := get_public_order_balance(rate, policy)
    if balance <= -10.0:
        return 3
    if balance <= -5.0:
        return 2
    return 1 if balance <= -1.0 else 0

func crime_income_loss(rate := -1, policy := "") -> int:
    return [0, 15, 30, 50][crime_tier(rate, policy)]

func crime_goods_loss(pid: String) -> int:
    if is_food_product(pid) or GameData.is_virtual_product(pid):
        return 0
    return [0, 0, 15, 30][crime_tier()]

func _after_crime(key: String, amount: int, percent: int, commit: bool) -> int:
    if percent == 0 or amount <= 0:
        return amount
    var loss := int(crime_loss_remainders.get(key, 0)) + amount * percent
    if commit:
        crime_loss_remainders[key] = loss % 100
    return amount - floori(loss / 100.0)

func goods_after_crime(pid: String, amount: int) -> int:
    return _after_crime("goods:" + pid, amount, crime_goods_loss(pid), true)

# Refunds use add_treasury directly. Only earned income passes through this gate.
func credit_income(source: String, gross: int, pid: String = "") -> int:
    var net := _after_crime("income:" + source, gross, crime_income_loss(), true)
    add_treasury(net)
    record_treasury_income(source, net, pid)
    return net

func vandalism_percent(rate := -1, policy := "") -> int:
    return [0, 10, 25, 50][crime_tier(rate, policy)]

func crime_description(rate := -1, policy := "") -> String:
    if crime_tier(rate, policy) == 0:
        return ""
    return _crime_summary(rate, policy) + " " + tr("Vandalism: +%d%% upkeep for all buildings and improvements.") % vandalism_percent(rate, policy)

func _crime_summary(rate: int, policy := "") -> String:
    match crime_tier(rate, policy):
        1:
            return tr("Petty theft and bribery: −15% treasury income.")
        2:
            return tr("Fraud and widespread corruption: −30% treasury income, −15% goods, −20% happiness growth.")
        3:
            return tr("Lawlessness: −50% treasury income, −30% goods. No happiness growth or celebrations.")
    return ""

# --- THE HEALTH: the dynamics of the city and the penalties of its deficit ---

func get_health_base_income() -> float:
    return float(GameData.game_balance.get("health_base_growth", 10.0))

# The care the map improvements give (the resort on a mineral spring).
func get_health_improvement_income() -> float:
    return health_improvement_income

func get_health_income() -> float:
    return get_health_base_income() + health_building_income + health_worker_income \
            + get_health_improvement_income()

# The health the citizens write off per tick before the quarantine: the headcount times
# the per-citizen rate, raised by the crowding of the city (get_health_crowding_multiplier).
func get_health_population_expense() -> float:
    return float(total_population) * float(GameData.game_balance.get("health_per_citizen", 1.0)) \
            * get_health_crowding_multiplier()

# The total health the citizens write off per tick: the population drain with the crowding,
# cut by the food-variety relief and by the "Quarantine" decree — the contagion is contained,
# so the population wastes the health at the reduced rate while the decree is in force. Both
# reliefs multiply the drain independently.
func get_health_expense() -> float:
    var expense := get_health_population_expense()
    expense *= maxf(0.0, 1.0 - get_food_variety_relief())
    if is_decree_active("quarantine"):
        expense *= float(GameData.game_balance.get("quarantine_health_expense_factor", 0.5))
    return expense

# The crowding multiplier of the health drain: 1 + ((N / reference)^exponent − 1) × relief.
# The need of a city grows faster than its headcount, so a crowded city spends more care
# per citizen than a small one. Up to the reference population the drain stays linear —
# one citizen, one unit of health. The relief is the share of the crowding excess the
# city avoids through its knowledge (get_health_crowding_relief).
func get_health_crowding_multiplier() -> float:
    var reference := float(GameData.game_balance.get("health_crowding_reference", 10.0))
    var exponent := float(GameData.game_balance.get("health_crowding_exponent", 0.0))
    if exponent <= 0.0 or reference <= 0.0 or float(total_population) <= reference:
        return 1.0
    var excess := pow(float(total_population) / reference, exponent) - 1.0
    return 1.0 + excess * get_health_crowding_relief()

# The crowding relief: 1.0 means the whole crowding excess applies. A technology lowers it
# through the modifier target "health_crowding" (data/modifiers.json, tech_modifiers, a
# percentage: −30 → 0.7), so the knowledge of the contagion lets a large city keep the
# health drain of a smaller one.
func get_health_crowding_relief() -> float:
    var relief := 1.0
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := String(tm.get("tech_id", ""))
        if tech_id == "" or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            if String(mod.get("target", "")) != "health_crowding":
                continue
            relief *= 1.0 + float(mod.get("value", 0.0)) / 100.0
    return clampf(relief, 0.0, 1.0)

# The net health dynamics of the last tick (income − expense); may be negative.
func get_health_balance() -> float:
    return snappedf(get_health_income() - get_health_expense(), 0.000001)

# The tier of the health deficit, by the depth of the negative dynamics. The plain
# thresholds are −1, −5 and −10: the tier 1 spans −1..−4, the tier 2 −5..−9, and −10 and
# below is the epidemic. A technology may deepen the thresholds of the illness and of
# the epidemic (get_health_tier_thresholds), so the same deficit weighs less than before.
func health_tier() -> int:
    var balance := get_health_balance()
    var thresholds := get_health_tier_thresholds()
    if balance <= thresholds.y:
        return 3
    if balance <= thresholds.x:
        return 2
    return 1 if balance <= -1.0 else 0

# The thresholds of the tier 2 (the widespread illness) and of the tier 3 (the
# epidemic): −5 and −10 by default. A technology deepens them through the modifier
# targets "health_tier2_threshold" and "health_tier3_threshold" (data/modifiers.json,
# tech_modifiers): the record's value replaces the threshold when it lies deeper, and
# the deepest record wins. The illness and the epidemic themselves always remain
# reachable — the knowledge of the city only lets it stand closer to the line before
# it crosses it.
func get_health_tier_thresholds() -> Vector2:
    var thresholds := Vector2(-5.0, -10.0)
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := String(tm.get("tech_id", ""))
        if tech_id == "" or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            match String(mod.get("target", "")):
                "health_tier2_threshold":
                    thresholds.x = minf(thresholds.x, float(mod.get("value", thresholds.x)))
                "health_tier3_threshold":
                    thresholds.y = minf(thresholds.y, float(mod.get("value", thresholds.y)))
    return thresholds

# The production penalty of a sick city: −10% / −25% / −50% by the tier. Food and
# virtual resources are exempt, like with the entertainment penalty and the crime.
func get_health_production_multiplier() -> float:
    return [1.0, 0.9, 0.75, 0.5][health_tier()]

func health_description() -> String:
    match health_tier():
        1:
            return tr("Poor health: −10% production, −10% happiness growth.")
        2:
            return tr("Widespread illness: −25% production, −25% happiness growth. The population no longer grows.")
        3:
            return tr("Epidemic: −50% production. No happiness growth or celebrations. The population is dying.")
    return ""

# The happiness the surplus of the health brings: every unit above the threshold is
# worth one unit per ratio — the same conversion as the surplus of the public order.
func get_health_happiness_rate() -> float:
    var threshold := float(GameData.game_balance.get("health_happiness_threshold", 10.0))
    var ratio := float(GameData.game_balance.get("happiness_health_ratio", 2.0))
    return maxf(0.0, get_health_balance() - threshold) / ratio if ratio > 0.0 else 0.0

# The deaths per second of the epidemic: slow at the edge of the tier 3 (one death every
# few seconds at the dynamics of −10) and faster with every point below, up to the speed
# of the famine at the deepest collapse. The edge follows the threshold of the tier 3,
# so a deepened epidemic begins as slowly at its own edge as the plain one did.
func health_death_rate() -> float:
    var edge := get_health_tier_thresholds().y
    var deficit := maxf(0.0, edge - get_health_balance())
    var base := float(GameData.game_balance.get("health_death_rate_base", 0.2))
    var step := float(GameData.game_balance.get("health_death_rate_per_point", 0.1))
    return minf(base + deficit * step, float(GameData.game_balance.get("health_death_rate_max", 1.0)))

# Accumulates the health of a map improvement (for example a resort) for the current
# tick. Called by main_map/production.gd; the sum is merged by _tick_health().
func accumulate_improvement_health(source: String, amount: float) -> void:
    if amount > 0.0 and not source.is_empty():
        health_improvements_income[source] = \
                health_improvements_income.get(source, 0.0) + amount

# Merges the improvement income into the published flow and resets the accumulator, so
# the next tick starts clean. Runs after the buildings of do_tick() and before the
# happiness, whose sources read the health dynamics of this tick.
func _tick_health() -> void:
    var total := 0.0
    for value in health_improvements_income.values():
        total += float(value)
    health_improvements_income.clear()
    health_improvement_income = total

# --- THE ENTERTAINMENT (culture) ---
# The culture of the city: a pool the citizens consume, shown on the tab "Resources" in the
# section "Culture and entertainment". Unlike science, entertainment accumulates into a stored
# amount (entertainment_amount); only its flows are recomputed per tick, as a breakdown by
# source for the display. The base income is the city's own culture (game_balance.json).
const ENTERTAINMENT_PRODUCT_ID := "entertainment"
# A recipe declares itself an entertainment pass with the optional "entertainment" flag; the
# value it produces is read from its display_result (see _entertainment_recipe_yield). The
# fixed entertainment of a building (additional_yield.entertainment in data/buildings.json)
# is credited for every standing building, staffed or not, like its fixed health and order:
# a young court yields 1, a circus 3. The entertainment one citizen writes off per tick is
# balanced in game_balance.json (entertainment_per_citizen).
# The source names are English and are translated where they are drawn (resources_tab.gd), like
# the treasury types (TAX_INCOME_TYPE): the keys of the breakdown must stay stable across languages.
const ENTERTAINMENT_SOURCE_CITY: String = "City"
const ENTERTAINMENT_SOURCE_CITIZENS: String = "Citizens"
# The amount of the entertainment currently accumulated by the city. Saved with the city.
var entertainment_amount: float = 0.0
# The inflow/outflow per tick, by source: English label -> units/sec. Rebuilt every tick in
# _tick_entertainment() and read by the section "Culture and entertainment".
var entertainment_income_sources: Dictionary = {}
var entertainment_expense_sources: Dictionary = {}
# The contribution of the working entertainment buildings to the income, by source (English
# building label -> units/sec). It is filled during the building loop of do_tick() and then
# merged into entertainment_income_sources by _tick_entertainment().
var entertainment_buildings_income: Dictionary = {}
# The contribution of the entertainment improvements on the map (for example a resort) to the
# income, by source (@imp:<id> -> units/sec). Filled by main_map/production.gd during its tick
# and merged into entertainment_income_sources by _tick_entertainment(), which runs in the
# do_tick() that follows.
var entertainment_improvements_income: Dictionary = {}
# The net entertainment balance of the last tick (income − expense). It is the raw material
# the happiness of the city is converted from.
var entertainment_balance: float = 0.0

# --- THE HAPPINESS ---
# The happiness of the city is an extensible pool fed by several sources (entertainment today,
# health, diversity and random events later). Every source contributes a rate to
# get_happiness_source_rates(); the sum changes the pool each tick. The pool is NOT clamped: it
# may go negative, and strongly negative values will carry penalties (a separate mechanic).
# When the pool reaches the current positive threshold, a celebration starts: the pool freezes,
# production gets +50%, and on its end the pool resets and the threshold grows geometrically.
var happiness_amount: float = 0.0
# The positive threshold that triggers the next celebration (base × growth_factor ^ n).
var happiness_next_threshold: float = 0.0
# Whether a celebration is running; while it is, the happiness pool is frozen.
var celebration_active: bool = false
# The seconds left of the running celebration.
var celebration_timer: float = 0.0

# The share of the poll tax added by staffed Tax Yards, before the cap. One virtual unit
# of "coinage" of the recipe "tax_collection" is +1% of the tax. It is recalculated from
# scratch in do_tick() before the taxes are collected, so the collection and the tooltip
# of the treasury use the same value. The bonus belongs to the staffed building, not to
# the technology that unlocked it.
var tax_collector_share: float = 0.0
# No number of Tax Yards can raise the poll tax by more than +100%: the cap is far
# beyond any ordinary city, so it only cuts off stacking yards past all reason.
const TAX_COLLECTOR_SHARE_CAP := 1.0

# The speed added by staffed Builders' Yards, before the cap. One virtual unit of
# "construction_work" of the recipe "construction_work" is +1% of construction speed.
# It is recomputed from scratch in do_tick(), so the build simulation and the tooltips
# read the same value of the current tick.
var builder_construction_share: float = 0.0
# The labour (work per second) the staffed yards supply to the building sites:
# one unit of "construction_work" is BUILDER_LABOR_PER_UNIT labour, so a staffed
# slot (4 units at the base multiplier) raises 5 work/sec. Recomputed from
# scratch in do_tick(), like the share above.
var builder_labor: float = 0.0
# How many builder slots run the construction work recipe on the current tick:
# one building site the builders can raise at a time for each crew. Recomputed
# in do_tick() too.
var builder_worker_count: int = 0
const CITY_CONSTRUCTION_WORK_YIELD_KEY := "construction_work"
const CONSTRUCTION_WORK_SPEED_PER_UNIT := 0.01
const BUILDER_LABOR_PER_UNIT := 1.25
# The building every citizen raises: the carpenter's house makes the planks the
# first Builder's Yard is built from, before any builders exist. The first yard
# itself is the other citizen-raised build (see is_builder_built): without the
# exception the opening of the game would soft-lock. Every later yard and every
# other building is raised by the builders of the staffed yards only.
const POPULATION_BUILT_BUILDINGS := ["carpenter_house"]
# No number of Builders' Yards can raise the construction speed by more than +100%:
# the yards at most double it (the diversity bonus stacks on top separately), however
# many yards the city keeps.
const BUILDER_CONSTRUCTION_SHARE_CAP := 1.0
# The same work also keeps the built buildings in repair: the upkeep discount is at
# most +1% for each built building, and never more than this absolute cap, so a
# large city cannot staff its way to free maintenance.
const BUILDER_MAINTENANCE_DISCOUNT_PER_BUILDING := 0.01
const BUILDER_MAINTENANCE_DISCOUNT_CAP := 0.5

# The share of the internal-market price added by staffed Markets, before the
# population cap. One virtual unit of "internal_market_trade" of the recipe
# "internal_market_trade" is +1% of the price. It is recomputed from scratch in
# do_tick(), so the income of the treasury and the price on the tab "Trade"
# use the same value. The bonus belongs to the staffed building, not to the
# building merely standing.
var internal_market_trade_share: float = 0.0
const CITY_INTERNAL_MARKET_TRADE_YIELD_KEY := "internal_market_trade"
# The recipe "Foreign Trade" (foreign_market_trade): one staffed market slot is one route slot
# of the foreign trade (see foreign_trade_manager.gd and docs/foreign_trade_design.md).
const CITY_FOREIGN_TRADE_YIELD_KEY := "foreign_market_trade"
var foreign_trade_slots: int = 0
const INTERNAL_MARKET_TRADE_PER_UNIT := 0.01
# The traders sell to the residents themselves, so their whole share cannot
# exceed +1% per resident: a larger city needs more traders to reach the same
# bonus, and no city gains more than its population in percent.
const INTERNAL_MARKET_TRADE_CAP_PER_RESIDENT := 0.01

# --- THE LABOUR ---
# The labour = the rate of the work of the city. 1 citizen = 1 labour/sec.
# It is NOT accumulated, it is a rate, and not a stock.
func get_total_labor() -> float:
    return float(total_population) * 1.0

signal city_updated()
signal research_completed(tech_id: String)
signal research_error(message: String, message_type: int)
signal population_changed(new_population: int)
# A citizen died of starvation in the famine block.
signal famine_death(new_population: int)

# A citizen died in the epidemic block (the tier 3 of the health dynamics).
signal health_death(new_population: int)
# The city reached the happiness threshold and a celebration began; threshold is the value hit.
signal celebration_started(threshold: float)
# The celebration ended and the happiness pool was reset for the next cycle.
signal celebration_ended()
# The treasury has changed: new_total is the current whole number of the coins.
signal treasury_changed(new_total: int)
# Some of the upkeep could not be paid this tick (no debt is created).
signal maintenance_shortfall(missed: int)
signal building_construction_started(building_id: String, build_key: String)
# The upgrade of a built building has been started: idx is the index of the building in
# city_built_buildings, upgrade_to is the id of the improved version.
signal building_upgrade_started(idx: int, upgrade_to: String, build_key: String)

# Every law belongs to a category with its own simulation-time cooldown.
const LAW_CATEGORIES := {
    "taxes": {"name": "Taxes", "tech": "taxation"},
    "justice": {"name": "Justice", "tech": "judiciary"},
    "education": {"name": "Education", "tech": "professional_schools"},
}
const POWER_LEVELS := {"minimal": -2, "limited": -1, "ordinary": 0, "extended": 1, "unlimited": 2}
const LAWS := {
    "education_access": {"name": "Access to education", "category": "education", "kind": "choice", "default": "selected",
        "options": {"selected": "Selected individuals", "wealthy": "The wealthy", "privileged": "Privileged estates", "everyone": "Everyone"},
        "requirements": {"wealthy": "civil_service", "privileged": "education", "everyone": "printing"}},
    "tuition": {"name": "Tuition policy", "category": "education", "kind": "choice", "default": "free",
        "options": {"paid": "Paid tuition", "free": "Free tuition", "scholarships": "State scholarships"},
        "requirements": {"scholarships": "civil_service"}},
    "lawkeeper_powers": {"name": "Lawkeeper powers", "category": "justice", "kind": "choice", "default": "ordinary",
        "options": {"minimal": "Minimal", "limited": "Limited", "ordinary": "Ordinary",
                "extended": "Extended", "unlimited": "Unlimited"}},
    "poll_tax": {"name": "Poll tax", "category": "taxes", "kind": "number", "min": 0, "max": 90, "step": 5, "unit": "%"},
}
var enacted_laws: Dictionary = {}
var law_cooldowns: Dictionary = {}
var tax_fraction := 0.0

# --- THE DECREES (the temporary orders) ---
#
# A decree is issued for a price from the treasury and is in force for its duration; then
# it expires and may be issued again. The decrees are unlocked by the recordkeeping
# technology ("Unlocks adopting decrees." in data/technologies/ancient.json) and are listed
# on the "Decrees" page of the city management (scripts/management_tab.gd).
# Every decree belongs to a category with its own technology gate, exactly like the laws:
# the category shows its rows only when its technology is researched.
const DECREE_CATEGORIES := {
    "health": {"name": "Health", "tech": "quarantine"},
    "taxes": {"name": "Taxes", "tech": "taxation"},
    "justice": {"name": "Justice", "tech": "judiciary"},
    "education": {"name": "Education", "tech": "professional_schools"},
}
const DECREES := {
    "quarantine": {"name": "Quarantine", "category": "health", "health_crisis_only": true,
        "description": "Emergency measures against an epidemic: the gates are shut, the sick are isolated and the infected things are burned. The population loses health far more slowly while the decree is in force. It is issued only in a health crisis — when widespread illness or an epidemic grips the city. The quarantine is an unpleasant measure: happiness does not accumulate and no celebration is held while it is in force."},
}
# The decrees in force: id -> the seconds left. The timers wind down in _tick_decrees(),
# once per simulation tick, like the celebration timer.
var decree_timers: Dictionary = {}

func neutral_tax_percent() -> int:
    return clampi(int(GameData.game_balance.get("tax_neutral_percent", 20)), 1, 90)

func law_value(id: String) -> Variant:
    if id == "poll_tax":
        return enacted_laws.get(id, neutral_tax_percent())
    return enacted_laws.get(id, LAWS[id].get("default"))

func law_available(id: String) -> bool:
    if not LAWS.has(id):
        return false
    var law: Dictionary = LAWS[id]
    return is_tech_unlocked("code_of_laws") and is_tech_unlocked(LAW_CATEGORIES[law.category].tech) \
            and (not law.has("tech") or is_tech_unlocked(law.tech))

func law_option_tech(id: String, option: String) -> String:
    return str(LAWS[id].get("requirements", {}).get(option, ""))

func enact_law(id: String, value: Variant) -> bool:
    if not law_available(id):
        return false
    var law: Dictionary = LAWS[id]
    if law_cooldowns.get(law.category, 0.0) > 0.0:
        return false
    match law.kind:
        "number":
            if typeof(value) != TYPE_INT or value < law.min or value > law.max:
                return false
            if (value - law.min) % law.get("step", 1) != 0:
                return false
        "binary":
            if typeof(value) != TYPE_BOOL:
                return false
        "choice":
            if not law.options.has(value):
                return false
            var required := law_option_tech(id, value)
            if not required.is_empty() and not is_tech_unlocked(required):
                return false
        _:
            return false
    if value == law_value(id):
        return false
    enacted_laws[id] = value
    if law.category == "education":
        _refresh_education_bonuses()
    law_cooldowns[law.category] = float(GameData.game_balance.get("law_cooldown_sec", 30))
    _cancel_celebration_if_lawless()
    city_updated.emit()
    return true

func _tick_laws() -> void:
    for category in law_cooldowns.keys():
        law_cooldowns[category] -= SIMULATION_TICK
        if law_cooldowns[category] <= 0.0:
            law_cooldowns.erase(category)

# --- THE DECREES ---
func decree_available(id: String) -> bool:
    if not DECREES.has(id):
        return false
    var category := str(DECREES[id].get("category", ""))
    return is_tech_unlocked("recordkeeping") and DECREE_CATEGORIES.has(category) \
            and is_tech_unlocked(str(DECREE_CATEGORIES[category].tech))

# The price of a decree counts per citizen: an emergency measure of a big city is
# proportionally as expensive as one of a small town.
func decree_cost(id: String) -> int:
    if not DECREES.has(id):
        return 0
    return int(round(total_population * float(GameData.game_balance.get("quarantine_decree_cost_per_citizen", 100.0))))

func decree_duration(id: String) -> float:
    return float(GameData.game_balance.get("quarantine_decree_duration_sec", 120.0))

func is_decree_active(id: String) -> bool:
    return float(decree_timers.get(id, 0.0)) > 0.0

# An emergency measure is issued only while the crisis it fights is on: the quarantine
# waits for a health crisis (the widespread illness or the epidemic — the tier 2 or 3).
func decree_issue_locked(id: String) -> bool:
    return bool(DECREES.get(id, {}).get("health_crisis_only", false)) and health_tier() < 2

# Issues the decree: pays its price from the treasury and starts its timer. Refuses when
# the decree is unknown, not yet unlocked, already in force, locked behind its crisis or
# the treasury cannot pay.
func issue_decree(id: String) -> bool:
    if not decree_available(id) or is_decree_active(id) or decree_issue_locked(id):
        return false
    var cost := decree_cost(id)
    if total_population < 1 or cost <= 0 or not spend_treasury(cost):
        return false
    decree_timers[id] = decree_duration(id)
    # A feast during the plague is forbidden: the decree cuts a running celebration short.
    _cancel_celebration_if_lawless()
    city_updated.emit()
    return true

func _tick_decrees() -> void:
    for id in decree_timers.keys():
        decree_timers[id] = float(decree_timers[id]) - SIMULATION_TICK
        if float(decree_timers[id]) <= 0.0:
            decree_timers.erase(id)
            city_updated.emit()

func tax_percent() -> int:
    return int(law_value("poll_tax")) if law_available("poll_tax") else neutral_tax_percent()

func _tax_pressure(rate: int) -> float:
    if not are_taxes_enabled():
        return 0.0
    return float((tax_percent() if rate < 0 else rate) - neutral_tax_percent()) * total_population

func setup():
    enacted_laws.clear()
    law_cooldowns.clear()
    decree_timers.clear()
    tax_fraction = 0.0
    city_storage.clear()
    city_quality_detail.clear()
    production_rates.clear()
    consumption_rates.clear()
    city_food_pool.clear()
    market_consumption_enabled.clear()
    consumption_priority.clear()
    market_consumption_rates.clear()
    market_consumption_accum.clear()
    market_consumption_snapshot.clear()
    city_built_buildings.clear()
    improvement_planned_production.clear()
    improvement_planned_consumption.clear()
    town_planned_production.clear()
    building_construction.clear()
    domesticated_animals.clear()
    domesticated_plants.clear()
    domesticated_resources.clear()
    currency_mode = CURRENCY_COINS
    unlocked_technologies.clear()
    # Crop farming is always available at the start of the game
    unlocked_technologies.append("farming")
    current_research_tech_id = ""
    current_research_science_cost = 0
    research_progress = 0.0
    research_science_accumulated = 0.0
    research_progress_by_tech.clear()
    science_buildings_rate_per_sec = 0.0
    science_breakdown = {}
    crime_loss_remainders.clear()
    public_order_building_income = 0.0
    education = {}
    education_workers = {}
    working_lawkeepers = 0
    public_order_worker_income = 0.0
    health_building_income = 0.0
    health_worker_income = 0.0
    health_improvement_income = 0.0
    health_improvements_income = {}
    health_death_debt = 0.0
    birth_cooldown = 0.0
    entertainment_amount = 0.0
    entertainment_income_sources = {}
    entertainment_expense_sources = {}
    entertainment_buildings_income = {}
    entertainment_improvements_income = {}
    entertainment_balance = 0.0
    happiness_amount = 0.0
    happiness_next_threshold = float(GameData.game_balance.get("happiness_base_threshold", 1000))
    celebration_active = false
    celebration_timer = 0.0
    tax_collector_share = 0.0
    internal_market_trade_share = 0.0
    foreign_trade_slots = 0
    builder_labor = 0.0
    builder_worker_count = 0
    current_era_index = 0
    produced_in_era.clear()
    _era_virtual_fractions.clear()
    money_earned_in_era = 0
    last_research_messages = []
    city_name = ""

    # The starting treasury is from data/game_balance.json (the field initial_treasury).
    treasury = int(GameData.game_balance.get("initial_treasury", 10))
    maintenance_source_accum.clear()
    maintenance_warning_cooldown = 0.0
    # The tracking of the incomes/expenses for the tooltip "Treasury": a one-off transaction at the
    # start of the game is impossible, but the snapshots of the previous window could have remained from
    # the previous session/save — we clear them.
    treasury_income_accum.clear()
    treasury_income_product_accum.clear()
    treasury_expense_accum.clear()
    treasury_income_snapshot.clear()
    treasury_income_product_snapshot.clear()
    treasury_expense_snapshot.clear()
    treasury_window_length_sec = DEFAULT_TREASURY_WINDOW_SEC

    total_population = 1
    idle_population = 1 # one citizen, while he is busy nowhere
    seed_entertainment_display_sources()
    # A new game starts without a branch and with no pick spent.
    chosen_specialization_ids.clear()
    specialization_claimed = 0
    specialization_challenge_picks = 0

    # The food balance constants are persisted per save (SaveManager) and therefore
    # leak across a "load save -> main menu -> new game" in the same session: a value
    # from the loaded save survives into the new game. We return them to the balance
    # defaults here, just like the starting treasury, so a new game always starts from
    # the current balance. A loaded save still overrides them via apply_loaded_data.
    food_per_citizen = int(GameData.game_balance.get("food_per_citizen", 10))
    food_for_new_settler = int(GameData.game_balance.get("food_for_new_settler", 1000))

    for pid in GameData.products.keys():
        city_storage[pid] = 0
        city_quality_detail[pid] = {}
        production_rates[pid] = 0
        consumption_rates[pid] = 0
        if GameData.products[pid].get("category") == "food":
            city_food_pool[pid] = true

    if city_storage.has("beef"):
        city_storage["beef"] = 10
        # The starting beef — of the ordinary quality.
        if not city_quality_detail.has("beef"):
            city_quality_detail["beef"] = {}
        city_quality_detail["beef"]["common"] = city_quality_detail["beef"].get("common", 0) + 10

func reset_counters():
    # The actual counters of the production/consumption for the tick: they are used for
    # the determination of the famine (_check_population_change) and the TopBar
    # (city_ui._update_food_label). They live exactly one tick of the simulation.
    production_rates.clear()
    consumption_rates.clear()
    present_this_tick.clear()
    for pid in city_storage:
        if _enough_for_variety(str(pid)):
            present_this_tick[str(pid)] = true
    for pid in diversity_flow_age:
        diversity_flow_age[pid] = int(diversity_flow_age[pid]) + 1
    # The planned release/consumption of the improvements is the cache of the current tick (it is filled
    # from main_map.gd), it lives exactly one tick of the simulation, as well as the actual
    # counters.
    improvement_planned_production.clear()
    improvement_planned_consumption.clear()
    # The planned delivery of the standing contracts with the towns lives exactly one tick as
    # well: it is filled from town_trade_manager.tick_contracts(), which runs after this reset.
    town_planned_production.clear()
    # The fact of the consumption on the internal market for the tick (the tab "Trade") —
    # such a counter for one tick, as the two above.
    market_consumption_rates.clear()

# --- THE TREASURY OF THE CITY ---
# Adds the coins to the treasury. The treasury is always a whole number of coins: amount must be
# a whole number (the profit of the internal market is counted from the rounded price of a unit,
# see get_internal_market_price). It emits treasury_changed for the update of the UI.
func add_treasury(amount: int) -> void:
    if amount == 0:
        return
    treasury += amount
    emit_signal("treasury_changed", treasury)

# Writes off the coins from the treasury (the payment of the scouting, of the claiming of a chunk and so on).
# It returns false and writes off NOTHING, if there are not enough coins: the treasury never
# goes into the minus, and the caller itself shows the player the reason of the refusal.
# A non-positive amount is a "free" action: we count it as successful.
func spend_treasury(amount: int) -> bool:
    if amount <= 0:
        return true
    if treasury < amount:
        return false
    treasury -= amount
    emit_signal("treasury_changed", treasury)
    return true

# --- THE TAXES ---
# The dues of the citizens are collected only once the Taxation technology is learned: a
# city that has not yet learned to tally its surplus takes nothing from its people, and the
# row "Taxes" is absent from the breakdown of the treasury.
# Every citizen pays the base tax into the treasury for EVERY tick of the simulation
# (the value is base_tax_per_citizen in data/game_balance.json). The single point of
# the collection is collect_taxes(), it is called by do_tick().
# In the breakdown of the treasury the tax is still ONE, therefore it is not distributed by the
# sources/products, but is drawn by one row under the type TAX_INCOME_TYPE
# (see TREASURY_FLAT_TYPE_KEY and ui_helpers.show_treasury_tooltip).
#
# Here it is IMPORTANT: both constants store the ENGLISH text, because tr() cannot be
# called in the expression of a constant. The translation is applied at the point of the drawing —
# ui_helpers wraps the label in tr() (see show_treasury_tooltip). In this way the keys
# remain the same in any language, and a change of the language does not require a rebuild
# of the accumulators of the treasury.
const TAX_INCOME_TYPE: String = "Taxes"
# The technology that opens the collection of the taxes and the Tax Yard.
const TAXATION_TECH: String = "taxation"
# The source of the tax in the FLAT accumulator of the incomes (treasury_income_accum ->
# treasury_income_snapshot, see record_treasury_income). A separate name — so that
# the collection of the taxes is not mixed with the market income from "All citizens" in the flat
# accumulator (the hierarchical breakdown of the tooltip does not read the flat snapshot).
const TAX_INCOME_SOURCE: String = "Poll tax"
# The top-level type in the breakdown of the treasury: the income from the internal market. For the same
# reason as TAX_INCOME_TYPE, it stores the English text and is translated in
# ui_helpers.show_treasury_tooltip. Previously this key was obtained by the call
# tr("Population consumption") right in worker_manager, and it changed together with the
# language — in the middle of the accumulation window the old and the new key would not have matched.
const POPULATION_INCOME_TYPE: String = "Population consumption"
# The top-level type of the income the Mint takes from striking coins: the difference between
# the face value of the coins and the metal spent on them, paid into the treasury. Like the two
# above, the constant stores the English text and is translated where it is drawn.
const SEIGNIORAGE_INCOME_TYPE: String = "Seigniorage"

# Whether the citizens pay taxes yet. Only the learned Taxation technology opens the collection;
# without it the treasury takes nothing from the population, and the "Taxes" row of the
# breakdown is not drawn at all.
func are_taxes_enabled() -> bool:
    return is_tech_unlocked(TAXATION_TECH)

# Percentage modifiers with the same target compound across researched technologies.
func _get_tech_percent_modifier_multiplier(target: String) -> float:
    var multiplier := 1.0
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := str(tm.get("tech_id", ""))
        if tech_id == "" or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) != target:
                continue
            if str(mod.get("type", "percent")) != "percent":
                continue
            multiplier *= 1.0 + float(mod.get("value", 0.0)) / 100.0
    return multiplier

# The base tax from one citizen for one tick of the simulation
# (data/game_balance.json, the field base_tax_per_citizen).
func get_base_tax_per_citizen() -> int:
    return int(GameData.game_balance.get("base_tax_per_citizen", 2))

# The researched technology factor is also used to explain the tax rate in the treasury tooltip.
func get_tax_income_technology_multiplier() -> float:
    return _get_tech_percent_modifier_multiplier("tax_income")

# The share the staffed Tax Yards actually add to the poll tax, capped at
# TAX_COLLECTOR_SHARE_CAP. The collection and the tooltip read the share through
# here, so neither can promise more than the cap allows.
func get_tax_collector_share() -> float:
    return minf(tax_collector_share, TAX_COLLECTOR_SHARE_CAP)

# The tax income for one tick: the base tax × the population, scaled by staffed Tax Yards
# and researched tax modifiers. Rounded to whole coins because the treasury is an integer.
# The single source of truth for the collection (collect_taxes) and for the row "Taxes" in the
# tooltip of the treasury (worker_manager._fill_tax_income). Zero until Taxation is learned.
func get_tax_income_per_tick() -> int:
    return _after_crime("income:" + TAX_INCOME_SOURCE, _gross_tax_income(), crime_income_loss(), false)

func poll_tax_per_person(rate := -1) -> float:
    var percent := tax_percent() if rate < 0 else rate
    return float(get_base_tax_per_citizen() * percent) / neutral_tax_percent()

func tax_forecast(rate: int) -> float:
    var gross := _tax_rate(rate)
    if rate == neutral_tax_percent():
        gross = roundf(gross)
    return gross * (1.0 - crime_income_loss(rate) / 100.0)

func _tax_rate(rate: int) -> float:
    if not are_taxes_enabled():
        return 0.0
    return poll_tax_per_person(rate) * total_population * (1.0 + get_tax_collector_share()) * get_tax_income_technology_multiplier()

func _gross_tax_income(commit := false) -> int:
    var rate := tax_percent()
    var gross := _tax_rate(rate)
    if rate == neutral_tax_percent():
        return roundi(gross)
    var due := floori(gross + tax_fraction + 1e-9)
    if commit:
        tax_fraction = maxf(0.0, gross + tax_fraction - due)
    return due

# The collection of the taxes for the tick: every citizen pays the base tax into the treasury.
# It returns the actually collected amount (0 — there is no one to pay, or the city has not
# learned Taxation yet).
func collect_taxes() -> int:
    return credit_income(TAX_INCOME_SOURCE, _gross_tax_income(true))

# --- THE SEIGNIORAGE OF THE MINT ---
# The Mint does not sell a good: it melts metal into coin, and the treasury keeps the
# difference between the face value of the struck coins and the metal spent on them. The
# difference is the virtual yield "seigniorage" (data/products/pseudo.json): one unit is one
# coin, paid into the treasury over the cycle of the strike. The amount belongs to the recipe
# (data/crafts/pseudo.json) rather than to the building, because the metal decides it: a
# batch of gold coin is worth far more than a batch of copper one.
#
# The recipe spends real metal, so a batch takes seigniorage only once the metal has been
# charged at least as far as the output has been paid out (see do_tick) — otherwise the Mint
# would mint coins out of nothing.

const SEIGNIORAGE_YIELD_KEY: String = "seigniorage"

# The virtual yield of the Tax Yard (data/crafts/pseudo.json, the recipe "tax_collection"):
# the share of the poll tax the collectors add, one unit — one percent.
const CITY_COINAGE_YIELD_KEY: String = "coinage"

# The seigniorage one strike pays per craft cycle, in coins: the virtual yield of the recipe
# scaled by the whole output multiplier of the building (the worker's tools, the
# specialization of the city and the technology bonuses — the same factors that act on the
# goods of every other building).
func get_seigniorage_per_cycle(recipe: Dictionary, output_multiplier: float) -> int:
    var units := float(recipe.get("display_result", {}).get(SEIGNIORAGE_YIELD_KEY, 0))
    return int(round(units * output_multiplier))

# The seigniorage the strike of the current tick pays: per_cycle × the share of the metal the
# container has already charged, minus what its cycle has paid so far. The whole cycle pays
# exactly per_cycle, because the last tick of the cycle settles the debt — the same rule the
# gradual release of a good follows. Until the recipe has charged its first unit of metal the
# container is "starving" and nothing is paid: a strike without metal would mint coins out of
# nothing.
func tick_mint_seigniorage(container: CraftContainer, per_cycle: int, complete: bool) -> int:
    if container == null or per_cycle <= 0:
        return 0
    var paid: int = container.get_virtual_paid(SEIGNIORAGE_YIELD_KEY)
    if paid >= per_cycle:
        return 0
    var due: int = 0
    if complete:
        due = per_cycle
    elif not container.is_starving():
        due = int(floor(float(per_cycle) * container.progress() + 1e-9))
    var amount: int = mini(due, per_cycle) - paid
    if amount <= 0:
        return 0
    container.add_virtual_paid(SEIGNIORAGE_YIELD_KEY, amount)
    return credit_income(SEIGNIORAGE_INCOME_TYPE, amount)

# --- THE UPKEEP OF THE BUILT ENTITIES ---
# Every built building and improvement has a FIXED upkeep in its data record (maintenance_cost,
# coins per second). It does not depend on the recipe or the resource on the entity: a saffron
# plantation costs exactly the same to run as an apple one. The values are set just below the
# minimum potential market value of what the entity can produce, so the upkeep is always
# meaningful and never exceeds what a working entity can bring in. The farm is the founding
# exception: its staple is not sold on the market, and it stays at 0.2/sec for the first citizen.

# The upkeep by source: "@bld:<id>" and "@imp:<id>" → coins per second. These are the same keys
# the production plans use, so the treasury breakdown names the entity that is being paid for.
func get_maintenance_sources() -> Dictionary:
    var sources: Dictionary = {}
    for bld in city_built_buildings:
        var building_id := str(bld.get("id", ""))
        var cost := building_upkeep(building_id)
        if cost > 0.0:
            var source := GameData.building_source_id(building_id)
            sources[source] = float(sources.get(source, 0.0)) + cost
    var map_node = get_tree().root.find_child("MainMap", true, false)
    if map_node != null and map_node.has_method("get_built_improvement_ids"):
        for imp_id in map_node.get_built_improvement_ids():
            var improvement_id := str(imp_id)
            var cost := GameData.get_improvement_maintenance_cost(improvement_id)
            if cost > 0.0:
                var source := GameData.improvement_source_id(improvement_id)
                sources[source] = float(sources.get(source, 0.0)) + cost
    # Charge the surcharge once on combined upkeep, keeping base rates identifiable.
    var percent := vandalism_percent()
    if percent > 0 and not sources.is_empty():
        var base := 0.0
        for cost in sources.values():
            base += float(cost)
        sources[GameData.SRC_VANDALISM] = base * percent / 100.0
    return sources

func get_maintenance_per_sec() -> float:
    var sources := get_maintenance_sources()
    var total := 0.0
    for source in sources:
        total += float(sources[source])
    return total

# The charge of one tick, after the taxes have been collected. Each entity keeps its own
# fractional remainder, so two farms of the same kind pay independently and the expense is
# recorded under the exact source that owes it.
func tick_maintenance() -> void:
    maintenance_warning_cooldown = maxf(0.0, maintenance_warning_cooldown - SIMULATION_TICK)
    var sources := get_maintenance_sources()
    # Tuition is not building upkeep and is not subject to vandalism.
    if not education.is_empty() or maintenance_source_accum.has(GameData.SRC_TUITION):
        sources[GameData.SRC_TUITION] = education_budget().teaching
    var remainders: Dictionary = {}
    var missed_total := 0
    for source in sources:
        var owed: float = float(maintenance_source_accum.get(source, 0.0)) \
                + float(sources[source]) * SIMULATION_TICK
        var due := int(floor(owed + 1e-9))
        # The whole amount that came due leaves the remainder even when it cannot be paid:
        # an unpaid upkeep is not a debt, so the following ticks do not dig a deeper hole.
        remainders[source] = maxf(0.0, owed - float(due))
        if due <= 0:
            continue
        var paid := mini(due, treasury)
        if paid > 0:
            spend_treasury(paid)
            record_treasury_expense(str(source), paid)
        missed_total += due - paid
    # A temporary recovery must not erase a fraction already incurred.
    if not remainders.has(GameData.SRC_VANDALISM) and maintenance_source_accum.has(GameData.SRC_VANDALISM):
        remainders[GameData.SRC_VANDALISM] = maintenance_source_accum[GameData.SRC_VANDALISM]
    maintenance_source_accum = remainders
    if missed_total > 0 and maintenance_warning_cooldown <= 0.0:
        maintenance_warning_cooldown = float(GameData.game_balance.get("maintenance_warning_interval_sec", 15))
        maintenance_shortfall.emit(missed_total)

# --- THE BREAKDOWN OF THE TREASURY BY THE SOURCES (for the tooltip) ---
# The sources of the profit/expense of the treasury are assembled in the tooltip on hover over
# "Treasury: N" in the HUD of the map and in the top bar of the interface of the city
# (see show_treasury_tooltip in ui_helpers.gd). The behaviour is separate for the two
# sides of the balance:
#   * The profit — a continuous flow from the consumption on the internal market
#     (worker_manager.get_planned_treasury_income_map): it is counted from
#     planned_consumption_map × internal_market_price. An analogue of "Production
#     (planned)" on the tab "Resources" — evenly and without flickering.
#   * The expenses — the upkeep of the built entities and the event-based transactions
#     of the player (the scouting, the claiming of a chunk, the return on the refusal
#     of a build). The charges are recorded in whole coins, so the tooltip shows
#     the fact over the LATEST display window (by default 3 seconds), and not
#     "/sec"; the planned rate of the upkeep is get_maintenance_per_sec().
#     The window is reset once per `treasury_window_length_sec` next to
#     the resource era (see tick_resource_display), so that the tooltip is stable,
# and it did not flicker on every tick.
#
# The snapshots (`treasury_*_snapshot`) store the data of the past window, the tooltip reads
# them. The current tick (after the next change of the era) is in `treasury_*_accum`, these
# counters are filled from record_treasury_income/_expense and are reset into
# the snapshot in rotate_treasury_window().
var treasury_income_accum: Dictionary = {}
var treasury_income_product_accum: Dictionary = {}
var treasury_expense_accum: Dictionary = {}
var treasury_income_snapshot: Dictionary = {}
var treasury_income_product_snapshot: Dictionary = {}
var treasury_expense_snapshot: Dictionary = {}
var treasury_window_length_sec: float = 3.0

# The marker of the "FLAT" type of income in the breakdown of the treasury. An ordinary type is expanded
# by three levels (the type → the source → the product), and a type under whose key there is
# { "rate": float, "label": String }, the tooltip draws by ONE row:
#   • Taxes: 2 × 3 people = 6 / sec
# It is needed for the incomes without a goods breakdown — at the moment these are the taxes (the tax is one,
# there is nothing to divide it into the sources/products). The rate itself is appended by
# the renderer (ui_helpers.show_treasury_tooltip), the "label" is the right part before the "=".
const TREASURY_FLAT_TYPE_KEY: String = "@flat"

# Records the income of the treasury by the source (it is accumulated in the current window). The calls
# are next to add_treasury in the places of the actual replenishment of the treasury (see callers).
# This is also the single place where the coins of the era are counted (record_era_income): every
# way of earning passes through here, while a refund comes back through add_treasury alone.
# source_id is the identifier of the source, and not its label: "@prof:fisherman",
# "@bld:bakery" (see GameData.get_source_display_name). The key of the accumulator must not
# depend on the language — LocalizationManager.set_locale re-reads the data,
# but does not reset the accumulators, and the translated key would diverge from the old one.
func record_treasury_income(source_id: String, amount: int, product_id: String = "") -> void:
    if amount == 0 or source_id.is_empty():
        return
    record_era_income(amount)
    treasury_income_accum[source_id] = int(treasury_income_accum.get(source_id, 0)) + amount
    if not product_id.is_empty():
        if not treasury_income_product_accum.has(source_id):
            treasury_income_product_accum[source_id] = {}
        var source_products: Dictionary = treasury_income_product_accum[source_id]
        source_products[product_id] = int(source_products.get(product_id, 0)) + amount

# Records the expense of the treasury by the source (it is accumulated in the current window).
# The calls are next to spend_treasury in the places of the actual write-off. The signed amount:
#   amount > 0 — the gross expense (the spending);
#   amount < 0 — the return (refund) into THE SAME source: it is recorded into the accumulated
#                 amount of this source (a negative record is subtracted).
#                 See expansion_manager.handle_action as an example: the gross +
#                 refund in one pair gives the net expense in the snapshot.
#   amount == 0 — a no-op (it is discarded).
# The return is recorded inside the source, because a return does not fit into
# any type of income of the hierarchical breakdown (there is only the "Consumption of
# the population" and the future "Taxes"/"Trade"). If in the snapshot the source
# has turned out to have net <= 0 (only the returns without a compensating spending), the tooltip
# does not show it — for the player this is equivalent to the absence of the expense.
func record_treasury_expense(source_id: String, amount: int) -> void:
    if amount == 0 or source_id.is_empty():
        return
    treasury_expense_accum[source_id] = int(treasury_expense_accum.get(source_id, 0)) + amount

# Resets the current window into the "past" and zeroes the accumulators. It is called once
# per `treasury_window_length_sec` next to the change of the era of the display of the resources
# (see tick_resource_display). The tooltip always reads the snapshot — the data of the past
# complete window; in this way the new accumulations of the current window do not "jump" on every tick
# of the update.
func rotate_treasury_window() -> void:
    treasury_income_snapshot = treasury_income_accum.duplicate()
    treasury_income_product_snapshot = treasury_income_product_accum.duplicate(true)
    treasury_expense_snapshot = treasury_expense_accum.duplicate()
    treasury_income_accum.clear()
    treasury_income_product_accum.clear()
    treasury_expense_accum.clear()

# The duration of the window in seconds. By default 3 sec — shorter than the minimum possible
# interval of the display of the resources (1 sec), but sufficient to capture the one-off
# transactions of the scouting/claiming without smearing the fact.
const DEFAULT_TREASURY_WINDOW_SEC: float = 3.0

# --- THE DYNAMICS OF THE TREASURY FOR THE ROW "Treasury: N [+X / -Y]" (the HUD of the map and the top
# bar of the city) ---
# The actual rates of the profit and the expense in COINS/SECOND by the data of the same
# Until the first window has finished, the snapshots are empty — we take the current accumulators
# (exactly as worker_manager.get_actual_treasury_income_map). Otherwise in the first
# seconds after the start/loading the row would show "+0 / -0" with a going
# income.
func get_treasury_flow_per_sec() -> Dictionary:
    var income_map: Dictionary = treasury_income_snapshot
    if income_map.is_empty():
        income_map = treasury_income_accum
    var expense_map: Dictionary = treasury_expense_snapshot
    if expense_map.is_empty():
        expense_map = treasury_expense_accum
    var window_sec: float = treasury_window_length_sec
    if window_sec <= 0.0:
        return {"income": 0.0, "expense": 0.0}
    var income := 0.0
    for source_id in income_map:
        income += float(int(income_map[source_id]))
    # The expense — only the positive net by the source: the return on the refusal
    # of the claiming is recorded as a minus in the same source, and for the player it is equal to
    # "there was no expense" (the same rule as in the renderer of the breakdown tooltip).
    var expense := 0.0
    for source_id in expense_map:
        var amount := int(expense_map[source_id])
        if amount > 0:
            expense += float(amount)
    return {
        "income": maxf(income, 0.0) / window_sec,
        "expense": expense / window_sec,
    }

# The text of the dynamics for the row "Treasury": "[+123≈ / -456≈]". Both numbers are the fact over the
# last window, recalculated per second, therefore they are marked with "≈": the same
# marker as on the tab "Resources" and in the footer of the tooltip of the treasury.
func get_treasury_flow_text() -> String:
    var flow: Dictionary = get_treasury_flow_per_sec()
    return "[+%s≈ / -%s≈]" % [
        _format_treasury_rate(float(flow.get("income", 0.0))),
        _format_treasury_rate(float(flow.get("expense", 0.0))),
    ]

# The format of the rate is as ui_helpers._format_rate: a whole number without the fractional part,
# otherwise one decimal (we do not round 0.3 coins/sec to zero).
func _format_treasury_rate(value: float) -> String:
    if is_equal_approx(value, round(value)):
        return str(int(round(value)))
    return "%.1f" % value

# The specialization multiplier of the price the internal market pays for ONE good. The share of a
# good already carries the system-wide domestic-market branch, so the global multiplier must not be
# applied on top of it a second time — a branch scoped to this good adds to the same share.
func get_internal_market_price_spec_multiplier(pid: String) -> float:
    return maxf(0.1, 1.0 + get_specialization_product_share(SPEC_INTERNAL_MARKET_PRICE, pid))

# The share the traders of the staffed markets add to the internal-market price,
# capped by the population: the buyers are the residents themselves, so the
# traders together cannot add more than +1% per resident, however many markets
# the city keeps. The cap is read from the current population, not stored with
# the share, so the price follows the city as it grows and shrinks.
func get_internal_market_trade_share() -> float:
    return minf(internal_market_trade_share,
            float(total_population) * INTERNAL_MARKET_TRADE_CAP_PER_RESIDENT)

# Returns the price at which the internal market buys a unit of the goods pid from the city
# (in the coins of the treasury). It is a share of the base price of the goods (price from
# data/products/*.json), set by internal_market_price_multiplier in data/game_balance.json,
# the traders of the staffed markets, city specializations and researched technology
# modifiers. It rounds to whole coins and returns 0 for goods without a price.
#
# quality_id is the quality KEY of the unit being WRITTEN OFF (""/"common" — the ordinary one):
# a plain good is multiplied by the multiplier of its level (data/qualities.json,
# price_multiplier); a good with an additional ingredient has no single multiplier — its price is
# a sum of parts at two levels — so the share of the quality is the ratio of its price to the
# ordinary one. Either way the coins stay whole.
# The income of the treasury for the actually written off units of the goods taking the QUALITY of each
# unit into account. consumed is the breakdown {quality key: count} which
# remove_from_storage() returned: the price is counted by each key separately, therefore
# a mixed storage brings more than count × the price of the ordinary quality.
# An empty breakdown (there was nothing to write off) — the income is 0.
func get_internal_market_price(pid: String, quality_id: String = "") -> int:
    var prod = GameData.products.get(pid, {})
    var base_price = float(prod.get("price", 0))
    if base_price <= 0.0:
        return 0
    var mult = float(GameData.game_balance.get("internal_market_price_multiplier", 1.0))
    # The specialization and trader shares add together before pricing, so the
    # traders' bonus does not compound with the domestic-market specialization.
    # These modifiers act here, so the trade tab, treasury income and market plan use the same price.
    var spec_mult := get_internal_market_price_spec_multiplier(pid) + get_internal_market_trade_share()
    var tech_mult := _get_tech_percent_modifier_multiplier("internal_market_trade_income")
    var market_base := int(round(base_price * mult * spec_mult * tech_mult))
    if not GameData.parse_generated_id(pid).is_empty():
        # The ratio of the two prices, so that the dynamic market multipliers of the parts cancel
        # out and only the share of the quality remains.
        var ordinary := GameData.get_price(pid)
        if ordinary <= 0.0:
            return market_base
        return int(round(float(market_base)
                * GameData.get_price_for_quality(pid, quality_id) / ordinary))
    return int(round(float(market_base) * GameData.get_quality_price_multiplier(quality_id)))

# The average multiplier of the price by the quality, weighted by the breakdown of the storage
# (city_quality_detail). It is needed where the quality of the future deal is unknown —
# above all for the PLANNED income of the treasury in the tooltip: the plan by the ordinary
# quality would systematically underestimate the fact, if there is a good goods in the storage.
# Without a breakdown (an old save, an empty storage) — 1.0.
func get_stock_quality_price_multiplier(pid: String) -> float:
    var detail: Dictionary = city_quality_detail.get(pid, {})
    var total := 0
    var weighted := 0.0
    var ordinary := GameData.get_price(pid)
    var generated := not GameData.parse_generated_id(pid).is_empty()
    for key in detail:
        var count := int(detail[key])
        if count <= 0:
            continue
        total += count
        if generated and ordinary > 0.0:
            weighted += float(count) * GameData.get_price_for_quality(pid, str(key)) / ordinary
        else:
            weighted += float(count) * GameData.get_quality_price_multiplier(str(key))
    if total <= 0:
        return 1.0
    return weighted / float(total)

# The income of the treasury for the actually written off units of the goods, taking
# the QUALITY of each unit into account. consumed is the breakdown {quality: count}
# which remove_from_storage() returned: each level is priced separately (see
# get_internal_market_price), so a mixed storage brings more than count × the price of
# the ordinary quality. An empty breakdown (there was nothing to write off) — 0.
func get_internal_market_income(pid: String, consumed: Dictionary) -> int:
    var income := 0
    for qid in consumed:
        var count := int(consumed[qid])
        if count <= 0:
            continue
        income += get_internal_market_price(pid, str(qid)) * count
    return income

# --- THE RECORDING OF THE FACT FOR THE TICK ---
# These helpers update the actual counters of the production/consumption for the tick
# (production_rates / consumption_rates). They are used for the determination of the famine
# (_check_population_change) and the TopBar (city_ui._update_food_label).
# The breakdown by the sources (production_sources / consumption_sources) used to be
# shown in the tooltip of the tab "Resources", but after the commit 5790016
# the tooltip displays only the planned production/consumption, therefore
# the breakdown is no longer maintained — only the total rates remained.
#
# The parameter source_id is kept in the signature for compatibility with the callers
# (main_map.gd, worker_manager.gd); it is not written anywhere.

# The public helper of the recording of the FACT of the production for the tick. It is used from
# main_map.gd and do_tick().
#   source_id is the identifier of the source (see GameData.get_source_display_name:
#   "@prof:fisherman", "@bld:bakery", "@imp:farm", "@pop_food"). It is the key
#   of the accumulator, and not a label: the label is resolved in ui_helpers at the drawing.
func record_production_source(pid: String, _source_id: String, amount: int):
    production_rates[pid] = production_rates.get(pid, 0) + amount

# The public helper of the recording of the FACT of the consumption for the tick. It is used from
# main_map.gd, worker_manager.gd and do_tick(). source_id is the identifier
# of the source (see GameData.get_source_display_name), and not a label.
func record_consumption_source(pid: String, _source_id: String, amount: int):
    consumption_rates[pid] = consumption_rates.get(pid, 0) + amount

# --- THE INTERNAL MARKET: THE RESOLUTION AND THE PRIORITY OF THE WRITE-OFF ---
# The whole section works with the DISPLAY_KEY (see the description of the dictionaries above):
# the id of a single product, or an "@group". An empty key is a no-op: it cannot
# address anything, and a silently swallowed click on a non-existent row
# would be worse than an explicit ignore.

# Is the consumption of the resource on the internal market allowed. The absence of the key —
# allowed (the market is open by default).
func is_market_consumption_enabled(display_key: String) -> bool:
    if display_key.is_empty():
        return true
    return bool(market_consumption_enabled.get(display_key, true))

# Allows/forbids the consumption. The forbidding means a complete absence of
# the write-off: worker_manager does not write off the resource from the storage, does not pay into the
# treasury and does not give the bonus of the production by this record (see
# worker_manager._aggregate_production_bonus).
func set_market_consumption_enabled(display_key: String, value: bool) -> void:
    if display_key.is_empty():
        return
    market_consumption_enabled[display_key] = value

# The switch of the toggle of "Trade". It returns the new state, so that
# the calling side (the card) immediately updates both variant-buttons.
func toggle_market_consumption_enabled(display_key: String) -> bool:
    var new_value := not is_market_consumption_enabled(display_key)
    set_market_consumption_enabled(display_key, new_value)
    return new_value

# The priority of the write-off by quality. The absence of the key — the default from the data
# (data/qualities.json, priority_default). A value which is not in the list
# of the options (a corrupted save, the rule was renamed) is also read as the
# default: the check lives both on the reading and on the writing, otherwise a corrupted save
# would silently break the write-off.
func get_consumption_priority(display_key: String) -> String:
    if display_key.is_empty():
        return GameData.get_quality_priority_default()
    var stored := str(consumption_priority.get(display_key, ""))
    if stored.is_empty() or not GameData.get_quality_priority_options().has(stored):
        return GameData.get_quality_priority_default()
    return stored

# Assigns the priority. An unknown value is silently replaced with the default:
# in this way a corrupted save does not break the write-off, and leads to the "best
# quality" — the safe default behaviour.
func set_consumption_priority(display_key: String, priority: String) -> void:
    if display_key.is_empty():
        return
    if not GameData.get_quality_priority_options().has(priority):
        priority = GameData.get_quality_priority_default()
    consumption_priority[display_key] = priority

# Cyclically switches the priority (best → worst → random → best) and
# returns the new value. The order and the set are from data/qualities.json
# (get_quality_priority_options), the same cycle as at the button of the priority of the
# quality of a building (see building_panel._on_quality_priority_pressed).
func cycle_consumption_priority(display_key: String) -> String:
    var options: Array = GameData.get_quality_priority_options()
    if options.is_empty():
        return get_consumption_priority(display_key)
    var current := get_consumption_priority(display_key)
    var idx: int = options.find(current)
    if idx < 0:
        # The current value is not from the list (an old save) — we start the cycle
        # from the first variant, and not from the unpredictable position -1.
        idx = 0
    var new_priority := str(options[(idx + 1) % options.size()])
    set_consumption_priority(display_key, new_priority)
    return new_priority

    # the quality of the consumed raw material, rounded to the nearest level.
    # It assembles the flat breakdown of the consumed raw material by the quality from the container
func record_market_consumption(pid: String, amount: int) -> void:
    if amount <= 0:
        return
    market_consumption_rates[pid] = int(market_consumption_rates.get(pid, 0)) + amount
    # The same fact is accumulated into the display window: the tick counter goes out in
    # reset_counters(), and the card of "Trade" needs a fact which survives
    # the display interval from the settings (see market_consumption_accum).
    market_consumption_accum[pid] = int(market_consumption_accum.get(pid, 0)) + amount

# Resets the window of the fact of the consumption of the market into the "past" and zeroes
# the accumulator. It is called next to rotate_treasury_window (see
# tick_resource_display). Until the first window has finished, the snapshot is empty —
# get_market_consumption_per_sec() takes the current accumulator, so that the row
# does not show "0" with a going consumption.
func rotate_market_consumption_window() -> void:
    market_consumption_snapshot = market_consumption_accum.duplicate()
    market_consumption_accum.clear()

# The fact of the consumption on the internal market in units PER SECOND over the past
# display window: product_id -> units/sec. The window is not shorter than the tick of the simulation
# (the minimum is 1 sec), therefore over the window the fact always exists.
func get_market_consumption_per_sec() -> Dictionary:
    var source: Dictionary = market_consumption_snapshot
    if source.is_empty():
        source = market_consumption_accum
    if source.is_empty() or resource_display_interval <= 0.0:
        return {}
    var result: Dictionary = {}
    for pid in source:
        var amount := int(source[pid])
        if amount > 0:
            result[str(pid)] = float(amount) / resource_display_interval
    return result

# --- THE PLANNED DEMAND OF THE BUILDINGS (for "Consumption (planned)" on the tab "Resources") ---
# The cache of the reference to TownsfolkManager: it is needed by do_tick(), and by the counting of the demand of the buildings.
# It is looked up once and reused (is_instance_valid — in case the node is deleted).
var _townsfolk_ref: Node = null

func _get_townsfolk() -> Node:
    if _townsfolk_ref != null and is_instance_valid(_townsfolk_ref):
        return _townsfolk_ref
    # The node can be outside the tree (the tests call the counters directly, before
    # adding the scene) — then there is nothing to look up, and null is the right answer.
    if not is_inside_tree():
        return null
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map:
        _townsfolk_ref = main_map.get_node_or_null("TownsfolkManager")
    return _townsfolk_ref

# The cache of the reference to WorkerManager: it is needed by the planned production of the buildings (the bonus
# of the profession of the citizen) and by the tick of the consumption — symmetrically _get_townsfolk().
var _worker_manager_ref: Node = null

func _get_worker_manager() -> Node:
    if _worker_manager_ref != null and is_instance_valid(_worker_manager_ref):
        return _worker_manager_ref
    # See _get_townsfolk: outside the tree there is nothing to look up.
    if not is_inside_tree():
        return null
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map:
        _worker_manager_ref = main_map.get_node_or_null("WorkerManager")
    return _worker_manager_ref

# The cache of the reference to ActivePause: the queue in which the actions of the
# city (the construction, the research) wait for the resume of the simulation.
var _active_pause_ref: Node = null

func _get_active_pause() -> Node:
    if _active_pause_ref != null and is_instance_valid(_active_pause_ref):
        return _active_pause_ref
    # See _get_townsfolk: outside the tree there is nothing to look up.
    if not is_inside_tree():
        return null
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map:
        _active_pause_ref = main_map.get_node_or_null("ActivePause")
    return _active_pause_ref

# The number of WORKING citizens by the professions: prof_id -> count. The profession comes
# from the actual resident, so a legendary record can override the building declaration. Only
# buildings with a citizen AND at least one non-empty slot are taken into account: an idle
# building does not spend the supplies, therefore its expense does not enter the plan
# (see worker_manager.get_planned_consumption_map).
func get_townsfolk_professions_count(include_legendary: bool = true) -> Dictionary:
    var result: Dictionary = {}
    var tm = _get_townsfolk()
    if tm == null:
        return result
    for i in range(city_built_buildings.size()):
        if not tm.has_townsfolk(i):
            continue
        if not include_legendary and not tm.counts_as_population(i):
            continue
        if are_all_slots_empty(i):
            continue
        var prof: String = tm.get_profession(i)
        if prof.is_empty():
            continue
        result[prof] = int(result.get(prof, 0)) + 1
    return result

# The number of WORKING built buildings by building id: building_id -> count. Uses the
# same working condition as get_townsfolk_professions_count (assigned citizen and at
# least one non-empty slot) so building-scoped consumption rules count only active copies.
func get_working_buildings_count(include_legendary: bool = true) -> Dictionary:
    var result: Dictionary = {}
    var tm = _get_townsfolk()
    if tm == null:
        return result
    for i in range(city_built_buildings.size()):
        if not tm.has_townsfolk(i):
            continue
        if not include_legendary and not tm.counts_as_population(i):
            continue
        if are_all_slots_empty(i):
            continue
        var bld_id := str(city_built_buildings[i].get("id", ""))
        if bld_id.is_empty():
            continue
        result[bld_id] = int(result.get(bld_id, 0)) + 1
    return result

# Working residents grouped by building and by the profession they actually hold.
# A building can have several copies with different residents, so the nested counts
# are needed by building-scoped consumption rules.
func get_working_buildings_profession_count(include_legendary: bool = true) -> Dictionary:
    var result: Dictionary = {}
    var tm = _get_townsfolk()
    if tm == null:
        return result
    for i in range(city_built_buildings.size()):
        if not tm.has_townsfolk(i):
            continue
        if not include_legendary and not tm.counts_as_population(i):
            continue
        if are_all_slots_empty(i):
            continue
        var bld_id := str(city_built_buildings[i].get("id", ""))
        var prof_id: String = tm.get_profession(i)
        if bld_id.is_empty() or prof_id.is_empty():
            continue
        if not result.has(bld_id):
            result[bld_id] = {}
        var by_profession: Dictionary = result[bld_id]
        by_profession[prof_id] = int(by_profession.get(prof_id, 0)) + 1
    return result

# Returns the planned demand of the BUILT buildings for the resources per one crafting of the
# recipe. The recipe in do_tick() is executed once per `time` seconds with a citizen assigned
# and the ingredients present, therefore the demand goes together with the time of the
# recipe (interval, seconds). The format of the result:
#   product_id -> { "The name of the building" -> { "amount": N, "interval": float,
#   amount   is the total demand of this building for the resource per one crafting of the slots;
#   interval is the time of the crafting, in seconds (with several slots of the building with a different
#              time the minimum is taken — as for the professions in
#              worker_manager.get_planned_consumption_map); 0 is "per tick"
#              (a recipe without the field time);
#   count  is how many slots-recipes give this demand (for the "xN" in the tooltip);
#   is_group / group_name is the demand set by the group "@": it refers to ANY member
#   of the group, in the tooltip it is marked by the name of the group.
# The demand is shown regardless of the presence of the ingredients in the storage — this is the
# planned consumption (the need), and not the fact; the fact is counted by do_tick().
func get_building_planned_consumption() -> Dictionary:
    var result: Dictionary = {}
    var tm = _get_townsfolk()
    for i in range(city_built_buildings.size()):
        var bld = city_built_buildings[i]
        var slots = bld.get("slots", [])
        if slots.is_empty():
            continue
        # Without a citizen the building does not work and consumes nothing.
        if tm == null or not tm.has_townsfolk(i):
            continue
        # The identifier of the building is the source of the demand (it coincides with the source of
        # the actual expense in do_tick, so that in the tooltip it is the same
        # the same subject). The label is resolved in ui_helpers by the id.
        var building_source = GameData.building_source_id(str(bld.get("id", "")))
        for recipe_id in slots:
            if recipe_id == "" or recipe_id == "empty":
                continue
            var recipe = get_craft_by_id(recipe_id)
            if recipe.is_empty():
                continue
            # The time of the crafting of the slot is the unit of measurement of the planned demand.
            var craft_time := get_craft_time(recipe)
            # The ingredients in the normalized form: an array of OR-groups (see
            # the alternative ingredients in GameData). Each OR-group is one demand
            # term: for a single variant it is an ordinary demand, for several —
            # the demand is shown for every variant ("any of these is enough").
            for or_group in GameData.craft_alternatives(recipe):
                if or_group.is_empty():
                    continue
                var amount_needed := int(or_group[0].get("amount", 0))
                if amount_needed <= 0:
                    continue
                for variant in or_group:
                    var res: String = str(variant.get("key", ""))
                    if res.begins_with("@"):
                        # A group resource: the demand refers to any member of the group.
                        # The key of the "@"-group is always the id from the registry of data/product_groups/.
                        var group_key = res.trim_prefix("@")
                        var group_products = GameData.product_groups.get(group_key, [])
                        if group_products.is_empty():
                            continue
                        var group_name = GameData.get_product_group_name(res)
                        for prod in group_products:
                            _record_planned_demand(result, prod, building_source, amount_needed, true, group_name, craft_time)
                    else:
                        _record_planned_demand(result, res, building_source, amount_needed, false, "", craft_time)
    return result

# The helper of the recording of the demand of a building for a resource (see get_building_planned_consumption).
# interval is the time of the crafting of the recipe, in seconds (0 is "per tick"); with several
# records of one source the minimum is taken — as for the professions in
# worker_manager._record_planned_entry.
func _record_planned_demand(result: Dictionary, pid: String, source_id: String, amount: int, is_group: bool, group_name: String, interval: float):
    if not result.has(pid):
        result[pid] = {}
    var by_source: Dictionary = result[pid]
    if not by_source.has(source_id):
        by_source[source_id] = {"amount": 0, "count": 0, "is_group": false, "group_name": "", "interval": interval}
    var entry: Dictionary = by_source[source_id]
    entry["amount"] = int(entry.get("amount", 0)) + amount
    entry["count"] = int(entry.get("count", 0)) + 1
    entry["interval"] = minf(float(entry.get("interval", interval)), interval)
    entry["is_group"] = bool(entry.get("is_group", false)) or is_group
    if str(entry.get("group_name", "")) == "":
        entry["group_name"] = group_name

# Returns the planned production of the BUILT BUILDINGS per one crafting of the recipe
# (mirrored to the demand of the buildings: the recipe in do_tick() gives result once per `time`
# seconds with a citizen and the ingredients present). The format of the result:
#   product_id -> { "The name of the building" -> { "amount": N, "interval": float, "count": M } }
#   amount   is the total output of this building per one crafting (over all the slots);
#   interval is the time of the crafting, in seconds (min over the slots of the building; 0 is "per tick");
#   count    is how many slots-recipes give this output (for the "xN" in the tooltip).
# The plan is shown regardless of the presence of the ingredients — this is the ability of the
# producer, and not the fact; the fact is counted by do_tick().
func get_building_planned_production() -> Dictionary:
    var result: Dictionary = {}
    var tm = _get_townsfolk()
    # The multiplier of the profession of the citizen (worker_manager.get_building_production_bonus)
    # — so that the planned label "≈" coincides with the actual output.
    var wm = _get_worker_manager()
    # The same per-good factors the tick of the production passes into the containers, so that the
    # plan of a branch scoped to a line of goods is the plan of that goods only.
    var production_multipliers := get_production_product_multipliers()
    # The water of the city hex is derived on the fly; read it once for the whole
    # plan, exactly as do_tick() does for the actual output.
    var city_water := has_city_fresh_water()
    for i in range(city_built_buildings.size()):
        var bld = city_built_buildings[i]
        var slots = bld.get("slots", [])
        if slots.is_empty():
            continue
        # Without a citizen the building does not work and produces nothing.
        if tm == null or not tm.has_townsfolk(i):
            continue
        # The bonus of the profession: 1.0 without a profession or without the supplies, otherwise
        # 1.0 + the bonuses (see worker_manager._aggregate_production_bonus).
        # An idle building (all the slots are empty) receives no bonus.
        var prof_multiplier := 1.0
        if wm != null and not are_all_slots_empty(i):
            prof_multiplier = wm.get_building_production_bonus(i)
        if tm:
            prof_multiplier *= tm.get_efficiency_multiplier(i)
        # The same specialization multiplier the tick of the production applies, so that the
        # planned "≈" of the tab "Resources" matches what the building really gives.
        prof_multiplier *= get_specialization_multiplier(SPEC_BUILDING_PRODUCTION)
        # The water/technology bonuses of THIS building (a tanner washing hides,
        # water-driven bellows at a bloomery): the same rows do_tick() folds into
        # output_multiplier, so the plan cannot promise more than the craft gives.
        var water_multiplier := get_building_production_multiplier(
                str(bld.get("id", "")), city_water, tm.get_profession(i))
        # The identifier of the building is the source of the output (it coincides with the source of
        # the actual production in do_tick, so that in the tooltip it is one and
        # the same subject).
        var building_source = GameData.building_source_id(str(bld.get("id", "")))
        for recipe_id in slots:
            if recipe_id == "" or recipe_id == "empty":
                continue
            var recipe = get_craft_by_id(recipe_id)
            if recipe.is_empty():
                continue
            if not currency_recipe_allowed(str(recipe.get("id", recipe_id)),
                    str(bld.get("id", ""))):
                continue
            # The time of the crafting of the slot is the unit of measurement of the planned output.
            var craft_time := get_craft_time(recipe)
            var production: Dictionary = recipe.get("result", {})
            for res in production:
                var amount = int(production[res])
                if amount <= 0:
                    continue
                # The bonus of the profession is applied to the output of the recipe — as the multiplier
                # of the production at the improvements on the map. A branch scoped to a good multiplies
                # the same output of that good only.
                var good_multiplier := prof_multiplier * water_multiplier \
                        * GameData.product_output_multiplier(production_multipliers, str(res))
                if not is_food_product(str(res)):
                    good_multiplier *= get_entertainment_production_multiplier()
                    good_multiplier *= get_health_production_multiplier()
                    good_multiplier *= 1.0 - crime_goods_loss(str(res)) / 100.0
                if good_multiplier != 1.0:
                    amount = int(round(float(amount) * good_multiplier))
                    if amount <= 0:
                        continue
                _record_planned_supply(result, res, building_source, amount, craft_time)
    return result

# The helper of the recording of the output of a building (see get_building_planned_production).
# interval is the time of the crafting of the recipe, in seconds (0 is "per tick"); with several
# records of one source the minimum is taken.
func _record_planned_supply(result: Dictionary, pid: String, source_id: String, amount: int, interval: float):
    if not result.has(pid):
        result[pid] = {}
    var by_source: Dictionary = result[pid]
    if not by_source.has(source_id):
        by_source[source_id] = {"amount": 0, "count": 0, "interval": interval}
    var entry: Dictionary = by_source[source_id]
    entry["amount"] = int(entry.get("amount", 0)) + amount
    entry["count"] = int(entry.get("count", 0)) + 1
    entry["interval"] = minf(float(entry.get("interval", interval)), interval)

# The entry point of the planned production: the recipes of the buildings (interval = time of the recipe,
# 0 is "per tick") + the improvements on the map (no interval — they output a per-second rate) +
# the standing contracts with the towns (a per-second rate as well).
# The plan is needed, because in
# the continuous model (see main_map._emit_continuous_production and CraftContainer)
# the output goes on every tick a little bit, and the label of the dynamics `[+N≈]` shows
# the average per_sec — that is enough for the UI of the tab "Resources". The records
# are filled from main_map.gd (the improvements) and town_trade_manager.gd (the contracts)
# on every tick of the simulation.
func get_planned_production_map() -> Dictionary:
    var result := get_building_planned_production()
    _merge_planned_cache(result, improvement_planned_production)
    _merge_planned_cache(result, town_planned_production)
    return result

# Merges one cache of the per-second records (product -> source -> entry) into the plan,
# summing the amounts and the counts and keeping the smallest interval. Every per-second
# cache (the improvements, the town contracts) is merged by this one rule, so a new kind
# of a per-second source only has to add its cache to get_planned_production_map().
func _merge_planned_cache(result: Dictionary, cache: Dictionary) -> void:
    for pid in cache:
        if not result.has(pid):
            result[pid] = {}
        var by_source: Dictionary = result[pid]
        for source_id in cache[pid]:
            var src: Dictionary = cache[pid][source_id]
            if not by_source.has(source_id):
                by_source[source_id] = {"amount": 0, "count": 0, "interval": float(src.get("interval", 0.0))}
            var entry: Dictionary = by_source[source_id]
            entry["amount"] = int(entry.get("amount", 0)) + int(src.get("amount", 0))
            entry["count"] = int(entry.get("count", 0)) + int(src.get("count", 1))
            entry["interval"] = minf(float(entry.get("interval", 0.0)), float(src.get("interval", 0.0)))

# --- THE PLANNED PRODUCTION OF THE IMPROVEMENTS ON THE MAP ---
# The cache of the planned output of the improvements for the current tick of the simulation:
#   product_id -> { "The name of the improvement" -> { "amount": N, "interval": 0.0, "count": M } }
#   amount   is the total output of the improvement per second (over all the hexes);
#   interval is always 0 — an improvement outputs a continuous per-second rate;
#   count    is how many hexes with this improvement are working (for the "xN" in the tooltip).
# It is filled from main_map.gd on every tick, it is cleared in reset_counters()
# together with the actual counters. The save is not affected — the plan is always
# computed from the current data.
var improvement_planned_production: Dictionary = {}

# The record of the planned output of the improvement (it is called from main_map.gd
# for each working improvement on each tick of the simulation).
func record_planned_improvement_production(pid: String, source_id: String, amount: int):
    _record_cycle_entry(improvement_planned_production, pid, source_id, amount)

# --- THE PLANNED DELIVERY OF THE TOWN CONTRACTS ---
# The standing contracts with the towns (see town_trade_manager) deliver a fixed amount of
# a good every second, exactly like a working improvement. They are therefore part of the
# PLAN of the city, and not only of its actual dynamics: the green label of the tab
# "Resources" reads the planned production only (resources_tab._format_prod_label), so a
# contract that is not written here would show "[+0" — the goods would arrive and the
# storage would grow, while the dynamics insisted that nothing is coming.
#
#   product_id -> { source_id -> { "amount": N, "interval": 0.0, "count": M } }
#   amount   is the total per second over all the contracts of the product;
#   count    is the number of the contracts behind the amount (for the "xN" of the tooltip).
# The source is GameData.SRC_TOWN_TRADE ("Trade with towns"), one row per product: the
# per-town detail is what the "Trade deals" section of the "Trade" tab is for.
#
# It is filled from town_trade_manager.tick_contracts() on every tick of the simulation,
# cleared in reset_counters() together with the actual counters — the same lifetime as the
# plan of the improvements.
var town_planned_production: Dictionary = {}

# The record of the planned delivery of one town contract (it is called from
# town_trade_manager for each live contract on each tick of the simulation).
func record_planned_town_production(pid: String, source_id: String, amount: int):
    _record_cycle_entry(town_planned_production, pid, source_id, amount)

# --- THE PLANNED CONSUMPTION OF THE IMPROVEMENTS ON THE MAP (the feed of the pastures) ---
# The feed (the feed_consumption of the resource) is written off continuously (see
# main_map._consume_feed_continuous) at a per-second rate — for the UI of the tab
# "Resources" (mirrored to the planned output). It is filled from main_map.gd on
# every tick, it is cleared in reset_counters().
var improvement_planned_consumption: Dictionary = {}

# The record of the planned consumption of the improvement (it is called from main_map.gd).
func record_planned_improvement_consumption(pid: String, source_id: String, amount: int):
    _record_cycle_entry(improvement_planned_consumption, pid, source_id, amount)

# The cache of the planned consumption of the improvements for the merge in the tab "Resources"
# (worker_manager.get_planned_consumption_map knows only about the professions,
# the city "all" and the demand of the buildings).
func get_improvement_planned_consumption() -> Dictionary:
    return improvement_planned_consumption

# The common helper of the recording of an improvement's record (the output or the consumption):
# amount is summed up, count is the number of the hexes-sources. The interval is always 0 —
# an improvement outputs/consumes a continuous per-second rate (0 means "per tick" for the UI).
func _record_cycle_entry(cache: Dictionary, pid: String, source_id: String, amount: int):
    if pid.is_empty() or amount <= 0:
        return
    if not cache.has(pid):
        cache[pid] = {}
    var by_source: Dictionary = cache[pid]
    if not by_source.has(source_id):
        by_source[source_id] = {"amount": 0, "count": 0, "interval": 0.0}
    var entry: Dictionary = by_source[source_id]
    entry["amount"] = int(entry.get("amount", 0)) + amount
    entry["count"] = int(entry.get("count", 0)) + 1

# Returns the human-readable name of the building by its id (or the id itself, if the building
# is not found in the registry). The single place of the knowledge about it is GameData.
func get_building_name(building_id: String) -> String:
    return GameData.get_building_display_name(building_id)

# The goods a building can make, with the recipes of a good with an additional ingredient reduced
# to the base good: the mastery of the city belongs to the good, not to the dye added to it.
func get_building_mastery_products(building_id: String) -> Array:
    var out: Array = []
    for craft in GameData.crafts:
        if not (craft is Dictionary):
            continue
        var produced_in = craft.get("produced_in", [])
        if not (produced_in is Array):
            continue
        if not (building_id in produced_in or "*" in produced_in):
            continue
        var result = craft.get("result", {})
        if not (result is Dictionary):
            continue
        for pid in result:
            var base := str(GameData.parse_generated_id(str(pid)).get("base", ""))
            var key := base if not base.is_empty() else str(pid)
            if key != "" and not out.has(key):
                out.append(key)
    return out

# The mark added to the name of a built building: one star when the building makes at least one
# good the city has mastered. A building may make several goods with different ranks (a dairy
# makes both cheese and tofu), so the rank belongs in the tooltip next to the good it belongs to;
# a row of stars after the name would read as the rank of every good of the building.
func get_building_mastery_stars(building_id: String) -> String:
    var manager := _mastery_manager()
    if manager == null:
        return ""
    for pid in get_building_mastery_products(building_id):
        if manager.rank_of(str(pid)) > 0:
            return manager.rank_stars(1)
    return ""

# One row per mastered good a building makes, for the tooltip of the built buildings.
func get_building_mastery_records(building_id: String) -> Array:
    var manager := _mastery_manager()
    if manager == null:
        return []
    var out: Array = []
    var seen := {}
    for pid in get_building_mastery_products(building_id):
        var key := str(pid)
        var rank: int = manager.rank_of(key)
        if rank <= 0 or seen.has(key):
            continue
        seen[key] = true
        out.append({
            "product_id": key,
            "product_name": GameData.get_product_name(key),
            "stars": manager.rank_stars(rank),
        })
    return out

# The quality a release of a recipe gets after the mastery of its good is folded in. The rank is
# a property of the city, so every building that makes the good gets the same addition.
func apply_mastery_to_quality(pid: String, quality: String) -> String:
    var manager := _mastery_manager()
    if manager == null:
        return quality
    return GameData.raise_quality_key(quality, manager.rank_of(pid))

# Books the units of a made good to the mastery of its base good. The production tick and the debug
# item "Craft a product" go through the same entry point, so a manual craft teaches the city in
# exactly the same way as a working building.
func record_mastery_production(pid: String, amount: int) -> void:
    var manager := _mastery_manager()
    if manager == null or amount <= 0:
        return
    manager.record_production(manager.mastery_product_id(pid), amount)

# --- THE HELPERS FOR WORKING WITH THE QUALITY OF THE RESOURCES ---
# city_storage stores the total amount, city_quality_detail is the breakdown by quality.
# All the operations of the addition/write-off must go through these helpers, so that
# the sum over the details always coincides with city_storage.

# Returns the breakdown by quality for the product (a dictionary {quality: count}).
# If there is no breakdown (an old save), it returns an empty dictionary.
func get_quality_breakdown(pid: String) -> Dictionary:
    return city_quality_detail.get(pid, {})

# Returns the total amount of the product in the storage.
func get_storage_amount(pid: String) -> int:
    return city_storage.get(pid, 0)

# A single unit is not a variety: there must be enough to feed one resident.
# The same bar is used for every good, including the ones the citizens do not
# eat — construction stone and fibres are bought and spent in comparable lots.
func _enough_for_variety(pid: String) -> bool:
    return int(city_storage.get(pid, 0)) >= food_per_citizen

# Adds amount units of the product pid of the specified quality.
# It synchronously updates city_storage and city_quality_detail.
func add_to_storage(pid: String, amount: int, quality: String = "common"):
    if amount <= 0:
        return
    # A good generated from a recipe with additional ingredients has no record in the data: it
    # is created on the first arrival, so that the storage rows, the market price and the goods
    # groups know it at once.
    if not GameData.products.has(pid) and pid.find(GameData.GENERATED_SEPARATOR) >= 0:
        GameData.materialise_generated(pid)
    city_storage[pid] = city_storage.get(pid, 0) + amount
    if _enough_for_variety(pid):
        present_this_tick[pid] = true
    diversity_flow_age[pid] = 0
    if not city_quality_detail.has(pid):
        city_quality_detail[pid] = {}
    var detail: Dictionary = city_quality_detail[pid]
    detail[quality] = detail.get(quality, 0) + amount
    # The fame of a good may be measured by what the city makes, not only by what it sells
    # (challenge_manager.gd). A good bought in a town arrives the same way, and the tier that
    # counts "produce" accepts it: the city owns the units from the moment they are on its shelves.
    var manager := _challenge_manager()
    if manager != null:
        manager.record_production(pid, amount, quality)
    # A herd that has reached the city IS the species: the arrival of a live animal product
    # registers the species as domesticated, so a herd bought in a town opens the breeding
    # of this species on empty hexes even if the player has never met it on the map.
    var raw_id := GameData.raw_of_live_product(pid)
    if raw_id != "":
        register_domesticated_resource(raw_id)

# Decreases the total amount of the product pid by amount units.
# It writes off by the priority of the quality (best/worst/random) and returns
# the breakdown of what has actually been written off: {quality: count}.
# If the priority is not specified, "best" is used.
func remove_from_storage(pid: String, amount: int, priority: String = "best") -> Dictionary:
    if amount <= 0:
        return {}
    var available = city_storage.get(pid, 0)
    var to_remove = min(amount, available)
    var consumed = _consume_quality_detail(pid, to_remove, priority)
    city_storage[pid] = available - to_remove
    if to_remove > 0:
        diversity_flow_age[pid] = 0
    return consumed

# Writes off amount units from the breakdown by quality according to the priority.
# It returns a dictionary {quality: count} of what has actually been written off.
func _consume_quality_detail(pid: String, amount: int, priority: String) -> Dictionary:
    var detail: Dictionary = city_quality_detail.get(pid, {})
    if detail.is_empty():
        # There is no breakdown (an old save) — we count everything as "common".
        return {"common": amount}

    var levels = GameData.get_quality_levels()
    if levels.is_empty():
        return {"common": amount}

    var consumed = {}
    var remaining = amount

    # The keys of the breakdown that hold units. The order of the write-off is set by the LEVEL
    # of the good, not by the key itself: a row with an additional ingredient carries two levels
    # (its base and its addition), and the player picks the quality of the good, not of its parts.
    var order: Array = []
    for key in detail:
        if int(detail[key]) <= 0:
            continue
        order.append(str(key))
    order.sort_custom(func(a, b):
        var a_level: int = maxi(0, levels.find(GameData.quality_key_level(a)))
        var b_level: int = maxi(0, levels.find(GameData.quality_key_level(b)))
        if a_level != b_level:
            return a_level < b_level
        return a < b)
    if priority == "random":
        order.shuffle()
    elif priority != "worst":
        # "best" and by default — from the best to the worst.
        order.reverse()

    for qid in order:
        if remaining <= 0:
            break
        var available = detail.get(qid, 0)
        if available <= 0:
            continue
        var take = min(available, remaining)
        detail[qid] = available - take
        consumed[qid] = consumed.get(qid, 0) + take
        remaining -= take

    # If something has remained (for example, the breakdown is incomplete) — we write it off as common.
    if remaining > 0:
        consumed["common"] = consumed.get("common", 0) + remaining

    return consumed

# Returns the level of the quality corresponding to the weighted average
# by the breakdown consumed (a dictionary {quality: count}).
# It is used on the production: the quality of the result = the weighted average,
# The time of one crafting of the recipe in seconds. The field time is absent, or <= 0 —
# the recipe behaves as before: the crafting on every tick of the simulation.
# of the crafting: for each slot of the ingredients it goes through the accumulated "inputs"
# (consumed) and sums them into a single dictionary {quality: count}.
# It is used on the completion of the crafting for the calculation of the quality of the result —
# a direct analogue of consumed_all in the old batch logic.
func _collect_container_quality(container: CraftContainer) -> Dictionary:
    var out := {}
    if container == null:
        return out
    for slot in container.ingredient_slots:
        for entry in slot.get("consumed", []):
            var qty = int(entry.get("qty", 0))
            var qid = str(entry.get("quality", "common"))
            if qty <= 0:
                continue
            out[qid] = int(out.get(qid, 0)) + qty
    return out

func quality_from_breakdown(consumed: Dictionary) -> String:
    var levels = GameData.get_quality_levels()
    if levels.is_empty():
        return "common"
    var total := 0
    var weighted := 0.0
    for qid in consumed:
        var count = int(consumed[qid])
        if count <= 0:
            continue
        total += count
        weighted += float(count) * float(GameData.get_quality_value(
                GameData.quality_key_level(str(qid))))
    if total <= 0:
        return "common"
    var avg = weighted / float(total)
    # We round to the nearest level of the quality.
    var best_qid = levels[0]
    var best_diff = 1e9
    for qid in levels:
        var diff = abs(float(GameData.get_quality_value(qid)) - avg)
        if diff < best_diff:
            best_diff = diff
            best_qid = qid
    return best_qid

func add_raw_production(raw_id: String, multiplier: float = 1.0, quality: String = "common", source_id: String = ""):
    if Engine.is_editor_hint():
        return
    var raw = GameData.raw_resources.get(raw_id, {})
    if raw.has("produces"):
        for pid in raw["produces"]:
            # produces can be a number or a range [min, max] — for
            # the deterministic continuous production we take the minimum
            # of the range (see RangeUtils).
            var amount = ceili(float(RangeUtils.get_min_value(raw["produces"][pid], 1)) * multiplier)
            # We check whether this product is available (by the technology)
            if not _is_product_available(pid):
                continue
            if amount <= 0:
                continue
            # We always add to the storage and record the source (previously on the first
            # tick, when the product was not yet in city_storage, the source
            # was not recorded at all — that was the bug of the "empty tooltip on a new
            # production").
            add_to_storage(pid, amount, quality)
            record_era_production(pid, amount)
            if source_id != "":
                record_production_source(pid, source_id, amount)
            else:
                production_rates[pid] += amount

# --- THE TIME OF THE RECIPE (time) ---
# The recipe of a slot of a building is executed continuously: the ingredients are taken
# from the storage one by one at the calculated rate (required / time units/sec).
# The crafting is counted as completed, when ALL the ingredients have been gathered and craft_time
# seconds have passed. If there is not enough raw material — the container "freezes"
# (the time does not accumulate, the ingredients are not taken), and the crafting automatically
# is extended until the raw material appears in the storage.
# A CraftContainer is created for each slot of a building (see scripts/craft_container.gd),
# which stores the state of the filling and the list of the "inputs" with the qualities for
# the calculation of the quality of the result. The containers are serialized together with
# city_built_buildings under the key "slot_containers".
#
# The step of the simulation is SIMULATION_TICK (1 sec). The fractional remainders per tick
# accumulate in the container (the sub-unit accumulator), therefore the average rate
# does not drift (21/5 = 4.2 → we alternate 4 and 5 units).
#
# The time of one crafting of the recipe in seconds. The field time is absent, or <= 0 —
# the recipe behaves as before: the crafting on every tick of the simulation.

    # we prepare the messages for the popup (analogously to _complete_research).
func get_craft_time(recipe: Dictionary) -> float:
    var t := float(recipe.get("time", 0.0))
    if t <= 0.0:
        return SIMULATION_TICK
    return t

# Returns the data of the recipe by id (or an empty dictionary, if the recipe is not found).
# An id with an additional ingredient ("gold_jewelry+lazurite_ore") is a recipe that exists
# only at runtime — see GameData, "Additional ingredients of a recipe".
func get_craft_by_id(recipe_id: String) -> Dictionary:
    return GameData.get_craft(recipe_id)

# Re-creates the records of the generated goods that the storage holds. The records live in
# GameData.products and are lost with every re-read of the data, while the ids stay in the save:
# without this the rows of the storage would show a raw id and the goods groups would not see
# the goods at all. It is called after a save is applied and after a language change.
func rebuild_generated_products() -> void:
    for pid in city_storage:
        var key := str(pid)
        if key.find(GameData.GENERATED_SEPARATOR) >= 0:
            GameData.materialise_generated(key)

# --- THE SLOT CONTAINERS (continuous crafting) ---
# One CraftContainer per slot of a building. The array is created lazily and
# is fitted to the current number of the slots.
func get_slot_containers(b_index: int) -> Array:
    if b_index < 0 or b_index >= city_built_buildings.size():
        return []
    var bld: Dictionary = city_built_buildings[b_index]
    var slots: Array = bld.get("slots", [])
    var containers = bld.get("slot_containers", null)
    if not (containers is Array):
        containers = []
        bld["slot_containers"] = containers
    # We fit the array to the current number of the slots.
    while containers.size() < slots.size():
        containers.append(null)
    if containers.size() > slots.size():
        containers.resize(slots.size())
    # The lazy restoration of the serialized containers from the save:
    # SaveManager._serialize_buildings writes the flat dicts (JSON-compatible),
    # therefore after the loading here there are dicts, and not objects. On the first
    # access we rebuild the CraftContainer by the CURRENT recipe of the slot;
    # the incompatibility of the recipe is handled by the container itself
    # (_restore_from_slot_data merges the state by the matching ingredients).
    # Without this the typed assignment in _ensure_slot_container would fall
    # on a dict after the loading of the save.
    for i in range(mini(containers.size(), slots.size())):
        var c = containers[i]
        if c is CraftContainer:
            continue
        var recipe = get_craft_by_id(str(slots[i]))
        if recipe.is_empty():
            # The recipe of the slot is not resolved — the slot is counted as empty
            # (the same semantics as in _ensure_slot_container).
            containers[i] = null
            continue
        # A null entry for a slot with a recipe becomes a fresh container: the
        # slot-containers array is sized lazily, so a missing entry means the
        # container has never existed yet.
        var saved: Dictionary = c if c is Dictionary else {}
        containers[i] = CraftContainer.new(recipe, saved)
    return containers

# The container of a particular slot or null, if the slot is empty / the recipe is not found.
func get_slot_container(b_index: int, slot_idx: int) -> CraftContainer:
    var containers := get_slot_containers(b_index)
    if slot_idx < 0 or slot_idx >= containers.size():
        return null
    var c = containers[slot_idx]
    if c is CraftContainer:
        return c
    return null

# Returns or creates the container of the slot, synchronising it with the current recipe.
# If the recipe in the slot has changed — it recreates the container (resetting the progress).
func _ensure_slot_container(b_index: int, slot_idx: int) -> CraftContainer:
    var containers := get_slot_containers(b_index)
    if slot_idx < 0 or slot_idx >= containers.size():
        return null
    var slots: Array = city_built_buildings[b_index].get("slots", [])
    var recipe_id = str(slots[slot_idx])
    if recipe_id == "" or recipe_id == "empty":
        containers[slot_idx] = null
        return null
    var recipe = get_craft_by_id(recipe_id)
    if recipe.is_empty():
        containers[slot_idx] = null
        return null
    var existing: CraftContainer = containers[slot_idx]
    if existing != null and existing.recipe_id == recipe_id:
        return existing
    # The recipe has changed — we recreate it.
    var fresh = CraftContainer.new(recipe)
    containers[slot_idx] = fresh
    return fresh

# The time of the crafting of the recipe in the slot of the building (0, if the slot is empty or the recipe is not found).
func get_slot_craft_time(b_index: int, slot_idx: int) -> float:
    if b_index < 0 or b_index >= city_built_buildings.size():
        return 0.0
    var slots: Array = city_built_buildings[b_index].get("slots", [])
    if slot_idx < 0 or slot_idx >= slots.size():
        return 0.0
    var recipe_id := str(slots[slot_idx])
    if recipe_id == "" or recipe_id == "empty":
        return 0.0
    var recipe = get_craft_by_id(recipe_id)
    if not (recipe is Dictionary) or recipe.is_empty():
        return 0.0
    return get_craft_time(recipe)

# --- THE OLD UI API: get_slot_progress/get_slot_progress_value ---
# These functions return the accumulated time of the slot as craft_time * completion_ratio.
# The new model has no analogue (the container fills up, and does not "accumulate the time"),
# but the callers that still show a progress bar need exactly these values.
func get_slot_progress(b_index: int) -> Array:
    if b_index < 0 or b_index >= city_built_buildings.size():
        return []
    var slots: Array = city_built_buildings[b_index].get("slots", [])
    var out: Array = []
    for slot_idx in range(slots.size()):
        out.append(get_slot_progress_value(b_index, slot_idx))
    return out

func get_slot_progress_value(b_index: int, slot_idx: int) -> float:
    var c := get_slot_container(b_index, slot_idx)
    if c == null:
        return 0.0
    return c.completion_ratio() * get_slot_craft_time(b_index, slot_idx)

# The share of the readiness of the current crafting of the slot (0..1) — for the UI of the panel of the building.
func get_slot_progress_ratio(b_index: int, slot_idx: int) -> float:
    var c := get_slot_container(b_index, slot_idx)
    if c == null:
        return 0.0
    return c.completion_ratio()

# The text state of the container of the slot for the UI of the panel of the building.
# An example: "8/20 (3.4 sec)" — the filling of the first ingredient + the time.
func get_slot_status_text(b_index: int, slot_idx: int) -> String:
    var c := get_slot_container(b_index, slot_idx)
    if c == null:
        return ""
    return c.status_text()

# Resets the container of the slot: after a change of the recipe the slot starts
# the counting of the crafting from scratch.
func reset_slot_progress(b_index: int, slot_idx: int) -> void:
    var c := get_slot_container(b_index, slot_idx)
    if c != null:
        c.reset()

# One snapshot per simulation step, shared by map and city producers. Never stockpiled.
var education: Dictionary = {}
var education_workers: Dictionary = {}

func count_education_worker(counts: Dictionary, profession: String) -> void:
    if not profession.is_empty():
        counts[profession] = int(counts.get(profession, 0)) + 1

func _refresh_education_bonuses() -> void:
    for pid in education:
        education[pid].bonus = education_effect(pid).bonus

# A draft changes just one law. The other always uses its enacted value.
func education_policy(id := "", option := "") -> Dictionary:
    var access := option if id == "education_access" else str(law_value("education_access"))
    var tuition := option if id == "tuition" else str(law_value("tuition"))
    var balance := GameData.game_balance
    var reach := float(balance.get("education_access_" + access, 0.25))
    if tuition == "paid":
        reach *= float(balance.get("education_paid_reach", 0.75))
    return {"reach": clampf(reach, 0.0, 1.0),
            "upkeep": float(balance.get("education_" + tuition + "_upkeep", 1.0)),
            "cost": float(balance.get("education_" + tuition + "_cost", 0.0)),
            "happiness": float(balance.get("scholarship_happiness_per_student", 0.1)) if tuition == "scholarships" else 0.0}

func building_upkeep(building_id: String) -> float:
    var base := GameData.get_building_maintenance_cost(building_id)
    if building_id == "school":
        base *= float(education_policy().upkeep)
    # The staffed Builders' Yards keep the city's buildings in repair and
    # reduce what every one of them costs to maintain.
    return base * currency_upkeep_multiplier(building_id) \
            * (1.0 - get_builder_maintenance_discount())

# Each curriculum funds its own enrolments. Passive capacity never draws tuition or stipends.
func education_budget(id := "", option := "") -> Dictionary:
    var policy := education_policy(id, option)
    var students := 0.0
    var bonuses := {}
    for pid in education:
        var effect := education_effect(pid, 0.0, policy.reach)
        students += float(effect.students)
        bonuses[pid] = effect.bonus
    var schools := 0
    for building in city_built_buildings:
        if building.get("id") == "school":
            schools += 1
    # A school is a built building, so the active currency mode and the builders'
    # upkeep discount apply here too. Keep the supplied policy for draft forecasts,
    # just as the original calculation did.
    var upkeep := schools * GameData.get_building_maintenance_cost("school") \
            * float(policy.upkeep) * currency_upkeep_multiplier("school") \
            * (1.0 - get_builder_maintenance_discount())
    var teaching := students * float(policy.cost)
    return {"reach": policy.reach, "unit_cost": policy.cost, "upkeep_factor": policy.upkeep, "students": students, "upkeep": upkeep, "teaching": teaching,
            "total": upkeep + teaching, "happiness": students * float(policy.happiness), "bonuses": bonuses}

# Marginal forecast and production use the same curve. Extra points describe a
# new teacher before the diversity multiplier, not a change to the workforce.
func education_effect(pid: String, extra_points := 0.0, reach := -1.0) -> Dictionary:
    if reach < 0.0:
        reach = education_policy().reach
    var targets: Array = GameData.education_types.get(pid, [])
    var points := education_points(pid) + extra_points
    if "all" in targets:
        # One point covers one resident, including residents without a job.
        var covered := minf(points, total_population * reach)
        var passive := float(education.get(pid, {}).get("passive", 0.0))
        var coverage := covered / total_population if total_population > 0 else 0.0
        var maximum := float(GameData.game_balance.get("general_education_max_bonus", 0.1))
        return {"bonus": maximum * coverage, "capacity": points, "coverage": coverage, "ceiling": maximum,
                "students": maxf(0.0, covered - passive)}
    var professions := 0
    var workers := 0
    for prof in targets:
        var count := int(education_workers.get(prof, 0))
        if count > 0:
            professions += 1
            workers += count
    var diversity := maxi(0, professions - 1)
    var balance: Dictionary = GameData.game_balance
    var ceiling := float(balance.get("education_base_ceiling", 0.3)) + diversity * float(balance.get("education_ceiling_per_profession", 0.1))
    var efficiency := 1.0 + diversity * float(balance.get("education_teacher_per_profession", 0.2))
    var capacity := points * efficiency
    var load_points := workers * float(balance.get("education_load_per_worker", 5.0))
    var fraction := 0.0
    if workers > 0 and capacity > 0:
        fraction = minf(reach, capacity / (capacity + load_points))
    var bonus := ceiling * fraction
    return {"professions": professions, "workers": workers, "ceiling": ceiling if workers > 0 else 0.0,
            "students": workers * fraction, "capacity": capacity, "load": load_points, "efficiency": efficiency, "bonus": bonus}


func _record_education(snapshot: Dictionary, yields: Dictionary, taught: bool, multiplier := 1.0) -> void:
    for pid in yields:
        if not GameData.education_types.has(pid):
            continue
        if not snapshot.has(pid):
            snapshot[pid] = {"schools": 0, "teachers": 0, "passive": 0.0, "taught": 0.0}
        var row: Dictionary = snapshot[pid]
        row["teachers" if taught else "schools"] += 1
        row["taught" if taught else "passive"] += float(yields[pid]) * multiplier

func education_points(pid: String) -> float:
    var row: Dictionary = education.get(pid, {})
    return float(row.get("passive", 0)) + float(row.get("taught", 0))

func school_yield(pid: String) -> float:
    for craft in GameData.crafts:
        if "school" in craft.get("produced_in", []) and craft.get("display_result", {}).has(pid):
            return float(craft.display_result[pid])
    return 0.0

func education_bonus(profession: String, only_type := "") -> float:
    # Teaching must never amplify its own output, even through another curriculum.
    if profession in ["", "all", "teacher"]:
        return 0.0
    if int(education_workers.get(profession, 0)) == 0:
        return 0.0
    var total := 0.0
    for pid in education:
        if not only_type.is_empty() and pid != only_type:
            continue
        var targets: Array = GameData.education_types.get(pid, [])
        if "all" in targets or profession in targets:
            total += float(education[pid].get("bonus", 0.0))
    return total

func _append_education_modifier(rows: Array, profession: String) -> void:
    var bonus := education_bonus(profession)
    if bonus > 0:
        rows.append({"label": tr("Education") + ": " + format_signed_percent(bonus), "multiplier": 1.0 + bonus})

func do_tick(outdoor_workers: Dictionary = {}):
    var active_workers := outdoor_workers.duplicate()
    if Engine.is_editor_hint():
        return

    _tick_laws()
    _tick_decrees()
    # The contribution of the science buildings to the rate is recalculated from scratch on every tick
    # (see the block "THE RECIPE "SCIENCE"" in the loop of the buildings below). The records by the buildings
    # are collected into an intermediate list, after the loop the rate is assembled from it
    # science_breakdown.
    science_buildings_rate_per_sec = 0.0
    var science_breakdown_buildings: Array = []
    entertainment_buildings_income.clear()
    var building_order := 0.0
    var lawkeeper_count := 0
    var next_education := {}
    var worker_order := 0.0
    var building_health := 0.0
    var worker_health := 0.0
    tax_collector_share = 0.0
    builder_construction_share = 0.0
    builder_labor = 0.0
    builder_worker_count = 0
    internal_market_trade_share = 0.0
    foreign_trade_slots = 0

    # The goods a taken branch speeds the making of, and by how much. The map is built once per tick
    # because the loop of the buildings reads it for every slot; it is empty for a city whose branches
    # name no good, which is the common case.
    var production_multipliers := get_production_product_multipliers()
    # The fresh water of the city hex: the water bonuses of the buildings are
    # derived from the map, so the access is read once per tick for all of them.
    var city_water := has_city_fresh_water()

    # --- The work of the buildings (only if there is a citizen) ---
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null
    # WorkerManager — the consumption of the supplies by the profession of the citizen
    # (tick_building_consumption) and the multiplier of the production from it.
    var wm = main_map.get_node("WorkerManager") if main_map and main_map.has_node("WorkerManager") else null

    for i in range(city_built_buildings.size()):
        var bld = city_built_buildings[i]
        # The identifier of the building is the common source for the income and the expense of its
        # recipes (it shows "Hand mill", "Brewer's house" in the tooltip of the
        # resources; the label is resolved by ui_helpers by the id).
        var building_source = GameData.building_source_id(str(bld.get("id", "")))

        # The fixed output of a building (additional_yield) is credited BEFORE the check of the
        # slots: a plain infrastructure building (a well, the sewers, the baths) has no
        # production slots at all, and its fixed yield must still reach the city.
        var fixed_yields := GameData.get_building_additional_yield(str(bld.get("id", "")))
        _record_education(next_education, fixed_yields, false)
        building_order += float(fixed_yields.get("public_order", 0))
        building_health += float(fixed_yields.get("health", 0))
        var fixed_entertainment := float(fixed_yields.get("entertainment", 0))
        if fixed_entertainment > 0.0:
            entertainment_buildings_income[building_source] = \
                    entertainment_buildings_income.get(building_source, 0.0) \
                    + fixed_entertainment

        var slots = bld.get("slots", [])
        if slots.is_empty():
            continue

        # We check whether there is a citizen on this building
        var has_worker = false
        if tm:
            has_worker = tm.has_townsfolk(i)

        if not has_worker:
            continue # the building does not work

        # --- THE PROFESSION OF THE CITIZEN (the field "profession" in data/buildings.json) ---
        # The consumption of the supplies by the profession and the multiplier of its production.
        # It ticks once per building per tick (and not per slot!) and only for a WORKING
        # building: at an idle one (all the slots are empty) the supplies are spent in vain.
        # The multiplier is passed into the CraftContainer below and is applied to
        # the crediting of the science for a completed cycle. Every single record and the
        # best member of every group contribute their bonus (see
        # worker_manager._aggregate_production_bonus).
        var prof_multiplier := 1.0
        var efficiency_multiplier := 1.0
        var resident_profession: String = ""
        if tm:
            efficiency_multiplier = tm.get_efficiency_multiplier(i)
            resident_profession = tm.get_profession(i)
        if not are_all_slots_empty(i) and resident_profession == "lawkeeper":
            lawkeeper_count += 1
        if wm != null and not are_all_slots_empty(i):
            prof_multiplier = wm.tick_building_consumption(i, SIMULATION_TICK)

        # A legendary resident has their own efficiency, independently of the
        # ordinary supplies bonus. It is not folded into prof_multiplier so the
        # tooltip can show the two sources honestly.
        var output_multiplier := prof_multiplier * efficiency_multiplier \
                * get_specialization_multiplier(SPEC_BUILDING_PRODUCTION) \
                * get_building_production_multiplier(str(bld.get("id", "")), city_water, resident_profession)
        # Virtual yields that predate the full building multiplier still use the
        # resident and supply factors. Include legendary efficiency here too.
        var resident_multiplier := prof_multiplier * efficiency_multiplier

        # --- THE CONTINUOUS CRAFTING (CraftContainer) ---
        # The priority of the quality of the raw material: from the building or the default. It is passed into the container
        # for the write-off and affects the choice of the quality inside the "@"-group.
        var priority = bld.get("quality_priority", GameData.get_quality_priority_default())

        var worker_counted := false
        for slot_idx in range(slots.size()):
            var recipe_id = slots[slot_idx]
            if recipe_id == "" or recipe_id == "empty":
                continue
            var recipe_for_slot := get_craft_by_id(str(recipe_id))
            if not recipe_for_slot.is_empty() and not currency_recipe_allowed(
                    str(recipe_for_slot.get("id", recipe_id)), str(bld.get("id", ""))):
                # A saved slot can outlive a mode change. It must not consume
                # ingredients or pay virtual income while it is inactive.
                continue
            var slot_output_multiplier := output_multiplier
            if str(bld.get("id", "")) == "mint":
                slot_output_multiplier = get_building_production_multiplier_for_recipe(
                        "mint", str(recipe_id), city_water, resident_profession, output_multiplier)

            var container: CraftContainer = _ensure_slot_container(i, slot_idx)
            if container == null:
                continue

            # We advance the container by one tick. tick() itself writes off the ingredients
            # from the storage (through CityData.remove_from_storage) and returns:
            #   consumed_breakdown — the breakdown by the qualities for the tooltip of the resources
            #                          and the calculation of the quality of the science;
            #   releases — what to release into the storage on this tick (the gradual release
            #              of the result in proportion to the progress: full_amount /
            #              craft_time units/sec, with a sub-unit accumulator for
            #              the integer accuracy). On completed the fractional
            #              remainder is caught up — exactly full_amount is released
            #              over the whole cycle.
            #   completed — true if the container is full AND craft_time has passed.
            var tick_res: Dictionary = container.tick(SIMULATION_TICK, has_worker, priority,
                    slot_output_multiplier, production_multipliers)

            # --- THE RECORDING OF THE EXPENSE FOR THE TICK ---
            # We record the consumption source for the tooltip of the resources and the UI label
            # of the dynamics. In the continuous model the consumption goes on every tick, and this
            # record is the main source of the data for the red label [-N≈].
            var consumed_breakdown: Dictionary = tick_res.get("consumed_breakdown", {})
            for consumed_pid in consumed_breakdown:
                var total_consumed := 0
                for qid in consumed_breakdown[consumed_pid]:
                    total_consumed += int(consumed_breakdown[consumed_pid][qid])
                if total_consumed > 0:
                    record_consumption_source(consumed_pid, building_source, total_consumed)

            # --- THE RECIPE "SCIENCE": the direct contribution to the rate of the research ---
            # There is no pool of the science any more: the science of the buildings is not accumulated in the storage, but
            # is directly added to the rate of the learning of the technologies (see
            # docs.md, "Science: production and research"). The formula
            # per building:
            #   * the fixed output of the building (additional_yield.science —
            #     points/sec of the Library and the Scriptorium) — it flows while the building
            #     works (there is a citizen and a non-empty slot), even without the bases;
            #   * the science from the bases for the writing — the weighted average of the special_yield
            #     of the mixture which the building actually consumes (consumed_pids).
            #     Neither required nor craft_time of the recipe enters the rate:
            #     the recipe is only a "pass" (while the raw material is available — the missing
            #     is empty — the scholars work), its input only sets the expense
            #     of the fuel from the storage. The rate of the work of the scholars is determined by
            #     the special_yield of the bases themselves (clay tablets +1, papyrus +2,
            #     parchment +3, silk +3, paper +5). While there is no composition —
            #     the contribution of the bases is 0.
            #   * the academy adds its bonus to the fixed part only, never to the academy itself;
            #   * all of this is multiplied by the bonus of the profession of the scholar
            #     (the writing set): (fixed + academy_bonus + mediums) × prof_multiplier.
            if recipe_id == "science":
                var missing: Array = tick_res.get("missing", [])
                var building_fixed := float(GameData.get_building_additional_yield(bld.get("id", "")).get("science", 0))
                var academy_bonus := get_academy_science_bonus(str(bld.get("id", "")), building_fixed)
                var building_mediums := 0.0
                var mediums_names: Array = []
                if missing.is_empty():
                    for slot in container.ingredient_slots:
                        var required_total := int(slot.get("required", 0))
                        if required_total <= 0:
                            continue
                        # The weighted average of the special_yield of the mixture of the bases which
                        # the slot actually consumes (consumed_pids accumulates by
                        # pid and survives the reset of the cycle). This is the contribution
                        # of the bases to the rate of the science — without the multipliers.
                        var consumed_pids: Dictionary = slot.get("consumed_pids", {})
                        var yield_sum := 0.0
                        var qty_sum := 0
                        for consumed_pid in consumed_pids:
                            var consumed_qty := int(consumed_pids[consumed_pid])
                            if consumed_qty <= 0:
                                continue
                            var medium_science := float(GameData.get_special_yield(str(consumed_pid)).get("science", 0))
                            yield_sum += medium_science * float(consumed_qty)
                            qty_sum += consumed_qty
                            mediums_names.append(GameData.format_resource_name(str(consumed_pid)))
                        if qty_sum > 0:
                            building_mediums += yield_sum / float(qty_sum)
                var scholar_mult := get_scholar_production_mult()
                # Scholars and lawkeepers bypass the ordinary workshop output multiplier.
                var training := education_bonus(resident_profession)
                var science_instant := (building_fixed + academy_bonus + building_mediums) * prof_multiplier * efficiency_multiplier * scholar_mult * (1.0 + training)
                science_buildings_rate_per_sec += science_instant
                # The breakdown for the tooltip: fixed/mediums are written WITHOUT the profession,
                # technology and education bonuses; academy_bonus is kept as its own source. The
                # multipliers are applied to the sum at the output. bonus_names are the
                # products whose consumption gives the bonus of the profession of the building.
                var bonus_names: Array = []
                var sci_bld_id: String = str(bld.get("id", ""))
                var bld_prof: String = resident_profession
                if bld_prof != "" and prof_multiplier > 1.001:
                    for cons_entry in GameData.get_profession_consumption(bld_prof, sci_bld_id):
                        if float(cons_entry.get("production_bonus", 0.0)) <= 0.0:
                            continue
                        bonus_names.append(str(cons_entry.get("product_name", "")))
                var science_bld_entry := {
                    "name": building_source,
                    "fixed": building_fixed,
                    "academy_bonus": academy_bonus,
                    "mediums": building_mediums,
                    "bonus": prof_multiplier,
                    "efficiency_bonus": efficiency_multiplier,
                    "legendary_person": tm.get_legendary_person_id(i) if tm and tm.is_legendary(i) else "",
                    "legendary_name": tm.get_legendary_person(i).get("name", "") if tm and tm.is_legendary(i) else "",
                    "tech_bonus": scholar_mult,
                    "education_bonus": training,
                    "mediums_names": mediums_names,
                    "bonus_names": bonus_names
                }
                science_breakdown_buildings.append(science_bld_entry)

            # --- THE RECIPE "ENTERTAINMENT": the culture of the city ---
            # The base entertainment of the building is already credited above; a working recipe
            # adds its own yield on top — two for the material crafts of the art workshop, one
            # for the costless performances of the theater and odeon.
            if _is_entertainment_recipe(recipe_id) and tick_res.get("missing", []).is_empty():
                var recipe_yield := _entertainment_recipe_yield(recipe_id)
                entertainment_buildings_income[building_source] = \
                        entertainment_buildings_income.get(building_source, 0.0) \
                        + recipe_yield * output_multiplier

            # --- THE VIRTUAL YIELDS OF THE RECIPE (data/crafts/pseudo.json) ---
            # Some recipes produce no good at all: their display_result holds a virtual product
            # instead (data/products/pseudo.json, "virtual"). The container never puts such a
            # product into the storage, so its yield is credited here, from the recipe and the
            # building's whole output multiplier — the same factors that act on the goods of
            # every other building.
            var recipe_data := GameData.get_craft(recipe_id)
            var recipe_yield: Dictionary = recipe_data.get("display_result", {})

            # A staffed science slot still produces its fixed yield without writing media.
            if (recipe_id == "science" or tick_res.get("missing", []).is_empty()) and is_craft_available(recipe_data):
                if not worker_counted:
                    count_education_worker(active_workers, resident_profession)
                    worker_counted = true
                _record_education(next_education, recipe_yield, true, resident_multiplier)
            if recipe_yield.has("public_order") and tick_res.get("missing", []).is_empty():
                worker_order += float(recipe_yield["public_order"]) * resident_multiplier \
                        * (1.0 + education_bonus(resident_profession))

            # The service of the baths declares its entertainment here and not through the
            # cultural flag of the theater: a cultural building has its amateur base even without
            # a professional, while the service exists only while the attendant works.
            if not _is_entertainment_recipe(recipe_id) and recipe_yield.has("entertainment") \
                    and tick_res.get("missing", []).is_empty():
                entertainment_buildings_income[building_source] = \
                        entertainment_buildings_income.get(building_source, 0.0) \
                        + float(recipe_yield["entertainment"]) * output_multiplier

            if recipe_yield.has("health") and tick_res.get("missing", []).is_empty():
                # The training of the healer raises the cure of the herbalist's house and the
                # training of the attendant the service of the baths: the bonus of the education
                # follows the profession that works the building.
                worker_health += float(recipe_yield["health"]) * resident_multiplier \
                        * (1.0 + education_bonus(resident_profession))

            # THE RECIPE "TAX COLLECTION": a staffed Tax Yard raises the poll tax.
            # One unit of "coinage" is +1% of the tax, not a good in storage. The share is
            # counted per slot: a second yard adds its own.
            if recipe_yield.has(CITY_COINAGE_YIELD_KEY):
                var coinage_units := float(recipe_yield[CITY_COINAGE_YIELD_KEY])
                tax_collector_share += coinage_units * 0.01 * output_multiplier

            # THE WORK OF THE BUILDERS: a staffed yard raises the city's buildings, while an idle
            # one adds nothing. The supplies of the profession (binders, tools) are already folded
            # into output_multiplier, so a well-supplied yard contributes more than an empty one.
            # The labour and the share are counted per slot: a second yard adds its own. The share
            # still speeds the builds the citizens raise themselves and discounts the upkeep.
            if recipe_yield.has(CITY_CONSTRUCTION_WORK_YIELD_KEY):
                var work_units := float(recipe_yield[CITY_CONSTRUCTION_WORK_YIELD_KEY])
                builder_construction_share += work_units * CONSTRUCTION_WORK_SPEED_PER_UNIT * output_multiplier
                builder_labor += work_units * BUILDER_LABOR_PER_UNIT * output_multiplier
                builder_worker_count += 1

            # THE TRADE OF THE MARKET: a staffed market raises the price the internal
            # market pays. One unit of "internal_market_trade" is +1% of the price,
            # not a good in storage. The share is counted per slot: a second market
            # adds its own. The population cap is applied when the price is read
            # (get_internal_market_trade_share), so a city that lost residents
            # cannot keep a bonus its population no longer supports.
            if recipe_yield.has(CITY_INTERNAL_MARKET_TRADE_YIELD_KEY):
                var trade_units := float(recipe_yield[CITY_INTERNAL_MARKET_TRADE_YIELD_KEY])
                internal_market_trade_share += trade_units * INTERNAL_MARKET_TRADE_PER_UNIT * output_multiplier

            # THE FOREIGN TRADE: a staffed market slot runs one route to a foreign partner.
            # The trader is the slot: when the recipe is left, the route is removed.
            if recipe_yield.has(CITY_FOREIGN_TRADE_YIELD_KEY):
                foreign_trade_slots += 1

            # THE STRIKE OF THE MINT: the seigniorage of the struck coins.
            # The Mint spends metal on coins and pays the difference between the face value of
            # the coin and the metal into the treasury (data/products/pseudo.json,
            # "seigniorage"). The container has no result of its own for such a recipe, so the
            # seigniorage is paid by CityData.tick_mint_seigniorage on the progress of the
            # charge: no metal charged — no coin paid.
            if recipe_yield.has(SEIGNIORAGE_YIELD_KEY):
                tick_mint_seigniorage(container,
                        get_seigniorage_per_cycle(recipe_data, slot_output_multiplier),
                        bool(tick_res.get("completed", false)))

            # --- THE GRADUAL RELEASE OF THE RESULT (every tick) ---
            # The quality of a portion comes from the ingredients taken so far (see
            # CraftContainer._compute_quality_from_consumed) and is raised by the rank the city has
            # earned in making that good. This agrees with the UI semantically: the label [≈] shows
            # the planned per_sec, and the storage actually receives +N per tick (on average).
            var mastery := _mastery_manager()
            var releases: Array = tick_res.get("releases", [])
            for rel in releases:
                var rel_pid: String = str(rel.get("pid", ""))
                var rel_amount: int = int(rel.get("amount", 0))
                var rel_quality: String = str(rel.get("quality", "common"))
                if rel_amount <= 0 or rel_pid.is_empty():
                    continue
                # The entertainment penalty cuts the output of everything but food.
                # The health penalty is the same kind of cut and follows the same exemptions.
                if not is_food_product(rel_pid):
                    var penalty := get_entertainment_production_multiplier()
                    if penalty != 1.0:
                        rel_amount = maxi(1, int(round(float(rel_amount) * penalty)))
                    var health_penalty := get_health_production_multiplier()
                    if health_penalty != 1.0:
                        rel_amount = maxi(1, int(round(float(rel_amount) * health_penalty)))
                rel_amount = goods_after_crime(rel_pid, rel_amount)
                if rel_amount <= 0:
                    continue
                var mastery_pid: String = mastery.mastery_product_id(rel_pid) \
                        if mastery != null else rel_pid
                rel_quality = apply_mastery_to_quality(mastery_pid, rel_quality)
                add_to_storage(rel_pid, rel_amount, rel_quality)
                record_production_source(rel_pid, building_source, rel_amount)
                record_era_production(rel_pid, rel_amount)
                record_mastery_production(mastery_pid, rel_amount)

            if not bool(tick_res.get("completed", false)):
                continue

            # --- THE CRAFTING IS COMPLETED ---
            # At this stage the releases per tick already include the "catching up" of the fractional
            # remainder — over the whole cycle exactly full_amount is released for
            # each pid of the result. Nothing extra has to be added.
            # The special case of the recipe "science" is not needed: its contribution to the rate of the
            # research is credited on every tick above (the block "THE RECIPE
            # "SCIENCE""), the science does not arrive into the storage.

            # --- THE RESET OF THE CONTAINER FOR THE NEXT CRAFTING ---
            container.reset()

    # --- THE BREAKDOWN OF THE RATE OF THE SCIENCE BY THE SOURCES (for the tooltip) ---
    science_breakdown = {
        "base": BASE_SCIENCE_PER_SEC,
        "buildings": science_breakdown_buildings,
        "specialization": get_specialization_multiplier(SPEC_RESEARCH_SPEED),
        "total": get_science_rate_per_sec()
    }

    # The science of the era is what the city PRODUCES, not what it spends on technologies. The
    # rate above is the production of the city (the base plus the working scholars and their
    # bonuses), so it is counted once per simulation tick even when no research is selected. The
    # points of an unfinished research are only one of the ways the produced science is used.
    record_era_production_rate("science", get_science_rate_per_sec() * SIMULATION_TICK)

    # --- The consumption of the food by the population ---
    # The food is consumed without taking the quality into account (the quality is a visual mechanics),
    # therefore we write off by the default "best" through the helper, so that the breakdown
    # of the quality always remains consistent.
    # The debug toggle: while food_consumption_enabled == false the citizens
    # do NOT eat the food (the toggle in the debug menu). _check_population_change() mirrors this
    # by dropping the ration to zero, so an empty storage cannot starve anybody either.
    if food_consumption_enabled:
        var food_needed = max(0, total_population - 1) * food_per_citizen
        # The ration is taken as a basket: an equal share from every kind of
        # food in stock, with the remainder passed on to the following kinds.
        # Otherwise the first kind in the pool would be the only one ever eaten,
        # and a bonus for the variety of the diet could never fire.
        var available_food: Array = []
        for pid in city_food_pool:
            if city_food_pool[pid] and int(city_storage.get(pid, 0)) > 0:
                available_food.append(pid)
        var remaining: int = int(food_needed)
        for i in range(available_food.size()):
            if remaining <= 0:
                break
            var pid := str(available_food[i])
            var active := available_food.size() - i
            var share := int(ceil(float(remaining) / float(active)))
            var to_take := mini(int(city_storage[pid]), share)
            if to_take <= 0:
                continue
            remove_from_storage(pid, to_take, "best")
            record_consumption_source(pid, GameData.SRC_POP_FOOD, to_take)
            remaining -= to_take

    # --- THE ENTERTAINMENT: the city's culture and what the citizens consume ---
    # The pool and the flows are updated here, after the food and before the taxes, so the
    # citizen count is the one of this tick (the growth/decline shows up from the next tick).
    _tick_entertainment()
    # Publish the complete flow together; workshop order must not affect the penalty.
    public_order_building_income = building_order
    education = next_education
    education_workers = active_workers
    working_lawkeepers = lawkeeper_count
    public_order_worker_income = worker_order
    # The health of the city: the buildings and their healers are published the same way,
    # and the income of the map improvements (the resort) is merged here before the
    # happiness reads the dynamics of this tick.
    health_building_income = building_health
    health_worker_income = worker_health
    _tick_health()
    # The happiness of the city, converted from its sources (entertainment today). It runs
    # after the entertainment flows, so the balance of this tick feeds the pool.
    _tick_happiness()

    # --- THE TAXES: every citizen pays the base tax into the treasury on every tick ---
    # The order matters: the collection goes AFTER the consumption of the food and BEFORE
    # _check_population_change() — the tax for the tick is paid by those who lived in this tick
    # (the growth/decline of the population will be taken into account from the next tick). The amount and the record into
    # the breakdown of the treasury are inside collect_taxes() (see "The treasury of the city and the internal
    # market" in docs.md, the section "Taxes").
    collect_taxes()
    tick_maintenance()
    _check_population_change()
    _refresh_education_bonuses()
    _cancel_celebration_if_lawless()
    emit_signal("city_updated")

# The planned food output per second, summed over the food pool: the same reduction the top bar
# applies to the planned maps (city_ui._planned_food_per_sec). The records of the improvements
# carry an interval of 0 ("per tick", the tick being SIMULATION_TICK = 1 sec), while the recipes
# of the buildings carry their own craft time.
func _planned_food_production_per_sec() -> int:
    var planned := get_planned_production_map()
    var total := 0.0
    for pid in city_food_pool:
        if not city_food_pool[pid]:
            continue
        for source_id in planned.get(pid, {}):
            var entry: Dictionary = planned[pid][source_id]
            var amount = float(entry.get("amount", 0))
            var interval = float(entry.get("interval", 0))
            if interval > 0.0:
                total += amount * SIMULATION_TICK / interval
            else:
                total += amount
    return int(round(total))

# Seeds the display flow of the entertainment with the constant sources (the city and the
# citizens) and derives the balance from it. It is used before the first tick — right after a
# new game or a load, while the simulation is paused — so the section "Happiness and
# entertainment" and the flow readouts of the status bar are never empty. The tick overwrites
# it with the full breakdown (buildings, improvements) as soon as it runs.
func seed_entertainment_display_sources() -> void:
    var income := float(GameData.game_balance.get("entertainment_base_growth", 10))
    var expense := float(total_population) * float(GameData.game_balance.get("entertainment_per_citizen", 1.0))
    entertainment_income_sources = {
        ENTERTAINMENT_SOURCE_CITY: income
    }
    entertainment_expense_sources = {
        ENTERTAINMENT_SOURCE_CITIZENS: expense
    }
    entertainment_balance = income - expense

# The culture of the city: the base growth of the city itself + the entertainment the citizens
# consume. The amount is a stored pool; the flows are rebuilt per tick so the breakdown on the
# tab "Resources" (section "Culture and entertainment") always shows the current sources.
func _tick_entertainment() -> void:
    var income_sources: Dictionary = {
        ENTERTAINMENT_SOURCE_CITY: float(GameData.game_balance.get("entertainment_base_growth", 10))
    }
    for source in entertainment_buildings_income:
        income_sources[source] = income_sources.get(source, 0.0) + entertainment_buildings_income[source]
    for source in entertainment_improvements_income:
        income_sources[source] = income_sources.get(source, 0.0) + entertainment_improvements_income[source]
    # The improvement income is consumed here and reset, so the next tick starts clean.
    entertainment_improvements_income.clear()
    entertainment_income_sources = income_sources
    var expense := float(total_population) * float(GameData.game_balance.get("entertainment_per_citizen", 1.0))
    entertainment_expense_sources = { ENTERTAINMENT_SOURCE_CITIZENS: expense }
    var total_income := 0.0
    for value in income_sources.values():
        total_income += float(value)
    # The gross income is what the city HAS PRODUCED: the citizens' share is consumed beneath,
    # and a full pool does not undo the work. Entertainment is a virtual product credited as a
    # rate every tick, so its units are counted here with the fractional accumulator.
    record_era_production_rate(ENTERTAINMENT_PRODUCT_ID, total_income)
    entertainment_balance = total_income - expense
    entertainment_amount = maxf(0.0, entertainment_amount + entertainment_balance)

# The current amount of the entertainment accumulated by the city.
func get_entertainment_amount() -> float:
    return entertainment_amount

# The net entertainment balance of the last tick (income − expense); may be negative.
func get_entertainment_balance() -> float:
    return entertainment_balance

# The flow of the entertainment into the city per tick, by source (English label -> units/sec).
func get_entertainment_income_sources() -> Dictionary:
    return entertainment_income_sources

# The flow of the entertainment the citizens consume per tick, by source (English label -> units/sec).
func get_entertainment_expense_sources() -> Dictionary:
    return entertainment_expense_sources

# Accumulates the entertainment of an improvement on the map (for example a resort) for the
# current tick. Called by main_map/production.gd; the sum is merged into the pool by
# _tick_entertainment() in the do_tick() that follows.
func accumulate_improvement_entertainment(source: String, amount: float) -> void:
    if amount > 0.0 and not source.is_empty():
        entertainment_improvements_income[source] = \
                entertainment_improvements_income.get(source, 0.0) + amount

# --- THE HAPPINESS: accumulation, celebrations and the production bonus ---

func get_public_order_happiness_rate(rate := -1, policy := "") -> float:
    var threshold := float(GameData.game_balance.get("public_order_happiness_threshold", 10.0))
    var ratio := float(GameData.game_balance.get("happiness_public_order_ratio", 2.0))
    return maxf(0.0, get_public_order_balance(rate, policy) - threshold) / ratio if ratio > 0.0 else 0.0

# Signed contributions in happiness per second. Show crime as a separate deduction
# so the breakdown adds up to the net rate even when growth is blocked.
func get_happiness_source_rates(proposed := -1, policy := "") -> Dictionary:
    var rates := {
        "Entertainment": entertainment_balance / float(GameData.game_balance.get("happiness_entertainment_ratio", 2.0)),
        "Goods diversity": get_diversity_happiness_rate(),
        "Public Safety": get_public_order_happiness_rate(proposed, policy),
    }
    var health_effect := get_health_happiness_rate()
    if health_effect > 0.0:
        rates["Health"] = health_effect
    if law_value("tuition") == "scholarships":
        rates["State scholarships"] = education_budget().happiness
    var powers_effect := lawkeeper_happiness(policy)
    if powers_effect != 0.0:
        rates["Lawkeeper powers"] = powers_effect
    var tax_effect := -_tax_pressure(proposed) * float(GameData.game_balance.get("tax_happiness_per_point", 0.01))
    if tax_effect != 0.0:
        rates["Tax relief" if tax_effect > 0 else "Tax burden"] = tax_effect
    var total := 0.0
    for rate in rates.values():
        total += float(rate)
    if total > 0.0:
        match crime_tier(proposed, policy):
            2: rates["Crime"] = -total * 0.2
            3: rates["Crime"] = -total
        # The quarantine is an unpleasant measure: whatever the tier of the health says,
        # the happiness does not accumulate under it — there is no feast during the plague.
        # The whole growth is taken by one row.
        if is_decree_active("quarantine"):
            rates["Quarantine"] = -total
        else:
            # The sickness of the city takes from the happiness growth the same way the
            # crime does: −10% / −25% by the tier, and the epidemic stops the growth.
            match health_tier():
                1: rates["Disease"] = -total * 0.1
                2: rates["Disease"] = -total * 0.25
                3: rates["Disease"] = -total
    return rates

# Advances the happiness pool by one tick. During a celebration the pool is frozen; on the
# end of the celebration it resets and the next threshold grows geometrically.
func _cancel_celebration_if_lawless() -> void:
    # The lawlessness, the epidemic and the quarantine cut the celebration short and
    # block a new one: there is no feast during the plague.
    if celebration_active and (crime_tier() == 3 or health_tier() == 3 or is_decree_active("quarantine")):
        _end_celebration()

func _tick_happiness() -> void:
    _cancel_celebration_if_lawless()
    if celebration_active:
        celebration_timer -= SIMULATION_TICK
        if celebration_timer <= 0.0:
            _end_celebration()
        return
    happiness_amount += get_happiness_rate_per_sec() * SIMULATION_TICK
    # A zero threshold means the pool is not initialized (setup() has not run — the headless
    # tests that call do_tick without new_game); a celebration must not fire before that.
    if happiness_next_threshold > 0.0 and happiness_amount >= happiness_next_threshold:
        _start_celebration()

func _start_celebration() -> void:
    if crime_tier() == 3 or health_tier() == 3 or is_decree_active("quarantine"):
        return
    celebration_active = true
    celebration_timer = float(GameData.game_balance.get("celebration_duration_sec", 30))
    emit_signal("celebration_started", happiness_next_threshold)

func _end_celebration() -> void:
    celebration_timer = 0.0
    celebration_active = false
    happiness_amount = 0.0
    happiness_next_threshold = round(happiness_next_threshold \
            * float(GameData.game_balance.get("happiness_growth_factor", 1.5)))
    emit_signal("celebration_ended")

# The production bonus of a running celebration: 1.5 while active, 1.0 otherwise.
func get_celebration_production_multiplier() -> float:
    return 1.5 if celebration_active else 1.0

# The production penalty of a discontented city. The entertainment dynamics is the net balance
# of the last tick (income − expense, see _tick_entertainment); when it goes negative, the
# citizens are distracted and the workshops slow down. Food is exempt: people still have to eat.
# The tiers follow the depth of the deficit: −1..−5 → −10%, −6..−10 → −25%, below −10 → −50%.
# At a boundary the deeper tier wins (−5 sits in the middle band, −10 in the worst).
func get_entertainment_production_multiplier() -> float:
    var balance := entertainment_balance
    if balance < -10.0:
        return 0.5
    if balance < -5.0:
        return 0.75
    if balance <= -1.0:
        return 0.9
    return 1.0

# Whether a product is a food good (category "food" in data/products/*.json), the only category
# exempt from the entertainment production penalty.
func is_food_product(pid: String) -> bool:
    return str(GameData.products.get(pid, {}).get("category", "")) == "food"

# The current happiness pool (may be negative).
func get_happiness_amount() -> float:
    return happiness_amount

# The current net happiness rate (units/sec) from all sources; may be negative.
func get_happiness_rate_per_sec(proposed := -1, policy := "") -> float:
    var total := 0.0
    for rate in get_happiness_source_rates(proposed, policy).values():
        total += float(rate)
    return total

# The positive threshold that triggers the next celebration.
func get_happiness_next_threshold() -> float:
    return happiness_next_threshold

func is_celebration_active() -> bool:
    return celebration_active

# The seconds left of the running celebration.
func get_celebration_timer() -> float:
    return celebration_timer

func _check_population_change():
    var available_food = 0
    for pid in city_food_pool:
        if city_food_pool[pid]:
            available_food += city_storage.get(pid, 0)

    # --- THE DYNAMICS OF THE FOOD (for the determination of the famine) ---
    var total_prod = 0
    for pid in city_food_pool:
        if city_food_pool[pid]:
            total_prod += production_rates.get(pid, 0)
    # The famine is decided against the ration the citizens need, not the recorded consumption:
    # consumption_rates fills only when there is food to write off, so it reads zero at an empty
    # storage — exactly when the decision matters. This is the same ration do_tick() tries to feed,
    # and it is zero while the debug food consumption is off: citizens who do not eat cannot starve.
    var food_demand: int = 0
    if food_consumption_enabled:
        food_demand = max(0, total_population - 1) * food_per_citizen

    # The production delivered along a road is credited to production_rates on ARRIVAL
    # (delivery_manager._deliver), and the arrivals of the whole window are cleared by
    # reset_counters() before this runs. The actual counter therefore shows zero for a
    # city that feeds itself through a road, and the famine below would kill a citizen on
    # the very tick the warehouse is emptied — even though the city is producing food.
    # The planned output is recorded for every working improvement on every tick, so it is
    # the reliable per-second rate here; the top bar uses the same fallback for the same
    # reason (city_ui._update_food_label), which keeps the label and the famine in agreement.
    if total_prod <= 0:
        total_prod = _planned_food_production_per_sec()

    var main_map = get_tree().root.find_child("MainMap", true, false)

    # --- THE GROWTH OF THE POPULATION ---
    # The pause between the births ticks down every second. The food for a new settler is
    # necessary but not sufficient: a stock piled up while the growth was stopped must not
    # turn into a baby boom the moment it resumes (game_balance
    # .population_birth_cooldown_sec). The sickness of the city stops the growth at the
    # tier 2; the deaths of the tier 3 are in the epidemic block below.
    if birth_cooldown > 0.0:
        birth_cooldown = maxf(0.0, birth_cooldown - SIMULATION_TICK)
    if available_food >= food_for_new_settler and total_population > 0 \
            and birth_cooldown <= 0.0 and health_tier() < 2:
        total_population += 1
        idle_population += 1 # the new citizen is free for now

        # We try to assign him to a work (first to an improvement, then to the city)
        var assigned = false
        if main_map and main_map.has_node("WorkerManager"):
            var wm = main_map.get_node("WorkerManager")
            assigned = wm.assign_worker() # it will decrease idle_population on success

        if not assigned and main_map and main_map.has_node("TownsfolkManager"):
            var tm = main_map.get_node("TownsfolkManager")
            assigned = tm.assign_townsfolk()

        # If he has not been assigned anywhere — he remains in idle_population

        # We write off the food for the birth
        var remaining = food_for_new_settler
        var active_food = []
        for pid in city_food_pool:
            if city_food_pool[pid] and city_storage.get(pid, 0) > 0:
                active_food.append(pid)
        while remaining > 0 and active_food.size() > 0:
            var pid = active_food[randi() % active_food.size()]
            remove_from_storage(pid, 1, "best")
            remaining -= 1
            if city_storage.get(pid, 0) <= 0:
                active_food.erase(pid)

        emit_signal("population_changed", total_population)
        print("The population has grown to ", total_population)
        # A new citizen may have brought the city to the next threshold of the specialization.
        check_specialization_choice()
        # The next birth waits out the cooldown, however much food the city has piled up.
        birth_cooldown = float(GameData.game_balance.get("population_birth_cooldown_sec", 10.0))

    # --- THE FAMINE (the death from the lack of the food) ---
    elif available_food == 0 and food_demand > total_prod and total_population > 1:
        if _remove_one_citizen():
            emit_signal("famine_death", total_population)
            emit_signal("population_changed", total_population)
            print("The population has decreased to ", total_population)

    # --- THE EPIDEMIC (the death from the negative health dynamics) ---
    # The tier 3 of the health kills at a rate that grows with the depth of the deficit:
    # a death every few seconds at the edge of the tier, up to the speed of the famine at
    # the deepest collapse. The fractional debt turns the rate into whole citizens.
    if health_tier() == 3:
        health_death_debt += health_death_rate() * SIMULATION_TICK
        # A death shrinks the population and the health expense with it, so one death may
        # already lift the dynamics out of the tier 3. The next citizen is taken only
        # while the epidemic still holds — the leftover debt dies with the epidemic on
        # the next tick (the branch below resets it).
        while health_death_debt >= 1.0 and total_population > 1 and health_tier() == 3:
            health_death_debt -= 1.0
            if _remove_one_citizen():
                emit_signal("health_death", total_population)
                emit_signal("population_changed", total_population)
                print("The population has decreased to ", total_population)
    else:
        health_death_debt = 0.0

# Takes one citizen from the city. The famine and the epidemic share the order of the
# removal: the free residents are taken first — an unemployed citizen costs the city
# nothing, so the working population (the residents of the city buildings and the workers
# on the map improvements) is spared while at least one free resident remains. Only when
# nobody is free does the death reach the workplaces — the buildings before the hexes.
func _remove_one_citizen() -> bool:
    if total_population <= 0:
        return false
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var removed = false
    if idle_population > 0:
        total_population -= 1
        idle_population -= 1
        if idle_population > total_population:
            idle_population = total_population
        return true

    # The deceased does not pass into the free category. The manager removes
    # the assignment without returning that resident to idle; the caller then
    # decreases total_population. Non-population legendary people are not
    # candidates, and immortal people are skipped.
    if main_map and main_map.has_node("TownsfolkManager"):
        var tm = main_map.get_node("TownsfolkManager")
        for i in range(city_built_buildings.size()):
            if not tm.has_townsfolk(i) or not tm.counts_as_population(i) or tm.is_immortal(i):
                continue
            if tm.remove_townsfolk(i, false):
                # The deceased does not become free; the manager leaves the
                # counted resident out of idle_population on this path.
                total_population -= 1
                removed = true
                break

    if not removed and main_map and main_map.has_node("WorkerManager"):
        var wm = main_map.get_node("WorkerManager")
        for key in wm.assigned_hexes.keys():
            var parts = key.split(",")
            if parts.size() == 2 and wm.remove_worker(int(parts[0]), int(parts[1])):
                # remove_worker returns the resident to idle; the deceased
                # does not, so cancel that return and decrease the total.
                idle_population -= 1
                total_population -= 1
                removed = true
                break

    # We correct idle_population, so that it does not exceed total_population
    if idle_population > total_population:
        idle_population = total_population
    return removed

# --- THE RESEARCH ---
# The effective science cost of a technology: its authored price grown by the
# technologies already known. A technology with banked progress keeps the price
# snapshotted in its entry.
func get_tech_research_cost(tech_id: String) -> int:
    var entry: Dictionary = research_progress_by_tech.get(tech_id, {})
    if not entry.is_empty():
        return maxi(1, int(entry.get("cost", 1)))
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null:
        return 3
    var base := int(round(float(tech_data.get("science_cost", 3))))
    if base <= 0:
        return 0
    var multiplier := minf(RESEARCH_COST_MAX_MULTIPLIER,
            1.0 + RESEARCH_COST_GROWTH_PER_TECH * float(unlocked_technologies.size()))
    return maxi(1, int(round(float(base) * multiplier)))

# The fraction (0..1) of the science already invested into a technology that is
# not the current research but has banked progress — 0 for a technology that was
# never started (or has just been started). Used by the tech tree to show the
# partially researched technologies.
func get_banked_research_fraction(tech_id: String) -> float:
    var entry: Dictionary = research_progress_by_tech.get(tech_id, {})
    if entry.is_empty():
        return 0.0
    var cost := maxi(1, int(entry.get("cost", 1)))
    return clampf(float(entry.get("accumulated", 0.0)) / float(cost), 0.0, 1.0)

func start_research(tech_id: String) -> bool:
    if Engine.is_editor_hint():
        return false
    # Debug: with "do not observe the requirements" enabled the technology is learned
    # instantly — without putting it in the queue, without the check of prereq/eras and without the accumulation
    # of the science. The current research is not interrupted at that time.
    if ignore_tech_requirements:
        return _complete_tech_instantly(tech_id)
    # Switching the research is allowed: the accumulated science of the previous
    # technology stays banked in research_progress_by_tech (every tick writes it
    # there) and is resumed when the player comes back to it.
    if tech_id in unlocked_technologies:
        var tech_name = tech_id
        for t in GameData.technologies:
            if t["id"] == tech_id:
                tech_name = t["name"]
                break
        emit_signal("research_error", tr("Technology already researched: ") + tech_name, 1)
        return false
    var tech_data = null
    for t in GameData.technologies:
        if t["id"] == tech_id:
            tech_data = t
            break
    if tech_data == null:
        emit_signal("research_error", tr("Technology not found: ") + tech_id, 1)
        return false
    if not are_prerequisites_met(tech_id):
        var prereq_text = get_tech_prerequisites_text(tech_id)
        emit_signal("research_error", tr("Requirements not met: ") + prereq_text, 1)
        return false
    if not is_tech_era_allowed(tech_id):
        var tech_name = tech_data.get("name", tech_id)
        var next_era_name = _get_era_name_by_index(current_era_index + 1)
        emit_signal("research_error", tr("\"%s\" belongs to the next era. Advance to the %s era first.") % [tech_name, next_era_name], 1)
        return false
    # The research does not require the food — only the points of the science.
    # The research waits for the resume of the simulation while the active pause is
    # on: the science of the city does not accumulate while the world is stopped.
    var _ap := _get_active_pause()
    if _ap != null and _ap.intercept({
            "key": "research",
            "subject": tech_id,
            "label": tech_data.get("name", tech_id),
            "row": -1,
            "col": -1,
            "bar_color": UI_THEME.color("income"),
            "bar_offset": 4,
            "execute": func(): start_research(tech_id),
    }):
        emit_signal("city_updated")
        return true

    current_research_tech_id = tech_id
    # The progress banks per technology: starting a technology resumes its
    # accumulated science at the price snapshotted when it first started.
    if not research_progress_by_tech.has(tech_id):
        research_progress_by_tech[tech_id] = {
            "accumulated": 0.0,
            "cost": get_tech_research_cost(tech_id),
        }
    var entry: Dictionary = research_progress_by_tech[tech_id]
    current_research_science_cost = maxi(1, int(entry.get("cost", 1)))
    research_science_accumulated = float(entry.get("accumulated", 0.0))
    research_progress = clampf(research_science_accumulated / float(current_research_science_cost), 0.0, 1.0)
    print("The research has started: ", tech_data["name"])
    emit_signal("city_updated")
    return true

# Instantly unlocks the technology — it is used in the debug mode
# "do not observe the requirements of the technologies" (ignore_tech_requirements), when
# the learning has to happen at once, without the queue and the accumulation of the science.
# Only the selected technology is learned: the predecessors are NOT added.
# The current research (current_research_tech_id) is not touched.
func _complete_tech_instantly(tech_id: String) -> bool:
    if tech_id in unlocked_technologies:
        var tech_name = tech_id
        for t in GameData.technologies:
            if t["id"] == tech_id:
                tech_name = t["name"]
                break
        emit_signal("research_error", tr("Technology already researched: ") + tech_name, 1)
        return false
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null:
        emit_signal("research_error", tr("Technology not found: ") + tech_id, 1)
        return false
    unlocked_technologies.append(tech_id)
    research_progress_by_tech.erase(tech_id)
    sync_production_slots()
    # The technology can open the new kinds of the resources — we spawn them on the map and
    # The actual rate of the science of the city (points/sec) — a direct sum of the sources:
    # the base income (BASE_SCIENCE_PER_SEC) plus the contribution of the working science buildings
    # (the cache science_buildings_rate_per_sec, it is recalculated once per tick in do_tick).
    # There is no pool of the science: the produced science is not accumulated in the storage, and it immediately sets
    # the rate of the learning of the technologies (see tick_research_science_continuous and
    # docs.md, "Science: production and research").
    last_research_messages = spawn_resource_on_tech_research(tech_id)
    emit_signal("research_completed", tech_id)
    emit_signal("city_updated")
    print("Instantly learned (debug): ", tech_data.get("name", tech_id))
    return true

# The actual rate of the science of the city (points/sec) — a direct sum of the sources:
# the base income (BASE_SCIENCE_PER_SEC) plus the contribution of the working science buildings
# (the cache science_buildings_rate_per_sec, it is recalculated once per tick in do_tick).
# There is no pool of the science: the produced science is not accumulated in the storage, and it immediately sets
# the rate of the learning of the technologies (see tick_research_science_continuous and
# docs.md, "Science: production and research").
func get_science_rate_per_sec() -> float:
    return (BASE_SCIENCE_PER_SEC + science_buildings_rate_per_sec) \
            * get_specialization_multiplier(SPEC_RESEARCH_SPEED)

# The breakdown of the rate of the science by the sources (see science_breakdown) — for the tooltip
# on the tab "Technologies". The cache is filled in once per tick in do_tick().
func get_science_breakdown() -> Dictionary:
    return science_breakdown

# Returns the number of the accumulated points of the science for the current research.
func get_research_science_collected() -> float:
    return research_science_accumulated

# Updates the progress of the research continuously — it is called every frame
# from _process in main_map.gd. The rate is a direct sum of all the sources of the science
# (get_science_rate_per_sec: the base + the working science buildings), therefore
# the progress bar grows smoothly frame by frame. The science is NOT accumulated: while there is no research,
# the crediting does not happen, and the work of the buildings is lost "in vain"
# (the pool of the science has been removed, see docs.md, "Science: production and research").
func tick_research_science_continuous(delta: float) -> void:
    if Engine.is_editor_hint():
        return
    if current_research_tech_id == "":
        return
    if current_research_science_cost <= 0:
        current_research_science_cost = 1
    research_science_accumulated += get_science_rate_per_sec() * delta
    # Bank the progress under the current technology, so switching away and
    # back resumes it instead of losing the accumulated science.
    if research_progress_by_tech.has(current_research_tech_id):
        (research_progress_by_tech[current_research_tech_id] as Dictionary)["accumulated"] = research_science_accumulated
    # The production of the science is counted once per simulation tick in do_tick (from the
    # RATE, whether or not a research is selected). Here only the progress of the research moves:
    # the points are spent on a technology, they are not produced a second time.
    research_progress = clamp(research_science_accumulated / float(current_research_science_cost), 0.0, 1.0)
    if research_science_accumulated >= current_research_science_cost:
        _complete_research()

func _complete_research():
    if current_research_tech_id == "":
        return
    var completed_tech_id = current_research_tech_id
    unlocked_technologies.append(current_research_tech_id)
    research_progress_by_tech.erase(completed_tech_id)
    sync_production_slots()
    # The completion notice is shown by the handler of research_completed, which knows
    # the technology id and can use the typed message (icon, importance and text template).
    # The technology can open the new kinds of the resources — we spawn them on the map.
    # We prepare the messages BEFORE the signal research_completed, so that the popup
    # can display the found resources at once.
    last_research_messages = spawn_resource_on_tech_research(completed_tech_id)
    emit_signal("research_completed", current_research_tech_id)
    # After the completion of the research the points of the science are reset to zero.
    current_research_tech_id = ""
    current_research_science_cost = 0
    research_progress = 0.0
    research_science_accumulated = 0.0
    emit_signal("city_updated")

func is_tech_unlocked(tech_id: String) -> bool:
    return tech_id in unlocked_technologies

# --- THE CURRENCY MODE STATE ---
func get_currency_mode() -> String:
    return currency_mode

# Changes the mode immediately. Paper modes require their technology; Coins only
# remains available before that research and is the default on every new game.
func set_currency_mode(mode: String) -> bool:
    if not CURRENCY_MODES.has(mode):
        return false
    if mode != CURRENCY_COINS and not is_tech_unlocked(PAPER_MONEY_TECH):
        return false
    if mode == currency_mode:
        return true
    currency_mode = mode
    # A mode change can remove or add a Mint slot. Normalize the saved slot
    # arrays as well as the capacity resolver, so an inactive recipe cannot
    # survive as a second visible slot after a load or a mode switch.
    _sync_currency_slots()
    sync_production_slots()
    city_updated.emit()
    return true

# The base id of a recipe, including a runtime recipe with additional ingredients.
func _base_recipe_id(recipe_id: String) -> String:
    var parsed := GameData.parse_generated_id(recipe_id)
    if not parsed.is_empty():
        return str(parsed.get("base", recipe_id))
    return recipe_id

func is_coin_strike_recipe(recipe_id: String) -> bool:
    var base_id := _base_recipe_id(recipe_id)
    if COIN_STRIKE_RECIPES.has(base_id):
        return true
    if base_id == PAPER_MONEY_RECIPE:
        return false
    # Mods may add another virtual coin strike. Recognize its existing recipe
    # declaration too, so paper-only mode cannot accidentally allow it.
    var recipe: Dictionary = GameData.find_craft(base_id)
    if recipe.is_empty() or not recipe.get("display_result", {}).has("seigniorage"):
        return false
    var produced_in = recipe.get("produced_in", [])
    if produced_in is String:
        produced_in = [produced_in]
    return "mint" in produced_in or "*" in produced_in

# Whether a recipe may run in the current monetary mode. Other buildings and
# ordinary recipes are unaffected; the Mint alone has two kinds of virtual output.
func currency_recipe_allowed(recipe_id: String, building_id: String = "mint") -> bool:
    if building_id != "mint":
        return true
    var base_id := _base_recipe_id(recipe_id)
    if base_id == PAPER_MONEY_RECIPE:
        return is_tech_unlocked(PAPER_MONEY_TECH) \
                and (currency_mode == CURRENCY_PAPER or currency_mode == CURRENCY_MIXED)
    if is_coin_strike_recipe(base_id):
        return currency_mode == CURRENCY_COINS or currency_mode == CURRENCY_MIXED
    return true

# The kind of recipe that can occupy a Mint slot. Generated coin recipes are
# classified by their base recipe, just like the mode gate.
func _mint_slot_recipe_kind(recipe_id: String) -> String:
    if recipe_id.is_empty() or recipe_id == "empty":
        return "empty"
    if is_coin_strike_recipe(recipe_id):
        return "coin"
    if _base_recipe_id(recipe_id) == PAPER_MONEY_RECIPE:
        return "paper"
    return "other"

# Whether a recipe can be assigned to one concrete slot. In Paper-only mode the
# single slot is the paper slot; in the other modes slot 0 is the coin slot and
# Mixed mode reserves slot 1 for paper. There can be only one recipe of either
# currency kind in a Mint. Empty remains a valid choice in every existing slot.
func can_assign_recipe_to_slot(recipe_id: String, building_id: String, slot_idx: int, slots: Array = []) -> bool:
    if slot_idx < 0:
        return false
    var selected_id := str(recipe_id)
    if selected_id.is_empty() or selected_id == "empty":
        return slot_idx < slots.size() or slot_idx < get_production_slot_count(building_id)
    if not can_craft_in(selected_id, building_id):
        return false
    if building_id != "mint":
        return true
    if slot_idx >= get_production_slot_count("mint"):
        return false

    var kind := _mint_slot_recipe_kind(selected_id)
    if slot_idx == 0:
        var required_kind := "paper" if currency_mode == CURRENCY_PAPER else "coin"
        if kind != required_kind:
            return false
    elif slot_idx == 1:
        if currency_mode != CURRENCY_MIXED or kind != "paper":
            return false
    elif kind != "other":
        # Technology-granted extra slots retain ordinary mod recipes, not a
        # second currency recipe.
        return false

    if kind == "coin" or kind == "paper":
        for i in range(slots.size()):
            if i == slot_idx:
                continue
            if _mint_slot_recipe_kind(str(slots[i])) == kind:
                return false
    return true

# The recipe used when a mode creates a fresh Mint slot. Existing compatible
# recipes are preserved by _sync_currency_slots(); this is only the fallback.
func _default_mint_recipe(slot_index: int) -> String:
    if currency_mode == CURRENCY_PAPER:
        return PAPER_MONEY_RECIPE
    if currency_mode == CURRENCY_MIXED and slot_index == 1:
        return PAPER_MONEY_RECIPE
    if is_tech_unlocked("coinage"):
        return "strike_copper_coins"
    return "empty"

# Upkeep is a mode effect, not a technology production bonus. In particular,
# Coins only returns exactly 1.0 and therefore cannot alter the old balance.
func currency_upkeep_multiplier(building_id: String) -> float:
    if currency_mode == CURRENCY_PAPER and building_id in ["mint", "tax_yard"]:
        return float(GameData.game_balance.get("paper_money_upkeep_multiplier", 1.5))
    if currency_mode == CURRENCY_MIXED:
        return float(GameData.game_balance.get("mixed_currency_upkeep_multiplier", 1.1))
    return 1.0

# The human-readable name of the technology by its id (for the messages to the player and
# the tooltips). If the technology is not found — the id itself is returned, so that in the
# message there is not an empty string.
func get_tech_name(tech_id: String) -> String:
    for t in GameData.technologies:
        if t.get("id", "") == tech_id:
            return str(t.get("name", tech_id))
    return tech_id

func _get_tech_data(tech_id: String):
    for t in GameData.technologies:
        if t["id"] == tech_id:
            return t
    return null

# The icon of the technology by its id (the file name the tree draws it with).
# Empty when the technology is not found — the caller simply draws no icon.
func get_tech_icon(tech_id: String) -> String:
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null:
        return ""
    return str(tech_data.get("icon", ""))

# Are the prerequisites of the technology met.
# The format: [ [A, B], [C] ] => (A AND B) OR C
func are_prerequisites_met(tech_id: String) -> bool:
    # Debug: with "do not observe the requirements" enabled the prerequisites are not
    # checked at all. Only the selected technology is learned, the predecessors
    # are not added to unlocked_technologies (see _complete_research).
    if ignore_tech_requirements:
        return true
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null:
        return false
    if not tech_data.has("prerequisites"):
        return true
    var prereqs: Array = tech_data.get("prerequisites", [])
    for group in prereqs:
        var all_met = true
        for req_id in group:
            if not (req_id in unlocked_technologies):
                all_met = false
                break
        if all_met:
            return true
    return false

# Returns the human-readable text of the requirements of the technology.
# The alternative groups are wrapped in parentheses: without them "A and B or C and D"
# does not show what the "or" relates to.
func get_tech_prerequisites_text(tech_id: String) -> String:
    var tech_data = _get_tech_data(tech_id)
    if tech_data == null or not tech_data.has("prerequisites"):
        return ""
    var or_parts = []
    var prereqs: Array = tech_data.get("prerequisites", [])
    for group in prereqs:
        var and_names = []
        for req_id in group:
            var req_data = _get_tech_data(req_id)
            and_names.append(req_data.get("name", req_id) if req_data else req_id)
        or_parts.append(tr(" and ").join(and_names))
    if or_parts.size() < 2:
        return tr(" or ").join(or_parts)
    var alternatives := []
    for part in or_parts:
        alternatives.append("(%s)" % part)
    return tr(" or ").join(alternatives)

# Is the technology available for learning (the prerequisites are met, it is not learned,
# it is not in progress, the era is not above the current one).
func is_tech_available(tech_id: String) -> bool:
    if tech_id in unlocked_technologies:
        return false
    if tech_id == current_research_tech_id:
        return false
    if not is_tech_era_allowed(tech_id):
        return false
    return are_prerequisites_met(tech_id)

# Returns the list of the ids of the technologies (in the order of their learning — from the root to the target),
# which the player still has to learn in order for tech_id to become available.
# The already learned technologies are skipped; the requirements are taken from the field
# `prerequisites` (the OR groups · the AND elements — the group with the least
# number of the missing technologies is chosen). The cycles and the duplicates are excluded.
# It is used for the button "Learn ..." in the control panel of the special actions.
func get_tech_study_chain(tech_id: String) -> Array:
    var chain: Array = []
    _collect_tech_chain(tech_id, chain, {})
    return chain

# The maximum number of "hops" — the technologies that remain until the target
# technology is unlocked (NOT counting the target itself) — at which the control panel shows
# the buttons of the construction of the improvement blocked by the technology, and of the
# learning of this technology. The requirement: the buttons are visible only if the hops are <= TECH_HOPS_MAX.
const TECH_HOPS_MAX := 2

# How many technologies are left to learn in order to unlock tech_id (tech_id itself is
# NOT counted). An example for "Canals": at the start the chain = 3
# ("Irrigation", "Mining", "Stone masonry") → 3 hops; after the learning of
# "Irrigation" → 2 hops ("Mining", "Stone masonry").
func get_tech_hops(tech_id: String) -> int:
    return maxi(0, get_tech_study_chain(tech_id).size() - 1)

func _collect_tech_chain(tech_id: String, chain: Array, visiting: Dictionary) -> void:
    if tech_id in visiting or tech_id in chain:
        return
    var data = _get_tech_data(tech_id)
    if data == null or is_tech_unlocked(tech_id):
        return
    # The technologies of the future eras do not enter the chain: they cannot be learned
    # until the transition to the corresponding era has been made.
    if not is_tech_era_allowed(tech_id):
        return
    var prereqs: Array = data.get("prerequisites", [])
    if not prereqs.is_empty():
        # We choose the group of the preconditions with the least number of the missing technologies.
        var best_reqs: Array = []
        var best_missing := 1 << 30
        for group in prereqs:
            var missing: Array = []
            for req_id in group:
                if not is_tech_unlocked(req_id):
                    missing.append(req_id)
            if missing.size() < best_missing:
                best_missing = missing.size()
                best_reqs = missing
        visiting[tech_id] = true
        for req_id in best_reqs:
            _collect_tech_chain(req_id, chain, visiting)
        visiting.erase(tech_id)
    if tech_id not in chain:
        chain.append(tech_id)

# Is the building unlocked for the player (by the unlock_tech field of the building itself).
func is_building_unlocked(building_id: String) -> bool:
    for b in GameData.buildings:
        if b["id"] == building_id:
            var prerequisite := str(b.get("requires_tech", ""))
            if prerequisite != "" and not is_tech_unlocked(prerequisite):
                return false
            var required_tech = b.get("unlock_tech", "")
            if required_tech != "":
                return is_tech_unlocked(required_tech)
    return true

# Is a recipe offered by a building: its technology is researched and the fame of the good it works
# has granted what the good is worth. The panels read the recipe list through this, so a prestige
# good cannot be crafted from a window that shows it before the city has earned it.
func is_craft_available(craft: Dictionary) -> bool:
    var produced_in = craft.get("produced_in", [])
    if produced_in is String:
        produced_in = [produced_in]
    if ("mint" in produced_in or "*" in produced_in) \
            and not currency_recipe_allowed(str(craft.get("id", "")), "mint"):
        return false
    var required_tech = craft.get("unlock_tech", "")
    if required_tech != "" and not is_tech_unlocked(required_tech):
        return false
    return is_craft_fame_granted(craft)

# The fame half of the gate, asked without the research: a technology announces a premium recipe
# only once the city has earned the right to work the good.
func is_craft_fame_granted(craft: Dictionary) -> bool:
    var required_challenge = craft.get("unlock_challenge", "")
    if required_challenge != "" and not _is_challenge_opened(required_challenge):
        return false
    return _brand_work_is_granted(craft)

# Every recipe that works a prestige good — the bar the city earned by name, or the blade forged of
# it — waits for the rung that granted the good, whether or not the data names the task in the
# recipe. A recipe of no brand good asks nothing of the fame.
func _brand_work_is_granted(craft: Dictionary) -> bool:
    var brand := GameData.get_brand_product_of_craft(craft)
    if brand == "":
        return true
    var manager := _challenge_manager()
    return manager != null and manager.is_brand_granted(brand)

# The fame task by its identifier, for the gates of the data. A recipe is opened by the rung that
# rewards the good it works, a branch of the specialization only by the last rung of the ladder.
# Without the manager on the map the city has earned nothing — the same answer a fresh game gives.
func _is_challenge_opened(challenge_id: String) -> bool:
    var manager := _challenge_manager()
    return manager != null and manager.is_challenge_opened(challenge_id)


func _is_challenge_completed(challenge_id: String) -> bool:
    var manager := _challenge_manager()
    return manager != null and manager.is_challenge_completed(challenge_id)

# A unique building is limited to one copy in the city. The count includes buildings already
# standing, under construction and waiting in the active pause, so a queued copy cannot bypass
# the limit either.
func is_unique_building(building_id: String) -> bool:
    return bool(GameData.get_building_data(building_id).get("unique", false))

# A building without production slots works on its own and serves the residents instead of
# employing them. The limit is derived from the data, so a modded building with no slots gets
# the same rule without a new field in the save or in the catalogue.
func is_infrastructure_building(building_id: String) -> bool:
    var building_data := GameData.get_building_data(building_id)
    return not building_data.is_empty() \
            and int(building_data.get("production_slots", 1)) == 0

# How many buildings of this type the city may have. A fraction of the group still
# gets one: a city of one resident must be able to dig its first well.
func get_infrastructure_building_limit(building_id: String) -> int:
    if not is_infrastructure_building(building_id):
        return 0
    return maxi(1, ceili(float(total_population) / float(RESIDENTS_PER_INFRASTRUCTURE_BUILDING)))

# The buildings of this type that already exist or are on their way: the standing ones,
# the ones under construction and the ones waiting in the active pause. All three occupy
# the same place in the limit, otherwise the player could queue a whole street of wells.
func get_building_count(building_id: String) -> int:
    var count := 0
    for b in city_built_buildings:
        if str(b.get("id", "")) == building_id:
            count += 1
    for key in building_construction:
        var rec: Dictionary = building_construction[key]
        if str(rec.get("building_id", "")) == building_id:
            count += 1
    var ap := _get_active_pause()
    if ap != null and ap.has_method("get_pending_actions"):
        for rec in ap.get_pending_actions():
            var pending: Dictionary = rec
            if str(pending.get("key", "")).begins_with("building:") \
                    and str(pending.get("subject", "")) == building_id:
                count += 1
    return count

# The text of the "Requirement:" row of the building details tooltip. The population
# limit is shown with its current count, so the player sees why the row turns red.
func get_building_requirement_text(building_id: String) -> String:
    var parts: Array = []
    var requirement = String(GameData.get_building_data(building_id).get("additional_req", ""))
    if requirement == "running_water":
        parts.append(tr("city access to fresh water"))
    elif requirement != "":
        parts.append(requirement)
    if is_infrastructure_building(building_id):
        parts.append(tr("1 building per %d residents (%d/%d)") % [
                RESIDENTS_PER_INFRASTRUCTURE_BUILDING,
                get_building_count(building_id),
                get_infrastructure_building_limit(building_id)])
    if is_unique_building(building_id):
        parts.append(tr("At most one building of this type per city"))
    return ", ".join(parts)

# Checks the additional conditions of the construction of the building from buildings.json.
# It returns a dictionary {"ok": bool, "reason": String}, so that the UI and the actual
# start of the construction show the same reason of the refusal.
func check_building_additional_req(building_id: String) -> Dictionary:
    # Debug: with "Ignore building requirements" enabled any
    # additional condition (additional_req) is considered met.
    if ignore_build_requirements:
        return {"ok": true, "reason": ""}
    var building_data := GameData.get_building_data(building_id)
    if building_data.is_empty():
        return {"ok": false, "reason": tr("Building not found")}

    var reasons: Array = []
    var requirement = String(building_data.get("additional_req", ""))
    if requirement == "running_water":
        # The same derived value the Effects tab and the water bonuses of the
        # buildings read: the panel and the requirement cannot disagree.
        if _get_city_map_node() == null or not has_city_fresh_water():
            reasons.append(tr("The city needs access to fresh water"))
    elif requirement != "":
        reasons.append(tr("Unknown construction requirement: %s") % requirement)

    if is_infrastructure_building(building_id) \
            and get_building_count(building_id) >= get_infrastructure_building_limit(building_id):
        reasons.append(tr("At most one building per %d residents") \
                % RESIDENTS_PER_INFRASTRUCTURE_BUILDING)

    if is_unique_building(building_id) and get_building_count(building_id) >= 1:
        reasons.append(tr("At most one building of this type per city"))

    if reasons.is_empty():
        return {"ok": true, "reason": ""}
    return {"ok": false, "reason": ", ".join(reasons)}

# --- DIVERSITY BONUSES (data/bonuses.json) ---
const BONUS_CONSTRUCTION_SPEED := "construction_speed"
const BONUS_HAPPINESS := "happiness"
const BONUS_FOOD_VARIETY := "food_variety"

# The food-variety bonus declaration, or an empty dictionary when data/bonuses.json
# does not declare one.
func _food_variety_bonus_config() -> Dictionary:
    for bonus in GameData.diversity_bonuses:
        if bonus is Dictionary and str(bonus.get("bonus_type", "")) == BONUS_FOOD_VARIETY:
            return bonus
    return {}

# The branded food products by the base product they are a brand of. A branded good
# resolves to its base in the diet: it never counts as a second variety of a category.
func _food_variety_brands() -> Dictionary:
    var brands := {}
    for pid in GameData.products:
        var product: Dictionary = GameData.products[pid]
        if str(product.get("category", "")) != "food":
            continue
        var base := str(product.get("brand_of", ""))
        if base.is_empty():
            continue
        if not brands.has(base):
            brands[base] = []
        brands[base].append(str(pid))
    return brands

# Whether one concrete food good is available during the current tick: it must hold
# at least one resident's ration and have had a flow within the window.
func _food_variety_present_single(pid: String) -> bool:
    if not is_food_product(pid):
        return false
    if not present_this_tick.has(pid):
        return false
    # A good must be in circulation: produced, bought, spent or sold
    # recently. A banned hoard that nothing touches does not count.
    return int(diversity_flow_age.get(pid, DIVERSITY_FLOW_WINDOW_TICKS + 1)) <= DIVERSITY_FLOW_WINDOW_TICKS

# Whether a base food product stands on the table itself or through any of its brands.
func _food_variety_present(pid: String, brands: Dictionary) -> bool:
    if _food_variety_present_single(pid):
        return true
    for child in brands.get(pid, []):
        if _food_variety_present_single(str(child)):
            return true
    return false

# The state of the two-level food-variety bonus:
#   category_count — how many diet categories have at least one variety on the table;
#   total_varieties — the distinct base varieties across all categories;
#   breadth_value — the reached breadth tier;
#   depth_value — the sum of the reached depth tiers, capped by depth_cap;
#   value — the total relief of the health drain (breadth_value + depth_value);
#   categories — one row per diet category: { group_id, name, varieties, value,
#                next_min, next_value };
#   breadth_tiers / depth_tiers — normalized tier records for the UI.
func get_food_variety_state() -> Dictionary:
    var state := {
        "category_count": 0,
        "total_varieties": 0,
        "breadth_value": 0.0,
        "next_breadth_min": 0,
        "next_breadth_value": 0.0,
        "depth_value": 0.0,
        "depth_cap": 0.0,
        "value": 0.0,
        "breadth_tiers": [],
        "depth_tiers": [],
        "categories": [],
    }
    var bonus := _food_variety_bonus_config()
    if bonus.is_empty():
        return state
    var breadth_tiers: Array = []
    for tier in bonus.get("breadth_tiers", []):
        if not (tier is Dictionary):
            continue
        breadth_tiers.append({
            "min_categories": int(tier.get("min_categories", 0)),
            "value": float(tier.get("value", 0.0)),
        })
    var depth_tiers: Array = []
    for tier in bonus.get("depth_tiers", []):
        if not (tier is Dictionary):
            continue
        depth_tiers.append({
            "min_varieties": int(tier.get("min_varieties", 0)),
            "value": float(tier.get("value", 0.0)),
        })
    var brands := _food_variety_brands()
    var categories: Array = []
    var category_count := 0
    var total_varieties := 0
    var depth_sum := 0.0
    for group_id in bonus.get("category_groups", []):
        var gid := str(group_id)
        var members: Array = GameData.product_groups.get(gid, [])
        if members.is_empty():
            continue
        var varieties := 0
        for pid in members:
            if _food_variety_present(str(pid), brands):
                varieties += 1
        var depth_value := 0.0
        var next_min := 0
        var next_value := 0.0
        for tier in depth_tiers:
            var need := int(tier.get("min_varieties", 0))
            var gain := float(tier.get("value", 0.0))
            if varieties >= need:
                depth_value = maxf(depth_value, gain)
            elif next_min == 0 or need < next_min:
                next_min = need
                next_value = gain
        if varieties > 0:
            category_count += 1
        total_varieties += varieties
        depth_sum += depth_value
        categories.append({
            "group_id": gid,
            "name": GameData.get_product_group_name("@" + gid),
            "varieties": varieties,
            "value": depth_value,
            "next_min": next_min,
            "next_value": next_value,
        })
    var breadth_value := 0.0
    var next_breadth_min := 0
    var next_breadth_value := 0.0
    for tier in breadth_tiers:
        var need := int(tier.get("min_categories", 0))
        var gain := float(tier.get("value", 0.0))
        if category_count >= need:
            breadth_value = maxf(breadth_value, gain)
        elif next_breadth_min == 0 or need < next_breadth_min:
            next_breadth_min = need
            next_breadth_value = gain
    var depth_cap := maxf(0.0, float(bonus.get("depth_cap", 0.0)))
    var depth_value := minf(depth_sum, depth_cap)
    state["category_count"] = category_count
    state["total_varieties"] = total_varieties
    state["breadth_value"] = breadth_value
    state["next_breadth_min"] = next_breadth_min
    state["next_breadth_value"] = next_breadth_value
    state["depth_value"] = depth_value
    state["depth_cap"] = depth_cap
    state["value"] = clampf(breadth_value + depth_value, 0.0, 1.0)
    state["breadth_tiers"] = breadth_tiers
    state["depth_tiers"] = depth_tiers
    state["categories"] = categories
    return state

# The relief of the health drain granted by the food variety of the city: the breadth
# of the diet plus the capped depth within its categories. Feeds get_health_expense().
func get_food_variety_relief() -> float:
    return float(get_food_variety_state().get("value", 0.0))

# The diversity bonuses and the tiers the city has reached at the moment. Each group
# row: { "group_id": String, "name": String, "bonus_type": String, "varieties": int,
#   "value": float, "next_min": int, "next_value": float, "tiers": Array }.
# The food-variety row carries the two-level state: varieties, categories, value
# (relief), breadth_value, depth_value, depth_cap, breadth_tiers, depth_tiers and
# category_rows (one row per diet category).
# Only the highest reached tier applies; "next_*" is the nearest unmet one, for the UI.
func get_diversity_bonuses() -> Array:
    var result: Array = []
    for bonus in GameData.diversity_bonuses:
        if not (bonus is Dictionary):
            continue
        var bonus_type := str(bonus.get("bonus_type", ""))
        if bonus_type == BONUS_FOOD_VARIETY:
            var food_state := get_food_variety_state()
            result.append({
                "group_id": BONUS_FOOD_VARIETY,
                "name": tr("Food variety"),
                "bonus_type": bonus_type,
                "varieties": int(food_state.get("total_varieties", 0)),
                "categories": int(food_state.get("category_count", 0)),
                "value": float(food_state.get("value", 0.0)),
                "breadth_value": float(food_state.get("breadth_value", 0.0)),
                "next_min": int(food_state.get("next_breadth_min", 0)),
                "next_value": float(food_state.get("next_breadth_value", 0.0)),
                "depth_value": float(food_state.get("depth_value", 0.0)),
                "depth_cap": float(food_state.get("depth_cap", 0.0)),
                "breadth_tiers": food_state.get("breadth_tiers", []),
                "depth_tiers": food_state.get("depth_tiers", []),
                "category_rows": food_state.get("categories", []),
                "tiers": [],
            })
            continue
        var group_id := str(bonus.get("group_id", ""))
        var members: Array = GameData.product_groups.get(group_id, [])
        if members.is_empty():
            continue
        var varieties := 0
        for pid in members:
            var key := str(pid)
            if not present_this_tick.has(key):
                continue
            # A good must be in circulation: produced, bought, spent or sold
            # recently. A banned hoard that nothing touches does not count.
            if int(diversity_flow_age.get(key, DIVERSITY_FLOW_WINDOW_TICKS + 1)) > DIVERSITY_FLOW_WINDOW_TICKS:
                continue
            varieties += 1
        var value := 0.0
        var next_min := 0
        var next_value := 0.0
        var tiers_data: Array = []
        for tier in bonus.get("tiers", []):
            if not (tier is Dictionary):
                continue
            var need := int(tier.get("min_varieties", 0))
            var gain := float(tier.get("value", 0.0))
            tiers_data.append({"min_varieties": need, "value": gain})
            if varieties >= need:
                value = maxf(value, gain)
            elif next_min == 0 or need < next_min:
                next_min = need
                next_value = gain
        result.append({
            "group_id": group_id,
            "name": GameData.get_product_group_name("@" + group_id),
            "bonus_type": bonus_type,
            "varieties": varieties,
            "value": value,
            "next_min": next_min,
            "next_value": next_value,
            "tiers": tiers_data,
        })
    return result

# The share the staffed Builders' Yards actually add to the construction speed,
# capped at BUILDER_CONSTRUCTION_SHARE_CAP, however many yards the city keeps.
func get_builder_construction_share() -> float:
    return minf(builder_construction_share, BUILDER_CONSTRUCTION_SHARE_CAP)

# The discount the staffed Builders' Yards give to the upkeep of the city's
# buildings: their construction share, at most +1% for each built building and
# never more than BUILDER_MAINTENANCE_DISCOUNT_CAP in total.
func get_builder_maintenance_discount() -> float:
    var by_buildings := float(city_built_buildings.size()) * BUILDER_MAINTENANCE_DISCOUNT_PER_BUILDING
    return minf(get_builder_construction_share(),
            minf(by_buildings, BUILDER_MAINTENANCE_DISCOUNT_CAP))

# The labour per second the staffed yards supply to the building sites on the
# current tick (see builder_labor).
func get_builder_labor() -> float:
    return builder_labor

# The number of route slots of the foreign trade: one per staffed market on the recipe.
func get_foreign_trade_slots() -> int:
    return foreign_trade_slots * (1 + _foreign_trade_slots_bonus())


# How many additional foreign routes each trader runs (the voyage targets in
# data/modifiers.json): pooled capital lets one trading house keep several
# ventures at sea at once. A plain count, summed over the unlocked technologies.
func _foreign_trade_slots_bonus() -> int:
    var bonus := 0
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := str(tm.get("tech_id", ""))
        if tech_id.is_empty() or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) == "foreign_trade_slots_per_trader":
                bonus += int(round(float(mod.get("value", 0))))
    return maxi(0, bonus)

# The carrier of the distant trade of one mode: the highest tier of foreign_carriers of
# that mode that is available to the city now (is_foreign_carrier_available). The first
# record of a mode is its baseline and applies before any tier is unlocked. Names in the
# records are localized at load by data_loader.
func get_foreign_carrier(mode: String = "sea") -> Dictionary:
    var carriers = GameData.game_balance.get("foreign_carriers", [])
    if not (carriers is Array) or carriers.is_empty():
        return {}
    var current: Dictionary = {}
    var baseline: Dictionary = {}
    for carrier in carriers:
        if not (carrier is Dictionary) or str(carrier.get("mode", "")) != mode:
            continue
        if baseline.is_empty():
            baseline = carrier
        if not is_foreign_carrier_available(carrier):
            continue
        if current.is_empty() or float(carrier.get("capacity", 0.0)) >= float(current.get("capacity", 0.0)):
            current = carrier
    if current.is_empty():
        return baseline
    return current


# Whether the city can send the carrier on a voyage now: its technology is unlocked (an
# empty technology is the baseline of its mode) and, when the carrier is a good of the
# city (the "item" field of the record), the warehouse holds at least one voyage's wear
# of that good (get_foreign_carrier_wear_amount). A ship or a wagon that is not in the
# warehouse cannot sail, so the city falls back to the next tier below; a carrier without
# an item — the baseline of its mode — is always available.
func is_foreign_carrier_available(carrier: Dictionary) -> bool:
    var tech_id := str(carrier.get("tech", ""))
    if not tech_id.is_empty() and not is_tech_unlocked(tech_id):
        return false
    var item := str(carrier.get("item", ""))
    if item.is_empty():
        return true
    return get_storage_amount(item) >= get_foreign_carrier_wear_amount(carrier)


# The units of the carrier good one completed voyage wears out (the "wear" field of the
# record, one when it is absent). A carrier without an item wears nothing.
func get_foreign_carrier_wear_amount(carrier: Dictionary) -> int:
    if str(carrier.get("item", "")).is_empty():
        return 0
    return maxi(1, int(carrier.get("wear", 1)))


# The record of foreign_carriers by its id (an empty dictionary when unknown).
func get_foreign_carrier_record(carrier_id: String) -> Dictionary:
    for carrier in GameData.game_balance.get("foreign_carriers", []):
        if carrier is Dictionary and str(carrier.get("id", "")) == carrier_id:
            return carrier
    return {}


# The cargo capacity of the carrier of one mode per direction of a voyage: the carrier's
# capacity raised by the voyage capacity bonus of the city (CityData.get_voyage_effects,
# target voyage_capacity_bonus; a land carrier's share of it comes from Rolling Mill).
func get_foreign_carrier_capacity(mode: String = "sea") -> int:
    var capacity := maxi(1, int(get_foreign_carrier(mode).get("capacity", 100)))
    var bonus := maxf(0.0, float(get_voyage_effects(mode).get("voyage_capacity_bonus", 0.0)))
    return maxi(1, int(floor(float(capacity) * (1.0 + bonus))))


# The voyage effects of the city for one transport mode: { "voyage_incident_reduction":
# float, "voyage_time_reduction": float, "voyage_incident_rolls_reduction": float,
# "voyage_capacity_bonus": float }.
# Three sources add up, because they are independent factors of a crossing:
#   * the supplied professions (WorkerManager.get_voyage_effects(mode)) — within the
#     supply the strongest active reduction wins;
#   * the unlocked technologies carrying the voyage targets of this mode in
#     data/modifiers.json (Astronomy's star-wise course, Rolling Mill's rolled iron) —
#     every such technology adds its percentage points for the incident chance, the
#     time and the cargo capacity, while the storm-roll reduction is a plain count of
#     rolls. A modifier may name the carriers it acts on ("carriers": carrier ids of the
#     mode) and then acts only on them: Vulcanization's rubber tyres name the horse wagon,
#     the animal-drawn carrier with wheels, and leave the pack train (no wheels) and the
#     steam train on iron rails alone;
#   * the best road level the city has reached for a LAND voyage (data/roads.json,
#     the fields voyage_time_reduction / voyage_incident_reduction of
#     GameData.get_max_unlocked_road_level()): the land voyage is abstract, so the
#     road does not have to be built to the city or to the edge of the map — the
#     unlocked road level of the realm shortens the way and makes it safer.
# Without a map there is no WorkerManager, so only the technology part can be present.
# The sums are not clamped here: ForeignTradeManager clamps the incident chance, the
# roll count and the duration when it fixes a voyage.
func get_voyage_effects(mode: String = "sea") -> Dictionary:
    var result := {"voyage_incident_reduction": 0.0, "voyage_time_reduction": 0.0,
            "voyage_incident_rolls_reduction": 0.0, "voyage_capacity_bonus": 0.0}
    var wm = _get_worker_manager()
    if wm != null and wm.has_method("get_voyage_effects"):
        var supplied: Dictionary = wm.get_voyage_effects(mode)
        result["voyage_incident_reduction"] = float(supplied.get("voyage_incident_reduction", 0.0))
        result["voyage_time_reduction"] = float(supplied.get("voyage_time_reduction", 0.0))
    var carrier_id := str(get_foreign_carrier(mode).get("id", ""))
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := str(tm.get("tech_id", ""))
        if tech_id.is_empty() or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("mode", "sea")) != mode:
                continue
            if mod.has("carriers") and not (carrier_id in mod.get("carriers", [])):
                continue
            var target := str(mod.get("target", ""))
            if target == "voyage_incident_reduction" or target == "voyage_time_reduction" \
                    or target == "voyage_capacity_bonus":
                result[target] = float(result[target]) + float(mod.get("value", 0)) / 100.0
            elif target == "voyage_incident_rolls":
                result["voyage_incident_rolls_reduction"] = \
                        float(result["voyage_incident_rolls_reduction"]) \
                        + float(mod.get("value", 0))
    if mode == ForeignPartnerManager.MODE_LAND:
        var road: Dictionary = GameData.get_road_by_level(GameData.get_max_unlocked_road_level())
        result["voyage_time_reduction"] = float(result["voyage_time_reduction"]) \
                + float(road.get("voyage_time_reduction", 0.0))
        result["voyage_incident_reduction"] = float(result["voyage_incident_reduction"]) \
                + float(road.get("voyage_incident_reduction", 0.0))
    return result


# Rebuilds the staffed foreign-trade slot count from the current buildings and assignments
# without advancing production or consumption. It mirrors the counting in do_tick, so the
# restored game has the same route capacity before the first city tick.
func recalculate_foreign_trade_slots(townsfolk_manager: Node) -> void:
    foreign_trade_slots = 0
    if townsfolk_manager == null:
        return
    for building_index in range(city_built_buildings.size()):
        if not townsfolk_manager.has_townsfolk(building_index):
            continue
        var building: Dictionary = city_built_buildings[building_index]
        var building_id := str(building.get("id", ""))
        var slots: Array = building.get("slots", [])
        for slot_index in range(slots.size()):
            var recipe_id := str(slots[slot_index])
            if recipe_id.is_empty() or recipe_id == "empty":
                continue
            var recipe := get_craft_by_id(recipe_id)
            if recipe.is_empty() or not currency_recipe_allowed(recipe_id, building_id):
                continue
            var recipe_yield: Dictionary = recipe.get("display_result", {})
            if recipe_yield.has(CITY_FOREIGN_TRADE_YIELD_KEY):
                foreign_trade_slots += 1

# How many builder crews are staffed on the current tick: the limit of the
# simultaneous building sites the builders raise.
func get_builder_worker_count() -> int:
    return builder_worker_count

# The rate at which the builders raise buildings: their own labour pool, raised
# by the diversity bonus like every worker.
func get_builder_labor_rate() -> float:
    return builder_labor * (1.0 + get_construction_diversity_bonus())

# Whether the builders raise the building: every building but the ones the
# citizens raise themselves — the carpenter's house always, and the Builder's
# Yard while no yard stands yet (see POPULATION_BUILT_BUILDINGS).
func is_builder_built(building_id: String) -> bool:
    if building_id == "builders_yard":
        for b in city_built_buildings:
            if str(b.get("id", "")) == "builders_yard":
                return true
        return false
    return not POPULATION_BUILT_BUILDINGS.has(building_id)

# The labour rate that raises the building: the builders' pool for the buildings
# they raise, the citizens' labour for the exceptions.
func get_building_labor(building_id: String) -> float:
    if is_builder_built(building_id):
        return get_builder_labor_rate()
    return get_total_labor() * get_construction_speed_multiplier()

# The construction-speed bonus of the reached diversity tiers, without the
# builders' share.
func get_construction_diversity_bonus() -> float:
    var sum := 0.0
    for row in get_diversity_bonuses():
        if str(row.get("bonus_type", "")) == BONUS_CONSTRUCTION_SPEED:
            sum += float(row.get("value", 0.0))
    return sum

# The multiplier of the speed of every build the citizens raise: the diversity
# of stone plus the work of the staffed Builders' Yards. The builders are
# optional; a city without them builds at base speed.
func get_construction_speed_multiplier() -> float:
    return 1.0 + get_construction_diversity_bonus() + get_builder_construction_share()

# The happiness rate the reached diversity tiers add to the pool of the city. The
# value of a happiness tier is a rate in units per second, and only the reached
# tiers count; construction and food-variety bonuses do not feed happiness.
func get_diversity_happiness_rate() -> float:
    var sum := 0.0
    for row in get_diversity_bonuses():
        if str(row.get("bonus_type", "")) == BONUS_HAPPINESS:
            sum += float(row.get("value", 0.0))
    return sum

# The badge of a production slot a technology grants (the tree and the Effects tab).
const ICON_PRODUCTION_SLOT := "production_slot.png"

# Technology bonuses list all recipients, not just the producers already built in the city.
# Each element: { "group": String, "icon": String, "name": String, "value": String, "source": String }
# Groups: "environment" — the hex of the city itself; "technologies" — the researched modifiers.
func get_city_effects() -> Array:
    var effects: Array = []

    # A running celebration is a city-wide effect: +50% production for its duration.
    if celebration_active:
        effects.append({
            "group": "celebration",
            "icon": "production_bonus.png",
            "name": tr("Celebration"),
            "value": tr("+50% production"),
            "source": tr("%ds left") % int(ceil(celebration_timer)),
        })

    var safety := get_public_order_happiness_rate()
    if safety > 0.0:
        effects.append({
            "group": "public_order", "icon": "public_order.png",
            "name": tr("Public Safety"),
            "value": tr("+%s happiness per second") % str(safety).trim_suffix(".0"),
            "source": tr("Public Order"),
        })
    if crime_tier() > 0:
        effects.append({
            "group": "public_order", "icon": "public_order.png",
            "name": tr("Public Order"), "value": crime_description(),
            "source": tr("Production penalties exclude food and virtual resources.") if crime_tier() >= 2 else "",
        })

    # A deficit in the entertainment dynamics slows every workshop; food is not affected.
    var entertainment_penalty := get_entertainment_production_multiplier()
    if entertainment_penalty < 1.0:
        var penalty_pct := int(round((1.0 - entertainment_penalty) * 100.0))
        effects.append({
            "group": "entertainment",
            "icon": "entertainment.png",
            "name": tr("Negative entertainment dynamics"),
            "value": tr("-%d%% production") % penalty_pct,
            "source": tr("Food is not affected"),
        })

    # The hex of the city. The water access is derived on the fly by the common
    # helper, so the requirement of a building and the water bonuses below cannot
    # disagree with this row about whether the city has water at all.
    var water_access := get_city_water_access()
    var city_water := water_access != ""
    if city_water:
        effects.append({
            "group": "environment",
            "icon": "water_chain.png",
            "name": tr("Fresh water"),
            "value": tr("direct access") if water_access == "direct" \
                    else tr("by a chain of conductors"),
            "source": "",
        })

    # Environmental bonuses depend on the city's water supply and built recipients.
    # Resolve the profession per resident: a legendary worker can make a building
    # eligible for a different trade's water bonus. The effects list is still
    # deduplicated by building and profession, not by one building index.
    var listed := {}
    var townsfolk = _get_townsfolk()
    for i in range(city_built_buildings.size()):
        var bld = city_built_buildings[i]
        var building_id := str(bld.get("id", ""))
        if building_id == "":
            continue
        var profession := GameData.get_profession_for_building(building_id)
        if townsfolk and townsfolk.has_townsfolk(i):
            var resident_profession: String = townsfolk.get_profession(i)
            if not resident_profession.is_empty():
                profession = resident_profession
        var effect_key := building_id + "|" + profession
        if listed.has(effect_key):
            continue
        listed[effect_key] = true
        for row in get_water_production_modifiers(building_id, true, city_water, profession):
            effects.append({
                "group": "environment",
                "icon": "water_chain.png",
                "name": GameData.get_building_display_name(building_id),
                "value": "+%d%%" % int(round(
                        (float(row.get("multiplier", 1.0)) - 1.0) * 100.0)),
                "source": str(row.get("bonus", "")),
            })

    for mod in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := String(mod.get("tech_id", ""))
        var icon := String(mod.get("icon", ""))
        if tech_id == "" or icon == "" or not is_tech_unlocked(tech_id):
            continue
        if tech_id == "assaying" and currency_mode == CURRENCY_PAPER:
            continue
        effects.append({
            "group": "technologies",
            "icon": icon,
            "name": String(mod.get("name", "")),
            "value": "",
            "source": get_tech_name(tech_id),
        })

    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id := String(tm.get("tech_id", ""))
        var grants: Dictionary = tm.get("building_production_slots", {})
        if grants.is_empty() or not is_tech_unlocked(tech_id):
            continue
        var recipients_by_slots := {}
        for building_id in grants:
            if GameData.get_building_data(str(building_id)).is_empty():
                continue
            var slots := int(grants[building_id])
            if not recipients_by_slots.has(slots):
                recipients_by_slots[slots] = []
            recipients_by_slots[slots].append(GameData.get_building_display_name(str(building_id)))
        for slots in recipients_by_slots:
            effects.append({
                "group": "technologies",
                "icon": ICON_PRODUCTION_SLOT,
                "name": "%s: %s" % [", ".join(recipients_by_slots[slots]),
                        tr("+%d production slot") % slots],
                "value": "",
                "source": get_tech_name(tech_id),
            })

    # The specializations of the city. Only the numbers come here: a branch may also give a building,
    # a recipe or a mechanic, and those lines belong to the tab "Specialization".
    for spec in get_chosen_specializations():
        for bonus in spec.get("bonuses", []):
            if not (bonus is Dictionary):
                continue
            var bonus_type := str(bonus.get("type", ""))
            var share := float(bonus.get("value", 0.0))
            if bonus_type == "" or absf(share) <= 0.0001:
                continue
            effects.append({
                "group": "specializations",
                "icon": str(spec.get("icon", "")),
                "name": format_specialization_bonus_record(bonus),
                "value": "",
                "source": get_specialization_full_name(spec),
            })

    # The ranks earned in the making of a good. They belong to the good itself, and reach every
    # building that makes it, so they are not mixed into the bonuses of a building or a branch.
    var mastery := _mastery_manager()
    if mastery != null:
        for record in mastery.mastery_records():
            effects.append({
                "group": "mastery",
                "icon": "production_bonus.png",
                "name": tr("%s production mastery") % str(record.get("product_name", "")),
                "value": "+%s" % str(record.get("stars", "")),
                "source": tr("Rank %d") % int(record.get("rank", 0)),
            })

    return effects

# Is the improvement unlocked for the player (by the unlock_tech field of the improvement itself).
func is_improvement_unlocked(imp_id: String) -> bool:
    if imp_id == null or imp_id == "":
        return true
    var imp_data = GameData.improvements.get(imp_id, {})
    var required_tech = imp_data.get("unlock_tech", "")
    if required_tech != "":
        return is_tech_unlocked(required_tech)
    return true

# Returns the id of the technology that unlocks the specified improvement (for the context menu).
func get_improvement_unlock_tech(imp_id: String) -> String:
    var imp_data = GameData.improvements.get(imp_id, {})
    return imp_data.get("unlock_tech", "")

    # Assembles the messages about the resources revealed by the learned technology.
    # It is called after the completion of the research of a technology.
    #
    # The new model (see docs.md, "tech_reveal: hidden resources"):
    #   - All the resources spawn on the map from the very start (map_generator.gd).
    #   - tech_required gates the construction of the improvement (as before).
    #   - tech_reveal gates the visibility of the resource itself on the map.
    #   - This function enumerates the resources for which tech_reveal == tech_id,
    #     and for each one assembles a message:
    #       * the resource is on the map          → "The scholars have estimated: <X> has been found."
    #       * the resource is not on the map       → "It seems that <X> is absent in your region."
    #   - The function does NOT deal with the placement on the map: all the resources are already there
    #     from the moment of the generation of the map.
    #
    # The guarantee "1 metal in the starting Ring + Region" is provided separately
    # in main_map._initialize_map through MapHelpers.ensure_minimum_resource.
    # It returns an array of the messages for the popup of the technology.
    # We collect the kinds of the resources REVEALED by this technology (tech_reveal).
    # If a resource has no tech_reveal — it is visible at once and this function does not
    # mention it; if tech_reveal is present, but does not coincide with tech_id,
    # the resource is still hidden and we do not report it either.
func spawn_resource_on_tech_research(tech_id: String) -> Array:
    var messages = []
    if Engine.is_editor_hint():
        return messages
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null:
        return messages
    var tile_data = main_map.tile_data

    # We collect the kinds of the resources REVEALED by this technology (tech_reveal).
    # If a resource has no tech_reveal — it is visible at once and this function does not
    # mention it; if tech_reveal is present, but does not coincide with tech_id,
    # the resource is still hidden and we do not report it either.
    for res_id in GameData.raw_resources:
        var data = GameData.raw_resources[res_id]
        var reveal_tech: String = data.get("tech_reveal", "")
        if reveal_tech != tech_id:
            continue
        var res_name: String = GameData.get_product_name(res_id)
        if _is_resource_on_map(tile_data, res_id):
            messages.append(tr("Scholars estimate: your region may contain %s.") % res_name)
        else:
            messages.append(tr("It seems your region has no %s.") % res_name)
    return messages

# Checks whether there is at least one hex with the specified resource on the map.
func _is_resource_on_map(tile_data: Array, res_id: String) -> bool:
    for row in tile_data:
        for tile in row:
            if tile.get("resource", null) == res_id:
                return true
    return false

# Checks whether at least one resource REVEALED is present on the map
# specified by the technology (tech_reveal == tech_id).
func _tech_has_resource_on_map(tile_data: Array, tech_id: String) -> bool:
    for row in tile_data:
        for tile in row:
            var res_id = tile.get("resource", null)
            if res_id == null:
                continue
            var data = GameData.raw_resources.get(res_id, {})
            if data.get("tech_reveal", "") == tech_id:
                return true
    return false

# It is called on the loading of a save: for the already learned technologies
# it guarantees that the resources opened by them are displayed correctly.
# In the new model (all the resources are already on the map) this is essentially a no-op: if
# the resource with tech_reveal == tech_id is on the map (and normally it is),
# the function does nothing. If the save is old and the resource is absent from the map,
# we do not spawn a new one either — the old saves with a damaged map
# the user fixes himself (or starts a new game).
func ensure_tech_resources_spawned():
    if Engine.is_editor_hint():
        return
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null:
        return
    var tile_data = main_map.tile_data
    for tech_id in unlocked_technologies:
        # There is already a resource on the map, revealed by this technology — ok.
        if _tech_has_resource_on_map(tile_data, tech_id):
            continue
        # Just in case we run the function (it will form the "is absent"
        # messages, but in the HUD they will not go — we discard them right away).
        spawn_resource_on_tech_research(tech_id)

# Checks the availability of the product (including the technologies, the improvements and the buildings).
func _is_product_available(product_id: String) -> bool:
    var product_data = GameData.products.get(product_id, {})
    # The check of the technology
    var required_tech = product_data.get("unlock_tech", "")
    if required_tech != "" and not is_tech_unlocked(required_tech):
        return false

    # The check of the improvement (on the map)
    var required_improvement = product_data.get("unlock_improvement", "")
    if required_improvement != "" and not _has_improvement(required_improvement):
        return false

    # The check of the building (in the city)
    var required_building = product_data.get("unlock_building", "")
    if required_building != "" and not _has_building(required_building):
        return false

    return true

func _has_improvement(improvement_id: String) -> bool:
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if not main_map:
        return false
    # The whole map: an outpost outside the Region is the same improvement of the city.
    for row in range(main_map.map_rows):
        for col in range(main_map.map_cols):
            var tile = main_map.get_tile_data(row, col)
            if tile and tile.get("improvement") == improvement_id:
                return true
    return false

func _has_building(building_id: String) -> bool:
    for bld in city_built_buildings:
        if bld.get("id") == building_id:
            return true
    return false

# --- THE UPGRADES OF THE BUILDINGS ---
# A building can have one or several improved versions: the field "upgrades_into" in
# buildings.json holds an id or an array of ids (for example, hand_mill ->
# [animal_mill, water_mill, windmill]). The upgrade is an ordinary build in the common pool
# of the labour (build_manager), but during it the building continues to work as usual,
# and on the completion it is replaced by the chosen version with the transfer of the settings
# (the recipes of the slots, the priority of the quality; the worker remains bound to the index of the
# building, therefore the state "working/paused" is transferred by itself).
# Returns the declared ids of the improved versions in the order of the data.
func get_building_upgrade_targets(building_id: String) -> Array:
    for b in GameData.buildings:
        if b.get("id", "") == building_id:
            var field = b.get("upgrades_into", "")
            if field is Array:
                var ids: Array = []
                for item in field:
                    var id := String(item)
                    if id != "" and not ids.has(id):
                        ids.append(id)
                return ids
            var single := String(field)
            return [single] if single != "" else []
    return []

# The first declared target, for the callers that address one id. Buildings with a single
# upgrade have exactly one; a branching building keeps the order of its data.
func get_building_upgrade_target(building_id: String) -> String:
    var ids := get_building_upgrade_targets(building_id)
    return ids[0] if not ids.is_empty() else ""

# The targets that exist in the data and whose technologies are researched. The choice
# window offers only these: an upgrade locked behind an unresearched technology is not shown.
func get_unlocked_building_upgrade_targets(building_id: String) -> Array:
    var ids: Array = []
    for item in get_building_upgrade_targets(building_id):
        var id := String(item)
        if GameData.get_building_data(id).is_empty():
            continue
        if not is_building_unlocked(id):
            continue
        ids.append(id)
    return ids

# The available upgrades of a built building, with the records of the improved versions.
func get_available_building_upgrades(idx: int) -> Array:
    if idx < 0 or idx >= city_built_buildings.size():
        return []
    var from_id: String = city_built_buildings[idx].get("id", "")
    var options: Array = []
    for item in get_unlocked_building_upgrade_targets(from_id):
        var id := String(item)
        if not _can_keep_legendary_resident(idx, from_id, id):
            continue
        options.append({"id": id, "data": GameData.get_building_data(id)})
    return options

# The id-only form used by the building panel. Keep this separate from the
# record-bearing API above: the panel already resolves each id through
# GameData, and using one filtered source prevents it from offering an upgrade
# that CityData would reject because of the current legendary resident.
func get_available_building_upgrade_ids(idx: int) -> Array:
    var ids: Array = []
    for option in get_available_building_upgrades(idx):
        if option is Dictionary and not str(option.get("id", "")).is_empty():
            ids.append(str(option["id"]))
    return ids

# An upgrade changes the workplace at the same building index. A legendary
# resident may remain only when the improved building is one of their declared
# workplaces and their record permits that change.
func _can_keep_legendary_resident(idx: int, from_id: String, target_id: String) -> bool:
    var tm = _get_townsfolk()
    if tm == null or not tm.has_townsfolk(idx) or not tm.is_legendary(idx):
        return true
    var person: Dictionary = tm.get_legendary_person(idx)
    if person.is_empty() or not (target_id in GameData.get_legendary_person_buildings(person)):
        return false
    return bool(person.get("reassignable", false)) or from_id == target_id

# Returns the data of the going upgrade of the building by its index in the city
# (an empty dictionary, if the upgrade is not going). It proxies the request into build_manager,
# where all the active builds are stored.
func get_building_upgrade_data(idx: int) -> Dictionary:
    if Engine.is_editor_hint():
        return {}
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null or not main_map.has_node("BuildManager"):
        return {}
    var bm = main_map.get_node("BuildManager")
    return bm.get_building_upgrade_by_index(idx)

# Can the upgrade of the building under the index idx be started:
# - the building declares at least one improved version (upgrades_into);
# - at least one of them is unlocked by a technology;
# - the upgrade of this building is not going yet.
func can_upgrade_building(idx: int) -> bool:
    if idx < 0 or idx >= city_built_buildings.size():
        return false
    var from_id: String = city_built_buildings[idx].get("id", "")
    if from_id == "":
        return false
    if get_available_building_upgrades(idx).is_empty():
        return false
    if not get_building_upgrade_data(idx).is_empty():
        return false
    return true

# Starts the upgrade of the building under the index idx. upgrade_to selects one of the
# declared improved versions; when it is empty the first unlocked one is used (the choice
# window of the building panel passes the id explicitly). It atomically writes off the
# additional_cost of the improved version and registers the build of the upgrade in build_manager
# (or completes it instantly, if work_cost == 0 or "Ignore building requirements" is enabled).
# Returns { "ok": bool, "reason": String } for the UI.
func start_building_upgrade(idx: int, upgrade_to: String = "") -> Dictionary:
    if idx < 0 or idx >= city_built_buildings.size():
        return {"ok": false, "reason": tr("Building not found")}
    var from_id: String = city_built_buildings[idx].get("id", "")
    var declared: Array = get_building_upgrade_targets(from_id)
    if declared.is_empty():
        return {"ok": false, "reason": tr("This building has no improved version")}
    if upgrade_to == "":
        var unlocked: Array = get_unlocked_building_upgrade_targets(from_id)
        var allowed: Array = []
        for item in unlocked:
            if _can_keep_legendary_resident(idx, from_id, String(item)):
                allowed.append(item)
        if allowed.is_empty():
            if unlocked.is_empty():
                return {"ok": false, "reason": tr("Research the technology that unlocks an improved version first")}
            return {"ok": false, "reason": tr("The legendary resident cannot work in the improved building")}
        upgrade_to = String(allowed[0])
    elif not declared.has(upgrade_to):
        return {"ok": false, "reason": tr("This building has no such upgrade")}

    var upgrade_data = GameData.get_building_data(upgrade_to)
    if upgrade_data.is_empty():
        return {"ok": false, "reason": tr("Improved building version not found")}
    if not _can_keep_legendary_resident(idx, from_id, upgrade_to):
        return {"ok": false, "reason": tr("The legendary resident cannot work in the improved building")}

    # The improved version must be unlocked by a technology.
    if not is_building_unlocked(upgrade_to):
        return {"ok": false, "reason": tr("Research the technology that unlocks \"%s\" first") % upgrade_data.get("name", upgrade_to)}

    # The additional conditions of the improved version (additional_req).
    var additional_req_check = check_building_additional_req(upgrade_to)
    if not additional_req_check["ok"]:
        return {"ok": false, "reason": additional_req_check["reason"]}

    var main_map = get_tree().root.find_child("MainMap", true, false)
    var bm = main_map.get_node("BuildManager") if main_map and main_map.has_node("BuildManager") else null
    if bm == null:
        return {"ok": false, "reason": tr("Construction manager unavailable")}

    # The upgrade of this building is already going — a repeated start is impossible.
    if not bm.get_building_upgrade_by_index(idx).is_empty():
        return {"ok": false, "reason": tr("This building is already being upgraded")}

    # The upgrade waits for the resume of the simulation while the active pause is on.
    # The intercept is placed BEFORE the write-off of the materials, so that a queued
    # upgrade spends nothing and its cancellation needs no refund.
    var _ap := _get_active_pause()
    var _upgrade_key := "upgrade:" + str(idx)
    if _ap != null:
        if _ap.has_pending_key(_upgrade_key):
            return {"ok": false, "reason": tr("This building is already being upgraded")}
        if _ap.intercept({
                "key": _upgrade_key,
                "subject": str(idx),
                "label": str(upgrade_data.get("name", upgrade_to)),
                "row": -1,
                "col": -1,
                "bar_color": UI_THEME.color("info"),
                "bar_offset": 10,
                "execute": func(): start_building_upgrade(idx, upgrade_to),
        }):
            emit_signal("city_updated")
            return {"ok": true, "reason": ""}

    # The limit of the simultaneous builds: one site per builder for the buildings
    # the builders raise, the number of citizens otherwise. Checked BEFORE the
    # write-off of the materials.
    var work_cost = upgrade_data.get("work_cost", 0)
    if work_cost > 0 and not ignore_build_requirements:
        if is_builder_built(upgrade_to):
            if get_builder_worker_count() <= 0:
                return {"ok": false, "reason": tr("No builders: staff a Builder's Yard before building")}
            if bm.get_builder_pool_active_count() >= get_builder_worker_count():
                return {"ok": false, "reason": tr("You can build or upgrade no more than %d buildings at once (limit = number of builders)") % get_builder_worker_count()}
        elif bm.get_total_active_builds() >= total_population:
            return {"ok": false, "reason": tr("You can build or upgrade no more than %d buildings at once (limit = number of citizens)") % total_population}

    # We atomically write off the additional_cost of the improved version (with the debug
    # flag enabled the materials are not checked and not written off).
    var cost_check = consume_additional_cost(upgrade_data)
    if not cost_check["ok"]:
        var missing_names = []
        for m in cost_check.get("missing", []):
            missing_names.append(GameData.format_resource_name(str(m)))
        return {"ok": false, "reason": tr("Missing: ") + ", ".join(missing_names)}

    var build_key = bm.start_building_upgrade(idx, from_id, upgrade_to)
    if build_key == "":
        # The instant completion (work_cost == 0 / the debug flag): the signal
        # building_upgrade_completed has already been emitted, main_map will handle it
        # and call complete_building_upgrade.
        emit_signal("city_updated")
        return {"ok": true, "reason": ""}

    emit_signal("building_upgrade_started", idx, upgrade_to, build_key)
    emit_signal("city_updated")
    return {"ok": true, "reason": ""}

# Completes the upgrade: it replaces the building under the index idx with the improved version
# with the transfer of the settings. It is called from main_map._on_building_upgrade_completed
# (the signal build_manager.building_upgrade_completed) or directly on
# an instant upgrade. It returns true on success.
func complete_building_upgrade(idx: int, upgrade_to: String) -> bool:
    if idx < 0 or idx >= city_built_buildings.size():
        return false
    var old_bld = city_built_buildings[idx]
    var from_id: String = old_bld.get("id", "")
    if from_id == "" or not get_building_upgrade_targets(from_id).has(upgrade_to):
        return false
    if not _can_keep_legendary_resident(idx, from_id, upgrade_to):
        return false

    # The settings of the old version: the selected recipes of the slots and the priority of the quality.
    var old_slots: Array = old_bld.get("slots", [])
    var priority: String = old_bld.get("quality_priority", GameData.get_quality_priority_default())

    # The data of the improved version: the number of the slots and the default recipes.
    var new_bdata = null
    for b in GameData.buildings:
        if b.get("id", "") == upgrade_to:
            new_bdata = b
            break
    var slot_count := 1
    var default_recipes: Array = []
    if new_bdata:
        slot_count = get_production_slot_count(upgrade_to)
        default_recipes = new_bdata.get("default_recipes", [])

    # The transfer of the recipes: a recipe which is executable in the new version is preserved;
    # the unsuitable ones (for example, the manual grinding of the grain on the upgrade to the mill
    # with the animal traction) are replaced by the default recipe of the new version or by "Empty".
    var new_slots: Array = []
    for i in range(slot_count):
        var selected_id: String = old_slots[i] if i < old_slots.size() else ""
        if selected_id == "" or selected_id == "empty":
            # An empty slot remains empty — the choice of the player is preserved.
            new_slots.append("empty")
        elif can_craft_in(selected_id, upgrade_to):
            new_slots.append(selected_id)
        else:
            if i < default_recipes.size():
                new_slots.append(default_recipes[i])
            else:
                new_slots.append("empty")

    # The state "working/paused" is transferred by itself: the worker is bound
    # to the index of the building (townsfolk_manager), and the index does not change.
    city_built_buildings[idx] = {
        "id": upgrade_to,
        "slots": new_slots,
        "quality_priority": priority
    }
    emit_signal("city_updated")
    return true

# Writes off the additional_cost of the building from the storage. It supports both forms of the field
# (an object and an array of batches with the AND logic) and the group keys (@xxx) — for them
# the write-off is distributed over the members of the group, as in the recipes.
# Atomically: if at least one batch is not enough — NOTHING is written off.
# It returns { "ok": true } on success, or { "ok": false, "missing": [the names...] }.
func consume_additional_cost(bdata: Dictionary) -> Dictionary:
    # Debug: with "Ignore building requirements" enabled
    # the additional materials are not checked and not written off.
    if ignore_build_requirements:
        return {"ok": true}
    if not bdata.has("additional_cost"):
        return {"ok": true}
    var bundles = GameData.parse_additional_cost(bdata["additional_cost"])
    if bundles.is_empty():
        return {"ok": true}

    # The first pass: we check that there is enough of everything, and we assemble the plan of the write-off
    # [{ "prod_id": amount, ... }, ...] — by the plan for each batch.
    var plan: Array = []
    var missing: Array = []
    for bundle in bundles:
        var bundle_plan: Dictionary = {}
        for res_id in bundle:
            var required: int = int(bundle[res_id])
            if required <= 0:
                continue
            if GameData.is_group_key(res_id):
                var group_key = res_id.trim_prefix("@")
                # The key of the "@"-group is always the id from the registry of data/product_groups/.
                var group_products = GameData.product_groups.get(group_key, [])
                if group_products.is_empty():
                    missing.append(res_id)
                    continue
                var total_available := 0
                for prod in group_products:
                    total_available += city_storage.get(prod, 0)
                if total_available < required:
                    missing.append(res_id)
                    continue
                # We assemble how much from where to take (greedily by the list of the group)
                var remaining = required
                for prod in group_products:
                    var available = city_storage.get(prod, 0)
                    if available <= 0:
                        continue
                    var take = min(available, remaining)
                    if take > 0:
                        bundle_plan[prod] = bundle_plan.get(prod, 0) + take
                        remaining -= take
                        if remaining <= 0:
                            break
            else:
                if city_storage.get(res_id, 0) < required:
                    missing.append(res_id)
                    continue
                bundle_plan[res_id] = bundle_plan.get(res_id, 0) + required
        plan.append(bundle_plan)

    if not missing.is_empty():
        return {"ok": false, "missing": missing}

    # The second pass: everything is checked — we write off. The priority of the quality is as
    # in the recipes (by default "best").
    var priority = GameData.get_quality_priority_default()
    for bundle_plan in plan:
        for prod in bundle_plan:
            var amount: int = int(bundle_plan[prod])
            remove_from_storage(prod, amount, priority)
            consumption_rates[prod] = consumption_rates.get(prod, 0) + amount
    return {"ok": true}

func request_build(building_id: String) -> bool:
    if Engine.is_editor_hint():
        return false
    var bdata = null
    for b in GameData.buildings:
        if b["id"] == building_id:
            bdata = b
            break
    if not bdata:
        return false
    # The building must be unlocked by a learned technology
    if not is_building_unlocked(building_id):
        print("The building is unavailable: ", bdata.get("name", building_id))
        return false
    var additional_req_check = check_building_additional_req(building_id)
    if not additional_req_check["ok"]:
        print("The condition for the construction is not met ",
            bdata.get("name", building_id), ": ", additional_req_check["reason"])
        return false
    # The construction waits for the resume of the simulation while the active pause
    # is on. The intercept is placed BEFORE the write-off of the materials: a queued
    # building costs nothing, therefore cancelling it returns the storage as it was
    # without a single line of refund code.
    var _ap := _get_active_pause()
    var _build_key := "building:" + building_id
    if _ap != null:
        if _ap.has_pending_key(_build_key):
            emit_signal("research_error", tr("Construction already in progress: %s") % str(bdata.get("name", building_id)), 1)
            return false
        if _ap.intercept({
                "key": _build_key,
                "subject": building_id,
                "label": str(bdata.get("name", building_id)),
                "row": -1,
                "col": -1,
                "bar_color": UI_THEME.color("info"),
                "bar_offset": 10,
                "execute": func(): request_build(building_id),
        }):
            emit_signal("city_updated")
            return true
    # We write off the additional_cost (if there is one) — atomically, before the start of the build.
    # It supports the array of batches (the AND logic) and the group keys (@xxx).
    var cost_check = consume_additional_cost(bdata)
    if not cost_check["ok"]:
        print("There are not enough resources for the construction ", bdata.get("name", building_id), ": ", cost_check.get("missing", []))
        return false
    var work_cost = bdata.get("work_cost", 0)
    # The limit of the simultaneous builds: one site per staffed builder for the
    # buildings the builders raise, the number of citizens for the rest. With
    # "Ignore building requirements" enabled the limit does not apply — the
    # buildings are built instantly and do not enter the queue of the builds.
    if work_cost > 0 and not ignore_build_requirements:
        var main_map_node = get_tree().root.find_child("MainMap", true, false)
        var bm = main_map_node.get_node("BuildManager") if main_map_node and main_map_node.has_node("BuildManager") else null
        if is_builder_built(building_id):
            if get_builder_worker_count() <= 0:
                print("No builders: a staffed Builder's Yard is needed to build")
                return false
            var builder_active = building_construction.size()
            if bm:
                builder_active = bm.get_builder_pool_active_count()
            if builder_active >= get_builder_worker_count():
                print("At most %d buildings can be built at the same time (the limit = the number of builders)" % get_builder_worker_count())
                return false
        else:
            var total_active = building_construction.size()
            if bm:
                total_active = bm.get_total_active_builds()
            if total_active >= total_population:
                print("At most %d buildings or improvements can be built at the same time (the limit = the number of the citizens)" % total_population)
                return false
    # The construction of the buildings now requires the labour, and not the food. With
    # "Ignore building requirements" enabled even the buildings with work_cost > 0
    # are built instantly (the flag CityData.ignore_build_requirements).
    if work_cost <= 0 or ignore_build_requirements:
        # If the cost is 0 (for example, a hand mill), we build instantly
        city_built_buildings.append({"id": building_id, "slots": _auto_assign_slots(building_id)})

        # We automatically assign a citizen to the new building, if there are free ones
        var townsfolk_map = get_tree().root.find_child("MainMap", true, false)
        if townsfolk_map and townsfolk_map.has_node("TownsfolkManager"):
            var tm = townsfolk_map.get_node("TownsfolkManager")
            tm.assign_townsfolk()

        emit_signal("city_updated")
        return true

    # For the buildings with work_cost > 0 we start the build through build_manager
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map and main_map.has_node("BuildManager"):
        var bm = main_map.get_node("BuildManager")
        var build_key = bm.start_building_build(building_id)
        if build_key != "":
            # We store the build in a separate dictionary, the building will appear in the city only after the completion
            building_construction[build_key] = {
                "building_id": building_id,
                "build_key": build_key,
                "slots": _auto_assign_slots(building_id)
            }
            emit_signal("building_construction_started", building_id, build_key)
            emit_signal("city_updated")
            return true
        return false

    # If build_manager is unavailable, we build instantly (fallback)
    city_built_buildings.append({"id": building_id, "slots": _auto_assign_slots(building_id)})
    if main_map and main_map.has_node("TownsfolkManager"):
        var tm2 = main_map.get_node("TownsfolkManager")
        tm2.assign_townsfolk()
    emit_signal("city_updated")
    return true

func get_production_slot_count(building_id: String) -> int:
    var building: Dictionary = GameData.get_building_data(building_id)
    if building.is_empty():
        return 0
    var count := int(building.get("production_slots", 1))
    for tm in GameData.modifiers.get("tech_modifiers", []):
        if not is_tech_unlocked(str(tm.get("tech_id", ""))):
            continue
        count += int(tm.get("building_production_slots", {}).get(building_id, 0))
    # Mixed mode keeps the ordinary coin-production slot and adds one virtual
    # paper-credit slot. Paper-only and Coins-only retain the base capacity.
    if building_id == "mint" and currency_mode == CURRENCY_MIXED \
            and is_tech_unlocked(PAPER_MONEY_TECH):
        count += 1
    return count

# A technology researched mid-game grants its slots to the buildings already
# standing and to the ones still under construction: their slot arrays were
# sized before the grant. A granted slot starts empty — the recipe is the
# player's choice.
func sync_production_slots() -> void:
    var changed := false
    for bld in city_built_buildings:
        changed = _fit_slots_to_capacity(bld, str(bld.get("id", ""))) or changed
    for build_key in building_construction:
        var rec: Dictionary = building_construction[build_key]
        changed = _fit_slots_to_capacity(rec, str(rec.get("building_id", ""))) or changed
    if changed:
        emit_signal("city_updated")

func _fit_slots_to_capacity(record: Dictionary, building_id: String) -> bool:
    var slots: Array = record.get("slots", [])
    var want := get_production_slot_count(building_id)
    # Mint layouts depend on both capacity and mode. Reconcile them even when
    # the array already has the requested size, so a second slot cannot survive
    # a return to Coins-only mode.
    if building_id == "mint":
        var compact := _normalize_mint_slots(slots, want)
        if compact == slots:
            return false
        record["slots"] = compact
        record["slot_containers"] = []
        return true
    if slots.size() >= want:
        return false
    while slots.size() < want:
        slots.append("empty")
    record["slots"] = slots
    return true

# Coins-only saves normally need no reconciliation. A second slot, a misplaced
# recipe, or a duplicate currency recipe still requires the normalizer; Paper
# and Mixed always check their mode-specific layout.
func _should_normalize_mint_slots(old_slots: Array) -> bool:
    if currency_mode != CURRENCY_COINS:
        return true
    if old_slots.size() > get_production_slot_count("mint"):
        return true
    var coin_seen := false
    for i in range(old_slots.size()):
        var kind := _mint_slot_recipe_kind(str(old_slots[i]))
        if kind == "empty":
            continue
        if kind == "paper":
            return true
        if kind == "coin":
            if coin_seen or i != 0:
                return true
            coin_seen = true
        elif i < 2:
            return true
    return false

# Normalizes the Mint slots for the active mode. At most one coin and one paper
# recipe survive, in their mode-specific positions. Explicit empty choices are
# preserved; a newly introduced slot receives its ordinary default recipe.
func _normalize_mint_slots(old_slots: Array, want: int) -> Array:
    if want <= 0:
        return []
    var coin_recipe := ""
    var paper_recipe := ""
    var other_recipes: Array = []
    for value in old_slots:
        var recipe_id := str(value)
        if recipe_id.is_empty() or recipe_id == "empty":
            continue
        if is_coin_strike_recipe(recipe_id):
            if coin_recipe.is_empty():
                coin_recipe = recipe_id
        elif _base_recipe_id(recipe_id) == PAPER_MONEY_RECIPE:
            if paper_recipe.is_empty():
                paper_recipe = recipe_id
        else:
            other_recipes.append(recipe_id)

    var result: Array = []
    var coin_used := false
    var paper_used := false
    var other_index := 0
    for slot_idx in range(want):
        var value := "empty"
        var required_kind := ""
        if slot_idx == 0:
            required_kind = "paper" if currency_mode == CURRENCY_PAPER else "coin"
        elif slot_idx == 1 and currency_mode == CURRENCY_MIXED:
            required_kind = "paper"

        if required_kind == "coin" and not coin_used and not coin_recipe.is_empty() \
                and currency_recipe_allowed(coin_recipe, "mint"):
            value = coin_recipe
            coin_used = true
        elif required_kind == "paper" and not paper_used and not paper_recipe.is_empty() \
                and currency_recipe_allowed(paper_recipe, "mint"):
            value = paper_recipe
            paper_used = true
        elif not required_kind.is_empty():
            if slot_idx >= old_slots.size():
                value = _default_mint_recipe(slot_idx)
            else:
                var old_value := str(old_slots[slot_idx])
                if old_value.is_empty() or old_value == "empty":
                    # An empty slot is a player choice, not a missing recipe
                    # that should be replaced during a save or a mode change.
                    value = "empty"
                else:
                    value = _default_mint_recipe(slot_idx)
        elif slot_idx >= 2 and other_index < other_recipes.size():
            # Extra slots granted by a mod can retain ordinary recipes, but not
            # another coin or paper recipe.
            value = other_recipes[other_index]
            other_index += 1
        result.append(value)
    return result

# Applies a mode change (and restores it from a save) to standing and queued
# Mints. Container progress belongs to a recipe/slot pair, so a changed layout
# starts with fresh containers rather than attaching progress to another recipe.
func _sync_currency_slots() -> void:
    for bld in city_built_buildings:
        if str(bld.get("id", "")) != "mint":
            continue
        var old_slots: Array = bld.get("slots", [])
        if not _should_normalize_mint_slots(old_slots):
            continue
        var normalized := _normalize_mint_slots(old_slots, get_production_slot_count("mint"))
        if normalized != old_slots:
            bld["slots"] = normalized
            bld["slot_containers"] = []
    for build_key in building_construction:
        var rec: Dictionary = building_construction[build_key]
        if str(rec.get("building_id", "")) != "mint":
            continue
        var old_slots: Array = rec.get("slots", [])
        if not _should_normalize_mint_slots(old_slots):
            continue
        var normalized := _normalize_mint_slots(old_slots, get_production_slot_count("mint"))
        if normalized != old_slots:
            rec["slots"] = normalized
            rec["slot_containers"] = []

# The auto-assignment of the recipes to the slots on the construction of the building:
# 1. We take the default_recipes of the building
# 2. We assign them to the slots in order, without a repetition
# 3. If there are more slots than the recipes — the rest get "empty"
# 4. If there are more recipes than the slots — the extra ones simply do not fit
func _auto_assign_slots(building_id: String) -> Array:
    var result = []
    var bdata = null
    for b in GameData.buildings:
        if b["id"] == building_id:
            bdata = b
            break
    if not bdata:
        return result

    var slot_count = get_production_slot_count(building_id)
    var default_recipes = bdata.get("default_recipes", [])
    if building_id == "mint":
        return _normalize_mint_slots(default_recipes, slot_count)

    for i in range(slot_count):
        if i < default_recipes.size():
            result.append(default_recipes[i])
        else:
            result.append("empty")
    return result

# Returns true, if all the slots of the building are empty (the recipe "Empty" or "").
# It is used for the display of the status "idle".
func are_all_slots_empty(b_index: int) -> bool:
    if b_index < 0 or b_index >= city_built_buildings.size():
        return false
    var bld = city_built_buildings[b_index]
    var slots = bld.get("slots", [])
    if slots.is_empty():
        return false
    var building_id := str(bld.get("id", ""))
    for recipe_id in slots:
        if recipe_id == "" or recipe_id == "empty":
            continue
        if not currency_recipe_allowed(str(recipe_id), building_id):
            continue
        return false
    return true

# Checks whether the recipe can be executed in the specified building.
# produced_in supports an array of values; "*" means "in any building" (the empty recipe).
func can_craft_in(craft_id: String, building_id: String) -> bool:
    if GameData.get_building_data(building_id).is_empty():
        return false

    # get_craft_by_id resolves an id with the additional ingredient to the base recipe, so that
    # an upgraded building keeps a recipe with an addition whose base it still accepts.
    var recipe := get_craft_by_id(craft_id)
    if recipe.is_empty():
        return false
    if not currency_recipe_allowed(str(recipe.get("id", craft_id)), building_id):
        return false

    var produced_in = recipe.get("produced_in", [])
    # The backward compatibility: if produced_in is a string, we bring it to an array
    if produced_in is String:
        produced_in = [produced_in]

    if building_id in produced_in:
        return true
    if "*" in produced_in:
        return true
    return false

# Whether a recipe is an entertainment pass, as declared by the optional "entertainment" flag.
func _is_entertainment_recipe(recipe_id: String) -> bool:
    var recipe := GameData.get_craft(recipe_id)
    return bool(recipe.get("entertainment", false))

# The entertainment a working recipe yields, taken from its display_result. The material
# recipes of the art workshop declare two, the costless "entertainment" one.
func _entertainment_recipe_yield(recipe_id: String) -> float:
    var recipe := GameData.get_craft(recipe_id)
    var declared := float(recipe.get("display_result", {}).get("entertainment", 0))
    return declared

func add_animal(animal_id: String):
    if Engine.is_editor_hint():
        return
    register_domesticated_resource(animal_id)

# Registers the species among the domesticated ones. Returns true, if the species
# was NOT in the list before the call — the caller (the completion of the build on a
# natural herd) uses it to grant the first seed heads.
func register_domesticated_resource(res_id: String) -> bool:
    if Engine.is_editor_hint() or not GameData.raw_resources.has(res_id):
        return false
    if not MapHelpers.can_breed_resource(res_id):
        return false
    if MapHelpers.get_improvements_for_resource(res_id).is_empty():
        return false
    if not (res_id in domesticated_resources):
        domesticated_resources.append(res_id)
        return true
    return false

func add_plant(plant_id: String):
    if Engine.is_editor_hint():
        return
    register_domesticated_resource(plant_id)

# --- The livestock: the seed herd for the breeding ---
#
# The breeding of a herd on an empty hex takes livestock_breeding_cost heads of the
# live product of the species from the storage (data/game_balance.json). Species
# without a live product (the plants, the bees) breed without a seed herd.

func livestock_breeding_cost() -> int:
    return int(GameData.game_balance.get("livestock_breeding_cost", 5))

func has_livestock_for(res_id: String) -> bool:
    var live_pid := GameData.live_product_of(res_id)
    if live_pid == "":
        return true
    return get_storage_amount(live_pid) >= livestock_breeding_cost()

func take_livestock_for(res_id: String) -> bool:
    var live_pid := GameData.live_product_of(res_id)
    if live_pid == "":
        return true
    var cost := livestock_breeding_cost()
    if get_storage_amount(live_pid) < cost:
        return false
    remove_from_storage(live_pid, cost)
    return true

func return_livestock_for(res_id: String) -> void:
    var live_pid := GameData.live_product_of(res_id)
    if live_pid == "":
        return
    add_to_storage(live_pid, livestock_breeding_cost())

func is_product_available(product_id: String) -> bool:
    return _is_product_available(product_id)

# --- THE WATER AND TECHNOLOGY PRODUCTION BONUSES -------------------------------
#
# ONE bonus mechanic for TWO kinds of producers: an improvement on the map and a
# building in the city. Every record of data/modifiers.json carries two id maps —
# production_multiplier for improvements and building_production_multiplier for
# buildings — and the resolvers below read the one matching the caller.
#
# The records of data/modifiers.json are of two kinds: the blocks (a source that
# is not a technology — the water as a material) and the records of
# "tech_modifiers" (the effect of a technology). A block needs the fresh water;
# a technology record needs its technology, and a record marked "requires_water"
# needs the fresh water as well — the water-driven machinery only works where
# the water runs.

const WATER_BONUS_BLOCKS := ["fresh_water"]

# The map node the city water is read from, or null when there is no map to
# read: CityData outside the tree (the counters of the headless tests), the menu
# before the scene is created, or a bare Node stub without tile_data. All of
# these mean "no water", not an invalid property access.
func _get_city_map_node() -> Node:
    if not is_inside_tree():
        return null
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null:
        return null
    var tiles = main_map.get("tile_data")
    if not (tiles is Array) or tiles.is_empty():
        return null
    return main_map

# The type of the fresh water access of the CITY hex: "direct", "chain" or "".
# The single source of truth for the requirement "running_water", the row of the
# Effects tab and the water bonuses of the city buildings.
func get_city_water_access() -> String:
    var main_map = _get_city_map_node()
    if main_map == null:
        return ""
    return MapHelpers.get_hex_water_access(
        main_map.city_row,
        main_map.city_col,
        main_map.tile_data,
        main_map.map_rows,
        main_map.map_cols
    )

func has_city_fresh_water() -> bool:
    return get_city_water_access() != ""

# Whether the city has a harbor on the sea coast: a harbor of the player beside the sea
# (a harbor on a lake does not count). The sea partners of the distant trade are open
# only with it.
func has_sea_harbor() -> bool:
    var main_map = _get_city_map_node()
    if main_map == null:
        return false
    return MapHelpers.has_sea_harbor(main_map.tile_data, main_map.map_rows, main_map.map_cols)

# The active water bonuses of one producer. owner_id is an improvement id or a
# building id; is_building selects which id map of the block is read. A block
# is a source without a technology of its own, so the water is its only
# requirement: fresh_water (irrigation / water as a material) is gated by it
# alone.
func get_water_production_modifiers(owner_id: String, is_building: bool,
        has_fresh_water: bool, profession_override: String = "") -> Array:
    var result: Array = []
    if owner_id == "" or not has_fresh_water:
        return result
    var field := "building_production_multiplier" if is_building else "production_multiplier"
    # The profession this producer works with: a fresh-water block may target a
    # whole trade (the farmer, the planter, the tanner, the distiller), so one
    # entry reaches every building and map improvement of that profession.
    var profession_id := profession_override
    if profession_id.is_empty():
        if is_building:
            profession_id = GameData.get_profession_for_building(owner_id)
        else:
            profession_id = GameData.get_profession_for_improvement(owner_id)
    for block_id in WATER_BONUS_BLOCKS:
        var block: Dictionary = GameData.modifiers.get(block_id, {})
        if block.is_empty():
            continue
        # The building/improvement-targeted map: the exception, a bonus that must
        # not cover the whole trade.
        var multipliers: Dictionary = block.get(field, {})
        if multipliers.has(owner_id):
            var m := float(multipliers[owner_id])
            if m != 1.0:
                var pct := int(round((m - 1.0) * 100.0))
                result.append({
                    "label": tr("+%d%% (Fresh water access)") % pct,
                    "multiplier": m,
                    "bonus": tr("Fresh water")
                })
        # The profession-targeted map: one entry per trade, applied to every
        # building and map improvement the profession works in.
        if profession_id != "":
            var prof_mult: Dictionary = block.get("profession_production_multiplier", {})
            if prof_mult.has(profession_id):
                var pm := float(prof_mult[profession_id])
                if pm != 1.0:
                    var ppct := int(round((pm - 1.0) * 100.0))
                    result.append({
                        "label": tr("+%d%% (Fresh water access)") % ppct,
                        "multiplier": pm,
                        "bonus": tr("Fresh water")
                    })
    return result

# The production bonuses from the researched technologies. The same two id maps
# as the water blocks, so a technology may speed up an improvement, a building
# or both. A record marked "requires_water" needs the fresh water as well: the
# water-driven machinery only works where the water runs.
# The obsolete target "<id>_production" is kept for improvements only.
#
# A technology may also speed up a whole TRADE: the record carries a
# "profession_production_multiplier" map, and a producer gets the bonus of every
# technology whose map names the profession it works with. One entry then reaches
# every building and map improvement the profession works in — the base and every
# upgrade — without listing them. The building-targeted maps stay for the bonuses
# that must not cover the whole trade (a geared mill, a water-driven bellows) and
# for the buildings that have no profession at all.
func get_tech_production_modifiers(owner_id: String, is_building: bool,
        has_fresh_water: bool, profession_override: String = "") -> Array:
    var result: Array = []
    if owner_id == "" or (is_building and GameData.get_building_data(owner_id).is_empty()):
        return result
    var field := "building_production_multiplier" if is_building else "production_multiplier"
    # The profession this producer works with, read once: it selects the
    # profession-targeted bonuses that apply to it. A building carries the
    # profession in its own record, a map improvement in its own — both name the
    # trade the resident professional works at.
    var profession_id := profession_override
    if profession_id.is_empty():
        if is_building:
            profession_id = GameData.get_profession_for_building(owner_id)
        else:
            profession_id = GameData.get_profession_for_improvement(owner_id)
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id = tm.get("tech_id", "")
        if tech_id == "" or not is_tech_unlocked(tech_id):
            continue
        # Assaying tests metal, not paper credit. Paper-only mode disables
        # its Mint bonus; Mixed mode keeps it for coin strikes only.
        if tech_id == "assaying" and owner_id == "mint" \
                and currency_mode == CURRENCY_PAPER:
            continue
        if bool(tm.get("requires_water", false)) and not has_fresh_water:
            continue
        var tech_name := get_tech_name(tech_id)
        # The producer-targeted multiplier: the exception, a bonus that must not
        # cover the whole trade (keyed to this building or this improvement).
        var multipliers = tm.get(field, {})
        if multipliers.has(owner_id):
            var m = float(multipliers[owner_id])
            if m != 1.0:
                result.append({
                    "label": "+%d%% (%s)" % [int(round((m - 1.0) * 100.0)), tech_name],
                    "multiplier": m,
                    "bonus": tech_name,
                    "tech": tech_id
                })
        # The profession-targeted multiplier: one entry per trade, applied to every
        # building and map improvement the profession works in.
        if profession_id != "":
            var prof_mult: Dictionary = tm.get("profession_production_multiplier", {})
            if prof_mult.has(profession_id):
                var pm = float(prof_mult[profession_id])
                if pm != 1.0:
                    result.append({
                        "label": "+%d%% (%s)" % [int(round((pm - 1.0) * 100.0)), tech_name],
                        "multiplier": pm,
                        "bonus": tech_name,
                        "tech": tech_id
                    })
        if is_building:
            continue
        for mod in tm.get("modifiers", []):
            if mod.get("target", "") != owner_id + "_production":
                continue
            var mod_type = mod.get("type", "percent")
            var value = float(mod.get("value", 0))
            var multiplier = 1.0
            if mod_type == "percent":
                multiplier = 1.0 + value / 100.0
            else:
                multiplier = value
            result.append({
                "label": "+%d%% (%s)" % [int(value), tech_name],
                "multiplier": multiplier,
                "bonus": tech_name,
                "tech": tech_id
            })
    return result

# Returns the total multiplier of the production for the improvement imp_id.
# has_fresh_water is whether there is access to the fresh running water on the hex.
# terrain_id is the type of the terrain of the hex (for the modifiers by the terrain,
#   for example, the asphalt lake gives x2 to the bitumen).
# resource_id is the id of the resource on the hex (for the modifiers by the terrain).
func get_improvement_production_multiplier(imp_id: String, has_fresh_water: bool,
        terrain_id: String = "", resource_id: String = "") -> float:
    var multiplier = 1.0
    for mod in get_improvement_production_modifiers(imp_id, has_fresh_water, terrain_id, resource_id):
        multiplier *= mod.get("multiplier", 1.0)
    # A running celebration raises the output of every map improvement (+50%).
    return multiplier * get_celebration_production_multiplier()

# Returns the list of the active production modifiers for the improvement imp_id.
# Each element: { "label": String, "multiplier": float }
# terrain_id is the type of the terrain of the hex (for the modifiers by the terrain).
# resource_id is the id of the resource on the hex (for the modifiers by the terrain).
func get_improvement_production_modifiers(imp_id: String, has_fresh_water: bool,
        terrain_id: String = "", resource_id: String = "") -> Array:
    var result = []
    if imp_id == null or imp_id == "":
        return result

    _append_education_modifier(result, GameData.get_profession_for_improvement(imp_id))
    # The water bonuses: irrigation (fresh_water). The very same resolver serves
    # the city buildings, so a hex and a workshop cannot drift apart.
    result.append_array(get_water_production_modifiers(imp_id, false, has_fresh_water))

    # The modifiers by the type of the terrain (terrain_modifiers).
    # They are applied, when the specified resource_id is extracted on a hex
    # with the specified terrain_id (through an improvement). For example, the bitumen on
    # the asphalt lake (asphalt_lake) gives x2 to the production.
    # See data/modifiers.json, the block "terrain_modifiers".
    if terrain_id != "" and resource_id != "":
        for tm in GameData.modifiers.get("terrain_modifiers", []):
            if tm.get("terrain_id", "") != terrain_id:
                continue
            if tm.get("resource_id", "") != resource_id:
                continue
            var m = float(tm.get("production_multiplier", 1.0))
            if m != 1.0:
                var terrain_name: String = GameData.terrains.get(terrain_id, {}).get("name", terrain_id)
                result.append({
                    "label": "x%.1f (%s)" % [m, terrain_name],
                    "multiplier": m
                })

    # The modifiers by the improvement (improvement_modifiers). They are applied
    # when the improvement imp_id stands on a hex — a bonus keyed by the
    # improvement itself (a chinampa raises the yield of its crops). An optional
    # resource_id narrows the bonus to one crop.
    # See data/modifiers.json, the block "improvement_modifiers".
    for im in GameData.modifiers.get("improvement_modifiers", []):
        if im.get("improvement_id", "") != imp_id:
            continue
        var im_res_filter := str(im.get("resource_id", ""))
        if im_res_filter != "" and im_res_filter != resource_id:
            continue
        var im_m = float(im.get("production_multiplier", 1.0))
        if im_m != 1.0:
            var imp_name: String = GameData.get_improvement_display_name(imp_id)
            result.append({
                "label": "x%.1f (%s)" % [im_m, imp_name],
                "multiplier": im_m
            })

    # The modifiers from the learned technologies (the same resolver a city
    # building uses, with the obsolete "<imp_id>_production" format included).
    result.append_array(get_tech_production_modifiers(imp_id, false, has_fresh_water))

    # The specializations of the city act on the improvements of the map, therefore they close the
    # list: the panel and the tooltip show them beside the other multipliers, one row per branch.
    for mod in get_improvement_specialization_modifiers(imp_id):
        result.append(mod)
    return result

# The active production modifiers of a CITY BUILDING: the water bonuses (water
# of the CITY hex, not of a hex of its own) and the technology bonuses. The
# optional profession is the actual resident's profession; it can differ from
# the building default for a legendary person.
func get_building_production_modifiers(building_id: String, has_fresh_water: bool,
        profession_id: String = "") -> Array:
    var result: Array = []
    if building_id == "":
        return result
    var resident_profession := profession_id
    if resident_profession.is_empty():
        resident_profession = GameData.get_profession_for_building(building_id)
    _append_education_modifier(result, resident_profession)
    result.append_array(get_water_production_modifiers(
            building_id, true, has_fresh_water, resident_profession))
    result.append_array(get_tech_production_modifiers(
            building_id, true, has_fresh_water, resident_profession))
    return result

# The product of the rows above — the share of the output the water/technology
# bonuses add to one working building.
func get_building_production_multiplier(building_id: String, has_fresh_water: bool,
        profession_id: String = "") -> float:
    var multiplier := 1.0
    for mod in get_building_production_modifiers(building_id, has_fresh_water, profession_id):
        multiplier *= float(mod.get("multiplier", 1.0))
    # A running celebration raises the output of every building (+50%).
    return multiplier * get_celebration_production_multiplier()

# The output multiplier for one recipe. Assaying belongs to metal strikes: in
# Mixed mode it must not silently multiply the paper-credit recipe as well.
func get_building_production_multiplier_for_recipe(building_id: String, recipe_id: String,
        has_fresh_water: bool, profession_id: String = "", base_output_multiplier: float = -1.0) -> float:
    var ordinary_building := get_building_production_multiplier(building_id, has_fresh_water, profession_id)
    if building_id != "mint" or _base_recipe_id(recipe_id) != PAPER_MONEY_RECIPE:
        return base_output_multiplier if base_output_multiplier >= 0.0 else ordinary_building
    # Remove only the Assaying rows, retaining water, education and celebration
    # factors. Division is used rather than a hard-coded 1.5 so a modded
    # Assaying value remains correct.
    var recipe_building := ordinary_building
    for mod in get_building_production_modifiers(building_id, has_fresh_water, profession_id):
        if str(mod.get("tech", "")) == "assaying":
            recipe_building /= float(mod.get("multiplier", 1.0))
    # With no base supplied this is the building-only multiplier. The simulation
    # and forecast pass their complete output multiplier, so worker supplies,
    # legendary efficiency and specialization factors are not discarded.
    if base_output_multiplier < 0.0:
        return recipe_building
    if is_zero_approx(ordinary_building):
        return base_output_multiplier
    return base_output_multiplier * recipe_building / ordinary_building

# The technology bonus to the work of the scholars. Their output is not a good
# of the city, so the ordinary building_production_multiplier does not reach
# the science rate: Astronomy carries its own modifier target. The base income
# of science is deliberately left alone — the bonus belongs to the scholars.
func get_scholar_production_mult() -> float:
    var multiplier := 1.0
    for tm in GameData.modifiers.get("tech_modifiers", []):
        var tech_id = str(tm.get("tech_id", ""))
        if tech_id == "" or not is_tech_unlocked(tech_id):
            continue
        for mod in tm.get("modifiers", []):
            if str(mod.get("target", "")) != "scholar_production":
                continue
            multiplier *= 1.0 + float(mod.get("value", 0)) / 100.0
    return multiplier

# --- THE ACADEMY ---
# Once the academy is built, its scholars strengthen the fixed science output of the other
# learning buildings. The bonus is added to additional_yield.science before the profession,
# technology, education and specialization multipliers. It is deliberately not applied to the
# academy itself: its own five points of base science remain its own output.
const ACADEMY_BUILDING_ID := "academy"
const ACADEMY_SCIENCE_TARGETS := ["library", "scriptorium", "university"]
const ACADEMY_SCIENCE_BONUS := 0.5
const ACADEMY_SCIENCE_MIN_BONUS := 1.0

# The additive bonus to ONE fixed science yield of a learning building. A zero base is left
# alone, so a modded building without a declared science yield cannot receive free science.
func get_academy_science_bonus(building_id: String, base_fixed: float) -> float:
    if base_fixed <= 0.0 or building_id == ACADEMY_BUILDING_ID:
        return 0.0
    if building_id not in ACADEMY_SCIENCE_TARGETS:
        return 0.0
    if not _has_building(ACADEMY_BUILDING_ID):
        return 0.0
    return maxf(base_fixed * ACADEMY_SCIENCE_BONUS, ACADEMY_SCIENCE_MIN_BONUS)

# --- THE SPECIALIZATIONS OF THE CITY ---
#
# The specializations the player picks when the population reaches a threshold
# (data/specializations.json). A pick gives exactly one branch, and a branch is taken once and for
# all: there are no ranks, and every branch is a specialization of its own.
#
# The state is only the chosen ids plus the number of the picks already spent: how many picks the
# city has earned is derived from the population and the thresholds of the data, so a save never has
# to keep a milestone list of its own.
#
# A branch is available only when its prerequisites are chosen and its "unlock" conditions hold;
# every other branch is unavailable, and every unavailable one is still listed for the player (the
# tab "Specialization" keeps them under a disclosure). An unknown condition type keeps the branch
# closed — a typo in the data must not open what the author meant to keep shut.

const SPEC_IMPROVEMENT_PRODUCTION := "improvement_production"
const SPEC_BUILDING_PRODUCTION := "building_production"
const SPEC_INTERNAL_MARKET_PRICE := "internal_market_price"
const SPEC_TRADE_SELL_PRICE := "trade_sell_price"
const SPEC_TRADE_BUY_PRICE := "trade_buy_price"
const SPEC_RESEARCH_SPEED := "research_speed"

# The branches the city has taken, in the order of the choice.
var chosen_specialization_ids: Array = []
# How many of the earned picks have been spent.
var specialization_claimed: int = 0
# The picks the challenges of the era have given the city (challenge_manager.gd). They are kept apart
# from the milestones of the population because they are earned by another thing and are spent on any
# branch — a challenge does not choose the branch for the player.
var specialization_challenge_picks: int = 0

# The branches are listed by the city window and the choice window.
signal specialization_changed()
# The city has earned a pick it has not spent yet: the owner of the windows offers the choice.
signal specialization_choice_offered()

# The thresholds of the data in ascending order. A value that is not a milestone (a negative one,
# a repeat) is dropped: the list is the progression, and two picks on one milestone would mean the
# city earns two of them at once.
func get_specialization_thresholds() -> Array:
    var out: Array = []
    for value in GameData.specialization_config.get("thresholds", []):
        var threshold := int(value)
        if threshold <= 0 or out.has(threshold):
            continue
        out.append(threshold)
    out.sort()
    return out

func get_specialization(id: String) -> Dictionary:
    for spec in GameData.specializations:
        if str(spec.get("id", "")) == id:
            return spec
    return {}

# The name of a branch as the interface says it: "Raw Materials specialization". Everywhere the
# branch is named — over its plate, beside a percentage, in the prerequisites — the phrase is used:
# a bare adjective says nothing about what the city has taken, and a bare noun ("Domestic Market")
# reads as a place rather than as a branch of the city.
#
# A branch may carry a "full_name" of its own: the word does not always follow the name ("Domestic
# Market specialization" is not a phrase, "Specialization of the domestic market" is). The field is
# localized like the name, therefore every language writes the phrase it needs.
func get_specialization_full_name(spec: Dictionary) -> String:
    if spec.is_empty():
        return ""
    var own := str(spec.get("full_name", ""))
    if own != "":
        return own
    return "%s %s" % [str(spec.get("name", "")), tr("specialization")]

# Whether the city has taken this branch. A branch is taken once: a second pick of it is impossible,
# and it is never offered again.
func is_specialization_chosen(id: String) -> bool:
    return chosen_specialization_ids.has(id)

# The picks the city has earned: one per reached threshold.
func get_specialization_picks_earned() -> int:
    var earned := 0
    for threshold in get_specialization_thresholds():
        if total_population >= int(threshold):
            earned += 1
    return earned

# The earned picks that are still unspent: the milestones of the population and the gifts of the
# challenges of the era alike.
func get_pending_specialization_picks() -> int:
    return maxi(0, get_specialization_picks_earned() + specialization_challenge_picks \
            - specialization_claimed)


# Gives the city a pick of its own: the reward of a challenge whose reward is a branch. The gift is
# not a milestone — the city keeps the picks of its population — and it is spent on any branch the
# player may take, not only on the one the challenge was about.
func grant_specialization_pick() -> void:
    specialization_challenge_picks += 1
    check_specialization_choice()

# The population of the next milestone, or 0 when the progression is over.
func get_next_specialization_threshold() -> int:
    for threshold in get_specialization_thresholds():
        if total_population < int(threshold):
            return int(threshold)
    return 0

# Offers the choice when there is something to spend. It is called on the growth of the population
# and once the game is loaded, so a save made with an unspent pick offers it again.
func check_specialization_choice() -> void:
    if get_pending_specialization_picks() > 0:
        emit_signal("specialization_choice_offered")

# Whether the branch may be taken right now: its predecessors are chosen and its own conditions
# hold. A branch that cannot be taken is not withheld — it is listed as unavailable, with what it
# waits for.
func is_specialization_available(spec: Dictionary) -> bool:
    if is_specialization_chosen(str(spec.get("id", ""))):
        return false
    return are_specialization_prerequisites_met(spec) and _specialization_unlock_met(spec)

# The predecessors of a branch, in the format of the technologies: [["a", "b"], ["c"]] means
# (a AND b) OR c. An absent or empty field means "nothing is needed".
func are_specialization_prerequisites_met(spec: Dictionary) -> bool:
    var groups = spec.get("prerequisites", [])
    if not (groups is Array) or groups.is_empty():
        return true
    for group in groups:
        var ids: Array = group if group is Array else [group]
        var all_chosen := true
        for id in ids:
            if not is_specialization_chosen(str(id)):
                all_chosen = false
                break
        if all_chosen:
            return true
    return false

# The wording of the predecessors, for a branch that is shown but cannot be taken yet. The
# alternatives are in brackets, as in the technologies: without them "a and b or c" does not say
# what the "or" belongs to. A predecessor is named in full ("Raw Materials specialization"): a bare
# adjective reads as an attribute of the goods, not as a branch of the city.
func get_specialization_prerequisites_text(spec: Dictionary) -> String:
    var groups = spec.get("prerequisites", [])
    if not (groups is Array) or groups.is_empty():
        return ""
    var alternatives: Array = []
    for group in groups:
        var ids: Array = group if group is Array else [group]
        var names: Array = []
        for id in ids:
            var other := get_specialization(str(id))
            names.append(get_specialization_full_name(other) if not other.is_empty() else str(id))
        alternatives.append(tr(" and ").join(names))
    if alternatives.size() < 2:
        return alternatives[0] if not alternatives.is_empty() else ""
    var bracketed: Array = []
    for part in alternatives:
        bracketed.append("(%s)" % part)
    return tr(" or ").join(bracketed)

# What a branch waits for beyond its predecessors, in words. The conditions of "unlock" are ANDed,
# so they are read as a plain list. A prestige branch is opened by the fame of a good, and the player
# is told which good: the name the author gave the tier when the data carries one, the good itself
# otherwise.
func get_specialization_unlock_text(spec: Dictionary) -> String:
    var unlock = spec.get("unlock", [])
    if unlock is Dictionary:
        unlock = [unlock]
    if not (unlock is Array):
        return ""
    var parts: Array = []
    for condition in unlock:
        if condition is Dictionary:
            var text := _specialization_condition_text(condition)
            if text != "":
                parts.append(text)
    return tr(" and ").join(parts)

func _specialization_condition_text(condition: Dictionary) -> String:
    var id := str(condition.get("id", ""))
    match str(condition.get("type", "")):
        "challenge":
            var record := _challenge_record(id)
            if record.is_empty():
                return tr("The challenge %s") % id
            var name := str(record.get("name", ""))
            if name != "":
                return name
            return tr("The challenge of %s") % str(record.get("product_name", id))
        "specialization":
            var other := get_specialization(id)
            return get_specialization_full_name(other) if not other.is_empty() else id
        "technology":
            return get_tech_name(id)
        "building":
            var building_name := GameData.get_building_display_name(id)
            return building_name if not building_name.is_empty() else id
    return "%s: %s" % [str(condition.get("type", "")).capitalize(), id]

# The counter of the fame tiers lives on the map, not in the city; without it the city has earned
# nothing, which is the same answer a fresh game gives. The property is read through get(): a map
# built by hand for a test may carry no manager at all, and a direct access would be an error.
func _challenge_manager() -> Node:
    var fame_map = get_node_or_null("/root/MainMap")
    if fame_map == null:
        return null
    return fame_map.get("challenge_manager")

func _challenge_record(challenge_id: String) -> Dictionary:
    var manager := _challenge_manager()
    return manager.fame_record_of(challenge_id) if manager != null else {}

# The mastery of the crafts lives on the map, not in the city: it counts what the buildings of the
# city have made, and a game without a map has no masteries.
func _mastery_manager() -> Node:
    var map = get_node_or_null("/root/MainMap")
    if map == null:
        return null
    return map.get("craft_mastery_manager")

func _specialization_unlock_met(spec: Dictionary) -> bool:
    var unlock = spec.get("unlock", [])
    if unlock is Dictionary:
        unlock = [unlock]
    if not (unlock is Array):
        return false
    for condition in unlock:
        if not _specialization_condition_met(condition):
            return false
    return true

# Legendary people use the same ANDed unlock-condition vocabulary as a
# specialization. In particular, the scholar's condition is a specialization id:
# it cannot become true merely by offering the choice, only by a successful claim
# (or by restoring that claim from a save).
func is_legendary_person_unlocked(person: Dictionary) -> bool:
    if person.is_empty():
        return false
    # The same absent/empty-list semantics as for specializations: no gate is
    # open, while a malformed object or scalar is not silently accepted.
    var unlock = person.get("unlock", [])
    if unlock is Dictionary:
        unlock = [unlock]
    if not (unlock is Array):
        return false
    return _specialization_unlock_met({"unlock": unlock})

# The branches the player may take right now, in the order of the data.
func get_available_specializations() -> Array:
    var out: Array = []
    for spec in GameData.specializations:
        if is_specialization_available(spec):
            out.append(spec)
    return out

# The branches that cannot be taken yet: everything that is neither taken nor available. They are
# all listed — the tab "Specialization" keeps them under a disclosure, so the player can read the
# whole list of the specializations of the game at any moment.
func get_locked_specializations() -> Array:
    var out: Array = []
    for spec in GameData.specializations:
        if is_specialization_chosen(str(spec.get("id", ""))) or is_specialization_available(spec):
            continue
        out.append(spec)
    return out

# The branches the city has taken, in the order of the choice.
func get_chosen_specializations() -> Array:
    var out: Array = []
    for id in chosen_specialization_ids:
        var spec := get_specialization(str(id))
        if not spec.is_empty():
            out.append(spec)
    return out

# Spends one pick on a branch. A branch the player may not take, a branch the city already has and a
# pick the city has not earned are all refused.
func choose_specialization(id: String) -> bool:
    var spec := get_specialization(id)
    if spec.is_empty():
        return false
    if not is_specialization_available(spec):
        return false
    if get_pending_specialization_picks() <= 0:
        return false
    chosen_specialization_ids.append(id)
    specialization_claimed += 1
    emit_signal("specialization_changed")
    return true

# The share a kind of bonus gives right now over the taken branches. A bonus that names its
# improvements or its goods is left out: it acts on those only, and a total "for every improvement"
# would claim more than the city really has (see get_specialization_improvement_share).
func get_specialization_bonus(bonus_type: String) -> float:
    var total := 0.0
    for spec in get_chosen_specializations():
        for bonus in spec.get("bonuses", []):
            if str(bonus.get("type", "")) != bonus_type:
                continue
            if not _bonus_improvements(bonus).is_empty():
                continue
            if not _bonus_products(bonus).is_empty():
                continue
            total += float(bonus.get("value", 0.0))
    return total

# The multiplier a kind of bonus gives: 1.0 plus the share. The floor keeps a negative bonus (the
# cheaper purchase of a trade branch) from turning a price or a rate into zero.
func get_specialization_multiplier(bonus_type: String) -> float:
    return maxf(0.1, 1.0 + get_specialization_bonus(bonus_type))

# The share the city has of the production of ONE improvement: the branches that name no
# improvement of their own plus the branches that name this one.
func get_specialization_improvement_share(imp_id: String) -> float:
    var total := 0.0
    for spec in get_chosen_specializations():
        for bonus in spec.get("bonuses", []):
            if str(bonus.get("type", "")) != SPEC_IMPROVEMENT_PRODUCTION:
                continue
            var targets := _bonus_improvements(bonus)
            if not targets.is_empty() and not targets.has(imp_id):
                continue
            total += float(bonus.get("value", 0.0))
    return total

# The rows the panels and the tooltips of an improvement add for the specializations: one per branch,
# so the player sees which branch gives what. A branch that names its improvements gives on those
# alone, a branch that names none gives on every improvement.
func get_improvement_specialization_modifiers(imp_id: String) -> Array:
    var out: Array = []
    for spec in get_chosen_specializations():
        var share := 0.0
        for bonus in spec.get("bonuses", []):
            if str(bonus.get("type", "")) != SPEC_IMPROVEMENT_PRODUCTION:
                continue
            var targets := _bonus_improvements(bonus)
            if not targets.is_empty() and not targets.has(imp_id):
                continue
            share += float(bonus.get("value", 0.0))
        if absf(share) <= 0.0001:
            continue
        out.append({
            "label": "%s (%s)" % [format_signed_percent(share),
                    get_specialization_full_name(spec)],
            "multiplier": maxf(0.1, 1.0 + share),
        })
    return out

# The improvements a bonus names, or an empty list when it acts on every improvement.
func _bonus_improvements(bonus: Dictionary) -> Array:
    var targets = bonus.get("improvements", [])
    if targets is Array:
        return targets
    if targets is String and str(targets) != "":
        return [str(targets)]
    return []

# The goods a bonus names, or an empty list when it acts on every good of the system it belongs to.
func _bonus_products(bonus: Dictionary) -> Array:
    var targets = bonus.get("products", [])
    if targets is Array:
        return targets
    if targets is String and str(targets) != "":
        return [str(targets)]
    return []

# The goods a bonus acts on as identifiers of concrete goods: every "@<group>" of the record is
# replaced by the members of the group (data/product_groups/), so that a branch written over a
# line of goods pays for each of them. A bonus that names no good gives an empty list, which is not
# "no goods" but "every good of its system" — see get_specialization_product_share.
func get_bonus_product_ids(bonus: Dictionary) -> Array:
    var out: Array = []
    for target in _bonus_products(bonus):
        var key := str(target)
        var members: Array = []
        if GameData.is_group_key(key):
            members = GameData.product_groups.get(key.trim_prefix("@"), [])
        else:
            members = [key]
        for pid in members:
            if not out.has(str(pid)):
                out.append(str(pid))
    return out

# The share the taken branches give to ONE good: the branches that name no good of their own plus the
# branches that name this one. A prestige branch scopes its bonus to the goods of its line, and the
# totals of the tab "Effects" keep saying nothing about the goods the city at large is paid for.
func get_specialization_product_share(bonus_type: String, pid: String) -> float:
    var total := 0.0
    for spec in get_chosen_specializations():
        for bonus in spec.get("bonuses", []):
            if str(bonus.get("type", "")) != bonus_type:
                continue
            if not _bonus_improvements(bonus).is_empty():
                continue
            var targets := get_bonus_product_ids(bonus)
            if not targets.is_empty() and not targets.has(pid):
                continue
            total += float(bonus.get("value", 0.0))
    return total

# The output factor of the goods a taken branch speeds the making of: product id -> the multiplier of
# that good. The branches that name no good are already in get_specialization_multiplier, so a good
# absent from this map is made at the ordinary rate. An empty map is the common case, and both the
# tick of the production and the plan of the tab "Resources" read it once per tick rather than per
# building.
func get_production_product_multipliers() -> Dictionary:
    var goods := {}
    for spec in get_chosen_specializations():
        for bonus in spec.get("bonuses", []):
            if not (bonus is Dictionary):
                continue
            if str(bonus.get("type", "")) != SPEC_BUILDING_PRODUCTION:
                continue
            if not _bonus_improvements(bonus).is_empty():
                continue
            for pid in get_bonus_product_ids(bonus):
                goods[pid] = true
    var out := {}
    for pid in goods:
        out[pid] = 1.0 + get_specialization_product_share(SPEC_BUILDING_PRODUCTION, str(pid))
    return out

# What a town pays for one unit of a city good: trade specializations, its fame and researched
# technology modifiers. The price factors multiply, so their combined value exceeds any one alone.
func get_trade_sell_price_multiplier(pid: String) -> float:
    var manager := _challenge_manager()
    var fame := float(manager.get_fame_trade_price_share(pid)) if manager != null else 0.0
    return maxf(0.1, get_specialization_multiplier(SPEC_TRADE_SELL_PRICE)) \
            * maxf(0.1, 1.0 + get_specialization_product_share(SPEC_TRADE_SELL_PRICE, pid)) \
            * maxf(0.1, 1.0 + fame) \
            * _get_tech_percent_modifier_multiplier("external_market_trade_income")

# The non-numeric consequences of a branch: a building, a recipe, a mechanic. They are text lines of
# the data, the code does not act on them, and only the tab "Specialization" shows them.
func get_specialization_effects(spec: Dictionary) -> Array:
    var out: Array = []
    var effects = spec.get("effects", [])
    if not (effects is Array):
        return out
    for line in effects:
        if str(line) != "":
            out.append(str(line))
    return out

# The wording of one bonus: what it acts on and how much it gives. The amount always names the
# quantity it scales ("+10% to production", "+10% to the price") — a bare "+10%" says nothing about
# what grows. A branch that names its improvements lists them, since the names are the localized
# names of the data. A branch that names its goods puts them first and rewords the system after them:
# the same percentage means one thing for every good of the city and another for the goods of one
# line of prestige, and the second is paid for those goods alone. An unknown type is shown as it is,
# so a bonus a mod adds is never dropped from the window in silence.
func format_specialization_bonus(bonus_type: String, share: float,
        improvements: Array = [], products: Array = []) -> String:
    var amount := format_signed_percent(share)
    if bonus_type == SPEC_IMPROVEMENT_PRODUCTION and not improvements.is_empty():
        return tr("%s: %s to production") % [_improvement_names_text(improvements), amount]
    var goods := _bonus_goods_text(products)
    if goods != "":
        match bonus_type:
            SPEC_BUILDING_PRODUCTION:
                return tr("%s: %s to production in city buildings") % [goods, amount]
            SPEC_INTERNAL_MARKET_PRICE:
                return tr("%s: %s to the price on the domestic market") % [goods, amount]
            SPEC_TRADE_SELL_PRICE:
                return tr("%s: %s to the price when sold to towns") % [goods, amount]
    match bonus_type:
        SPEC_IMPROVEMENT_PRODUCTION:
            return tr("Improvements on the map: %s to production") % amount
        SPEC_BUILDING_PRODUCTION:
            return tr("City buildings: %s to production") % amount
        SPEC_INTERNAL_MARKET_PRICE:
            return tr("Domestic market: %s to the price") % amount
        SPEC_TRADE_SELL_PRICE:
            return tr("Selling to towns: %s to the price") % amount
        SPEC_TRADE_BUY_PRICE:
            return tr("Buying from towns: %s to the price") % amount
        SPEC_RESEARCH_SPEED:
            return tr("Research: %s to the speed") % amount
    # A kind the code does not know (a mod): the identifier is a service key and is shown as it
    # is, the way the group captions of the "Effects" tab are.
    return "%s: %s" % [bonus_type, amount]

# The wording of one bonus record: what the bonus names — its improvements or its goods — is taken
# from the record itself, so the windows do not have to know how a bonus is stored.
func format_specialization_bonus_record(bonus: Dictionary) -> String:
    return format_specialization_bonus(str(bonus.get("type", "")),
            float(bonus.get("value", 0.0)), _bonus_improvements(bonus), _bonus_products(bonus))

# The goods a bonus names, as the leading words of its line. A group of data/product_groups/
# stands for its whole list and is shown by the name of the group; its key travels with the name, so
# a view can mark it as the group reference it is and open the composition on hover.
func get_specialization_bonus_goods(bonus: Dictionary) -> Array:
    var out: Array = []
    for target in _bonus_products(bonus):
        var key := str(target)
        out.append({"text": _bonus_goods_name(key),
                    "group": key if GameData.is_group_key(key) else ""})
    return out

func _bonus_goods_text(products: Array) -> String:
    var names: Array = []
    for target in products:
        names.append(_bonus_goods_name(str(target)))
    return ", ".join(names)

func _bonus_goods_name(key: String) -> String:
    if GameData.is_group_key(key):
        var group_name := GameData.get_product_group_name(key)
        return group_name if group_name != "" else key
    return GameData.get_product_name(key)

# The names of the improvements, joined: "Farm, Plantation, Vineyard".
func _improvement_names_text(improvements: Array) -> String:
    var names: Array = []
    for id in improvements:
        var data: Dictionary = GameData.improvements.get(str(id), {})
        names.append(str(data.get("name", id)))
    return ", ".join(names)

# A share as a signed percentage ("+10%", "-10%"). Godot's format strings have no sign flag, and a
# plain "%d%%" of a negative number reads as a range rather than as a deduction.
func format_signed_percent(share: float) -> String:
    var percent := int(round(share * 100.0))
    if percent > 0:
        return "+%d%%" % percent
    if percent < 0:
        return "-%d%%" % absi(percent)
    return "0%"

func _specialization_condition_met(condition) -> bool:
    if not (condition is Dictionary):
        return false
    var id := str(condition.get("id", ""))
    match str(condition.get("type", "")):
        "technology":
            return is_tech_unlocked(id)
        "building":
            return _has_building(id)
        "improvement":
            if not is_inside_tree():
                return false
            return _has_improvement(id)
        "population":
            return total_population >= int(condition.get("value", 0))
        "treasury":
            return treasury >= int(condition.get("value", 0))
        "storage":
            return get_storage_amount(id) >= int(condition.get("amount", 0))
        "specialization":
            return is_specialization_chosen(id)
        "challenge":
            return _is_challenge_completed(id)
    return false

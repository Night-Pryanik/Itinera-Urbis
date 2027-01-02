# foreign_partner_manager.gd
# The foreign partners: trading markets beyond the map (see docs/foreign_trade_design.md).
#
# A partner has no hex, no ring and no road. It is generated once, at the start of a new
# game, from the world seed. The resources of the map that no town ring holds are the
# UNIQUE resources; they are dealt among the partners, so each partner sells its own share
# of them. The trade pools of a partner are computed by the same closure as the pools of a
# town (TownEconomy.build_pools): its sell pool holds its share and the goods made from it,
# its buy pool holds the inputs its production lacks.
#
# A partner record:
#   id              — "partner_<n>", stable within one world;
#   name            — a name from the city names pool, never the name of a town;
#   mode            — "sea" or "land": the transport that reaches the partner;
#   voyage_minutes  — the round trip of a voyage (the distance of the partner);
#   base_ids        — the unique resources the partner sells at its source;
#   sell_pool, buy_pool, quality — the trade pools, as in a town record.
#
# The mode of a partner is rolled at generation from the map: the share of the sea on the
# map sets the share of the sea partners (the more sea, the more of them). The land partners
# are the rest, never fewer than foreign_partner_land_min; a city with no land path to the
# edge of the map gets no land partners at all.
#
# The records are saved with the game (serialize / deserialize). They are not stored in the
# data files: the numbers come from game_balance.json (the block "foreign_trade").
class_name ForeignPartnerManager
extends RefCounted

# Mixed into the world seed, so the partners do not repeat the rolls of the towns and the
# relief that share the same seed.
const SEED_SALT := 48271

const MODE_SEA := "sea"
const MODE_LAND := "land"

var partners: Array = []


# Creates the partners of a new game. count is clamped to the bounds in game_balance.json.
# tile_data is the map (tile_data[row][col]); towns are the town records with their rings.
# city_row / city_col is the hex of the player's city: it decides whether the city has a
# land path to the edge of the map (negative coordinates skip that check).
func generate(tile_data: Array, towns: Array, count: int, world_seed: int,
        current_era: int, city_row: int = -1, city_col: int = -1) -> void:
    partners = []
    var count_min := int(GameData.game_balance.get("foreign_partner_count_min", 4))
    var count_max := int(GameData.game_balance.get("foreign_partner_count_max", 12))
    var total := clampi(count, count_min, count_max)

    var rng := RandomNumberGenerator.new()
    rng.seed = world_seed + SEED_SALT

    var outside := _tiles_outside_rings(tile_data, towns)
    var unique_ids: Array = TownEconomy.collect_base_resources(outside)
    var qualities: Dictionary = TownEconomy.collect_base_qualities(outside)
    _shuffle(unique_ids, rng)

    var names := _available_names(towns, rng)
    var shares: Array = []
    for i in range(total):
        shares.append([])
    # Round-robin over the shuffled list: each partner gets one unique resource before any
    # gets a second one, so the shares differ by at most one.
    for i in range(unique_ids.size()):
        shares[i % total].append(unique_ids[i])

    var minutes_min := float(GameData.game_balance.get("foreign_voyage_minutes_min", 5.0))
    var minutes_max := float(GameData.game_balance.get("foreign_voyage_minutes_max", 10.0))
    for i in range(total):
        var partner_id := "partner_%d" % (i + 1)
        var share: Array = shares[i]
        var share_qualities := {}
        for pid in share:
            if qualities.has(pid):
                share_qualities[pid] = qualities[pid]
        var pools := TownEconomy.build_pools(partner_id, share, share_qualities, current_era)
        _append_carrier_goods(pools, current_era)
        # The distance is a fraction of the range: the nearest partner is at the minimum.
        var distance := rng.randf()
        partners.append({
            "id": partner_id,
            "name": names[i] if i < names.size() else "",
            "voyage_minutes": lerpf(minutes_min, minutes_max, distance),
            "base_ids": share,
            "base_qualities": share_qualities,
            "sell_pool": pools["sell_pool"],
            "buy_pool": pools["buy_pool"],
            "quality": pools["pool_quality"],
        })

    # The modes are dealt after every other roll, so the names, the shares and the distances
    # of the partners do not depend on the share of the sea.
    var sea_count := _sea_partner_count(tile_data, total, city_row, city_col)
    var order: Array = []
    for i in range(total):
        order.append(i)
    _shuffle(order, rng)
    for rank in range(order.size()):
        partners[int(order[rank])]["mode"] = MODE_SEA if rank < sea_count else MODE_LAND


# Recomputes the pools of every partner for the era of the player: the goods of the era gate them
# as they gate the towns (TownEconomy.build_pools). Called when the era changes and after a load.
func refresh_pools(current_era: int) -> void:
    for partner in partners:
        var pools := TownEconomy.build_pools(str(partner["id"]), partner.get("base_ids", []),
                partner.get("base_qualities", {}), current_era)
        _append_carrier_goods(pools, current_era)
        partner["sell_pool"] = pools["sell_pool"]
        partner["buy_pool"] = pools["buy_pool"]
        partner["quality"] = pools["pool_quality"]


func get_partners() -> Array:
    return partners


func get_partner(partner_id: String) -> Dictionary:
    for partner in partners:
        if str(partner.get("id", "")) == partner_id:
            return partner
    return {}


func serialize() -> Array:
    return partners.duplicate(true)


func deserialize(data: Variant) -> void:
    partners = []
    if data is Array:
        partners = (data as Array).duplicate(true)


# The goods of the distant-trade carriers (the "item" of a carrier record in game_balance)
# are wanted by every partner: a ship or a wagon is worth carrying home, and the city may
# sell its surplus to any partner. A good the partner produces itself is already on sale
# and is not bought back; the era gate is the one of the trade pools — a good of a later
# era is not wanted yet. The carrier good is a good of the city, so a partner whose share
# lets it build ships or wagons also offers them for sale (the closure of build_pools).
func _append_carrier_goods(pools: Dictionary, current_era: int) -> void:
    var sell_pool: Array = pools.get("sell_pool", [])
    var buy_pool: Array = pools.get("buy_pool", [])
    var quality: Dictionary = pools.get("pool_quality", {})
    var changed := false
    for carrier in GameData.game_balance.get("foreign_carriers", []):
        if not (carrier is Dictionary):
            continue
        var item := str(carrier.get("item", ""))
        if item.is_empty() or sell_pool.has(item) or buy_pool.has(item):
            continue
        if current_era >= 0:
            var era := GameData.get_good_era_index(item)
            if era >= 0 and era > current_era:
                continue
        buy_pool.append(item)
        changed = true
        if not quality.has(item):
            quality[item] = TownEconomy.DEFAULT_QUALITY
    if changed:
        buy_pool.sort()
    pools["buy_pool"] = buy_pool
    pools["pool_quality"] = quality


# The number of sea partners of a new game. The share of the sea on the map sets it: sea
# and shallow sea hexes count, a lake is not a sea. The land partners are the rest, never
# fewer than foreign_partner_land_min — unless the city has no land path to the edge of the
# map: then its world lies across the water only, and every partner is a sea one.
func _sea_partner_count(tile_data: Array, total: int, city_row: int, city_col: int) -> int:
    var land_reachable := true
    if city_row >= 0 and city_col >= 0 and not tile_data.is_empty():
        var map_rows := tile_data.size()
        var map_cols := (tile_data[0] as Array).size() if tile_data[0] != null else 0
        land_reachable = MapHelpers.has_land_path_to_edge(tile_data, city_row, city_col,
                map_rows, map_cols)
    if not land_reachable:
        return total
    var land_min := mini(total, int(GameData.game_balance.get("foreign_partner_land_min", 2)))
    var sea_count := int(round(float(total) * _sea_share(tile_data)))
    return mini(sea_count, total - land_min)


# The share of the sea hexes (sea and shallow sea) among all hexes of the map.
static func _sea_share(tile_data: Array) -> float:
    var sea_tiles := 0
    var all_tiles := 0
    for line in tile_data:
        if line == null:
            continue
        for tile in line:
            if tile == null:
                continue
            all_tiles += 1
            if MapHelpers.is_sea_terrain(str(tile.get("terrain", ""))):
                sea_tiles += 1
    if all_tiles <= 0:
        return 0.0
    return float(sea_tiles) / float(all_tiles)


# The tiles that no town ring holds. A hex of a ring belongs to the town, so its resource is
# not a unique one.
static func _tiles_outside_rings(tile_data: Array, towns: Array) -> Array:
    var ringed: Dictionary = {}
    for town in towns:
        if not (town is Dictionary):
            continue
        for hex in town.get("influence_hexes", []):
            ringed["%d,%d" % [int(hex.get("row", -1)), int(hex.get("col", -1))]] = true
    var result: Array = []
    for row in range(tile_data.size()):
        var line = tile_data[row]
        if line == null:
            continue
        for col in range(line.size()):
            var tile = line[col]
            if tile == null:
                continue
            if ringed.has("%d,%d" % [row, col]):
                continue
            result.append(tile)
    return result


# The names are drawn from the city names pool, without the names of the towns. A name taken
# by another partner is not drawn again.
static func _available_names(towns: Array, rng: RandomNumberGenerator) -> Array:
    var taken: Dictionary = {}
    for town in towns:
        if town is Dictionary:
            taken[str(town.get("name", ""))] = true
    # The city of the player is a town too, although it is not on the map's town list.
    var city_data = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("CityData")
    var own_name := str(city_data.city_name).strip_edges() if city_data != null else ""
    if own_name != "":
        taken[own_name] = true
    var pool: Array = []
    for city_name in GameData.city_names:
        var candidate := str(city_name)
        if candidate != "" and not taken.has(candidate):
            pool.append(candidate)
    _shuffle(pool, rng)
    return pool


# A Fisher-Yates shuffle on the given generator. The global random state is not touched.
static func _shuffle(items: Array, rng: RandomNumberGenerator) -> void:
    for i in range(items.size() - 1, 0, -1):
        var j := rng.randi_range(0, i)
        var swap = items[i]
        items[i] = items[j]
        items[j] = swap

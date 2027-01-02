# data_validator.gd
# The runtime validator of data/*.json: the cross-references between the entities and the
# shape of the records.
#
# It is run AFTER the loading of the data and BEFORE the start of the game (see main_menu.gd),
# so that the data author learns about the broken references not from the console, but from a window with
# an exact indication of the problematic entity.
#
# The REFERENCES between the entities are checked (and not the JSON syntax — this is what
# tools/validate_json.py does), and, on top of them, every key of the data against the field
# whitelist of the model (SCHEMA below), including the free keys of the dictionaries, which are
# identifiers themselves (unknown_key). A problem is stored in two layers:
#
#   1) the STRUCTURE — does not depend on the language: what is wrong, where and in which field.
#
#   {
#   2) the TEXT — is translated (see build_text below). It is assembled SEPARATELY from
#      the check exactly because the language can be switched without running the
#      check again: localize_problems() reassembles the texts in the new
#      language from the same structure.
#
#   }
#
# The checks:
#   unknown_field      — a field (or a whole collection) that the data model does not describe
#   unknown_key        — a key of a dictionary ({"produces": {"wheatt": 1}}) names nothing
#   blacklist          — a mod's blacklist names an entity that is neither in the data nor removed
#   id_charset         — an identifier outside ASCII (the Cyrillic in an id is indistinguishable from the Latin)
#   id_lookalike       — an identifier differs from another one only by the lookalike characters
#   produced_in        — a recipe refers to a building that is neither present nor blacklisted
#   result             — a recipe (result / display_result) gives a non-existent resource
#   improved_by        — a resource is improved by a non-existent improvement
#   unlock_improvement — a product is unlocked by a non-existent improvement
#   unlock_tech        — a building/improvement/product/recipe → a non-existent technology
#   good_era           — a product's unlock_tech disagrees with the technologies of the
#                       recipes that produce it (a producing recipe has none at all, or
#                       the earliest gated recipe belongs to another era)
#   profession         — a building/improvement → a non-existent profession
#   category           — a product → a non-existent category
#   product_source     — a product is produced NEITHER by the map, NOR by a recipe
#   group_member       — a non-existent product in an @-group
#   group_member_group — a non-existent @group nested in an @-group
#   group_cycle        — groups nest in a circle, so none of them can be expanded
#   resource_group     — a recipe refers to a non-existent @-group
#   resource           — a recipe requires a non-existent resource
#   consumption_resource— a consumption rule → a non-existent product
#   consumption_group   — a consumption rule → a non-existent @-group
#   consumption_building— a consumption rule → a building that is neither present nor blacklisted
#   consumption_member  — a consumption rule's members map names a product outside its @-group
#   prerequisite       — a technology requires a non-existent technology
#   specialization_*   — a branch names a non-existent predecessor, improvement, good or challenge
#   fame_group         — a fame ladder names a nonexistent goods group
#   fame_trigger       — a tier of the fame of a good counts an unknown way
#   fame_quality       — a tier of the fame waits for a non-existent quality level
#   fame_reward        — a tier of the fame rewards a non-existent good or branch
#   challenge_condition— an era challenge names a check the code does not implement
#   road_level         — a road level has an incorrect or duplicate number
#   road_max_speed     — a road level has a non-positive maximum speed
#   road_work_cost     — a road level has a negative price of a segment
#   road_voyage_effect — a road level's land voyage effect is outside 0..1
#   zone_axes          — a climate zone has an unknown temperature or humidity value
#   zone_terrain       — a climate zone maps a family to a terrain that is not of that family
#   cover_belt         — a cover names a temperature belt the generator never rolls
#   entity_link         — an authored text (a description or a flavor) names an entity that
#                       does not exist
#
# A record of a problem:
#     "kind":        String,  # the machine name of the check, e.g. "produced_in"
#     "check_title": String,  # the heading of the group of the check for the window
#     "target_title":String,  # "Building" — the kind of the entity being searched for ("" — none)
#     "ref_id":      String,  # the searched identifier ("x")
#     "source_kind": String,  # the kind of the owning entity ("recipe")
#     "source_name": String,  # its name from the data ("Grain Mill")
#     "source_id":   String,  # its identifier ("grind_grain_hand")
#     "field":       String,  # the field in which the reference was found
#     "file":        String,  # the file in which the owner of the reference is declared
#     "line":        int,     # the line of the declaration in this file (0 — unknown)
#     "headline":    String,  # the first line of the message
#     "where":       String,  # the second line: where exactly the reference was found
#     "location":    String,  # the third line: "File: …, line N." ("" — none)
#     "message":     String,  # all the lines together (for the logs and the tests)
#
# The class does NOT depend on the autoloads: the data being checked is passed as
# an argument, therefore the validator is run by a headless test on artificial
# data (tests/test_data_validation.gd).
extends RefCounted

# The service marker produced_in: "the recipe is produced in ANY building".
# It is handled in CityData.can_craft_in, therefore this is NOT a broken reference —
# we skip it, otherwise the validator would complain about the pseudo-recipe "empty".
const ANY_BUILDING_MARKER := "*"

# The collection names of the entity references of the authored texts ([ref:...] markup, see
# scripts/entity_refs.gd) → the kind of the entity they name, for the message of the check
# entity_link. The collections are the same as the sections of the encyclopedia.
const LINK_TARGET_KIND := {
    "resources": "product",
    "products": "product",
    "technologies": "technology",
    "buildings": "building",
    "improvements": "improvement",
    "professions": "profession",
}

const EntityRefs = preload("res://scripts/entity_refs.gd")

# --- THE FOREST PLOT: the source of wood that is NOT in produces ---
#
# Wood has two kinds of source. The resources that give it list it in their
# produces ("oak_tree", "campeche_tree", "mulberry_tree"), and that source is
# visible to a naive cross-check. The second one
# is not: the forest plot on an EMPTY forest hex takes its output from the field
# wood_yield of the COVER (data/covers.json), not from a resource on the hex:
#
#   main_map.gd, the production tick → CityData.add_to_storage("wood", …)
#   MapHelpers.get_cover_wood_yield(tile) — cover → wood_yield
#
# The relation "cover → plot → product" is hardcoded, therefore it is not
# visible from the data. Here it is restored READABLY: the cover source exists if
# the plot is declared AND at least one cover has wood_yield > 0. If the author
# removes the plot or the output from the covers — the validator honestly says that
# the wood is unreachable from the covers (see the test tests/test_data_validation.gd).
# The check is kept alongside the produces one, and not replaced by it: a data set
# without the wood resources must still be able to produce wood on a forest hex.
#
# --- THE RULES OF THE IDENTIFIERS ---------------------------------------------
#
const LUMBERJACK_PRODUCT := "wood"
const LUMBERJACK_IMPROVEMENT := "lumberjack_hut"
const COVER_YIELD_FIELD := "wood_yield"

# The identifiers are the keys by which the data is stitched together between the files, and
# therefore because the author searches for them with their eyes in the editor. Both properties break
# silently, therefore they are checked separately.
#
#
# The ALLOWED ALPHABET: the Latin letters a-z, the digits and the underscore. Exactly
# this set is used in all 515 identifiers of data/, therefore the strict
# rule does not give a single false positive. Everything else — spaces,
# hyphens, uppercase, Cyrillic — is an error, and each of them is dangerous: the author does not see
# the difference between "carmine" and "сarmine" (the Cyrillic с) with their eyes.
#
# The characters that are indistinguishable from the Latin ones with the naked eye → their Latin look.
const IDENT_CHARS := "abcdefghijklmnopqrstuvwxyz0123456789_"
const IDENT_UPPER := "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

# They are needed for the hint in the message: to print the "с" in the text is useless —
# the author will read it as a "c" and decide that everything is fine. Therefore the message
# contains the UNICODE CODE (U+0441) and the hint "in the Latin it is a c".
#
# The table is INcomplete and is NOT a mapping of all the lookalike characters: it
# covers the case that has actually occurred (the Cyrillic in the Russian
# layout when typing the Latin ids). If the character is not in the table — the hint
# is simply not output, and this is more honest than guessing the look "with the naked eye".
#
# The Unicode blocks in which the error is plausible. The name of the block is NOT
# stored here: a constant cannot call a translation, and the catalogue builder
# (tools/i18n_build_po.py) takes the msgid as a literal directly in the call
# of translate() — it cannot get it from a dictionary. The labels live in
# _block_label() below, and here only the boundaries of the ranges remain.
const IDENT_LOOKALIKES := {
    "а": "a", "в": "b", "е": "e", "к": "k", "м": "m", "н": "h",
    "о": "o", "р": "p", "с": "c", "т": "t", "у": "y", "х": "x",
    "і": "i", "ј": "j", "ѕ": "s", "ԁ": "d", "һ": "h", "ӏ": "l",
    "А": "A", "В": "B", "Е": "E", "К": "K", "М": "M", "Н": "H",
    "О": "O", "Р": "P", "С": "C", "Т": "T", "У": "Y", "Х": "X",
}

# The Unicode blocks in which the error is plausible. The name of the block is NOT
# stored here: a constant cannot call a translation, and the catalogue builder
# (tools/i18n_build_po.py) takes the msgid as a literal directly in the call
# of translate() — it cannot get it from a dictionary. The labels live in
# _block_label() below, and here only the boundaries of the ranges remain.
const IDENT_BLOCKS := [
    {"from": 0x0400, "to": 0x04FF, "key": "cyrillic"},
    {"from": 0x0370, "to": 0x03FF, "key": "greek"},
    {"from": 0xFF10, "to": 0xFF19, "key": "fullwidth_latin"},
]

# The collections with identifiers: where to look for the declarations.
#
# A single list for the checks id_charset / id_lookalike: they are orthogonal
# to the other checks (those care about the VALUE of the references, these — about the text of the id itself), and
# keeping the list in one place is cheaper than adding it per call into each collection.
# The pairs "the field of GameData → the kind of the entity for the message":
# the second one is needed so that in the text of the problem it says "Product", and not "Resource".
const IDENT_COLLECTIONS := [
    {"field": "products", "kind": "product"},
    {"field": "raw_resources", "kind": "product"},
    {"field": "improvements", "kind": "improvement"},
    {"field": "professions", "kind": "profession"},
    {"field": "product_groups", "kind": "group"},
    {"field": "fame_groups", "kind": "fame_group"},
    {"field": "qualities", "kind": "quality_level"},
    {"field": "special_actions", "kind": "special_action"},
    {"field": "terrains", "kind": "terrain"},
    {"field": "covers", "kind": "cover"},
    {"field": "crafts", "kind": "recipe"},
    {"field": "buildings", "kind": "building"},
    {"field": "technologies", "kind": "technology"},
    {"field": "categories", "kind": "category"},
    {"field": "eras", "kind": "era"},
    {"field": "roads", "kind": "road"},
    {"field": "challenges", "kind": "challenge"},
    {"field": "specializations", "kind": "specialization"},
    {"field": "legendary_persons", "kind": "legendary_person"},
    {"field": "climate_zones", "kind": "climate_zone"},
    {"field": "craft_extras", "kind": "craft_extra"},
    {"field": "craft_extra_kinds", "kind": "craft_extra_kind"},
]

# The quality levels lie not in a dictionary, but in an array inside a dictionary
# (data/qualities.json → "quality_levels": [...]), therefore they are handled
# separately: the walk of the collections above goes through the fields of GameData and such a nested
# list will not see it.
const QUALITY_LEVELS_FIELD := "quality_levels"

# --- THE WHITELIST OF THE FIELDS ----------------------------------------------
#
# The data is addressed by key names: the loader picks the collections it knows, and every record
# is a dictionary whose fields are read by name. A key the model does not know is silently lost —
# a typo in "produces" leaves a resource that yields nothing, a typo in "unlock_tech" a building
# that is available from the start — and the file stays valid JSON the whole time, so neither
# tools/validate_json.py nor a reader of the diff notices anything.
#
# SCHEMA is the single list of what data/*.json may contain, and every key outside it is reported
# as unknown_field. The list describes the DATA MODEL, not the current reads of the code: a field
# the design keeps while no system reads it yet (covers.move_cost_bonus, professions.pseudo) is
# listed as well — otherwise a legitimate file
# would be reported as broken. The check exists for the opposite case: a field nobody planned, which
# the game will never read.
#
# A rule says what a value may hold:
#   LEAF              — a scalar or an array of scalars: there is nothing to descend into;
#   ID_MAP            — an object with free keys (ids) and scalar values: {"wheat": 1};
#   {"id_map": rule}  — the same, but every value follows the rule (terrain_config);
#   {"keys": name}    — the same, and every KEY has to be the id of a declared record of the
#                       registry "name" (see the KEY_* constants below);
#   {"array": rule}   — an array whose every element follows the rule;
#   {"any": [rule…]}  — the field accepts any of the listed forms;
#   {"blocks": {…}}   — named blocks of constants, a constant may also stand at the top level
#                       (data/game_balance.json, see data_loader._flatten_balance_blocks);
#   any other non-empty dictionary — the fixed set of the fields of an object, each with a rule.
#
# A value of a shape the rule does not expect is left alone: the check reports unknown KEYS. A wrong
# shape is a different kind of problem — the game reads such a field with a default, and the
# consequence is visible in the interface.
const LEAF := {}
const ID_MAP := {"id_map": LEAF}

# --- THE FREE KEYS OF THE DICTIONARIES -----------------------------------------
#
# An id map is the second way the data is addressed by name: {"wheat": 1} is not "a field named
# wheat", it is "the record with the identifier wheat". The whitelist cannot see a typo in such a
# key at all — the key name is free, so any spelling is a legal field — and the game, looking the
# key up in the dictionary of the declared records, finds nothing and silently produces nothing.
# Therefore a rule may name the registry its keys belong to, and a key outside it is reported as
# unknown_key.
#
# The registries are read from the same tree that is walked, i.e. from the declarations, and not
# from the assembled collections: a data set whose resources live in another file is one tree.
const KEY_RESOURCES := "resources"
const KEY_GROUP_REFS := "group_refs"
const KEY_COVERS := "covers"
const KEY_TERRAINS := "terrains"
# The terrain families (the field "family" of a terrain record): the keys of a zone's terrain map.
const KEY_TERRAIN_FAMILIES := "terrain_families"
const KEY_IMPROVEMENTS := "improvements"
const KEY_BUILDINGS := "buildings"
const KEY_PROFESSIONS := "professions"
const KEY_PRIORITIES := "priorities"

# The registries that are simply the ids of one collection of records: the name of the registry is
# the name of the collection. The other two are assembled from several places (_key_registries).
# KEY_BUILDINGS is here for the production bonuses of the city buildings (see BUILDING_MAP),
# KEY_PROFESSIONS for the trade bonuses of the professions (see PROFESSION_MAP).
const PLAIN_REGISTRIES := [KEY_RESOURCES, KEY_COVERS, KEY_TERRAINS,
        KEY_IMPROVEMENTS, KEY_BUILDINGS, KEY_PROFESSIONS]

# The kind of the entity a key of the registry has to name — for the text of the problem. The
# @-group reference of KEY_GROUP_REFS is decided per key: "planks" is a resource, "@planks" a group.
const REGISTRY_TARGETS := {
    KEY_RESOURCES: "product",
    KEY_COVERS: "cover",
    KEY_TERRAINS: "terrain",
    KEY_TERRAIN_FAMILIES: "terrain_family",
    KEY_IMPROVEMENTS: "improvement",
    KEY_BUILDINGS: "building",
    KEY_PROFESSIONS: "profession",
    KEY_PRIORITIES: "priority_option",
}

# The collection → the kind of the entity that owns a dictionary in it. The kind is needed by the
# text of unknown_key ("A reference to this product is present in the resource …"): a collection the
# game reads as a config block (map_config, modifiers, priority_names) has no kind, and its problems
# name the field instead of an owner.
const OWNER_KINDS := {
    "resources": "product",
    "buildings": "building",
    "terrains": "terrain",
    "covers": "cover",
    "climate_zones": "climate_zone",
    "improvements": "improvement",
    "legendary_persons": "legendary_person",
}

# The id maps of the model, by the registry of their keys.
#   produces / special_yield / additional_yield — what a resource or a building gives out;
#   additional_cost — a resource OR an @-group of products;
#   cover_chance — the covers that may grow on a terrain;
#   production_multiplier — the improvement whose output is multiplied;
#   building_production_multiplier — the CITY BUILDING whose output is multiplied;
#   profession_production_multiplier — the PROFESSION whose every building is multiplied;
#   priority_names — the labels of the quality priority options.
const RESOURCE_MAP := {"id_map": LEAF, "keys": KEY_RESOURCES}
const COST_MAP := {"id_map": LEAF, "keys": KEY_GROUP_REFS}
const COVER_MAP := {"id_map": LEAF, "keys": KEY_COVERS}
const IMPROVEMENT_MAP := {"id_map": LEAF, "keys": KEY_IMPROVEMENTS}
const BUILDING_MAP := {"id_map": LEAF, "keys": KEY_BUILDINGS}
const PROFESSION_MAP := {"id_map": LEAF, "keys": KEY_PROFESSIONS}
const PRIORITY_MAP := {"id_map": LEAF, "keys": KEY_PRIORITIES}

# The field that identifies a record, where it is not "id": a consumption rule is addressed by the
# resource it spends (data_loader._remember_consumption_sources).
const ENTITY_ID_FIELDS := {
    "consumption": "resource",
}

# A resource on the map, and a product of the city — one collection, split by the "type" field.
# A raw resource carries the fields of the map generation, a product the ones of the warehouse.
const RESOURCE_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "type": LEAF,
    "category": LEAF,
    "icon": LEAF,
    "price": LEAF,
    "color": LEAF,
    "description": LEAF,
    "flavor": LEAF,
    "group": LEAF,
    "subgroup": LEAF,
    "improved_by": LEAF,
    "unlock_improvement": LEAF,
    "unlock_tech": LEAF,
    # The virtual yields (data/products/pseudo.json): science, the share of the collected
    # tax, the seigniorage of the struck coin. They are counted per craft cycle and are never
    # stored, so a recipe declaring one of them skips the check of the stockable result.
    "virtual": LEAF,
    "education_professions": LEAF,
    # The fame of a good: the three optional tiers and the base good of a prestige one.
    "reputation": PRODUCT_FAME_TIER_FIELDS,
    "brand": PRODUCT_FAME_TIER_FIELDS,
    "challenge": PRODUCT_FAME_TIER_FIELDS,
    "brand_of": LEAF,
    "tech_required": LEAF,
    "tech_reveal": LEAF,
    "allowed_terrain": LEAF,
    "allowed_cover": LEAF,
    "allowed_climate_zones": LEAF,
    "produces": RESOURCE_MAP,
    "special_yield": RESOURCE_MAP,
    "strategic": LEAF,
    "breedable": LEAF,
    "breeding": {"array": {"array": {"terrain": LEAF, "cover": LEAF}}},
    "spawn_conditions": {"array": {"array": {"type": LEAF, "chance": LEAF, "terrain_id": LEAF, "cover_id": LEAF}}},
    "spawn_count": LEAF,
    # A feature whose cover already controls rarity can supply a resource on every free match.
    "spawn_on_every_match": LEAF,
    "feed_consumption": LEAF,
    "time_to_mature": LEAF,
    # The legacy consumption "from the resource" (see GameData.get_consumption_consumers): the
    # product is the owner, so the rule has no "resource" field of its own.
    "consumption": {"profession": LEAF, "amount": LEAF, "interval": LEAF, "production_bonus": LEAF,
            "voyage_incident_reduction": LEAF, "voyage_time_reduction": LEAF, "mode": LEAF},
}

const BUILDING_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "flavor": LEAF,
    "icon": LEAF,
    "work_cost": LEAF,
    "maintenance_cost": LEAF,
    "additional_cost": {"any": [COST_MAP, {"array": COST_MAP}]},
    "additional_req": LEAF,
    "additional_yield": RESOURCE_MAP,
    "production_slots": LEAF,
    "default_recipes": LEAF,
    "profession": LEAF,
    "unlock_tech": LEAF,
    "upgrades_into": LEAF,
    "requires_tech": LEAF,
    # A unique building may exist only once in a city, including its queued construction.
    "unique": LEAF,
}

const IMPROVEMENT_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "flavor": LEAF,
    "icon": LEAF,
    "color": LEAF,
    "work_cost": LEAF,
    "maintenance_cost": LEAF,
    "unlock_tech": LEAF,
    "profession": LEAF,
    "no_worker": LEAF,
    "no_road": LEAF,
    "is_canal": LEAF,
    "conducts_water": LEAF,
    "water_body_harbor": LEAF,
    "requires_harbor": LEAF,
    # The layer of the improvement: 1 (the default) is the ordinary single slot;
    # 2 is the second layer, an improvement that stands beside the ordinary one
    # (a dam, for example).
    "layer": LEAF,
    # The improved version(s) this improvement upgrades into (an id or an array of
    # ids — a dam, for example: earthen → stone → concrete).
    "upgrades_into": LEAF,
    # The fixed output of an improvement per second (for example the entertainment of a
    # resort). An improvement with a non-empty additional_yield overrides the resource's own
    # "produces" in the production tick (see main_map/production.gd).
    "additional_yield": RESOURCE_MAP,
    # The improvements that can be built on the same spot instead of this one. The list is
    # resolved on build time: any candidate (from a resource, a cover or breeding) also offers
    # its variants. This is the single mechanism behind the alternative choices and the future
    # upgrades (a catchment → a resort, a woodcutter's camp → a sawmill).
    "variants": {"array": LEAF},
}

# The ingredients of a recipe allow the alternative forms (GameData.parse_craft_resources):
# an object, or an array of terms where a term is an object or an array of objects (OR).
const CRAFT_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "produced_in": LEAF,
    "resources": {"any": [ID_MAP, {"array": {"any": [ID_MAP, {"array": ID_MAP}]}}]},
    "result": ID_MAP,
    "display_result": ID_MAP,
    "time": LEAF,
    "unlock_tech": LEAF,
    # The fame task that opens the recipe (data/challenges.json, the "brand" tier of a product).
    "unlock_challenge": LEAF,
    # The kinds of the additional ingredients the recipe accepts (data/craft_extras.json). The
    # concrete goods are chosen by the player, the result is generated — see GameData.
    "extra_kinds": LEAF,
    # Marks a pass recipe whose output is entertainment (see _is_entertainment_recipe).
    "entertainment": LEAF,
}

const CRAFT_EXTRA_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "kind": LEAF,
    "amount": LEAF,
    "unlock_tech": LEAF,
}

const CRAFT_EXTRA_KIND_FIELDS := {
    "id": LEAF,
    "name": LEAF,
}

const TECHNOLOGY_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "flavor": LEAF,
    "era": LEAF,
    "science_cost": LEAF,
    "icon": LEAF,
    "prerequisites": LEAF,
    "unlock_effects": {"array": {"icon": LEAF, "name": LEAF}},
}

const CATEGORY_FIELDS := {
    "id": LEAF,
    "name": LEAF,
}

# data/subgroups.json — the subgroups of raw resources, and not the goods groups of
# data/product_groups/.
const GROUP_FIELDS := {
    "id": LEAF,
    "name": LEAF,
}

# One requirement of the transition into an era: the units the city must have produced since the
# start of the game. A record names either a category of data/categories.json or a single good.
const ERA_REQUIREMENT_FIELDS := {
    "category": LEAF,
    "product": LEAF,
    "money": LEAF,
    "amount": LEAF,
    "icon": LEAF,
}

const ERA_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "region_width": LEAF,
    # What the city must have produced or earned to enter this era (CityData.get_era_requirements).
    "advance_requirements": {"array": ERA_REQUIREMENT_FIELDS},
}

const PRODUCT_GROUP_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "products": LEAF,
    "icon": LEAF,
}

const PROFESSION_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "icon": LEAF,
    "description": LEAF,
    "flavor": LEAF,
    "pseudo": LEAF,
}

const QUALITY_LEVEL_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "color": LEAF,
    "value": LEAF,
    "stars": LEAF,
    "price_multiplier": LEAF,
    "spawn_weight": LEAF,
}

const ROAD_FIELDS := {
    "id": LEAF,
    "level": LEAF,
    "name": LEAF,
    "description": LEAF,
    "color": LEAF,
    "width": LEAF,
    "work_cost": LEAF,
    "max_speed": LEAF,
    "unlock_tech": LEAF,
    "voyage_time_reduction": LEAF,
    "voyage_incident_reduction": LEAF,
}

const TERRAIN_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "color": LEAF,
    # The terrain family of a terrain: the climate turns every hex of a family into the variety of
    # its belt (a plain becomes a tundra plain, a boreal plain, a steppe, a prairie, a savanna or a
    # tropical plain; a swamp becomes the bog of its belt; a marsh becomes the mudflat of its
    # belt). The water and the deserts have no family.
    "family": LEAF,
    "icons": LEAF,
    "move_cost": LEAF,
    "expansion_cost": LEAF,
    "work_cost_mult": LEAF,
    "unique": LEAF,
    "cluster_size": LEAF,
    "cover_chance": COVER_MAP,
    "fresh_water_source": LEAF,
}

const COVER_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    # The form a cover takes inside "Terrain, Cover", written by the loader from the
    # catalog of the running language. It is part of the merged data, so the schema has
    # to know it: otherwise a translated game reports every cover as an unknown field.
    "name_in_list": LEAF,
    "color": LEAF,
    "icons": LEAF,
    "move_cost_bonus": LEAF,
    "wood_yield": LEAF,
    "fresh_water_source": LEAF,
    # A short explanation shown in the hex tooltip (so the player can tell a
    # flooded forest, unusable for logging, from an ordinary one).
    "description": LEAF,
    # The temperature belts the cover grows in (the values of ZONE_TEMPERATURES). A cover of the
    # water has no climate zone to bind it to a latitude, so it names the belts itself; a belt the
    # generator never rolls would silently keep the cover off the map.
    "temperature_belts": LEAF,
    # true — the smoothing pass gathers the hexes of this cover into patches instead of leaving a
    # scatter of single cells (a coral reef, not a lone bush).
    "clusters": LEAF,
    "terrain_families": LEAF,
    "spawn_chance": LEAF,
    # The improvements that can be built on this cover (in addition to the main one the
    # resource names via improved_by) — a mineral spring: a catchment and a resort. The player
    # chooses at build time.
    "improvement_options": {"array": LEAF},
}

# A climate zone is a pair of the climate axes plus what the relief of its region becomes. The two
# axes are enumerated by _validate_climate_zones: a value outside the list is a zone that never
# appears on the map.
const ZONE_FIELDS := {
    "id": LEAF,
    "temperature": LEAF,
    "humidity": LEAF,
    # The variety of every family of the zone: {"plain": "boreal_plain", …}. The keys are the
    # families (KEY_TERRAIN_FAMILIES), the values — the terrains that carry that family.
    "terrain": {"id_map": {"keys": KEY_TERRAINS}, "keys": KEY_TERRAIN_FAMILIES},
    # The vegetation of the zone: it applies to the relief families of the zone at once. The
    # wetland keeps its own pool (the terrain record of the swamp variety).
    "cover_chance": COVER_MAP,
    # true — the deserts may stand in the zone (the hot dry belts).
    "deserts": LEAF,
}

const SPECIAL_ACTION_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "action_type": LEAF,
    "icon": LEAF,
    "source_terrain": LEAF,
    "source_terrains": LEAF,
    "source_cover": LEAF,
    "result_terrain": LEAF,
    "result_cover": LEAF,
    "work_cost": LEAF,
    "unlock_tech": LEAF,
    # The layer of the improvement a special action works on (the demolition of a
    # second-layer improvement targets "layer": 2, the ordinary one — 1).
    "layer": LEAF,
}

const CONSUMPTION_MEMBER_FIELDS := {
    "interval": LEAF,
    "production_bonus": LEAF,
}

const CONSUMPTION_FIELDS := {
    "resource": LEAF,
    "profession": LEAF,
    "buildings": LEAF,
    "amount": LEAF,
    "interval": LEAF,
    "production_bonus": LEAF,
    "voyage_incident_reduction": LEAF,
    "voyage_time_reduction": LEAF,
    "mode": LEAF,
    "consume_all": LEAF,
    "members": {"id_map": CONSUMPTION_MEMBER_FIELDS},
}

const PRODUCT_GROUP_BONUS_FIELDS := {
    "group_id": LEAF,
    "bonus_type": LEAF,
    "tiers": {"array": {"min_varieties": LEAF, "value": LEAF}},
    "category_groups": LEAF,
    "breadth_tiers": {"array": {"min_categories": LEAF, "value": LEAF}},
    "depth_tiers": {"array": {"min_varieties": LEAF, "value": LEAF}},
    "depth_cap": LEAF,
}

# The bonus types the game implements (the BONUS_* constants of CityData).
const PRODUCT_GROUP_BONUS_TYPES := ["construction_speed", "happiness", "food_variety"]

# The fields each type of bonus reads. A bonus missing one of them is reported, because
# the runtime silently ignores the part of the bonus that has no data for it.
const PRODUCT_GROUP_BONUS_REQUIRED := {
    "construction_speed": ["group_id", "tiers"],
    "happiness": ["group_id", "tiers"],
    "food_variety": ["category_groups", "breadth_tiers", "depth_tiers", "depth_cap"],
}

# A bonus block of a source that is NOT a technology (fresh_water). The maps
# are optional: a block may speed up a whole trade (profession), only the
# improvements of the map, only the city buildings, or a combination. A block
# has no technology of its own — the effect of a technology lives in the record
# of that technology in "tech_modifiers".
const BONUS_BLOCK_FIELDS := {
    "profession_production_multiplier": PROFESSION_MAP,
    "production_multiplier": IMPROVEMENT_MAP,
    "building_production_multiplier": BUILDING_MAP,
}

const MODIFIER_FIELDS := {
    "fresh_water": BONUS_BLOCK_FIELDS,
    "tech_modifiers": {"array": {
        "tech_id": LEAF,
        "icon": LEAF,
        "name": LEAF,
        "requires_water": LEAF,
        "production_multiplier": IMPROVEMENT_MAP,
        "building_production_multiplier": BUILDING_MAP,
        "profession_production_multiplier": PROFESSION_MAP,
        "building_production_slots": BUILDING_MAP,
        "modifiers": {"array": {"target": LEAF, "type": LEAF, "value": LEAF, "mode": LEAF,
                "carriers": {"array": LEAF}}},
    }},
    "terrain_modifiers": {"array": {
        "terrain_id": LEAF,
        "resource_id": LEAF,
        "production_multiplier": LEAF,
    }},
    "improvement_modifiers": {"array": {
        "improvement_id": LEAF,
        "resource_id": LEAF,
        "production_multiplier": LEAF,
    }},
}

# The climate block: the belts of the temperature, the moisture field and the cleanup of the zones
# (see map_generator._apply_climate).
const CLIMATE_FIELDS := {
    "equator_min": LEAF,
    "equator_max": LEAF,
    "tropical_half_rows": LEAF,
    "subtropical_rows": LEAF,
    "mild_rows": LEAF,
    "polar_share": LEAF,
    "warp_rows": LEAF,
    "warp_scale": LEAF,
    "moisture_scale": LEAF,
    "moisture_threshold": LEAF,
    "min_zone_size": LEAF,
    "cover_smoothing": LEAF,
}

const MAP_CONFIG_FIELDS := {
    "start_ring_rows": LEAF,
    "start_ring_cols": LEAF,
    "region_width": LEAF,
    "target_cluster": LEAF,
    "terrain_config": {"id_map": {"density": LEAF, "target_cluster": LEAF}, "keys": KEY_TERRAINS},
    "climate": CLIMATE_FIELDS,
}

# The balance is grouped into blocks by the system that owns the constants; the block names are a
# layout of the file only (data_loader._flatten_balance_blocks).
const GAME_BALANCE_BLOCKS := {
    "city": {
        "base_tax_per_citizen": LEAF,
        "law_cooldown_sec": LEAF,
        "education_access_selected": LEAF,
        "education_access_wealthy": LEAF,
        "education_access_privileged": LEAF,
        "education_access_everyone": LEAF,
        "education_paid_reach": LEAF,
        "education_paid_upkeep": LEAF,
        "education_free_upkeep": LEAF,
        "education_scholarships_upkeep": LEAF,
        "education_paid_cost": LEAF,
        "education_free_cost": LEAF,
        "education_scholarships_cost": LEAF,
        "scholarship_happiness_per_student": LEAF,
        "education_base_ceiling": LEAF,
        "education_ceiling_per_profession": LEAF,
        "education_teacher_per_profession": LEAF,
        "education_load_per_worker": LEAF,
        "general_education_max_bonus": LEAF,
        "lawkeeper_powers_efficiency_step": LEAF,
        "lawkeeper_powers_happiness_step": LEAF,
        "tax_neutral_percent": LEAF,
        "tax_happiness_per_point": LEAF,
        "tax_order_per_point": LEAF,
        "maintenance_warning_interval_sec": LEAF,
        "paper_money_upkeep_multiplier": LEAF,
        "mixed_currency_upkeep_multiplier": LEAF,
        "food_per_citizen": LEAF,
        "food_for_new_settler": LEAF,
        "initial_treasury": LEAF,
        "internal_market_price_multiplier": LEAF,
        "entertainment_base_growth": LEAF,
        "entertainment_per_citizen": LEAF,
        "public_order_base_growth": LEAF,
        "public_order_per_citizen": LEAF,
        "public_order_happiness_threshold": LEAF,
        "happiness_public_order_ratio": LEAF,
        "happiness_entertainment_ratio": LEAF,
        "happiness_base_threshold": LEAF,
        "happiness_growth_factor": LEAF,
        "celebration_duration_sec": LEAF,
        "health_base_growth": LEAF,
        "health_per_citizen": LEAF,
        "health_crowding_reference": LEAF,
        "health_crowding_exponent": LEAF,
        "health_happiness_threshold": LEAF,
        "happiness_health_ratio": LEAF,
        "health_death_rate_base": LEAF,
        "health_death_rate_per_point": LEAF,
        "health_death_rate_max": LEAF,
        "population_birth_cooldown_sec": LEAF,
        "quarantine_decree_cost_per_citizen": LEAF,
        "quarantine_decree_duration_sec": LEAF,
        "quarantine_health_expense_factor": LEAF,
    },
    "craft": {
        "craft_extra_synergy": LEAF,
    },
    "mastery": {
        "mastery_thresholds": {"array": LEAF},
    },
    "breeding": {
        "livestock_breeding_cost": LEAF,
        "breeding_cycle_multiplier": LEAF,
        "breeding_quality_interval_seconds": LEAF,
    },
    "expansion": {
        "expansion_cost_per_hex": LEAF,
        "distance_cost_modifier_per_hex": LEAF,
        "road_distance_cost_modifier_per_hex": LEAF,
        "scouting_cost_per_hex": LEAF,
        "outpost_fee_base": LEAF,
        "outpost_fee_per_hex": LEAF,
    },
    "logistics": {
        "transit_time_per_hex": LEAF,
        "sea_trade_flow_rate": LEAF,
    },
    "foreign_trade": {
        "foreign_partner_count_default": LEAF,
        "foreign_partner_count_min": LEAF,
        "foreign_partner_count_max": LEAF,
        "foreign_buy_price_multiplier": LEAF,
        "foreign_partner_land_min": LEAF,
        "foreign_voyage_minutes_min": LEAF,
        "foreign_voyage_minutes_max": LEAF,
        "foreign_carriers": {"array": {"id": LEAF, "name": LEAF, "mode": LEAF, "tech": LEAF,
                "item": LEAF, "wear": LEAF,
                "capacity": LEAF, "time_factor": LEAF, "incident_chance_factor": LEAF}},
        "foreign_base_capacity": LEAF,
        "foreign_base_incident_chance": LEAF,
        "foreign_incident_rolls": LEAF,
        "foreign_repair_stop_fraction": LEAF,
        "foreign_reputation_units_per_level": LEAF,
        "foreign_reputation_price_step": LEAF,
        "foreign_reputation_price_cap": LEAF,
    },
    "towns": {
        "town_storage_limit": LEAF,
        "town_storage_initial_min": LEAF,
        "town_storage_initial_max": LEAF,
        "town_tick_ticks": LEAF,
        "town_contract_comfort": LEAF,
        "town_contract_drain": LEAF,
        "town_contract_drain_curve": LEAF,
        "town_initial_treasury": LEAF,
        "town_trade_min": LEAF,
        "town_trade_max": LEAF,
        "town_trade_inertia": LEAF,
        "town_trade_bias_strength": LEAF,
        "town_trade_bulk_chance": LEAF,
        "town_trade_bulk_min": LEAF,
        "town_trade_bulk_max": LEAF,
        "town_treasury_trade_min": LEAF,
        "town_treasury_trade_max": LEAF,
        "town_treasury_inertia": LEAF,
        "town_treasury_bias_strength": LEAF,
        "town_treasury_bulk_chance": LEAF,
        "town_treasury_bulk_min": LEAF,
        "town_treasury_bulk_max": LEAF,
        "town_treasury_recovery_threshold": LEAF,
        "town_treasury_recovery_step": LEAF,
    },
}

# data/qualities.json keeps the quality scale at the top level; the loader also accepts it nested
# under a "qualities" key (data_loader.load_all_data), therefore the four fields are listed twice.
const QUALITY_SCALE_FIELDS := {
    "quality_levels": {"array": QUALITY_LEVEL_FIELDS},
    "priority_default": LEAF,
    "priority_options": LEAF,
    "priority_names": PRIORITY_MAP,
}

# --- THE BLACKLIST ---------------------------------------------------------------
#
# A mod may remove vanilla entities (data_loader._apply_blacklist). Its "blacklist" key is
# a dictionary { "<collection>": ["id", …] }, and the whitelist below is what keeps the
# shape of it honest: the keys are the collections of data_loader.BLACKLIST_COLLECTIONS
# (the same list, the two must agree), and an unknown one — "building" for "buildings" —
# is reported like any other unknown field, with the list of the allowed ones. The value
# is a list of identifiers; a single identifier is accepted as well, the same forgiveness
# as the manifest's authors/author.
#
# The shape is all the whitelist can say: a blacklisted entity is REMOVED from the tree,
# so the walk cannot tell a removed one from a typo. That is the business of
# _validate_blacklist below.
const BLACKLIST_ENTRY := {"any": [{"array": LEAF}, LEAF]}
const BLACKLIST_COLLECTIONS := [
    "resources",
    "crafts",
    "buildings",
    "improvements",
    "technologies",
    "categories",
    "groups",
    "eras",
    "product_groups",
    "professions",
    "quality_levels",
    "roads",
    "terrains",
    "covers",
    "climate_zones",
    "special_actions",
    "challenges",
    "fame_groups",
    "consumption",
    "legendary_persons",
]
const BLACKLIST_FIELDS := {
    "resources": BLACKLIST_ENTRY,
    "crafts": BLACKLIST_ENTRY,
    "buildings": BLACKLIST_ENTRY,
    "improvements": BLACKLIST_ENTRY,
    "technologies": BLACKLIST_ENTRY,
    "categories": BLACKLIST_ENTRY,
    "groups": BLACKLIST_ENTRY,
    "eras": BLACKLIST_ENTRY,
    "product_groups": BLACKLIST_ENTRY,
    "professions": BLACKLIST_ENTRY,
    "quality_levels": BLACKLIST_ENTRY,
    "roads": BLACKLIST_ENTRY,
    "terrains": BLACKLIST_ENTRY,
    "covers": BLACKLIST_ENTRY,
    "climate_zones": BLACKLIST_ENTRY,
    "special_actions": BLACKLIST_ENTRY,
    "challenges": BLACKLIST_ENTRY,
    "fame_groups": BLACKLIST_ENTRY,
    "consumption": BLACKLIST_ENTRY,
    "legendary_persons": BLACKLIST_ENTRY,
}

# The condition that keeps a specialization unavailable (data/specializations.json). One record is
# one condition; the fields it may use are the union of the types — which fields a type needs is
# decided by CityData._specialization_condition_met.
const SPECIALIZATION_CONDITION_FIELDS := {
    "type": LEAF,
    "id": LEAF,
    "value": LEAF,
    "amount": LEAF,
}

const SPECIALIZATION_BONUS_FIELDS := {
    "type": LEAF,
    "value": LEAF,
    # The improvements the bonus acts on; an absent field means every improvement.
    "improvements": {"array": LEAF},
    # The goods the bonus acts on; an absent field means every good of the system it names.
    "products": {"array": LEAF},
}

# What a tier of the fame of a good gives away (data/products/*.json, data/challenges.json). The
# fields one type needs and the ones it ignores are the union of the types, as with the conditions
# of a specialization; ChallengeManager._apply_reward reads them.
const CHALLENGE_REWARD_FIELDS := {
    "type": LEAF,
    "value": LEAF,
    "id": LEAF,
    "product": LEAF,
}

# The three optional blocks a product record may carry: the soft reputation, the brand of the city
# and the challenge of the era. They share one counter (see the header comment of
# data/products/food.json), so they share the shape of a rule.
const PRODUCT_FAME_TIER_FIELDS := {
    "id": LEAF,
    "threshold": LEAF,
    "trigger": LEAF,
    "min_quality": LEAF,
    "name": LEAF,
    "description": LEAF,
    "icon": LEAF,
    "reward": {"any": [CHALLENGE_REWARD_FIELDS, {"array": CHALLENGE_REWARD_FIELDS}]},
}

const FAME_GROUP_FIELDS := {
    "id": LEAF,
    "product_group": LEAF,
    "icon": LEAF,
    "reputation": PRODUCT_FAME_TIER_FIELDS,
    "brand": PRODUCT_FAME_TIER_FIELDS,
    "challenge": PRODUCT_FAME_TIER_FIELDS,
}

# The ways a tier of the fame counts its units (data/products/*.json, the "trigger" field). A value
# outside this list counts nothing: the game refuses to guess what an unknown trigger means, and a
# good whose fame never arrives is the bug the author has to hear about.
const FAME_TRIGGERS := ["sell", "produce"]

const CHALLENGE_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "icon": LEAF,
    # The identifier of the check in ChallengeManager._challenge_conditions().
    "condition": LEAF,
    # Whether the challenge is taken off the list once completed; without the field it repeats.
    "once": LEAF,
    # The era the challenge is offered in; without the field every era offers it.
    "era": LEAF,
    "reward": {"any": [CHALLENGE_REWARD_FIELDS, {"array": CHALLENGE_REWARD_FIELDS}]},
}

const SPECIALIZATION_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "icon": LEAF,
    # The name of the branch as a phrase, when "<name> specialization" is not one.
    "full_name": LEAF,
    # The predecessors, in the format of the technologies: [["a", "b"], ["c"]] is (a AND b) OR c.
    "prerequisites": LEAF,
    # One condition or a list of them: the list means "all of them must hold".
    "unlock": {"any": [
        {"array": SPECIALIZATION_CONDITION_FIELDS},
        SPECIALIZATION_CONDITION_FIELDS,
    ]},
    "bonuses": {"array": SPECIALIZATION_BONUS_FIELDS},
    # The non-numeric consequences of the branch: a building, a recipe, a mechanic.
    "effects": {"array": LEAF},
}

const SPECIALIZATION_CONFIG_FIELDS := {
    "thresholds": {"array": LEAF},
}

const LEGENDARY_PERSON_FIELDS := {
    "id": LEAF,
    "name": LEAF,
    "description": LEAF,
    "icon": LEAF,
    "profession": LEAF,
    "buildings": {"array": LEAF},
    "unlock": {"any": [
        {"array": SPECIALIZATION_CONDITION_FIELDS},
        SPECIALIZATION_CONDITION_FIELDS,
    ]},
    "efficiency_multiplier": LEAF,
    "counts_as_population": LEAF,
    "immortal": LEAF,
    "automatic_assignment": LEAF,
    "replace_worker": LEAF,
    "reassignable": LEAF,
}

const MESSAGE_FIELDS := {
    "id": LEAF,
    "text": LEAF,
    "importance": LEAF,
    "icon": LEAF,
    # An optional entity id in the call context; its picture wins over "icon".
    "icon_from": LEAF,
    "icon_collection": LEAF,
    "category": LEAF,
}

# The kind of the entity a blacklisted identifier names — for the text of the problem of
# _validate_blacklist. The whitelist reports an unknown COLLECTION, that check an unknown
# ENTITY inside a known one, and the author has to read which of the two it is.
const BLACKLIST_KINDS := {
    "resources": "product",
    "crafts": "recipe",
    "buildings": "building",
    "improvements": "improvement",
    "technologies": "technology",
    "categories": "category",
    "groups": "group",
    "eras": "era",
    "product_groups": "group",
    "professions": "profession",
    "quality_levels": "quality_level",
    "roads": "road",
    "terrains": "terrain",
    "covers": "cover",
    "climate_zones": "climate_zone",
    "special_actions": "special_action",
    "challenges": "challenge",
    "fame_groups": "fame_group",
    "consumption": "consumption_rule",
    "legendary_persons": "legendary_person",
}

# The root of data/*.json: every top-level key of every file, merged into one tree. A key outside
# this list is an unknown collection — the loader skips it, and everything under it is lost.
const SCHEMA := {
    "resources": {"array": RESOURCE_FIELDS},
    "crafts": {"array": CRAFT_FIELDS},
    "craft_extras": {"array": CRAFT_EXTRA_FIELDS},
    "craft_extra_kinds": {"array": CRAFT_EXTRA_KIND_FIELDS},
    "buildings": {"array": BUILDING_FIELDS},
    "improvements": {"array": IMPROVEMENT_FIELDS},
    "technologies": {"array": TECHNOLOGY_FIELDS},
    "categories": {"array": CATEGORY_FIELDS},
    "groups": {"array": GROUP_FIELDS},
    "eras": {"array": ERA_FIELDS},
    "product_groups": {"array": PRODUCT_GROUP_FIELDS},
    "professions": {"array": PROFESSION_FIELDS},
    "quality_levels": {"array": QUALITY_LEVEL_FIELDS},
    "roads": {"array": ROAD_FIELDS},
    "terrains": {"array": TERRAIN_FIELDS},
    "covers": {"array": COVER_FIELDS},
    "climate_zones": {"array": ZONE_FIELDS},
    "special_actions": {"array": SPECIAL_ACTION_FIELDS},
    "consumption": {"array": CONSUMPTION_FIELDS},
    "product_group_bonuses": {"array": PRODUCT_GROUP_BONUS_FIELDS},
    "modifiers": MODIFIER_FIELDS,
    "map_config": MAP_CONFIG_FIELDS,
    "game_balance": {"blocks": GAME_BALANCE_BLOCKS},
    "specializations": {"array": SPECIALIZATION_FIELDS},
    "legendary_persons": {"array": LEGENDARY_PERSON_FIELDS},
    "challenges": {"array": CHALLENGE_FIELDS},
    "fame_groups": {"array": FAME_GROUP_FIELDS},
    "messages": {"array": MESSAGE_FIELDS},
    "specialization_config": SPECIALIZATION_CONFIG_FIELDS,
    "city_names": {"array": LEAF},
    "priority_default": LEAF,
    "priority_options": LEAF,
    "priority_names": PRIORITY_MAP,
    "qualities": QUALITY_SCALE_FIELDS,
    "blacklist": BLACKLIST_FIELDS,
}

# The kinds of the entities that occur in the text of the problem.
#
# This is a list for the substitution of the fallback kind, and not a source of the labels: the
# labels themselves live in entity_forms() below. A dictionary with the names would stand exactly
# for the reason that its values would not get into the translation catalogue — see the note
# to entity_forms() about how the builder reads them.
const ENTITIES := [
    "building", "product", "improvement", "technology", "profession", "concept",
    "category", "group", "recipe", "road", "terrain", "terrain_family", "cover", "climate_zone", "era",
    "quality_level", "priority_option", "special_action", "consumption_rule",
    "craft_extra", "craft_extra_kind", "specialization", "legendary_person",
    "challenge", "fame_group", "trigger", "condition", "modifier_block",
]


# The names of the kind of the entity in three grammatical forms:
#   title  — the genitive case ("There is no building with the identifier "x"");
#   ref    — the accusative case ("A reference to this building is present in…");
#   source — the prepositional case ("…is present in the recipe "…"").
#
# English does not know the cases, therefore the three forms are three different msgids
# ("Building", "this building", "building"), and in Russian they correspond to
# "здания", "это здание", "здании". At that time msgctxt is not needed: the English
# texts are different anyway, and the difference goes into the very wording. Exactly the same
# trick as with the plural forms in consumption_ui.gd.
#
# The labels are listed EXPLICITLY, as literals directly in the calls of translate(), and not
# taken from the dictionary of the constant. This is a requirement of the catalogue builder:
# tools/i18n_build_po.py parses the code line by line and takes the msgid as a literal in
# this call. A dictionary would hide the msgid from the scanner, and in locale/<code>.po
# there simply would be no translations of these labels — they would remain
# English in any language.
#
# fallback — the kind for the case of an unknown key: "product" for the searched
# entity, "recipe" for the owner of the reference (see _add).
static func entity_forms(kind: String, fallback: String = "product") -> Dictionary:
    if not ENTITIES.has(kind):
        kind = fallback
    match kind:
        "building":
            return {"title": TranslationServer.translate("Building", "validator_entity_title_building"),
                "ref": TranslationServer.translate("this building", "validator_entity_ref_building"),
                "source": TranslationServer.translate("building", "validator_entity_source_building")}
        "product":
            return {"title": TranslationServer.translate("Product", "validator_entity_title_product"),
                "ref": TranslationServer.translate("this product", "validator_entity_ref_product"),
                "source": TranslationServer.translate("product", "validator_entity_source_product")}
        "improvement":
            return {"title": TranslationServer.translate("Improvement", "validator_entity_title_improvement"),
                "ref": TranslationServer.translate("this improvement", "validator_entity_ref_improvement"),
                "source": TranslationServer.translate("improvement", "validator_entity_source_improvement")}
        "technology":
            return {"title": TranslationServer.translate("Technology", "validator_entity_title_technology"),
                "ref": TranslationServer.translate("this technology", "validator_entity_ref_technology"),
                "source": TranslationServer.translate("technology", "validator_entity_source_technology")}
        "profession":
            return {"title": TranslationServer.translate("Profession", "validator_entity_title_profession"),
                "ref": TranslationServer.translate("this profession", "validator_entity_ref_profession"),
                "source": TranslationServer.translate("profession", "validator_entity_source_profession")}
        "concept":
            return {"title": TranslationServer.translate("Game concept", "validator_entity_title_concept"),
                "ref": TranslationServer.translate("this game concept", "validator_entity_ref_concept"),
                "source": TranslationServer.translate("game concept", "validator_entity_source_concept")}
        "category":
            return {"title": TranslationServer.translate("Category", "validator_entity_title_category"),
                "ref": TranslationServer.translate("this category", "validator_entity_ref_category"),
                "source": TranslationServer.translate("category", "validator_entity_source_category")}
        "fame_group":
            return {"title": TranslationServer.translate("Fame group", "validator_entity_title_fame_group"),
                "ref": TranslationServer.translate("this fame group", "validator_entity_ref_fame_group"),
                "source": TranslationServer.translate("fame group", "validator_entity_source_fame_group")}
        "group":
            return {"title": TranslationServer.translate("Goods group", "validator_entity_title_group"),
                "ref": TranslationServer.translate("this goods group", "validator_entity_ref_group"),
                "source": TranslationServer.translate("goods group", "validator_entity_source_group")}
        "recipe":
            return {"title": TranslationServer.translate("Recipe", "validator_entity_title_recipe"),
                "ref": TranslationServer.translate("this recipe", "validator_entity_ref_recipe"),
                "source": TranslationServer.translate("recipe", "validator_entity_source_recipe")}
        "modifier_block":
            return {"title": TranslationServer.translate("Modifier block", "validator_entity_title_modifier_block"),
                "ref": TranslationServer.translate("this modifier block", "validator_entity_ref_modifier_block"),
                "source": TranslationServer.translate("modifier block", "validator_entity_source_modifier_block")}
        "road":
            return {"title": TranslationServer.translate("Road level", "validator_entity_title_road"),
                "ref": TranslationServer.translate("this road level", "validator_entity_ref_road"),
                "source": TranslationServer.translate("road level", "validator_entity_source_road")}
        "terrain":
            return {"title": TranslationServer.translate("Terrain", "validator_entity_title_terrain"),
                "ref": TranslationServer.translate("this terrain", "validator_entity_ref_terrain"),
                "source": TranslationServer.translate("terrain", "validator_entity_source_terrain")}
        "cover":
            return {"title": TranslationServer.translate("Terrain cover", "validator_entity_title_cover"),
                "ref": TranslationServer.translate("this terrain cover", "validator_entity_ref_cover"),
                "source": TranslationServer.translate("terrain cover", "validator_entity_source_cover")}
        "terrain_family":
            return {"title": TranslationServer.translate("Terrain family", "validator_entity_title_terrain_family"),
                "ref": TranslationServer.translate("this terrain family", "validator_entity_ref_terrain_family"),
                "source": TranslationServer.translate("terrain family", "validator_entity_source_terrain_family")}
        "climate_zone":
            return {"title": TranslationServer.translate("Climate zone", "validator_entity_title_climate_zone"),
                "ref": TranslationServer.translate("this climate zone", "validator_entity_ref_climate_zone"),
                "source": TranslationServer.translate("climate zone", "validator_entity_source_climate_zone")}
        "era":
            return {"title": TranslationServer.translate("Era", "validator_entity_title_era"),
                "ref": TranslationServer.translate("this era", "validator_entity_ref_era"),
                "source": TranslationServer.translate("era", "validator_entity_source_era")}
        "quality_level":
            return {"title": TranslationServer.translate("Quality level", "validator_entity_title_quality_level"),
                "ref": TranslationServer.translate("this quality level", "validator_entity_ref_quality_level"),
                "source": TranslationServer.translate("quality level", "validator_entity_source_quality_level")}
        "consumption_rule":
            return {"title": TranslationServer.translate("Consumption rule", "validator_entity_title_consumption_rule"),
                "ref": TranslationServer.translate("this consumption rule", "validator_entity_ref_consumption_rule"),
                "source": TranslationServer.translate("consumption rule", "validator_entity_source_consumption_rule")}
        "craft_extra":
            return {"title": TranslationServer.translate("Additional ingredient", "validator_entity_title_craft_extra"),
                "ref": TranslationServer.translate("this additional ingredient", "validator_entity_ref_craft_extra"),
                "source": TranslationServer.translate("additional ingredient", "validator_entity_source_craft_extra")}
        "craft_extra_kind":
            return {"title": TranslationServer.translate("Additional ingredient kind", "validator_entity_title_craft_extra_kind"),
                "ref": TranslationServer.translate("this additional ingredient kind", "validator_entity_ref_craft_extra_kind"),
                "source": TranslationServer.translate("additional ingredient kind", "validator_entity_source_craft_extra_kind")}
        "priority_option":
            return {"title": TranslationServer.translate("Quality priority option", "validator_entity_title_priority_option"),
                "ref": TranslationServer.translate("this quality priority option", "validator_entity_ref_priority_option"),
                "source": TranslationServer.translate("quality priority option", "validator_entity_source_priority_option")}
        "specialization":
            return {"title": TranslationServer.translate("Specialization", "validator_entity_title_specialization"),
                "ref": TranslationServer.translate("this specialization", "validator_entity_ref_specialization"),
                "source": TranslationServer.translate("specialization", "validator_entity_source_specialization")}
        "legendary_person":
            return {"title": TranslationServer.translate("Legendary person", "validator_entity_title_legendary_person"),
                "ref": TranslationServer.translate("this legendary person", "validator_entity_ref_legendary_person"),
                "source": TranslationServer.translate("legendary person", "validator_entity_source_legendary_person")}
        "challenge":
            return {"title": TranslationServer.translate("Challenge", "validator_entity_title_challenge"),
                "ref": TranslationServer.translate("this challenge", "validator_entity_ref_challenge"),
                "source": TranslationServer.translate("challenge", "validator_entity_source_challenge")}
        "trigger":
            return {"title": TranslationServer.translate("Fame trigger", "validator_entity_title_trigger"),
                "ref": TranslationServer.translate("this fame trigger", "validator_entity_ref_trigger"),
                "source": TranslationServer.translate("fame trigger", "validator_entity_source_trigger")}
        "condition":
            return {"title": TranslationServer.translate("Challenge condition", "validator_entity_title_condition"),
                "ref": TranslationServer.translate("this challenge condition", "validator_entity_ref_condition"),
                "source": TranslationServer.translate("challenge condition", "validator_entity_source_condition")}
        _:
            # A special action closes the list: an unknown kind substitutes
            # the fallback above, one can only get here with a typo in the code.
            return {"title": TranslationServer.translate("Special action", "validator_entity_title_special_action"),
                "ref": TranslationServer.translate("this special action", "validator_entity_ref_special_action"),
                "source": TranslationServer.translate("special action", "validator_entity_source_special_action")}


# The heading of the group of the check for the window of the problems. The order of the blocks is set by
# CHECK_ORDER, and not by this list.
#
# As well as the labels of the entities, the headings are listed as literals directly in the calls
# of translate() — otherwise the catalogue builder will not see them (see entity_forms).
static func check_title(kind: String) -> String:
    match kind:
        "unknown_field":
            return TranslationServer.translate("Field is not part of the data model")
        "unknown_key":
            return TranslationServer.translate("Key of a dictionary names a nonexistent entity")
        "blacklist":
            return TranslationServer.translate("Blacklist names a nonexistent entity")
        "id_charset":
            return TranslationServer.translate("Disallowed characters in an identifier")
        "id_lookalike":
            return TranslationServer.translate("Identifier is indistinguishable from another by eye")
        "produced_in":
            return TranslationServer.translate("Recipe is produced in a nonexistent building")
        "result":
            return TranslationServer.translate("Recipe yields a nonexistent resource")
        "improved_by":
            return TranslationServer.translate("Resource is improved by a nonexistent improvement")
        "unlock_improvement":
            return TranslationServer.translate("Product is unlocked by a nonexistent improvement")
        "unlock_tech":
            return TranslationServer.translate("Reference to a nonexistent technology")
        "good_era":
            return TranslationServer.translate("Product technology disagrees with its recipes")
        "profession":
            return TranslationServer.translate("Reference to a nonexistent profession")
        "category":
            return TranslationServer.translate("Reference to a nonexistent category")
        "product_source":
            return TranslationServer.translate("Product has no source (neither the map nor a recipe produces it)")
        "group_member":
            return TranslationServer.translate("Nonexistent product in a goods group")
        "group_member_group":
            return TranslationServer.translate("Nonexistent goods group in a goods group")
        "group_cycle":
            return TranslationServer.translate("Cyclic nesting of goods groups")
        "bonus_type":
            return TranslationServer.translate("Diversity bonus has an unknown type")
        "bonus_fields":
            return TranslationServer.translate("Diversity bonus is missing required fields")
        "bonus_group":
            return TranslationServer.translate("Diversity bonus references a nonexistent goods group")
        "bonus_group_duplicate":
            return TranslationServer.translate("Diversity bonus lists a goods group more than once")
        "food_variety_member":
            return TranslationServer.translate("Diet category lists a product that is not a base food")
        "food_variety_overlap":
            return TranslationServer.translate("Food product is listed in more than one diet category")
        "food_variety_uncovered":
            return TranslationServer.translate("Food product belongs to no diet category")
        "resource_group":
            return TranslationServer.translate("Recipe references a nonexistent goods group")
        "resource":
            return TranslationServer.translate("Recipe references a nonexistent resource")
        "consumption_resource":
            return TranslationServer.translate("Consumption rule references a nonexistent product")
        "consumption_group":
            return TranslationServer.translate("Consumption rule references a nonexistent goods group")
        "consumption_building":
            return TranslationServer.translate("Consumption rule references a nonexistent building")
        "consumption_member":
            return TranslationServer.translate("Consumption rule overrides a product outside its group")
        "craft_extra":
            return TranslationServer.translate("Additional ingredient spends a nonexistent product")
        "craft_extra_kind":
            return TranslationServer.translate("Reference to a nonexistent additional ingredient kind")
        "prerequisite":
            return TranslationServer.translate("Technology requires a nonexistent technology")
        "foreign_carrier_progression":
            return TranslationServer.translate("Foreign trade carrier: broken progression")
        "foreign_carrier_item":
            return TranslationServer.translate("Foreign trade carrier: unknown carrier good")
        "foreign_carrier_wear":
            return TranslationServer.translate("Foreign trade carrier: wear must be positive")
        "specialization_prerequisite":
            return TranslationServer.translate("Specialization requires a nonexistent specialization")
        "specialization_improvement":
            return TranslationServer.translate("Specialization bonus names a nonexistent improvement")
        "fame_group":
            return TranslationServer.translate("Fame group references a nonexistent goods group")
        "fame_trigger":
            return TranslationServer.translate("The fame of a good counts an unknown trigger")
        "fame_quality":
            return TranslationServer.translate("The fame of a good names a nonexistent quality")
        "fame_reward":
            return TranslationServer.translate("The fame of a good rewards a nonexistent entity")
        "brand_ungranted":
            return TranslationServer.translate("The prestige good is granted by no rung of the fame")
        "specialization_challenge":
            return TranslationServer.translate("Specialization waits for a nonexistent challenge")
        "specialization_technology":
            return TranslationServer.translate("Specialization waits for a nonexistent technology")
        "specialization_building":
            return TranslationServer.translate("Specialization waits for a nonexistent building")
        "legendary_person_reference":
            return TranslationServer.translate("Legendary person references a nonexistent entity")
        "recipe_challenge":
            return TranslationServer.translate("Recipe waits for a nonexistent challenge")
        "specialization_product":
            return TranslationServer.translate("Specialization bonus names a nonexistent product")
        "specialization_group":
            return TranslationServer.translate("Specialization bonus names a nonexistent goods group")
        "challenge_condition":
            return TranslationServer.translate("Challenge names a condition the game does not check")
        "road_level":
            return TranslationServer.translate("Road level: wrong or duplicate number")
        "road_max_speed":
            return TranslationServer.translate("Road max speed must be greater than zero")
        "road_work_cost":
            return TranslationServer.translate("Road work cost cannot be negative")
        "road_voyage_effect":
            return TranslationServer.translate("Road voyage effect must be between 0 and 1")
        "zone_axes":
            return TranslationServer.translate("Climate zone: unknown climate axis value")
        "zone_terrain":
            return TranslationServer.translate("Climate zone: the family is not mapped to a terrain of that family")
        "cover_belt":
            return TranslationServer.translate("Terrain cover: unknown temperature belt")
        "era_requirement":
            return TranslationServer.translate("Requirement of an era names a nonexistent entity")
        "era_requirement_source":
            return TranslationServer.translate("Requirement of an era must name exactly one thing to count")
        "era_requirement_amount":
            return TranslationServer.translate("Requirement of an era must ask for a positive amount")
        "entity_link":
            return TranslationServer.translate("Link in an authored text names a nonexistent entity")
        _:
            # An unknown kind of the check: we show the machine name — by it one can see
            # what is missing in CHECK_ORDER, and it survives any language.
            return kind

# The index of the origin of the entities of the current run: "collection:id" → file+line.
# It is filled in in validate(), and is read in _add(). It is empty, if the data has come
# from somewhere without the index (the synthetic data in the test) — then the problem
# simply does not get the rows with the file, and does not crash.
var _sources: Dictionary = {}

# The registries of the free keys of the dictionaries for the current run (see KEY_* above). They
# are built by the walk of the tree, once per run, and are read by _check_dict_key — the same
# reason as for _sources: passing them through a dozen signatures would only add noise.
var _registries: Dictionary = {}

# The data object of the current run: it is needed by gd_craft_alternatives to normalize
# the alternative ingredients. It is set in validate().
var _game_data = null

# The kind of the owning entity → the top-level collection in data/*.json, in which
# it is declared. It is needed in order to find its file: the key of the index of the origin
# is built as "<collection>:<id>".
#
# The owner "product" is a resource, and it lies in the common collection "resources"
# (the raw materials and the products in one list, the type is distinguished by the field "type"). Therefore
# SOURCE_COLLECTIONS differs from ENTITIES: there "product" is an ENTITY
# (an object being referred to), here — the kind of the OWNER (an object which
# refers).
const SOURCE_COLLECTIONS := {
    "recipe": "crafts",
    "building": "buildings",
    "improvement": "improvements",
    "technology": "technologies",
    "product": "resources",
    "group": "product_groups",
    "fame_group": "fame_groups",
    "road": "roads",
    # The consumption rule does not declare itself by the field "id" (see data_loader
    # _remember_consumption_sources), therefore its "resource" serves as the identifier of the record in the index
    # of the origin.
    "consumption_rule": "consumption",
    "craft_extra": "craft_extras",
    "craft_extra_kind": "craft_extra_kinds",
    # The kinds that are needed only by the checks of the identifiers: they are declared in
    # their collections, but no other check refers to them.
    "terrain": "terrains",
    "cover": "covers",
    "climate_zone": "climate_zones",
    "era": "eras",
    "quality_level": "quality_levels",
    "special_action": "special_actions",
    # A prestige branch is owned by the specialization that waits for the fame of a good, and an era
    # task by the challenge record that declares it: both are the source of a problem now.
    "specialization": "specializations",
    "legendary_person": "legendary_persons",
    "challenge": "challenges",
}

# The order of the output of the blocks of problems in the window.
const CHECK_ORDER := [
    "unknown_field",
    "unknown_key",
    "blacklist",
    "id_charset",
    "id_lookalike",
    "produced_in",
    "result",
    "product_source",
    "improved_by",
    "unlock_improvement",
    "unlock_tech",
    "good_era",
    "profession",
    "category",
    "group_member",
    "group_member_group",
    "group_cycle",
    "bonus_type",
    "bonus_fields",
    "bonus_group",
    "bonus_group_duplicate",
    "food_variety_member",
    "food_variety_overlap",
    "food_variety_uncovered",
    "resource_group",
    "resource",
    "consumption_resource",
    "consumption_group",
    "consumption_building",
    "consumption_member",
    "craft_extra",
    "craft_extra_kind",
    "prerequisite",
    "specialization_prerequisite",
    "specialization_improvement",
    "fame_group",
    "fame_trigger",
    "fame_quality",
    "fame_reward",
    "brand_ungranted",
    "specialization_challenge",
    "specialization_technology",
    "specialization_building",
    "legendary_person_reference",
    "recipe_challenge",
    "specialization_product",
    "specialization_group",
    "challenge_condition",
    "road_level",
    "road_max_speed",
    "road_work_cost",
    "road_voyage_effect",
    "zone_axes",
    "zone_terrain",
    "cover_belt",
    "era_requirement",
    "era_requirement_source",
    "era_requirement_amount",
    "entity_link",
]


# The main entry point. gd is any object with the fields of GameData
# (the autoload GameData or a separate instance in the test).
# It returns an array of the records of the problems (see the header of the file), empty — if everything is clean.
func validate(gd: Object) -> Array:
    var problems: Array = []
    # The index of the origin of the entities (the file + the line of the declaration) is needed by all
    # the checks at once, and passing it through every function would mean
    # adding an extra parameter to a dozen signatures. Therefore it lives on
    # the instance and is filled in once per run.
    _sources = _source_index(gd)
    _game_data = gd

    var buildings := _index_by_id(gd.buildings)
    var technologies := _index_by_id(gd.technologies)
    var categories := _index_by_id(gd.categories)
    # All three are already id -> data dictionaries in GameData (data_loader.gd).
    var improvements: Dictionary = gd.improvements
    var professions: Dictionary = gd.professions
    var products: Dictionary = gd.products
    var raw_resources: Dictionary = gd.raw_resources
    var product_groups: Dictionary = gd.product_groups
    # The members the game reads have the nested groups already expanded. The nesting itself is
    # checked on the declarations: an "@group" is not a product id, and a cycle disappears in the
    # expansion. Data written by hand for a test has no separate declarations.
    var declared_groups: Dictionary = product_groups
    if gd.get("product_group_declarations") is Dictionary \
            and not (gd.product_group_declarations as Dictionary).is_empty():
        declared_groups = gd.product_group_declarations
    var group_names: Dictionary = gd.product_group_names
    # These three are already the dictionaries id -> data in GameData (data_loader.gd).
    var terrains: Dictionary = gd.terrains
    var all_resources: Dictionary = {}
    all_resources.merge(raw_resources)
    all_resources.merge(products)
    var blacklisted: Dictionary = gd.get("blacklisted")
    var blacklisted_buildings: Dictionary = blacklisted.get("buildings", {})
    var blacklisted_resources: Dictionary = blacklisted.get("resources", {})
    var blacklisted_crafts: Dictionary = blacklisted.get("crafts", {})
    # The fame tasks and the era tasks the blacklists removed (data_loader
    # ._record_removed_challenge_id). A branch or a recipe that waits for a removed task is
    # dormant, not a broken reference — the author of the mod removed the task on purpose, and
    # the wait is what the removal leaves behind (the same forgiveness as a recipe tied to a
    # blacklisted building, see the produced_in check below).
    var removed_challenge_ids: Dictionary = gd.get("removed_challenge_ids")
    if not (removed_challenge_ids is Dictionary):
        removed_challenge_ids = {}
    var challenges := _index_by_id(gd.get("challenges"))
    var fame_groups := _index_by_id(gd.get("fame_groups"))
    # The task identifiers the gates of the data may name: the challenges of the era and the tiers of
    # the fame of a good. Built before the recipes, which are checked against them.
    var challenge_owners := all_resources.duplicate()
    # The group identifiers live in their own namespace; do not overwrite a product with the same id.
    for gid in fame_groups:
        challenge_owners["fame_group:" + str(gid)] = fame_groups[gid]
    var challenge_ids := _challenge_ids(challenges, challenge_owners)

    _validate_schema(gd, problems)
    _validate_identifiers(gd, problems)
    _validate_blacklist(gd, problems)
    _validate_crafts(gd.crafts, buildings, blacklisted_buildings, technologies,
            all_resources, product_groups, challenge_ids, removed_challenge_ids, problems)
    _validate_craft_extras(gd, all_resources, technologies, product_groups, problems)
    _validate_buildings(gd.buildings, technologies, professions, problems)
    _validate_improvements(improvements, technologies, professions, problems)
    _validate_resources(products, raw_resources, categories, technologies, improvements, problems)
    _validate_good_eras(products, gd.crafts, technologies, gd.eras, blacklisted_crafts, problems)
    for pid in products:
        var product: Dictionary = products[pid]
        if product.has("education_professions"):
            _check_profession_ref(product.education_professions, professions, problems,
                    "product", str(product.get("name", pid)), pid, "education_professions")
    _validate_product_sources(products, _produced_ids(gd, all_resources), problems)
    _validate_product_groups(declared_groups, group_names, products, problems)
    _validate_diversity_bonuses(gd.get("diversity_bonuses"), products, product_groups,
            group_names, problems)
    _validate_consumption(gd.consumption_rules, products, product_groups, professions,
            buildings, blacklisted_buildings, blacklisted_resources, problems)
    _validate_technologies(technologies, problems)
    _validate_foreign_carriers(gd, technologies, products, problems)
    _validate_tech_modifiers(gd.modifiers, technologies, problems)
    var legendary_person_records = gd.get("legendary_persons")
    if not (legendary_person_records is Array):
        legendary_person_records = []
    _validate_authored_links({
        "resources": raw_resources,
        "products": products,
        "technologies": technologies,
        "buildings": buildings,
        "improvements": improvements,
        "professions": professions,
        "legendary_persons": _index_by_id(legendary_person_records),
    }, blacklisted, gd.get("game_concepts") if gd.get("game_concepts") is Array else [], problems)
    _validate_specializations(gd.specializations, improvements, all_resources, product_groups,
            challenge_ids, removed_challenge_ids, technologies, buildings, blacklisted_buildings, problems)
    _validate_legendary_persons(legendary_person_records, professions, buildings,
            technologies, _index_by_id(gd.specializations), improvements, all_resources,
            challenge_ids, removed_challenge_ids, blacklisted_buildings, problems)
    _validate_fame(all_resources, _quality_levels(gd), _index_by_id(gd.specializations),
            challenges, _known_challenge_conditions(), product_groups, fame_groups, problems)
    _validate_roads(gd.roads, technologies, problems)
    _validate_era_requirements(gd.eras, categories, products, problems)
    _validate_climate_zones(gd.climate_zones, terrains, _climate_families(terrains, gd.map_config), problems)
    _validate_cover_belts(gd.covers, problems)
    _validate_cover_improvements(gd.covers, improvements, problems)

    _sort_problems(problems)
    return problems


# --- THE WHITELIST OF THE FIELDS: THE WALK -------------------------------------
#
# The walk goes over the merged tree of data/*.json (GameData.raw_data), and not over the assembled
# collections: a goods group keeps only its members in GameData (the name and the icon live in side
# dictionaries), the balance is flattened out of its blocks, and a collection the loader does not know
# is dropped altogether — in the assembled data there is nothing left to point at. The tree is the only
# place where every key the author wrote is still present, with its own file and line.
#
# The same walk checks the free keys of the dictionaries (unknown_key): they are identifiers, and the
# registries they are checked against are read from this very tree (see _key_registries).
#
# Data without the tree (the synthetic set of the test, a GameData assembled by hand) skips the check:
# there is nothing to walk, and the cross-reference checks above do not depend on it.
func _validate_schema(gd: Object, problems: Array) -> void:
    var data = gd.get("raw_data")
    if not (data is Dictionary) or data.is_empty():
        return
    _registries = _key_registries(data)
    for key in data.keys():
        var collection := str(key)
        var rule = SCHEMA.get(collection, null)
        if not (rule is Dictionary):
            _add_unknown_field(problems, {"collection": collection, "id": "", "name": "", "path": ""},
                    collection, "", [], {"root": true})
            continue
        var value = data[key]
        # A collection of records: every element is an entity of its own, and the path of a problem
        # starts at the record, not at the collection.
        if rule.has("array") and value is Array:
            for entity in value:
                _walk_schema(entity, rule["array"], _entity_context(collection, entity), problems)
        else:
            _walk_schema(value, rule, {"collection": collection, "id": "", "name": "", "path": ""},
                    problems)


# The context of one record: which collection it belongs to, how it is addressed in the origin index
# ("collection:id") and how it is named in the message.
func _entity_context(collection: String, entity) -> Dictionary:
    var context := {"collection": collection, "id": "", "name": "", "path": ""}
    if not (entity is Dictionary):
        return context
    var id_field := str(ENTITY_ID_FIELDS.get(collection, "id"))
    var id := _as_id(entity.get(id_field, ""))
    context["id"] = id
    context["name"] = _entity_name(entity, id)
    return context


# One value against its rule. A rule the walker does not recognise as a marker is the set of the
# fields of an object (see the vocabulary above SCHEMA).
func _walk_schema(value, rule, context: Dictionary, problems: Array) -> void:
    if not (rule is Dictionary) or rule.is_empty():
        return
    if rule.has("id_map"):
        _walk_id_map(value, rule, context, problems)
        return
    if rule.has("any"):
        for alternative in rule["any"]:
            if _rule_accepts(alternative, value):
                _walk_schema(value, alternative, context, problems)
                return
        return
    if rule.has("array"):
        if not (value is Array):
            return
        var index := 0
        for item in value:
            _walk_schema(item, rule["array"], _child_context(context, "[%d]" % index), problems)
            index += 1
        return
    if rule.has("blocks"):
        _walk_blocks(value, rule["blocks"], context, problems)
        return
    _walk_fields(value, rule, context, problems)


# An object whose keys are ids (the resources of a "produces", the improvements of a multiplier).
#
# The keys are the data, not the model: the field whitelist knows nothing about them, and the value
# under a wrong key is lost without a trace. Therefore a rule may name the registry its keys have to
# belong to ("keys"), and every key outside it is reported. A rule without "keys" (a recipe's
# ingredients — the check of the recipes already walks them) leaves the keys alone.
#
# The values are descended into only when the rule describes them.
func _walk_id_map(value, rule, context: Dictionary, problems: Array) -> void:
    if not (value is Dictionary):
        return
    var inner = rule.get("id_map", LEAF)
    var registry := str(rule.get("keys", ""))
    for key in value.keys():
        var name := str(key)
        if not registry.is_empty():
            _check_dict_key(problems, context, registry, name)
        _walk_schema(value[key], inner, _child_context(context, name), problems)


func _check_dict_key(problems: Array, context: Dictionary, registry: String, key: String) -> void:
    var known: Dictionary = _registries.get(registry, {})
    if known.has(key):
        return
    var removed_buildings: Dictionary = {}
    if registry == KEY_BUILDINGS and str(context.get("collection", "")) == "modifiers" \
            and str(context.get("path", "")).begins_with("tech_modifiers["):
        var removed = _game_data.get("blacklisted")
        if removed is Dictionary:
            removed_buildings = removed.get(KEY_BUILDINGS, {})
    # Modifier targets removed by a blacklist are optional; misspelled targets are not.
    if removed_buildings.has(key):
        return
    # A missing collection is reported elsewhere, but a fully blacklisted one still catches typos.
    if known.is_empty() and removed_buildings.is_empty():
        return
    var target := str(REGISTRY_TARGETS.get(registry, "product"))
    # The reference to an @-group is written with the "@", and it is the group that is missing.
    if registry == KEY_GROUP_REFS and key.begins_with("@"):
        target = "group"
    # The field is the path of the MAP, and not of the key: the key itself goes into ref_id, where
    # the window highlights it.
    var field := str(context.get("path", ""))
    if field.is_empty():
        field = str(context.get("collection", ""))
    var collection := str(context.get("collection", ""))
    # The owner is an entity only when the collection is one AND the record has an identifier: a
    # config block has neither, and the message names the field instead (see build_text).
    var owner_kind := str(OWNER_KINDS.get(collection, ""))
    if owner_kind.is_empty() or str(context.get("id", "")).is_empty():
        owner_kind = ""
    _push(problems, "unknown_key", target, key, owner_kind,
            str(context.get("name", "")), str(context.get("id", "")), field,
            {}, _origin_key(context))


# The registries of the keys, built from the declarations of the same tree that is walked.
#
#   resources    — every record of the "resources" collection: the raw materials of the map and the
#                  products of the city lie in one list (they differ by the field "type"), and the
#                  game looks both of them up in one space (GameData.products + raw_resources);
#   group_refs   — the same plus "@<group>": additional_cost accepts both;
#   covers, terrains, improvements, buildings — the ids of the collections of the
#                   same name; "buildings" is needed by the production bonuses that
#                   target a city building (building_production_multiplier);
#   priorities   — the VALUES of priority_options, not ids: the options are declared by a list.
func _key_registries(data: Dictionary) -> Dictionary:
    var sets := {}
    for registry in PLAIN_REGISTRIES:
        sets[registry] = _declared_ids(data.get(registry, []))

    var refs: Dictionary = (sets[KEY_RESOURCES] as Dictionary).duplicate()
    for group_id in _declared_ids(data.get("product_groups", [])):
        refs["@" + str(group_id)] = true
    sets[KEY_GROUP_REFS] = refs

    # The terrain families: the field "family" of the terrain records. A key of terrain_config names
    # either a family (the climate turns every hex of it into the variety of its belt) or a terrain
    # the climate leaves alone (a lake, a desert), so the terrain registry takes both.
    var families := {}
    for record in data.get(KEY_TERRAINS, []):
        if record is Dictionary:
            var family := str(record.get("family", ""))
            if family != "":
                families[family] = true
    sets[KEY_TERRAIN_FAMILIES] = families
    var terrain_names: Dictionary = sets[KEY_TERRAINS]
    for family in families.keys():
        terrain_names[family] = true
    sets[KEY_TERRAINS] = terrain_names

    var priorities := {}
    for option in _as_string_list(data.get("priority_options", [])):
        priorities[option] = true
    # data/qualities.json keeps the scale at the top level; the loader also accepts it nested under
    # "qualities" (see QUALITY_SCALE_FIELDS).
    var qualities = data.get("qualities", null)
    if qualities is Dictionary:
        for option in _as_string_list(qualities.get("priority_options", [])):
            priorities[option] = true
    sets[KEY_PRIORITIES] = priorities

    return sets


# The identifiers declared by a collection of records: {"id": …} → {id: true}.
#
# id_field is the field the records are addressed by, where it is not "id" (the
# consumption rules — "resource", see ENTITY_ID_FIELDS).
func _declared_ids(records, id_field: String = "id") -> Dictionary:
    var out := {}
    if not (records is Array):
        return out
    for record in records:
        if not (record is Dictionary):
            continue
        var id := _as_id(record.get(id_field, ""))
        if not id.is_empty():
            out[id] = true
    return out


# --- THE BLACKLIST ---------------------------------------------------------------
#
# A blacklisted entity is REMOVED from the merged tree, so the tree can no longer tell a
# removed one from an entity that never existed: both are simply absent. The loader
# therefore keeps what it removed (GameData.blacklisted, filled by data_loader
# ._apply_blacklist), and an entry that is neither present in its collection nor removed
# is a typo — a silent no-op the author believes works.
#
# The blacklist of the tree is the union of the mods' blacklists (a top-level dictionary
# is merged like any other), so an entity a later mod brought back is present and passes;
# the record of the removed ones covers the rest. The shape of the blacklist itself —
# an unknown collection, a value that is not a list — is the whitelist's business
# (BLACKLIST_FIELDS), and this check skips what the whitelist already reports.
func _validate_blacklist(gd: Object, problems: Array) -> void:
    var data = gd.get("raw_data")
    if not (data is Dictionary) or data.is_empty():
        return
    var blacklist = data.get("blacklist", null)
    if not (blacklist is Dictionary) or blacklist.is_empty():
        return
    var removed: Dictionary = gd.get("blacklisted")
    if not (removed is Dictionary):
        removed = {}
    for collection in blacklist.keys():
        var name := str(collection)
        if not BLACKLIST_COLLECTIONS.has(name):
            continue
        var declared := _declared_ids(data.get(name, []),
                str(ENTITY_ID_FIELDS.get(name, "id")))
        var gone: Dictionary = removed.get(name, {})
        if not (gone is Dictionary):
            gone = {}
        for id in _as_string_list(blacklist[collection]):
            if declared.has(id) or gone.has(id):
                continue
            _push(problems, "blacklist", str(BLACKLIST_KINDS.get(name, "product")), id,
                    "", "", "", name, {}, "@key:blacklist")


func _walk_fields(value, fields: Dictionary, context: Dictionary, problems: Array) -> void:
    if not (value is Dictionary):
        return
    for key in value.keys():
        var field := str(key)
        var child := _child_context(context, field)
        if not fields.has(field):
            _add_unknown_field(problems, context, field, str(child["path"]), fields.keys(), {})
            continue
        _walk_schema(value[key], fields[field], child, problems)


# The balance of data/game_balance.json: the constants are grouped into named blocks, and the loader
# accepts a constant both inside its block and at the top level (data_loader._flatten_balance_blocks),
# therefore the top level allows the block names AND any constant of any block.
func _walk_blocks(value, blocks: Dictionary, context: Dictionary, problems: Array) -> void:
    if not (value is Dictionary):
        return
    var flat := {}
    for block in blocks.values():
        if block is Dictionary:
            for field in block.keys():
                flat[field] = true
    for key in value.keys():
        var field := str(key)
        var child := _child_context(context, field)
        if blocks.has(field):
            # The block is not an entity of the data, but it is the owner of the constants in it,
            # and the message has to name it: "in the city block" is what the author is looking for.
            var block_context := context.duplicate()
            block_context["name"] = field
            block_context["path"] = field
            _walk_schema(value[key], blocks[field], block_context, problems)
        elif not flat.has(field):
            _add_unknown_field(problems, context, field, str(child["path"]), blocks.keys(), {})


# Whether a rule expects this container at all. A field of another shape is not a key problem and is
# left alone: the model is checked, not the types.
static func _rule_accepts(rule, value) -> bool:
    if not (rule is Dictionary) or rule.is_empty():
        return true
    if rule.has("array"):
        return value is Array
    return value is Dictionary


# The context of a nested value: the same record, one step deeper in the path.
static func _child_context(context: Dictionary, segment: String) -> Dictionary:
    var child := context.duplicate()
    var path := str(context.get("path", ""))
    if segment.begins_with("["):
        child["path"] = path + segment
    elif path.is_empty():
        child["path"] = segment
    else:
        child["path"] = path + "." + segment
    return child


# The record of one unknown key.
#
# ref_id is the key itself — the window highlights exactly it. field is the path inside the record
# ("breeding[2].terrain"): a nested key has to be findable, and "terrain" alone would read as a field
# of the record itself. The allowed list goes into the message: a typo is fixed by looking at the right
# spelling, and the record with 26 fields is not something to guess.
func _add_unknown_field(problems: Array, context: Dictionary, field: String, path: String,
        allowed: Array, extra: Dictionary) -> void:
    var collection := str(context.get("collection", ""))
    var entity_id := str(context.get("id", ""))
    var source_name := str(context.get("name", ""))
    if source_name.is_empty():
        source_name = collection
    var payload := extra.duplicate()
    payload["allowed"] = allowed
    _push(problems, "unknown_field", "", field, collection, source_name, entity_id, path,
            payload, _origin_key(context))


# The key of the origin index for a record: its own declaration ("crafts:bread") when the index knows
# it, otherwise the file where the collection itself is declared ("@key:product_group_bonuses"). A collection
# without an indexed id — the diversity bonuses of data/bonuses.json have no "id" field — still gets a
# file, only a coarser one: the first line of the collection instead of the line of the record.
func _origin_key(context: Dictionary) -> String:
    var collection := str(context.get("collection", ""))
    var entity_id := str(context.get("id", ""))
    if not entity_id.is_empty():
        var exact := "%s:%s" % [collection, entity_id]
        if _sources.has(exact):
            return exact
    return "@key:%s" % collection


    # The raw materials and the products in one space for the references to the resources:
    # a recipe is allowed to require both "clay" (a raw material) and "flour" (a product).
    #
    # --- THE IDENTIFIERS: THE ALPHABET AND THE LOOKALIKES ----------------------------------
    #
    # ONLY the declarations are checked (the field "id"), and not the references to them. This is not
    # a simplification, but a consequence of the structure of the other checks: if a reference
    # contains the same non-ASCII character as the declaration, — this check will find
    # the problem; if it points to a Latin identifier — it will be found by any of
    # the checks of the broken references. A separate pass over the references would not find a single
    # new case.
func _validate_identifiers(gd: Object, problems: Array) -> void:
    # All the declared identifiers: id → the details about the declaration.
    # It is filled in by one pass over the collections, because the lookalikes are searched
    # over ALL the declarations at once: "сarmine" by itself is a typo in one
    # line, and next to the already existing "carmine" — also a dead duplicate.
    var declared := {}

    for entry in IDENT_COLLECTIONS:
        var field := str(entry["field"])
        var kind := str(entry["kind"])
        var collection = gd.get(field)

        if collection is Dictionary:
            for key in collection:
                var entity = collection[key]
                # The key of the dictionary is the same id as in the field "id". We take the id from
                # the data, but even if the field has been lost — the key is still known.
                var id := _as_id(entity.get("id", "")) if entity is Dictionary else ""
                if id.is_empty():
                    id = str(key)
                _collect_identifier(declared, problems, field, kind, id,
                        entity if entity is Dictionary else {})
            # The quality levels lie not in a dictionary, but in an array INSIDE it
            # (data/qualities.json → "quality_levels": [...]) — a pass over the
            # fields of GameData will not see such a nested list.
            _collect_quality_levels(declared, problems, collection)
        elif collection is Array:
            for entity in collection:
                if not (entity is Dictionary):
                    continue
                _collect_identifier(declared, problems, field, kind,
                        _as_id(entity.get("id", "")), entity)

    _check_lookalikes(declared, problems)


func _collect_quality_levels(declared: Dictionary, problems: Array,
        collection: Dictionary) -> void:
    var levels = collection.get(QUALITY_LEVELS_FIELD, null)
    if not (levels is Array):
        return
    for level in levels:
        if not (level is Dictionary):
            continue
        _collect_identifier(declared, problems, QUALITY_LEVELS_FIELD,
                "quality_level", _as_id(level.get("id", "")), level)


# Remembers the declaration and checks its alphabet.
func _collect_identifier(declared: Dictionary, problems: Array, collection: String,
        kind: String, id: String, entity: Dictionary) -> void:
    if id.is_empty():
        return
    declared[id] = {"collection": collection, "kind": kind, "entity": entity}
    _check_ident_charset(problems, id, kind, entity)


# The positions of the characters outside the allowed alphabet:
# [{ "pos": int, "char": String, "code": int, "block": String, "lookalike": String }, …]
#
# block — the ORIGINAL name of the block (the English msgid), and not a ready-made label:
# it only becomes a translation at the moment the text is assembled (build_text), otherwise
# a language change would not rebuild the message that has already been assembled.
func _bad_ident_chars(id: String) -> Array:
    var bad: Array = []
    var index := 0
    for ch in id:
        if not IDENT_CHARS.contains(ch) and not IDENT_UPPER.contains(ch):
            bad.append({
                "pos": index,
                "char": ch,
                "code": ch.unicode_at(0),
                "block": _ident_block_name(ch.unicode_at(0)),
                "lookalike": str(IDENT_LOOKALIKES.get(ch, "")),
            })
        index += 1
    return bad


# block is the ORIGINAL name of the block (the English msgid), and not a ready label:
# it becomes a translation only at the building of the text (build_text), otherwise a change of
# the language would not reassemble the already built message.
func _ident_block_name(code: int) -> String:
    for block in IDENT_BLOCKS:
        if code >= int(block["from"]) and code <= int(block["to"]):
            return str(block["key"])
    return ""


# The key of the Unicode block in which the character has got. An empty string — the block is not
# listed: labelling it at random is less honest than not labelling it at all.
# which block it is from — this is the second half of the value of the hint (the first one is the
# code itself).
#
# msgid as literals directly in the calls — for the same reason as in
# entity_forms(): otherwise the catalogue builder will not see these three words.
static func _block_label(key: String) -> String:
    match key:
        "cyrillic":
            return TranslationServer.translate("Cyrillic")
        "greek":
            return TranslationServer.translate("Greek")
        "fullwidth_latin":
            return TranslationServer.translate("Fullwidth Latin")
        _:
            return ""


# One problem per identifier with ALL the bad characters at once: in "cоal"
# there are two of them, and one line has to be fixed — two rows in the window about the same
# fix only annoy. The list of the bad characters goes into the structure of the
# problem ("bad_chars"), the text is assembled by build_text.
func _check_ident_charset(problems: Array, id: String, kind: String,
        entity: Dictionary) -> void:
    var bad := _bad_ident_chars(id)
    if bad.is_empty():
        return

    _push(problems, "id_charset", kind, id, kind,
            _entity_name(entity, id), id, "id", {"bad_chars": bad})


# Two identifiers differing only by the lookalike characters ("carmine" and
# "сarmine") — for the engine these are TWO different resources. A reference to the Latin
# "carmine" passes any check, because it exists, and the Cyrillic one lies dead weight. The real
# checks of the references skip this case entirely — therefore it is caught here.
func _check_lookalikes(declared: Dictionary, problems: Array) -> void:
    # The normalized id → ALL the declarations giving such a form.
    var groups := {}
    for id in declared:
        var key := _ascii_fold(id)
        if not groups.has(key):
            groups[key] = []
        (groups[key] as Array).append(id)

    for key in groups:
        var members: Array = groups[key]
        if members.size() < 2:
            # A loner. If it is the Cyrillic, id_charset has already caught it: there is
            # nothing to compare with.
            continue
            # A loner. If it is the Cyrillic, id_charset has already caught it: there is
            # nothing to compare with.
        var latin := ""
        for id in members:
            if _ascii_fold(id) == id:
                latin = id
                break

        # We report one problem per group: several participants are
        # the same typo, and there is no reason to list it twice.
        for id in members:
            if id == latin:
                continue
            var info: Dictionary = declared[id]
            var latin_info: Dictionary = declared[latin]

        # In a group of two or more participants the Latin spelling is necessarily present:
        # two DIFFERENT purely Latin ids cannot normalize into one
        # string (for the Latin the fold is an identity mapping).
        # Therefore all the "extra" ones are those where fold has replaced something.
            _push(problems, "id_lookalike", str(latin_info["kind"]), latin,
                    str(info["kind"]), _entity_name(info["entity"], id), id, "id",
                    {"latin": latin})


# Brings the characters that are indistinguishable from the Latin ones to the Latin look. It serves
# ONLY for the comparison of the ids with each other, and never — for the editing of the data.
func _ascii_fold(id: String) -> String:
    var result := ""
    for ch in id:
        result += str(IDENT_LOOKALIKES.get(ch, ch))
    return result
        #
        # We report one problem per group: several participants are
        # the same typo, and there is no reason to list it twice.
func _validate_roads(roads, technologies: Dictionary, problems: Array) -> void:
    if not (roads is Array):
        return
    var seen_levels := {}
    for road in roads:
        if not (road is Dictionary):
            continue
        var road_id := str(road.get("id", ""))
        var rname := _entity_name(road, road_id)

        _check_tech_ref(road.get("unlock_tech", null), technologies, problems,
                "road", rname, road_id, "unlock_tech")

        var level := int(road.get("level", 0))
        if level <= 0:
            _add(problems, "road_level", "road", road_id,
                    "road", rname, road_id, "level")
        elif seen_levels.has(level):
            _add(problems, "road_level", "road", road_id,
                    "road", rname, road_id, "level")
        else:
            seen_levels[level] = true

        if int(road.get("max_speed", 0)) <= 0:
            _add(problems, "road_max_speed", "road", road_id,
                    "road", rname, road_id, "max_speed")
        if int(road.get("work_cost", 0)) < 0:
            _add(problems, "road_work_cost", "road", road_id,
                    "road", rname, road_id, "work_cost")
        for field in ["voyage_time_reduction", "voyage_incident_reduction"]:
            if not road.has(field):
                continue
            var value := float(road.get(field, 0.0))
            if value < 0.0 or value > 1.0:
                _add(problems, "road_voyage_effect", "road", road_id,
                        "road", rname, road_id, field)


# --- THE REQUIREMENTS OF THE ERA TRANSITION ---------------------------------------
#
# A requirement names exactly one thing to count — a category of data/categories.json, a single
# good, or the coins the city earns ("money") — and the counter is what the current era has
# produced or earned. An identifier that names nothing leaves the goal unreachable: the city
# produces forever and is never offered the transition, and nothing in the data points back at the
# typo. A record that names two things (or none) is just as silent: the counter reads the first one
# it finds, and the rest of the goal is never measured. A non-positive amount is the other silent
# failure: zero is met before the era begins, and a negative one is never met.
func _validate_era_requirements(eras, categories: Dictionary, products: Dictionary,
        problems: Array) -> void:
    if not (eras is Array):
        return
    for era in eras:
        if not (era is Dictionary):
            continue
        var requirements = era.get("advance_requirements", [])
        if not (requirements is Array):
            continue
        var era_id := str(era.get("id", ""))
        var era_name := _entity_name(era, era_id)
        for req in requirements:
            if not (req is Dictionary):
                continue
            var category_id := _as_id(req.get("category", null))
            var product_id := _as_id(req.get("product", null))
            # The flag is read exactly as the game reads it (CityData.is_money_requirement):
            # only a real boolean true counts. A string here is a typo that would otherwise
            # switch the whole goal to the money without a word.
            var money_raw = req.get("money", null)
            var money := money_raw is bool and bool(money_raw)
            var named := 0
            if not category_id.is_empty():
                named += 1
                if not categories.has(category_id):
                    _add(problems, "era_requirement", "category", category_id,
                            "era", era_name, era_id, "advance_requirements")
            if not product_id.is_empty():
                named += 1
                if not products.has(product_id):
                    _add(problems, "era_requirement", "product", product_id,
                            "era", era_name, era_id, "advance_requirements")
            if money:
                named += 1
            if named != 1 or (money_raw != null and not (money_raw is bool)):
                _add(problems, "era_requirement_source", "era", era_id,
                        "era", era_name, era_id, "advance_requirements",
                        {"named": named})
            var amount := int(req.get("amount", 0))
            if amount <= 0:
                _add(problems, "era_requirement_amount", "era", era_id,
                        "era", era_name, era_id, "advance_requirements",
                        {"amount": amount})


# --- THE CLIMATE ZONES ------------------------------------------------------------
# The two axes are enumerated, and the generator compares them with its own constants: any other
# spelling would silently remove the zone from the map (the pair stays empty and the generator
# falls back to another zone of the same temperature).
const ZONE_TEMPERATURES := ["polar", "cold", "mild", "subtropical", "tropical"]
const ZONE_HUMIDITIES := ["wet", "dry"]

# The families the climate turns into varieties: the keys of terrain_config that are not a terrain
# of their own (a lake or a desert is placed as it is). These are exactly the families every zone
# has to map, otherwise the hexes of the family keep a raw family name on the map instead of a
# terrain.
func _climate_families(terrains: Dictionary, map_config: Dictionary) -> Array:
    var declared := {}
    for terrain_id in terrains.keys():
        var family := str(terrains[terrain_id].get("family", ""))
        if family != "":
            declared[family] = true
    var result: Array = []
    for key in map_config.get("terrain_config", {}).keys():
        var name := str(key)
        if declared.has(name) and not result.has(name):
            result.append(name)
    result.sort()
    return result

func _validate_climate_zones(zones, terrains: Dictionary, families: Array, problems: Array) -> void:
    if zones == null:
        return
    var records: Array = []
    if zones is Dictionary:
        records = zones.values()
    elif zones is Array:
        records = zones
    for zone in records:
        if not (zone is Dictionary):
            continue
        var zone_id := str(zone.get("id", ""))
        var zname := _entity_name(zone, zone_id)

        var temperature := str(zone.get("temperature", ""))
        if not ZONE_TEMPERATURES.has(temperature):
            _add(problems, "zone_axes", "climate_zone", temperature, "climate_zone", zname, zone_id, "temperature")
        var humidity := str(zone.get("humidity", ""))
        if not ZONE_HUMIDITIES.has(humidity):
            _add(problems, "zone_axes", "climate_zone", humidity, "climate_zone", zname, zone_id, "humidity")

        var mapping: Variant = zone.get("terrain", {})
        if not (mapping is Dictionary):
            continue
        for family in families:
            var terrain_id := str(mapping.get(family, ""))
            if terrain_id == "":
                # A missing mapping: the field names the family, the reference stays empty.
                _add(problems, "zone_terrain", "climate_zone", "", "climate_zone", zname, zone_id, family)
                continue
            if not terrains.has(terrain_id):
                _add(problems, "zone_terrain", "climate_zone", terrain_id, "climate_zone", zname, zone_id, family)
                continue
            if str(terrains[terrain_id].get("family", "")) != family:
                _add(problems, "zone_terrain", "climate_zone", terrain_id, "climate_zone", zname, zone_id, family)

# A cover restricts itself to the temperature belts by their spelling (data/covers.json →
# "temperature_belts"), and the generator compares that spelling literally — exactly as it compares
# the axes of a climate zone. A belt nobody rolls drops out of the pool, so the cover loses that
# belt; a cover whose list holds ONLY misspelled belts loses every belt and never appears on the map
# at all, which no other check sees: the reference to the cover itself is intact.
func _validate_cover_belts(covers: Dictionary, problems: Array) -> void:
    for cover_id in covers.keys():
        var cover: Variant = covers[cover_id]
        if not (cover is Dictionary):
            continue
        var belts: Array = _as_string_list(cover.get("temperature_belts", []))
        if belts.is_empty():
            continue
        var cover_name := _entity_name(cover, str(cover_id))
        for belt in belts:
            if not ZONE_TEMPERATURES.has(str(belt)):
                _add(problems, "cover_belt", "cover", str(belt), "cover", cover_name, str(cover_id),
                        "temperature_belts")


# Each named improvement of a cover must exist (a typo would silently disable a build choice).
func _validate_cover_improvements(covers: Dictionary, improvements: Dictionary,
        problems: Array) -> void:
    for cover_id in covers.keys():
        var cover: Variant = covers[cover_id]
        if not (cover is Dictionary):
            continue
        var cover_name := _entity_name(cover, str(cover_id))
        for imp_id in _as_string_list(cover.get("improvement_options", [])):
            if not improvements.has(imp_id):
                _add(problems, "improved_by", "improvement", imp_id,
                        "cover", cover_name, str(cover_id), "improvement_options")


# --- THE RECIPES ---------------------------------------------------------------
# produced_in, result / display_result, the resources (including the @-groups), unlock_tech,
# unlock_challenge.
func _validate_crafts(crafts, buildings: Dictionary, blacklisted_buildings: Dictionary,
        technologies: Dictionary, all_resources: Dictionary, product_groups: Dictionary,
        challenge_ids: Dictionary, removed_challenge_ids: Dictionary, problems: Array) -> void:
    for craft in crafts:
        if not (craft is Dictionary):
            continue
        var craft_id := str(craft.get("id", ""))
        var craft_name := _entity_name(craft, craft_id)

            # The owner of the problem is the corrupted declaration (it is the one that has to be deleted),
            # therefore it is in the source_id, and not the Latin spelling. The texts
            # are assembled by build_text from this structure.
        for building_id in _as_string_list(craft.get("produced_in", [])):
            if building_id == ANY_BUILDING_MARKER:
                continue
            # A recipe tied only to a blacklisted building is dormant, not malformed.
            if not buildings.has(building_id) and not blacklisted_buildings.has(building_id):
                _add(problems, "produced_in", "building", building_id,
                        "recipe", craft_name, craft_id, "produced_in")

        # Brings the characters that are indistinguishable from the Latin ones to the Latin look. It serves
        # ONLY for the comparison of the ids with each other, and never — for the editing of the data.
        for field in ["result", "display_result"]:
            for product_id in _as_dict(craft.get(field, {})).keys():
                if not all_resources.has(str(product_id)):
                    _add(problems, "result", "product", str(product_id),
                            "recipe", craft_name, craft_id, field)

        # The reference to a technology (common with the other entities) and the level
        # numbers themselves are checked. We check the numbers because they hit the gameplay silently:
        # max_speed = 0 will give a segment that carries nothing, and this is visible only in the
        # game; work_cost with a fraction will be rounded up and will "eat" a coin for no reason.
        # The resources in both admissible forms: the classical object { key: amount }
        # and the array of OR-groups (the alternative ingredients, see GameData.gd).
        # Every variant of every OR-group is checked the same way as a classical key.
        for variant in _craft_resource_variants(craft):
            var res_key := str(variant.get("key", ""))
            if res_key.is_empty():
                continue
            if res_key.begins_with("@"):
                if not product_groups.has(res_key.substr(1)):
                    _add(problems, "resource_group", "group", res_key,
                            "recipe", craft_name, craft_id, "resources",
                            _at_sign_hint(res_key, all_resources, product_groups))
            elif not all_resources.has(res_key):
                _add(problems, "resource", "product", res_key,
                        "recipe", craft_name, craft_id, "resources",
                        _at_sign_hint(res_key, all_resources, product_groups))

        # --- THE RECIPES ---------------------------------------------------------------
        # produced_in, result / display_result, the resources (including the @-groups), unlock_tech.
        _check_tech_ref(craft.get("unlock_tech", ""), technologies, problems,
                "recipe", craft_name, craft_id, "unlock_tech")
        # The task the recipe waits for. A wrong identifier locks the recipe for good: the gate is
        # never paid, and the city is left with a row it can never work. A task a blacklist removed
        # leaves the recipe dormant rather than broken (see removed_challenge_ids).
        _check_challenge_ref(craft.get("unlock_challenge", ""), challenge_ids, removed_challenge_ids, problems,
                "recipe", craft_name, craft_id, "unlock_challenge")


        # produced_in → a building. "*" is the service marker "in any building".
        # unlock_tech, profession.
func _validate_buildings(buildings, technologies: Dictionary, professions: Dictionary,
        problems: Array) -> void:
    for building in buildings:
        if not (building is Dictionary):
            continue
        var building_id := str(building.get("id", ""))
        var building_name := _entity_name(building, building_id)

        _check_tech_ref(building.get("requires_tech", ""), technologies, problems,
                "building", building_name, building_id, "requires_tech")
        _check_tech_ref(building.get("unlock_tech", ""), technologies, problems,
                "building", building_name, building_id, "unlock_tech")
        _check_profession_ref(building.get("profession", ""), professions, problems,
                "building", building_name, building_id, "profession")


# --- THE ADDITIONAL INGREDIENTS OF THE RECIPES ----------------------------------
#
# A record of data/craft_extras.json is addressed by the product it spends, and its kind has to be
# one of the declared kinds. A recipe declares the kinds it accepts: a kind with a typo leaves the
# recipe silently without checkboxes, so a reference is checked both ways.
#
# The id may also be a goods group "@<id>": the loader expands it into its members, so the
# reference itself is checked on the declarations, before the expansion erases it.
func _validate_craft_extras(gd: Object, all_resources: Dictionary, technologies: Dictionary,
        product_groups: Dictionary, problems: Array) -> void:
    var kinds: Dictionary = {}
    for kind_entry in _as_object_list(gd.get("craft_extra_kinds")):
        var kind_id := str(kind_entry.get("id", ""))
        if not kind_id.is_empty():
            kinds[kind_id] = true

    var raw_data = gd.get("raw_data")
    var raw_extras: Array = raw_data.get("craft_extras", []) if raw_data is Dictionary else []
    for extra in _as_object_list(raw_extras):
        var declared_id := str(extra.get("id", ""))
        if not declared_id.begins_with("@"):
            continue
        if not product_groups.has(declared_id.substr(1)):
            _add(problems, "resource_group", "group", declared_id,
                    "craft_extra", declared_id, declared_id, "id",
                    _at_sign_hint(declared_id, all_resources, product_groups))

    var extras = gd.get("craft_extras")
    if extras is Dictionary:
        for product_id in extras:
            var extra = extras[product_id]
            if not (extra is Dictionary):
                continue
            var extra_id := str(product_id)
            var extra_name := _entity_name(extra, extra_id)
            if not all_resources.has(extra_id):
                _add(problems, "craft_extra", "product", extra_id,
                        "craft_extra", extra_name, extra_id, "id")
            var kind := str(extra.get("kind", ""))
            if not kinds.has(kind):
                _add(problems, "craft_extra_kind", "craft_extra_kind", kind,
                        "craft_extra", extra_name, extra_id, "kind")
            _check_tech_ref(extra.get("unlock_tech", ""), technologies, problems,
                    "craft_extra", extra_name, extra_id, "unlock_tech")

    for craft in _as_object_list(gd.get("crafts")):
        var craft_id := str(craft.get("id", ""))
        for kind in _as_string_list(craft.get("extra_kinds", [])):
            if not kinds.has(kind):
                _add(problems, "craft_extra_kind", "craft_extra_kind", kind,
                        "recipe", _entity_name(craft, craft_id), craft_id, "extra_kinds")


# The records of a collection that are objects, skipping everything else (the synthetic data of
# the tests may miss the collection entirely).
func _as_object_list(value) -> Array:
    var out: Array = []
    if value is Array:
        for item in value:
            if item is Dictionary:
                out.append(item)
    return out


        # result (and its displayable variant) → a resource.
        # unlock_tech, profession.
func _validate_improvements(improvements: Dictionary, technologies: Dictionary,
        professions: Dictionary, problems: Array) -> void:
    for improvement_id in improvements:
        var improvement = improvements[improvement_id]
        if not (improvement is Dictionary):
            continue
        var imp_id := str(improvement_id)
        var imp_name := _entity_name(improvement, imp_id)

        _check_tech_ref(improvement.get("unlock_tech", ""), technologies, problems,
                "improvement", imp_name, imp_id, "unlock_tech")
        _check_profession_ref(improvement.get("profession", ""), professions, problems,
                "improvement", imp_name, imp_id, "profession")
        # The variants must exist as improvements; a typo silently removes a build choice.
        for variant_id in _as_string_list(improvement.get("variants", [])):
            if not improvements.has(variant_id):
                _add(problems, "improved_by", "improvement", variant_id,
                        "improvement", imp_name, imp_id, "variants")


        # resources → a resource or an @-group of products.
        # improved_by, unlock_improvement, unlock_tech, category.
func _validate_resources(products: Dictionary, raw_resources: Dictionary,
        categories: Dictionary, technologies: Dictionary, improvements: Dictionary,
        problems: Array) -> void:
    for res_id in products:
        _validate_resource(res_id, products[res_id], categories, technologies,
                improvements, problems, true)
    for res_id in raw_resources:
        _validate_resource(res_id, raw_resources[res_id], categories, technologies,
                improvements, problems, false)


func _validate_resource(res_id, resource, categories: Dictionary, technologies: Dictionary,
        improvements: Dictionary, problems: Array, is_product: bool) -> void:
    if not (resource is Dictionary):
        return
    var rid := str(res_id)
    var rname := _entity_name(resource, rid)

        # unlock_tech → a technology.
    for improved_by in _as_string_list(resource.get("improved_by", null)):
        if not improvements.has(improved_by):
            _add(problems, "improved_by", "improvement", improved_by,
                    "product", rname, rid, "improved_by")

    # --- THE BUILDINGS ---------------------------------------------------------------
    var unlock_improvement := _as_id(resource.get("unlock_improvement", ""))
    if not unlock_improvement.is_empty() and not improvements.has(unlock_improvement):
        _add(problems, "unlock_improvement", "improvement", unlock_improvement,
                "product", rname, rid, "unlock_improvement")

    _check_tech_ref(resource.get("unlock_tech", ""), technologies, problems,
            "product", rname, rid, "unlock_tech")

    # --- THE IMPROVEMENTS ------------------------------------------------------------
    var category := _as_id(resource.get("category", ""))
    if is_product and not category.is_empty() and not categories.has(category):
        _add(problems, "category", "category", category,
                "product", rname, rid, "category")


    # --- THE RESOURCES (the raw materials + the products) -------------------------------------------
    #
    # improved_by → an improvement (the field of the raw material: "by which improvement it is grown").
    #
    # ONLY the products are checked. The raw materials (gd.raw_resources) by definition
    # are taken from the map by the generation, therefore their source always exists; the check of
    # the raw materials would give false positives on each of the 112 resources.
func _validate_product_sources(products: Dictionary, produced_ids: Dictionary,
        problems: Array) -> void:
    for product_id in products:
        var pid := str(product_id)
        if produced_ids.has(pid):
            continue
        var product = products[product_id]
        if not (product is Dictionary):
            continue
        # A virtual yield (data/products/pseudo.json) is not required to appear in the
        # production graph: some are driven by the code itself — for example the base growth
        # of the entertainment of the city (CityData._tick_entertainment), which is not
        # released by a recipe or a building. A building that does produce one registers
        # through the ordinary paths (additional_yield / display_result) and passes above.
        if bool(product.get("virtual", false)):
            continue
        _add_missing_source(problems, _entity_name(product, pid), pid)


# --- THE ERA OF A GOOD -------------------------------------------------------
#
# GameData.get_good_era_index derives a good's era from its producing recipes when
# the product itself declares no unlock_tech, so a missing declaration is no longer
# a leak into early-era pools. What still breaks the gate is a declaration that
# DISAGREES with the recipes: the declaration wins at runtime, so a product that
# declares an early technology while every recipe is late reads as an early good,
# and one that declares a late technology while a recipe has none at all reads as
# late although the good is obtainable in every era. Both are data bugs with a
# silent symptom, so they are reported here against the product record.
#
# Every recipe in the data counts, including dormant ones whose producer building
# a mod removed: declaration consistency is a property of the authored data, and
# the validator elsewhere forgives references to blacklisted entities. For the
# same reason a set that blacklists recipes at all is not judged here: removing
# a recipe changes the surviving landscape under a vanilla declaration by
# construction (the shipped test mod does exactly that), and the removed
# recipe's result cannot be recovered from its id. A recipe behind an unknown
# technology is skipped: the unlock_tech check already reports that reference.
#
# One exemption: an ungated recipe under an era-0 declaration is not reported.
# Eras -1 and 0 pass the gate in exactly the same eras (the current era is never
# negative when the gate applies), and an era-0 declaration may deliberately gate
# the map production of the good instead (CityData._is_product_available) — fodder
# declared by animal_husbandry while gum recipes yield it ungated as a byproduct
# is that shape, not a misdated good.
func _validate_good_eras(products: Dictionary, crafts, technologies: Dictionary,
        eras, blacklisted_crafts: Dictionary, problems: Array) -> void:
    if not blacklisted_crafts.is_empty():
        return
    var era_index: Dictionary = {}
    if eras is Array:
        for i in range(eras.size()):
            var era = eras[i]
            if era is Dictionary:
                era_index[str(era.get("id", ""))] = i
    # pid -> {"ungated": bool, "min_era": int, "tech": String}: the verdict over the
    # recipes that produce the good.
    var recipe_techs: Dictionary = {}
    for craft in crafts:
        if not (craft is Dictionary):
            continue
        var results = craft.get("result", {})
        if not (results is Dictionary):
            continue
        var recipe_tech := _as_id(craft.get("unlock_tech", ""))
        var gated := false
        var recipe_era := -1
        if technologies.has(recipe_tech):
            var recipe_record = technologies[recipe_tech]
            if not (recipe_record is Dictionary):
                continue
            recipe_era = int(era_index.get(str(recipe_record.get("era", "")), -1))
            gated = recipe_era >= 0
        elif not recipe_tech.is_empty():
            # An unknown technology: the unlock_tech check reports the reference;
            # its era cannot be judged here.
            continue
        for pid_v in results:
            var pid := str(pid_v)
            var entry: Dictionary = recipe_techs.get(pid, {})
            if entry.is_empty():
                entry = {"ungated": false, "min_era": -1, "tech": ""}
            if not gated:
                entry["ungated"] = true
            elif int(entry.get("min_era", -1)) < 0 or recipe_era < int(entry["min_era"]):
                entry["min_era"] = recipe_era
                entry["tech"] = recipe_tech
            recipe_techs[pid] = entry
    for pid_v in products:
        var product = products[pid_v]
        if not (product is Dictionary):
            continue
        var pid := str(pid_v)
        var declared_tech := _as_id(product.get("unlock_tech", ""))
        if declared_tech.is_empty() or not technologies.has(declared_tech):
            continue
        if not recipe_techs.has(pid):
            continue
        var declared_record = technologies[declared_tech]
        if not (declared_record is Dictionary):
            continue
        var declared_era: int = int(era_index.get(str(declared_record.get("era", "")), -1))
        if declared_era < 0:
            continue
        var entry: Dictionary = recipe_techs[pid]
        var extra: Dictionary = {"product_tech": declared_tech,
                "recipe_tech": str(entry.get("tech", "")),
                "ungated": bool(entry.get("ungated", false))}
        if bool(entry.get("ungated", false)):
            if declared_era > 0:
                _add(problems, "good_era", "product", pid,
                        "product", _entity_name(product, pid), pid, "unlock_tech", extra)
        elif int(entry.get("min_era", -1)) != declared_era:
            _add(problems, "good_era", "product", pid,
                    "product", _entity_name(product, pid), pid, "unlock_tech", extra)


# The set of the ids which are released somewhere at least.
#
# Four paths of the appearance of a product — all four are needed, otherwise the check is noisy:
#   result of a recipe        — the ordinary output of the crafting;
#   display_result            — a pseudo-output: it does not create a real product, but
#                              is drawn as a result ("Science", science);
#   produces of a resource    — the production by an improvement on the map. Any resource
#                              (a raw material or a product): the mechanism is the same one;
#   additional_yield          — the fixed output of a building per second (the science of
#                              the library and the scriptorium), i.e. such a same source.
#
#
# The fifth path — the forest plot — is not visible in produces at all and is added
# separately (see the constants LUMBERJACK_* in the header of the file).
func _produced_ids(gd: Object, all_resources: Dictionary) -> Dictionary:
    var produced := {}

    for craft in gd.crafts:
        if not (craft is Dictionary):
            continue
        for field in ["result", "display_result"]:
            for produced_id in _as_dict(craft.get(field, {})).keys():
                produced[str(produced_id)] = true

    for res_id in all_resources:
        var resource = all_resources[res_id]
        if not (resource is Dictionary):
            continue
        for produced_id in _as_dict(resource.get("produces", {})).keys():
            produced[str(produced_id)] = true

    for building in gd.buildings:
        if not (building is Dictionary):
            continue
        for produced_id in _as_dict(building.get("additional_yield", {})).keys():
            produced[str(produced_id)] = true

    if _lumberjack_produces(gd.improvements, gd.covers):
        produced[LUMBERJACK_PRODUCT] = true

    return produced


# The forest plot gives the wood only if BOTH conditions from the code are met:
# the improvement is declared AND the cover of the hex has an output. The condition is not a
# "declaration of intent", but a real reachability: a demolished plot or a zeroed
# wood_yield closes the cover source of the wood, and the validator must say so.
func _lumberjack_produces(improvements: Dictionary, covers: Dictionary) -> bool:
    if not improvements.has(LUMBERJACK_IMPROVEMENT):
        return false
    for cover_id in covers:
        var cover = covers[cover_id]
        if not (cover is Dictionary):
            continue
        if float(cover.get(COVER_YIELD_FIELD, 0.0)) > 0.0:
            return true
    return false


# --- THE PRODUCT GROUPS -----------------------------------------------------
# A member of a group is either a product or an "@<id>" of another group. The check of a product
# is what catches "@oil_crops" with the non-existent sunflower / rapeseed / peanut. The nested
# group is a reference of its own: a typo in it leaves the whole sublist out of the group.
func _validate_product_groups(product_groups: Dictionary, group_names: Dictionary,
        products: Dictionary, problems: Array) -> void:
    for group_id in product_groups:
        var members = product_groups[group_id]
        if not (members is Array):
            continue
        var gid := str(group_id)
        var gname := str(group_names.get(gid, gid))
        for member in members:
            var member_id := str(member)
            if member_id.begins_with("@"):
                if not product_groups.has(member_id.substr(1)):
                    _add(problems, "group_member_group", "group", member_id,
                            "group", gname, gid, "products",
                            _at_sign_hint(member_id, products, product_groups))
            elif not products.has(member_id):
                _add(problems, "group_member", "product", member_id,
                        "group", gname, gid, "products")
    _validate_product_group_cycles(product_groups, group_names, problems)


# Groups are expanded when the data is loaded, so a circle of references never reaches a product:
# the recursion is cut there and the affected groups silently lose part of their goods. One problem
# is written per circle, whichever group the walk happens to start from.
func _validate_product_group_cycles(product_groups: Dictionary, group_names: Dictionary,
        problems: Array) -> void:
    var finished := {}
    var reported := {}
    for gid in product_groups:
        _walk_product_group(str(gid), product_groups, group_names, problems,
                finished, reported, [])


func _walk_product_group(gid: String, product_groups: Dictionary, group_names: Dictionary,
        problems: Array, finished: Dictionary, reported: Dictionary, path: Array) -> void:
    if finished.has(gid):
        return
    if gid in path:
        var chain: Array = path.slice(path.find(gid))
        chain.append(gid)
        var circle: Array = chain.duplicate()
        circle.pop_back()
        circle.sort()
        var key := ""
        for member in circle:
            key += str(member) + "|"
        if not reported.has(key):
            reported[key] = true
            var chain_text := ""
            for i in chain.size():
                if i > 0:
                    chain_text += " -> "
                chain_text += str(chain[i])
            var owner_id := str(chain[chain.size() - 2])
            _add(problems, "group_cycle", "group", "@" + gid,
                    "group", str(group_names.get(owner_id, owner_id)), owner_id, "products",
                    {"chain": chain_text})
        return
    var members = product_groups.get(gid, [])
    if not (members is Array):
        finished[gid] = true
        return
    path.append(gid)
    for member in members:
        var member_id := str(member)
        if member_id.begins_with("@"):
            _walk_product_group(member_id.substr(1), product_groups, group_names, problems,
                    finished, reported, path)
    path.pop_back()
    finished[gid] = true


# --- THE DIVERSITY BONUSES (data/bonuses.json) --------------------------------
#
# A bonus either names one goods group ("group_id") or, for the two-level food variety,
# a list of diet categories ("category_groups"). The categories list only base food
# products, are pairwise disjoint and together cover every non-branded product of the
# category "food": the bonus resolves a branded good to its base, so a brand in a category
# would count one variety twice, and an omitted food never feeds the relief.
func _validate_diversity_bonuses(bonuses, products: Dictionary, product_groups: Dictionary,
        group_names: Dictionary, problems: Array) -> void:
    if not (bonuses is Array):
        return
    var covered := {}
    var has_food_variety := false
    for bonus in bonuses:
        if not (bonus is Dictionary):
            continue
        var bonus_type := str(bonus.get("bonus_type", ""))
        if not PRODUCT_GROUP_BONUS_TYPES.has(bonus_type):
            _push(problems, "bonus_type", "", bonus_type, "", "", "", "bonus_type",
                    {"known": PRODUCT_GROUP_BONUS_TYPES}, "@key:product_group_bonuses")
            continue
        var missing: Array = []
        for field in PRODUCT_GROUP_BONUS_REQUIRED.get(bonus_type, []):
            if _bonus_field_is_empty(bonus, str(field)):
                missing.append(str(field))
        if not missing.is_empty():
            _push(problems, "bonus_fields", "", bonus_type, "", "", "", "bonus_type",
                    {"missing": missing}, "@key:product_group_bonuses")
        if bonus_type != "food_variety":
            var group_id := str(bonus.get("group_id", ""))
            if not group_id.is_empty() and not product_groups.has(group_id):
                _push(problems, "bonus_group", "group", group_id, "", "", "", "group_id",
                        {}, "@key:product_group_bonuses")
            continue
        var group_ids = bonus.get("category_groups", null)
        if group_ids is Array and not (group_ids as Array).is_empty():
            has_food_variety = true
            _validate_food_variety_categories(group_ids, products, product_groups,
                    group_names, covered, problems)
    if not has_food_variety:
        return
    for pid in products:
        var product: Dictionary = products[pid]
        if str(product.get("category", "")) != "food":
            continue
        if not str(product.get("brand_of", "")).is_empty():
            continue
        if not covered.has(str(pid)):
            _push(problems, "food_variety_uncovered", "product", str(pid),
                    "", "", "", "", {}, "@key:product_group_bonuses")


func _bonus_field_is_empty(bonus: Dictionary, field: String) -> bool:
    if not bonus.has(field):
        return true
    var value = bonus.get(field)
    match field:
        "group_id":
            return str(value).is_empty()
        "tiers", "category_groups", "breadth_tiers", "depth_tiers":
            return not (value is Array) or (value as Array).is_empty()
        "depth_cap":
            return not (value is int or value is float)
    return value == null


func _validate_food_variety_categories(group_ids: Array, products: Dictionary,
        product_groups: Dictionary, group_names: Dictionary, covered: Dictionary,
        problems: Array) -> void:
    var seen_ids := {}
    for group_value in group_ids:
        var gid := str(group_value)
        if gid.is_empty():
            continue
        if seen_ids.has(gid):
            _push(problems, "bonus_group_duplicate", "group", gid, "", "", "", "category_groups",
                    {}, "@key:product_group_bonuses")
            continue
        seen_ids[gid] = true
        var members = product_groups.get(gid, [])
        if not (members is Array) or (members as Array).is_empty():
            _push(problems, "bonus_group", "group", gid, "", "", "", "category_groups",
                    {}, "@key:product_group_bonuses")
            continue
        var gname := str(group_names.get(gid, gid))
        for member in members:
            var pid := str(member)
            var product = products.get(pid, null)
            if not (product is Dictionary):
                continue
            var is_food := str(product.get("category", "")) == "food"
            var is_brand := not str(product.get("brand_of", "")).is_empty()
            if not is_food or is_brand:
                _push(problems, "food_variety_member", "product", pid,
                        "group", gname, gid, "products")
                continue
            if covered.has(pid):
                if str(covered[pid]) != gid:
                    var other_gid := str(covered[pid])
                    _push(problems, "food_variety_overlap", "product", pid,
                            "group", gname, gid, "products",
                            {"other_name": str(group_names.get(other_gid, other_gid))})
                continue
            covered[pid] = gid


# --- THE CONSUMPTION RULES (data/consumption.json) ---------------------------
#
# resource → a product OR an @-group of products; profession → a profession.
#
# The check mirrors the RESOLVER GameData._build_consumption_entry, and not the common
# references of the recipes: a key without "@" is searched exactly in GameData.products. The consumption
# takes the goods from the storage, and not the raw materials from the hex, therefore "raw material" does not fit here.
#
# The most frequent breakage here is a forgotten "@": the author writes the id of a group where a
# resource is needed. Before the check such a record did not break anything: the resolver substituted
# products.get(id, {}) and a label-identifier, and there was nothing to write off, therefore
# the consumption row silently hung in the interface and was never written off.
#
# Therefore the message of a broken reference is not enough here: the name that was written is very
# often the name of a group that exists (see _at_sign_hint). The hint is passed to the problem as an
# extra field, and build_text turns it into the last sentence of the message.
func _validate_consumption(rules, products: Dictionary, product_groups: Dictionary,
        professions: Dictionary, buildings: Dictionary, blacklisted_buildings: Dictionary,
        blacklisted_resources: Dictionary, problems: Array) -> void:
    if not (rules is Array):
        return
    for rule in rules:
        if not (rule is Dictionary):
            continue
        var res_key := _as_id(rule.get("resource", ""))
        if res_key.is_empty():
            continue
        # The "resource" of the rule serves as its identifier — it also marks
        # the row of the declaration (see SOURCE_COLLECTIONS and data_loader).
        if res_key.begins_with("@"):
            if not product_groups.has(res_key.substr(1)):
                _add(problems, "consumption_group", "group", res_key,
                        "consumption_rule", res_key, res_key, "resource",
                        _at_sign_hint(res_key, products, product_groups))
        elif not products.has(res_key):
            _add(problems, "consumption_resource", "product", res_key,
                    "consumption_rule", res_key, res_key, "resource",
                    _at_sign_hint(res_key, products, product_groups))

        # profession → a profession. The kind of the check is common with the buildings and the improvements:
        # the message "a reference to a non-existent profession" is equally true here.
        _check_profession_ref(rule.get("profession", []), professions, problems,
                "consumption_rule", res_key, res_key, "profession")

        for building_id in _as_string_list(rule.get("buildings", [])):
            # A rule scoped to a blacklisted building stays dormant alongside it, like produced_in.
            if not buildings.has(building_id) and not blacklisted_buildings.has(building_id):
                _add(problems, "consumption_building", "building", building_id,
                        "consumption_rule", res_key, res_key, "buildings")

        var member_map = rule.get("members", null)
        if member_map is Dictionary:
            var group_known := res_key.begins_with("@") and product_groups.has(res_key.substr(1))
            var group_list: Array = product_groups.get(res_key.substr(1), []) if group_known else []
            for raw_mid in member_map.keys():
                var mid := str(raw_mid)
                if blacklisted_resources.has(mid):
                    continue
                if not products.has(mid):
                    _add(problems, "consumption_resource", "product", mid,
                            "consumption_rule", res_key, res_key, "members")
                elif not res_key.begins_with("@") or (group_known and not group_list.has(mid)):
                    _add(problems, "consumption_member", "product", mid,
                            "consumption_rule", res_key, res_key, "members")


# --- THE HINT OF A FORGOTTEN "@" ------------------------------------------------
#
# The products and the goods groups live in two different namespaces: "jewelry" is looked up among
# the products, "@jewelry" — among the groups. A name that exists in the other namespace is the
# most frequent breakage of a resource reference, and a broken reference alone does not say which
# of the two the author meant: "jewelry does not exist" is technically true, but the record IS
# there, only under another name. The hint is therefore not a typo correction but a statement about
# the other namespace — "the name is taken, the sign is missing".
#
# The check of the recipes (resources) and of the consumption rules both accept a product and an
# @-group, therefore both ask for the hint; the plain registries of the two differ (a recipe takes
# raw materials too), so the registry of the valid keys is a parameter.
#
# An empty dictionary — there is nothing to suggest: no record with this name in either namespace.
# Then the message stays a plain broken reference.
static func _at_sign_hint(key: String, products: Dictionary, groups: Dictionary) -> Dictionary:
    if key.begins_with("@"):
        var bare := key.substr(1)
        # An extra "@": the author wrote "@tools", and "tools" is a product, not a group.
        if not groups.has(bare) and products.has(bare):
            return {"suggest": "product", "suggest_id": bare}
    elif not products.has(key) and groups.has(key):
        # The forgotten "@": the author wrote "jewelry", and only the group "@jewelry" exists.
        return {"suggest": "group", "suggest_id": key}
    return {}


# --- THE TECHNOLOGIES -----------------------------------------------------------
func _validate_technologies(technologies: Dictionary, problems: Array) -> void:
    for tech_id in technologies:
        var tech = technologies[tech_id]
        if not (tech is Dictionary):
            continue
        var tid := str(tech_id)
        var tname := _entity_name(tech, tid)
        for required in _flatten_prerequisites(tech.get("prerequisites", null)):
            if not technologies.has(required):
                _add(problems, "prerequisite", "technology", required,
                        "technology", tname, tid, "prerequisites")


# The carriers of the distant trade are an ordered progression within each mode: each tier
# carries more and moves faster than the one before it of the same mode, and is unlocked by
# an existing technology (an empty technology is the baseline of its mode). A carrier that
# is a good of the city names an existing product in "item" and wears a positive number of
# units of it for a completed voyage in "wear".
func _validate_foreign_carriers(gd, technologies: Dictionary, products: Dictionary,
        problems: Array) -> void:
    var balance = gd.get("game_balance")
    if not (balance is Dictionary):
        return
    var carriers = balance.get("foreign_carriers", [])
    if not (carriers is Array):
        return
    var previous_capacity := {}
    var previous_time_factor := {}
    var seen_ids := {}
    for carrier in carriers:
        if not (carrier is Dictionary):
            continue
        var cid := _as_id(carrier.get("id", ""))
        var cname := str(carrier.get("name", cid))
        var mode := str(carrier.get("mode", ""))
        _check_tech_ref(carrier.get("tech", ""), technologies, problems,
                "game_balance", cname, cid, "foreign_carriers.tech")
        var item := str(carrier.get("item", ""))
        if not item.is_empty():
            if not products.has(item):
                _add(problems, "foreign_carrier_item", "product", item,
                        "game_balance", cname, cid, "foreign_carriers.item")
            elif int(carrier.get("wear", 1)) <= 0:
                _add(problems, "foreign_carrier_wear", "", cid,
                        "game_balance", cname, cid, "foreign_carriers.wear")
        var capacity := float(carrier.get("capacity", 0.0))
        var time_factor := float(carrier.get("time_factor", 0.0))
        var incident_factor := float(carrier.get("incident_chance_factor", 0.0))
        var previous_of_mode := float(previous_capacity.get(mode, 0.0))
        var previous_factor_of_mode := float(previous_time_factor.get(mode, INF))
        if cid.is_empty() or seen_ids.has(cid) or (mode != "sea" and mode != "land") \
                or capacity <= previous_of_mode or time_factor <= 0.0 \
                or time_factor >= previous_factor_of_mode or incident_factor <= 0.0:
            _add(problems, "foreign_carrier_progression", "", cid,
                    "game_balance", cname, cid, "foreign_carriers")
        seen_ids[cid] = true
        previous_capacity[mode] = capacity
        previous_time_factor[mode] = time_factor


# The technology of every record of "tech_modifiers": the effect belongs to it,
# and an effect of a technology that does not exist is never in force. A
# misspelled technology silently switches the whole record off: the technology
# is never researched, and no row ever appears in a tooltip. The same silent
# failure the other reference checks of the model are here to prevent.
func _validate_tech_modifiers(modifiers: Dictionary, technologies: Dictionary,
        problems: Array) -> void:
    for mod in modifiers.get("tech_modifiers", []):
        if not (mod is Dictionary):
            continue
        var tech_id := str(mod.get("tech_id", ""))
        if tech_id == "":
            continue
        _check_tech_ref(tech_id, technologies, problems,
                "modifier", str(mod.get("name", tech_id)), tech_id,
                "tech_modifiers.tech_id")


# An authored text (a description or a flavor) may carry entity references in the form
# "[ref:<collection>:<id>]" (see scripts/entity_refs.gd). A reference to an entity that
# does not exist is a broken link: the encyclopedia shows it as plain text, so the author
# must be told about it here. A reference to an entity a mod's blacklist removed stands
# dormant, not broken — the same forgiveness the other reference checks give a blacklisted
# building. The articles of the game concepts (locale/game_concepts_<code>.json) are
# authored texts too; they live outside data/, so their problems carry no file row.
func _validate_authored_links(collections: Dictionary, blacklisted: Dictionary,
        concepts: Array, problems: Array) -> void:
    var parser := EntityRefs.new()
    var owners: Array = []
    for collection in collections:
        var entries = collections[collection]
        var kind := str(collection)
        if entries is Array:
            for entry in entries:
                if not (entry is Dictionary):
                    continue
                var id := str(entry.get("id", ""))
                if not id.is_empty():
                    owners.append({"kind": kind, "id": id, "data": entry})
        elif entries is Dictionary:
            for id in entries:
                var entry = entries[id]
                if entry is Dictionary:
                    owners.append({"kind": kind, "id": str(id), "data": entry})
    for concept in concepts:
        if not (concept is Dictionary):
            continue
        var cid := str(concept.get("id", ""))
        if not cid.is_empty():
            owners.append({"kind": "concept", "id": cid, "data": concept})
    for owner in owners:
        var kind := str(owner["kind"])
        var source_kind := _source_kind_of(kind)
        var source_id := str(owner["id"])
        var source_name := _entity_name(owner["data"], source_id)
        for field in ["description", "flavor"]:
            var value = owner["data"].get(field, "")
            if not (value is String) or value.is_empty():
                continue
            for ref in parser.parse_refs(value):
                var collection := str(ref["collection"])
                var target_kind := str(LINK_TARGET_KIND.get(collection, "product"))
                if _is_blacklisted_link(collection, str(ref["id"]), blacklisted):
                    continue
                if not collections.has(collection) \
                        or not collections[collection].has(str(ref["id"])):
                    _add(problems, "entity_link", target_kind, str(ref["id"]),
                            source_kind, source_name, source_id, field)


# Whether a link target belongs to a collection a mod's blacklist removed. The blacklist keys
# are the collections of the data ("buildings", "improvements", "technologies", "professions",
# "resources" — the products and the raw resources share it).
func _is_blacklisted_link(collection: String, id: String, blacklisted: Dictionary) -> bool:
    var key: String = collection
    if key == "products":
        key = "resources"
    var removed = blacklisted.get(key, {})
    return removed is Dictionary and removed.has(id)


# The kind of the owner of a problem → the kind of its record in SOURCE_COLLECTIONS (the same
# kind data_loader uses to find the declaration of the record). The authored texts live on the
# records of the collections of the entities, so the owner kinds are the same as their data
# collections.
func _source_kind_of(collection: String) -> String:
    match collection:
        "technologies":
            return "technology"
        "buildings":
            return "building"
        "improvements":
            return "improvement"
        "professions":
            return "profession"
        "legendary_persons":
            return "legendary_person"
        "concept":
            return "concept"
    return "product"


# --- THE SPECIALIZATIONS OF THE CITY ----------------------------------------------
#
# A prerequisite names another specialization, and a bonus may name the improvements it acts on. Both
# are references by identifier: a typo gives nothing at all in silence (the branch is never offered,
# the bonus acts on nothing), so the author has to hear about it here.
func _validate_specializations(specializations: Array, improvements: Dictionary,
        products: Dictionary, groups: Dictionary, challenge_ids: Dictionary,
        removed_challenge_ids: Dictionary, technologies: Dictionary, buildings: Dictionary,
        removed_buildings: Dictionary, problems: Array) -> void:
    var by_id := {}
    for spec in specializations:
        if spec is Dictionary and not str(spec.get("id", "")).is_empty():
            by_id[str(spec.get("id", ""))] = spec
    for spec_id in by_id:
        var spec: Dictionary = by_id[spec_id]
        var name := _entity_name(spec, spec_id)
        for required in _flatten_prerequisites(spec.get("prerequisites", null)):
            if not by_id.has(required):
                _add(problems, "specialization_prerequisite", "specialization", required,
                        "specialization", name, spec_id, "prerequisites")
        for condition in _unlock_conditions(spec):
            if not (condition is Dictionary):
                continue
            if str(condition.get("type", "")) == "technology":
                # A branch that waits for a technology must name one that exists: a typo here
                # leaves the branch closed forever, and the player is never told why.
                var tech_id := str(condition.get("id", ""))
                if not technologies.has(tech_id):
                    _add(problems, "specialization_technology", "technology", tech_id,
                            "specialization", name, spec_id, "unlock")
                continue
            if str(condition.get("type", "")) == "building":
                var building_id := str(condition.get("id", ""))
                if not buildings.has(building_id) and not removed_buildings.has(building_id):
                    _add(problems, "specialization_building", "building", building_id,
                            "specialization", name, spec_id, "unlock")
                continue
            if str(condition.get("type", "")) != "challenge":
                continue
            # A branch that waits for a task a blacklist removed stands dormant, not broken: the
            # branch can never be taken in this game, and the author of the mod has no way to
            # remove a branch (see removed_challenge_ids).
            _check_challenge_ref(condition.get("id", ""), challenge_ids, removed_challenge_ids, problems,
                    "specialization", name, spec_id, "unlock", "specialization_challenge")
        for bonus in spec.get("bonuses", []):
            if not (bonus is Dictionary):
                continue
            var targets = bonus.get("improvements", [])
            if targets is Array:
                for imp_id in targets:
                    if not improvements.has(str(imp_id)):
                        _add(problems, "specialization_improvement", "improvement", str(imp_id),
                                "specialization", name, spec_id, "bonuses")
            # The goods a bonus is scoped to: a typo here leaves the branch giving nothing, exactly
            # as with the improvements. The entry is a good or a group addressed as "@<id>" — the code
            # expands a group over its members (CityData.get_bonus_product_ids), so a reference to one
            # is as binding as a reference to a good.
            var goods = bonus.get("products", [])
            if goods is Array:
                for pid in goods:
                    var key := str(pid)
                    if key.begins_with("@"):
                        if not groups.has(key.substr(1)):
                            _add(problems, "specialization_group", "group", key,
                                    "specialization", name, spec_id, "bonuses",
                                    _at_sign_hint(key, products, groups))
                    elif not products.has(key):
                        _add(problems, "specialization_product", "product", key,
                                "specialization", name, spec_id, "bonuses",
                                _at_sign_hint(key, products, groups))


# Legendary people use the same references as other data records. A missing
# target makes the person impossible to assign, so report it at the person's
# own declaration rather than attributing the error to a recipe or branch.
func _validate_legendary_persons(persons: Array, professions: Dictionary, buildings: Dictionary,
        technologies: Dictionary, specializations: Dictionary, improvements: Dictionary,
        all_resources: Dictionary, challenge_ids: Dictionary, removed_challenge_ids: Dictionary,
        removed_buildings: Dictionary, problems: Array) -> void:
    if not (persons is Array):
        return
    for person in persons:
        if not (person is Dictionary):
            continue
        var person_id := str(person.get("id", ""))
        if person_id.is_empty():
            continue
        var name := _entity_name(person, person_id)
        var profession_id := str(person.get("profession", ""))
        if not profession_id.is_empty() and not professions.has(profession_id):
            _add(problems, "legendary_person_reference", "profession", profession_id,
                    "legendary_person", name, person_id, "profession")
        for building_id in _as_string_list(person.get("buildings", [])):
            if not buildings.has(building_id) and not removed_buildings.has(building_id):
                _add(problems, "legendary_person_reference", "building", building_id,
                        "legendary_person", name, person_id, "buildings")
        for condition in _unlock_conditions(person):
            if not (condition is Dictionary):
                continue
            var condition_id := str(condition.get("id", ""))
            var condition_type := str(condition.get("type", ""))
            var missing := false
            var target_kind := ""
            match condition_type:
                "technology":
                    missing = not technologies.has(condition_id)
                    target_kind = "technology"
                "building":
                    missing = not buildings.has(condition_id) and not removed_buildings.has(condition_id)
                    target_kind = "building"
                "improvement":
                    missing = not improvements.has(condition_id)
                    target_kind = "improvement"
                "specialization":
                    missing = not specializations.has(condition_id)
                    target_kind = "specialization"
                "storage":
                    missing = not all_resources.has(condition_id)
                    target_kind = "product"
                "challenge":
                    if not challenge_ids.has(condition_id) and not removed_challenge_ids.has(condition_id):
                        _add(problems, "legendary_person_reference", "challenge", condition_id,
                                "legendary_person", name, person_id, "unlock")
            if missing:
                _add(problems, "legendary_person_reference", target_kind, condition_id,
                        "legendary_person", name, person_id, "unlock")


# The "unlock" of a branch as a list, whether the author wrote one condition or a list of them.
func _unlock_conditions(spec: Dictionary) -> Array:
    var unlock = spec.get("unlock", [])
    if unlock is Dictionary:
        return [unlock]
    return unlock if unlock is Array else []


# The fame of products and fame groups, and the challenges of the era.
#
# A tier names the good it rewards, the quality it waits for and the way it counts, and a challenge
# names a check that lives in the code rather than in the data. A wrong identifier is silent in all
# of these cases — the reward never comes, the task never completes — so it is reported here.
func _validate_fame(products: Dictionary, qualities: Array, specializations: Dictionary,
        challenges: Dictionary, conditions: Array, product_groups: Dictionary,
        fame_groups: Dictionary, problems: Array) -> void:
    # The prestige goods some rung of the fame grants. The game works out from these which recipes
    # are the work of a brand — see the header comment of data/products/food.json — so a good that
    # calls itself a brand yet is granted by nobody is a hole in the data, not a debt of the city.
    var granted := {}
    var owners: Array = []
    for pid in products:
        owners.append({"kind": "product", "id": str(pid), "record": products[pid]})
    for gid in fame_groups:
        var group: Dictionary = fame_groups[gid]
        var group_id := str(group.get("product_group", ""))
        if group_id.is_empty() or not product_groups.has(group_id):
            _add(problems, "fame_group", "group", group_id, "fame_group",
                    _entity_name(group, str(gid)), str(gid), "product_group")
        owners.append({"kind": "fame_group", "id": str(gid), "record": group})
    for owner in owners:
        var product: Dictionary = owner["record"]
        var id := str(owner["id"])
        var kind := str(owner["kind"])
        var name := _entity_name(product, id)
        for tier in ["reputation", "brand", "challenge"]:
            var block = product.get(tier, null)
            if not (block is Dictionary):
                continue
            var trigger := str(block.get("trigger", "sell"))
            if not FAME_TRIGGERS.has(trigger):
                _add(problems, "fame_trigger", "trigger", trigger, kind, name, id, tier)
            _add_quality_check(block, qualities, name, id, tier, problems, kind)
            for reward in _reward_records(block):
                _check_reward_reference(reward, products, specializations, name, id,
                        tier, problems, granted, kind)
    for challenge_id in challenges:
        var challenge: Dictionary = challenges[challenge_id]
        var name := _entity_name(challenge, str(challenge_id))
        var condition := str(challenge.get("condition", ""))
        # An empty list of the conditions means the code of the checks is not available to this run
        # (a synthetic data set in a test) — then the conditions are not judged at all.
        if not conditions.is_empty() and not condition.is_empty() and not conditions.has(condition):
            _add(problems, "challenge_condition", "condition", condition, "challenge", name,
                    str(challenge_id), "condition")
        for reward in _reward_records(challenge):
            _check_reward_reference(reward, products, specializations, name, str(challenge_id),
                    "reward", problems, granted)

    for pid in products:
        var product: Dictionary = products[pid]
        if str(product.get("brand_of", "")).is_empty() or granted.has(str(pid)):
            continue
        _add(problems, "brand_ungranted", "product", str(pid), "product",
                _entity_name(product, str(pid)), str(pid), "brand_of")


# A tier that waits for a quality level the data does not declare counts nothing at all: the units
# of the counter are keyed by the declared levels, so an unknown name matches no key and the
# threshold can never be reached. `levels` is the list of the declared identifiers.
func _add_quality_check(block: Dictionary, levels: Array, name: String, entity_id: String,
        field: String, problems: Array, source_kind: String = "product") -> void:
    var quality := str(block.get("min_quality", ""))
    if quality.is_empty() or levels.has(quality):
        return
    _add(problems, "fame_quality", "quality_level", quality, source_kind, name, entity_id, field)


# One reward or a list of them, in the shape the data writes them.
func _reward_records(block) -> Array:
    var reward = block.get("reward", null) if block is Dictionary else null
    if reward is Dictionary:
        return [reward]
    if reward is Array:
        return reward
    return []


# A reward of the type that addresses an entity must address an existing one. "effect_stub" and
# "trade_price" name no record of the data, so nothing is checked for them here.
func _check_reward_reference(reward, products: Dictionary, specializations: Dictionary,
        name: String, entity_id: String, field: String, problems: Array,
        granted: Dictionary = {}, source_kind: String = "product") -> void:
    if not (reward is Dictionary):
        return
    var type := str(reward.get("type", ""))
    if type == "brand_product":
        var good := str(reward.get("product", ""))
        if good.is_empty():
            return
        if not products.has(good):
            _add(problems, "fame_reward", "product", good, source_kind, name, entity_id, field)
        else:
            granted[good] = entity_id
    elif type == "specialization":
        var branch := str(reward.get("id", ""))
        if not branch.is_empty() and not specializations.has(branch):
            _add(problems, "fame_reward", "specialization", branch, source_kind, name, entity_id, field)


# The quality levels as they are declared (data/qualities.json) — the list, not the index: a
# "min_quality" is judged by existence alone.
func _quality_levels(gd: Object) -> Array:
    var out: Array = []
    var config = gd.get("qualities")
    if not (config is Dictionary):
        return out
    var levels = config.get("quality_levels", [])
    if not (levels is Array):
        return out
    for level in levels:
        if level is Dictionary and not str(level.get("id", "")).is_empty():
            out.append(str(level.get("id", "")))
    return out


# The identifiers a challenge reference answers to: the tasks of the era and the challenge tier of a
# good, which the specialization and the recipe name from the outside. The id of the tier is the one
# its block carries or, when the block stands on its own, the derived one — the same rule the manager
# reads a counter by, so it is taken from the manager rather than written here again.
func _challenge_ids(challenges: Dictionary, products: Dictionary) -> Dictionary:
    var out := {}
    for challenge_id in challenges:
        out[challenge_id] = challenges[challenge_id]
    var suffix := _challenge_id_suffix()
    for pid in products:
        var product = products[pid]
        if not (product is Dictionary) or not ((product as Dictionary).has("challenge")):
            continue
        var block: Dictionary = (product as Dictionary).get("challenge", {})
        var id := str(block.get("id", ""))
        if id.is_empty():
            id = "%s%s" % [str((product as Dictionary).get("id", pid)), suffix]
        out[id] = block
    return out


# The suffix a challenge tier without its own id is addressed by. The load is not a cycle: the
# validator only reads a constant of the manager, and the manager never loads the validator.
func _challenge_id_suffix() -> String:
    var script = load("res://scripts/challenge_manager.gd")
    if script == null:
        return "_challenge"
    var suffix := str(script.get("CHALLENGE_ID_SUFFIX"))
    return suffix if suffix != "" else "_challenge"


# The identifiers of the checks of the era challenges (data/challenges.json, "condition"). They live
# in the code, not in the data, so the validator asks ChallengeManager for the list. Without the
# script (a test that runs the validator over a synthetic data set) the list is empty and the
# conditions are left unjudged rather than reported as missing.
func _known_challenge_conditions() -> Array:
    var script = load("res://scripts/challenge_manager.gd")
    if script == null:
        return []
    var conditions = script.get("KNOWN_CONDITIONS")
    return conditions if conditions is Array else []


# prerequisites → a technology. The format accepts both a flat list and a list
# of OR-groups: [[ "a", "b" ], [ "c" ]] — any one of the groups has to be researched.
func _check_tech_ref(value, technologies: Dictionary, problems: Array,
        source_kind: String, source_name: String, source_id: String, field: String) -> void:
    var tech_id := _as_id(value)
    if tech_id.is_empty() or technologies.has(tech_id):
        return
    _add(problems, "unlock_tech", "technology", tech_id,
            source_kind, source_name, source_id, field)


# A reference to a task of the fame (data/challenges.json or the challenge tier of a good). The
# gate of a recipe and the unlock of a branch are both answered by the identifier of the task, and a
# wrong one closes what it names forever — silently, because nothing in the data points back.
func _check_challenge_ref(value, challenge_ids: Dictionary, removed_challenge_ids: Dictionary,
        problems: Array, source_kind: String, source_name: String, source_id: String,
        field: String, kind: String = "recipe_challenge") -> void:
    var challenge_id := _as_id(value)
    if challenge_id.is_empty() or challenge_ids.has(challenge_id) \
            or removed_challenge_ids.has(challenge_id):
        return
    _add(problems, kind, "challenge", challenge_id,
            source_kind, source_name, source_id, field)


# --- THE CHECKS OF A SINGLE VALUE --------------------------------------------
func _check_profession_ref(value, professions: Dictionary, problems: Array,
        source_kind: String, source_name: String, source_id: String, field: String) -> void:
    for prof_id in _as_string_list(value):
        if professions.has(prof_id):
            continue
        _add(problems, "profession", "profession", prof_id,
                source_kind, source_name, source_id, field)


# --- THE ASSEMBLY OF THE RECORD OF A PROBLEM ----------------------------------------------
#
# profession is sometimes a string ("farmer") and, in some data, a list —
# we accept both formats.
#
# --- THE ASSEMBLY OF THE RECORD OF A PROBLEM ----------------------------------------------
#

# extra is the data needed only by the text of a particular check (see _push): the reference
# checks use it for the hint of a forgotten "@".
func _add(problems: Array, kind: String, target: String, ref_id: String,
        source_kind: String, source_name: String, source_id: String, field: String,
        extra: Dictionary = {}) -> void:
    _push(problems, kind, target, ref_id,
            source_kind, source_name, source_id, field, extra)


# Here and further the record is divided in two:
#   * _add / _add_missing_source / _push — the STRUCTURE (what, where, in which field);
#   * build_text — the TEXT in the current language.
#
# Previously the wordings lived in _add, and this was connected: change the language — and the already
# built messages remained on the old one. Now the text is assembled separately and
# is reassembled by the function localize_problems() (the window calls it on the signal
# LocalizationManager.locale_changed), and the check itself is NOT restarted.
#
# The owner of the problem is the product itself, therefore its id gets into both the ref_id (so that
# the window highlights it, like the other identifiers) and the source_id (so that
# the row of the declaration in the file is found). The field field is empty: there is nothing
# to point at — there is no field in which it would be worth adding the source.
func _add_missing_source(problems: Array, product_name: String, product_id: String) -> void:
    _push(problems, "product_source", "product", product_id,
            "product", product_name, product_id, "")


# The problem "the product exists, but there is nowhere to take it from".
#
# the row of the declaration of the owner. It is moved out separately from _add(), because
# the wordings of the problems of the different checks are different, while the format of the record, on the contrary,
# is the same one: both data_problems_window.gd and the test depend on it.
#
# extra is the data needed only by the text of a particular check ("bad_chars" for
# id_charset, "latin" for id_lookalike). It is the building material for
# build_text, and not a part of the structure of the problem.
func _push(problems: Array, kind: String, target: String, ref_id: String,
        source_kind: String, source_name: String, source_id: String, field: String,
        extra: Dictionary = {}, origin_key: String = "") -> void:
    # An empty string, if the origin is unknown (the data without the index) —
    # then the row with the file simply adds nothing.
    var file_path := ""
    var line := 0
    # origin_key overrides the standard "<collection>:<id>" lookup: the whitelist check addresses
    # a collection itself ("@key:<name>"), which no kind in SOURCE_COLLECTIONS stands for.
    var source_key := origin_key if not origin_key.is_empty() \
            else "%s:%s" % [str(SOURCE_COLLECTIONS.get(source_kind, "")), source_id]
    var origin = _sources.get(source_key, null)
    if origin is Dictionary:
        file_path = str(origin.get("file", ""))
        line = int(origin.get("line", 0))

    var problem := {
        "kind": kind,
        "target": target,
        "ref_id": ref_id,
        "source_kind": source_kind,
        "source_name": source_name,
        "source_id": source_id,
        "field": field,
        "file": file_path,
        "line": line,
    }
    for key in extra:
        problem[key] = extra[key]

    build_text(problem)
    problems.append(problem)


# Reassembles the text fields of problems in the CURRENT language.
#
# The check is not restarted: the structure of the problem does not depend on the language, the text
# is output from it. It is needed by the window of the problems — a change of the language in the settings happens when
# the window is already on the screen, and without this reassembly the headings and the descriptions would remain
# in the old language.
static func localize_problems(problems: Array) -> void:
    for problem in problems:
        if problem is Dictionary:
            build_text(problem)


# The text of the problem in the current language. It writes directly into the passed dictionary.
#
# The single point where ALL the user-facing wordings of the validator live: they are
# visible as a list, and the translator finds them in the catalogue as ordinary messages.
# The checks themselves (higher up in the file) do not contain a single user-facing
# text — only the structure.
#
# Each call of translate() takes ONE line and contains EXACTLY one
# string literal. This is not a matter of taste, but a requirement of the catalogue
# builder: tools/i18n_build_po.py parses the code line by line, and a multi-line
# call it would not see. A second literal it would take for msgctxt, therefore
# gluing the strings inside the call is also impossible — hence the long strings.
static func build_text(problem: Dictionary) -> void:
    var kind := str(problem.get("kind", ""))
    var headline := ""
    var where := ""

    match kind:
        "unknown_field":
            # A field the model does not describe, or a collection the loader does not read. The
            # allowed list is the point of the message: the author sees the right spelling instead
            # of guessing it from a 26-field record.
            if bool(problem.get("root", false)):
                headline = TranslationServer.translate("Unknown collection \"%s\" in the data root.") % str(problem.get("ref_id", ""))
                where = TranslationServer.translate("The loader does not read this key, so everything under it is ignored. Check the spelling of the collection name.")
            else:
                headline = TranslationServer.translate("Unknown field \"%s\" in %s.") % [str(problem.get("ref_id", "")), _quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", "")))]
                where = TranslationServer.translate("The game does not read this field: its value is silently lost. Fields allowed here: %s.") % _allowed_fields_text(problem.get("allowed", []))
        "unknown_key":
            # The second half of the same story: the field is right, but its KEY is not the id of
            # anything. The headline is the one of a broken reference — the key IS the identifier
            # that is missing — and the second line says that the key is a dictionary key, because
            # that is where the value disappears without a trace.
            var key_forms := entity_forms(str(problem.get("target", "")))
            headline = TranslationServer.translate("%s with the identifier \"%s\" does not exist.") % [str(key_forms["title"]), str(problem.get("ref_id", ""))]
            if str(problem.get("source_kind", "")).is_empty():
                # The owner is a config block (map_config, priority_names): it has no kind and no
                # name to be quoted, and the field is the only thing to point at.
                where = TranslationServer.translate("It is a key of the dictionary %s: the game looks it up by name, finds nothing and silently ignores the value under the key. Check the spelling.") % str(problem.get("field", ""))
            else:
                var owner_forms := entity_forms(str(problem.get("source_kind", "")), "recipe")
                where = TranslationServer.translate("A reference to %s is present in %s %s, field %s.") % [str(key_forms["ref"]), str(owner_forms["source"]), _quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), str(problem.get("field", ""))]
                where += " " + TranslationServer.translate("It is a key of a dictionary: the game looks it up by name, finds nothing and silently ignores the value under the key. Check the spelling.")
        "blacklist":
            # The headline is the one of an ordinary broken reference — the identifier
            # is just as absent — and the second line says where the name came from: a
            # blacklisted entity is absent BY DESIGN, the loader keeps what it removed
            # (GameData.blacklisted), and only what is in neither place gets here. The
            # collection is named: "there is no such product" and "there is no such
            # collection" are different mistakes, and the whitelist owns the second one.
            var banned_forms := entity_forms(str(problem.get("target", "")))
            headline = TranslationServer.translate("%s with the identifier \"%s\" does not exist.") % [str(banned_forms["title"]), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("It is named by the blacklist of a mod, and nothing was removed: the collection %s has no such identifier, and no mod declared it. Check the spelling — a blacklist entry that names nothing does nothing.") % str(problem.get("field", ""))
        "id_charset":
            headline = TranslationServer.translate("Identifier \"%s\" contains disallowed characters.") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("Only Latin letters a-z, digits and \"_\" are allowed. Disallowed: %s Such characters are indistinguishable from Latin ones by eye — fix this identifier and ALL references to it at once.") % _bad_chars_text(problem.get("bad_chars", []))
        "id_lookalike":
            var latin := str(problem.get("latin", ""))
            headline = TranslationServer.translate("Identifier \"%s\" is indistinguishable from \"%s\" by eye.") % [str(problem.get("source_id", "")), latin]
            where = TranslationServer.translate("There is no difference in spelling, but for the game these are DIFFERENT identifiers: everything that references \"%s\" will not reach \"%s\" and vice versa. Note that a reference to \"%s\" does NOT break anything — it is declared and looks correct, so the regular broken-reference checks did not see this typo either. Keep one identifier and rename the other in all files.") % [latin, str(problem.get("source_id", "")), latin]
        "product_source":
            headline = TranslationServer.translate("Product \"%s\" is not produced anywhere.") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("Source not found: product \"%s\" (%s) appears neither in produces of any map resource, nor in result/display_result of any recipe, nor in additional_yield of any building. Add a data source or remove the product from the file.") % [str(problem.get("source_name", "")), str(problem.get("source_id", ""))]
        "good_era":
            # The declared technology of the product is the stray: the headline names the
            # product and both technologies, the second line says why the disagreement
            # matters (the declaration wins at runtime, so the era gate reads the era of
            # the declaration, not of the recipes that actually produce the good).
            if bool(problem.get("ungated", false)):
                headline = TranslationServer.translate("Product \"%s\" declares technology \"%s\", but one of its recipes has no technology.") % [str(problem.get("ref_id", "")), str(problem.get("product_tech", ""))]
            else:
                headline = TranslationServer.translate("Product \"%s\" declares technology \"%s\", but its earliest recipe is unlocked by \"%s\".") % [str(problem.get("ref_id", "")), str(problem.get("product_tech", "")), str(problem.get("recipe_tech", ""))]
            where = TranslationServer.translate("The era of a good is derived from its declared technology and from the technologies of the recipes that produce it: a mismatch puts the good into trade pools of the wrong era. Align the product's unlock_tech with the earliest recipe, or give the recipe the same technology.")
        "zone_axes":
            headline = TranslationServer.translate("Climate zone %s has an unknown %s \"%s\".") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), str(problem.get("field", "")), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("The temperature is one of: polar, cold, mild, subtropical, tropical; the humidity — one of: wet, dry. The generator compares the values literally, so a zone with any other spelling never appears on the map: its pair of axes stays empty and the climate falls back to another zone of the same temperature.")
        "zone_terrain":
            var family := str(problem.get("field", ""))
            var mapped := str(problem.get("ref_id", ""))
            if mapped == "":
                headline = TranslationServer.translate("Climate zone %s does not map the family \"%s\" to a terrain.") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), family]
            else:
                headline = TranslationServer.translate("Climate zone %s maps the family \"%s\" to \"%s\", which is not a terrain of that family.") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), family, mapped]
            where = TranslationServer.translate("Every zone maps each family the generator places — plain, hill, mountain, swamp, the keys of terrain_config — to a terrain that carries the same \"family\" field. Otherwise the hexes of that family keep the raw family name on the map instead of a terrain: no icon, no yields, no vegetation.")
        "cover_belt":
            headline = TranslationServer.translate("Terrain cover %s names the temperature belt \"%s\", which does not exist.") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("The belts the generator rolls are: polar, cold, mild, subtropical, tropical. A cover is asked for its belts literally, so a misspelled belt is a belt that never happens and the cover simply does not grow there. If EVERY belt of the list is misspelled, the cover never appears on the map at all. An empty list means no restriction, not \"nowhere\".")
        "era_requirement_source":
            # The requirement of the era is the owner: it has no id of its own, so the message names
            # the era and states how many things the record counts — the exact number is the point,
            # because "none" and "two" fail in the opposite ways.
            headline = TranslationServer.translate("Requirement of %s counts %d things instead of one.") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), int(problem.get("named", 0))]
            where = TranslationServer.translate("A requirement names exactly one thing to count: a category, a product or the money earned in the era. With none the goal reads zero and is never met; with two the counter takes the first one and the rest of the goal is silently never measured. The flag \"money\" must be a true or a false, not a word: only a real true counts it.")
        "era_requirement_amount":
            headline = TranslationServer.translate("Requirement of %s asks for %d instead of a positive amount.") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), int(problem.get("amount", 0))]
            where = TranslationServer.translate("The amount is what the city must produce or earn during the era. Zero is met before the era begins, so the transition is offered at once; a negative amount is never met and the transition is never offered.")
        "group_cycle":
            headline = TranslationServer.translate("Goods group \"%s\" contains itself through \"%s\".") % [str(problem.get("source_name", "")), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("The nesting chain is %s. Groups are expanded into their members when the data is loaded, so such a chain never ends: break it by listing the goods themselves instead of one of the @references.") % str(problem.get("chain", ""))
        "bonus_type":
            headline = TranslationServer.translate("Diversity bonus has unknown type \"%s\".") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("Known types are: %s. A bonus of an unknown type is ignored by the game.") % _allowed_fields_text(problem.get("known", []))
        "bonus_fields":
            headline = TranslationServer.translate("Diversity bonus of type \"%s\" is missing required fields: %s.") % [str(problem.get("ref_id", "")), _allowed_fields_text(problem.get("missing", []))]
            where = TranslationServer.translate("Every bonus must declare the fields its type reads; otherwise part of the bonus is silently ignored.")
        "bonus_group":
            headline = TranslationServer.translate("Diversity bonus references goods group \"%s\", which does not exist or is empty.") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("The field %s of the bonus names a group from data/product_groups/.") % str(problem.get("field", ""))
        "bonus_group_duplicate":
            headline = TranslationServer.translate("Diversity bonus lists goods group \"%s\" more than once.") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("Every group id of category_groups must be unique: a repeated category would count twice in the breadth and in the depth of the bonus.")
        "food_variety_member":
            headline = TranslationServer.translate("Diet category \"%s\" lists \"%s\", which is not a base food product.") % [str(problem.get("source_name", "")), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("A diet category lists only unbranded products of category \"food\": a branded good resolves to its base when the bonus is counted, and a non-food product never counts.")
        "food_variety_overlap":
            headline = TranslationServer.translate("Food product \"%s\" belongs to more than one diet category: \"%s\" and \"%s\".") % [str(problem.get("ref_id", "")), str(problem.get("source_name", "")), str(problem.get("other_name", ""))]
            where = TranslationServer.translate("The diet categories of the food_variety bonus must be pairwise disjoint: a good in two categories would count as a variety of each.")
        "foreign_carrier_progression":
            headline = TranslationServer.translate("Foreign trade carrier \"%s\" breaks the progression of capacity and voyage time.") % str(problem.get("source_name", ""))
            where = TranslationServer.translate("Every carrier from game_balance.foreign_trade.foreign_carriers must have a mode of sea or land, carry more units and have a smaller time_factor than the one before it of the same mode, and its tech must name an existing technology (empty is the baseline of the mode).")
        "foreign_carrier_wear":
            headline = TranslationServer.translate("Foreign trade carrier \"%s\" wears a non-positive number of units per voyage.") % str(problem.get("source_name", ""))
            where = TranslationServer.translate("The wear of a carrier that is a good of the city (game_balance.foreign_trade.foreign_carriers) must be a positive number of units of the carrier good.")
        "food_variety_uncovered":
            headline = TranslationServer.translate("Food product \"%s\" belongs to no diet category.") % str(problem.get("ref_id", ""))
            where = TranslationServer.translate("Every non-branded product with category \"food\" must be listed in exactly one of the category_groups of the food_variety bonus.")
        "consumption_member":
            headline = TranslationServer.translate("Consumption rule %s lists \"%s\" in members, which does not belong to \"%s\".") % [_quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), str(problem.get("ref_id", "")), str(problem.get("source_id", ""))]
            where = TranslationServer.translate("Per-member interval and bonus overrides apply only to products declared inside the rule's @-group. Add the product to the group or remove the key from members.")
        _:
            # The other checks are a broken REFERENCE: "There is no X with the identifier …
            # exists" + where exactly it was referred to.
            var target_forms := entity_forms(str(problem.get("target", "")))
            var source_forms := entity_forms(str(problem.get("source_kind", "")), "recipe")
            headline = TranslationServer.translate("%s with the identifier \"%s\" does not exist.") % [str(target_forms["title"]), str(problem.get("ref_id", ""))]
            where = TranslationServer.translate("A reference to %s is present in %s %s, field %s.") % [str(target_forms["ref"]), str(source_forms["source"]), _quote_owner(str(problem.get("source_name", "")), str(problem.get("source_id", ""))), str(problem.get("field", ""))]

    # The hint of the "@" is added to the message of ANY check that carries it: the check states the
    # breakage, the hint names the record the author most likely meant (see _at_sign_hint). It is a
    # separate sentence at the end, so that the window can be read in the order "what — where — why".
    if not str(problem.get("suggest", "")).is_empty():
        where += " " + _at_sign_suggestion(str(problem.get("suggest", "")), str(problem.get("suggest_id", "")))

    # «File: res://data/crafts/crafts.json, line 7.»
    var location := ""
    var file_path := str(problem.get("file", ""))
    if not file_path.is_empty():
        location = TranslationServer.translate("File: %s") % file_path
        var line := int(problem.get("line", 0))
        if line > 0:
            location += TranslationServer.translate(", line %d") % line
        location += "."

    problem["check_title"] = check_title(kind)
    # A problem that searches for no entity (an unknown field) has no target title either: the
    # fallback kind would name a product that nobody was looking for.
    var target := str(problem.get("target", ""))
    problem["target_title"] = str(entity_forms(target)["title"]) if not target.is_empty() else ""
    problem["headline"] = headline
    problem["where"] = where
    problem["location"] = location
    problem["message"] = headline + " " + where + (
        " " + location if not location.is_empty() else "")


# The allowed fields of a record on one line: "id, name, produces".
static func _allowed_fields_text(allowed) -> String:
    var parts: Array = []
    if allowed is Array:
        for field in allowed:
            parts.append(str(field))
    return ", ".join(parts)


# The list of the bad characters of the identifier on one line:
# "position 1: "с" (U+0441, Cyrillic), looks like "c" in Latin;".
#
# The name of the block is translated here, and not in _bad_ident_chars: there it is still msgid,
# and the translation must be applied at the moment of the building of the text.
static func _bad_chars_text(bad) -> String:
    var parts: Array = []
    for item in bad:
        if not (item is Dictionary):
            continue
        var part := TranslationServer.translate("position %d: \"%s\" (U+%04X") % [int(item.get("pos", 0)) + 1, str(item.get("char", "")), int(item.get("code", 0))]
        var block := str(item.get("block", ""))
        if not block.is_empty():
            part += ", %s" % _block_label(block)
        part += ")"
        # In the Latin this character looks the same. Without the hint the author
        # will read the "с" as a "c" and will not understand what the matter is.
        var lookalike := str(item.get("lookalike", ""))
        if not lookalike.is_empty():
            part += TranslationServer.translate(", looks like \"%s\" in Latin") % lookalike
        parts.append(part + ";")
    return " ".join(parts)


# The sentence of the hint of a forgotten (or an extra) "@". Two wordings, and no case forms: the
# sentence is whole, and the placeholder is only the name (see _at_sign_hint).
static func _at_sign_suggestion(kind: String, id: String) -> String:
    match kind:
        "group":
            return TranslationServer.translate("Maybe you meant the goods group \"@%s\"?") % id
        "product":
            return TranslationServer.translate("Maybe you meant the product \"%s\"?") % id
    return ""


# The owner of the reference in the brackets: "Grain Mill" (grind_grain_hand). If there is
# no name — only the identifier, so that the row does not look like "in  (), the field …".
static func _quote_owner(source_name: String, source_id: String) -> String:
    if source_id.is_empty() or source_name.is_empty() or source_name == source_id:
        return "«%s»" % (source_name if not source_name.is_empty() else source_id)
    return "«%s» (%s)" % [source_name, source_id]


# --- THE HELPERS ------------------------------------------------------------

# The index of the origin from an object with the data. The absence of the field is not an error:
# the validator must work also with the data without the index (the synthetic data
# of the test), only then the problems will remain without an indication of the file.
func _source_index(gd: Object) -> Dictionary:
    if gd == null:
        return {}
    var sources = gd.get("entity_sources")
    return sources if sources is Dictionary else {}


func _entity_name(data: Dictionary, fallback_id: String) -> String:
    var name := _as_id(data.get("name", ""))
    return name if not name.is_empty() else fallback_id


# The identifier from the field of the data.
#
# The field can be EXPLICITLY empty: in data/*.json there is "improved_by": null —
# this is "there is no improvement", and not "a reference to a non-existent improvement". A direct
# str(null) in GDScript gives the string "<null>", which is why the validator would declare
# a broken reference by every empty field and would shower false positives. Therefore
# null is brought to an empty string — as well as an absent field.
func _as_id(value) -> String:
    if value == null:
        return ""
    return str(value)


# An array of records → a dictionary id -> record (for the checks "whether it exists").
func _index_by_id(entries) -> Dictionary:
    var index := {}
    if not (entries is Array):
        return index
    for entry in entries:
        if not (entry is Dictionary):
            continue
        var id := str(entry.get("id", ""))
        if not id.is_empty():
            index[id] = entry
    return index


# Brings a field-reference to a list of strings: a string → [string], an array → as is.
# The empty values are silently discarded — an unfilled field is not an error.
func _as_string_list(value) -> Array:
    var result: Array = []
    if value == null:
        return result
    if value is String:
        var single := str(value)
        if not single.is_empty():
            result.append(single)
        return result
    if value is Array:
        for item in value:
            var item_str := str(item)
            if not item_str.is_empty():
                result.append(item_str)
    return result


func _as_dict(value) -> Dictionary:
    return value if value is Dictionary else {}


# All the ingredient variants of a recipe as the normalized OR-groups (see GameData,
# the alternative ingredients). Everything that cannot be normalized (a bare string
# without an amount, a foreign type) turns into an EMPTY variant — the check of the
# broken references must be silent on it: it is a data format error, and the game will
# skip such a variant anyway.
func _craft_resource_variants(craft: Dictionary) -> Array:
    var out: Array = []
    for or_group in gd_craft_alternatives(craft):
        for variant in or_group:
            out.append(variant)
    return out

# A wrapper over GameData.craft_alternatives for the synthetic data of the test: there
# the "GameData" is an arbitrary Node with the fields, and the method may be absent.
# In that case the recipe is treated as a classical dictionary, without the alternatives.
func gd_craft_alternatives(craft: Dictionary) -> Array:
    var game_data = _game_data
    if game_data != null and game_data.has_method("craft_alternatives"):
        return game_data.craft_alternatives(craft)
    var raw = craft.get("resources", null)
    if not (raw is Dictionary):
        return []
    var out: Array = []
    for key in raw.keys():
        var amount := int(raw[key])
        if amount <= 0:
            continue
        out.append([{"key": str(key), "amount": amount}])
    return out


# prerequisites allows [[ "a", "b" ], "c"] and [ "a", "b" ] — in both
# cases a flat list of the identifiers is needed.
func _flatten_prerequisites(value) -> Array:
    var result: Array = []
    if value is String:
        if not str(value).is_empty():
            result.append(str(value))
        return result
    if value is Array:
        for entry in value:
            if entry is Array:
                for nested in entry:
                    result.append(str(nested))
            else:
                result.append(str(entry))
    return result


# The sorting: first the order of the blocks CHECK_ORDER, inside — by the owner of the
# reference and its id. Without it the list would depend on the order of the walk of the data.
func _sort_problems(problems: Array) -> void:
    problems.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        var ka := str(a.get("kind", ""))
        var kb := str(b.get("kind", ""))
        var ia := CHECK_ORDER.find(ka)
        var ib := CHECK_ORDER.find(kb)
        if ia != ib:
            return ia < ib
        var sa := "%s|%s" % [str(a.get("source_id", "")), str(a.get("ref_id", ""))]
        var sb := "%s|%s" % [str(b.get("source_id", "")), str(b.get("ref_id", ""))]
        return sa < sb
    )


# How many problems there are for each kind of the check — for the heading of the window and the tests.
func count_by_kind(problems: Array) -> Dictionary:
    var counts := {}
    for problem in problems:
        var kind := str(problem.get("kind", ""))
        counts[kind] = int(counts.get(kind, 0)) + 1
    return counts

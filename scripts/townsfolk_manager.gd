# townsfolk_manager.gd
extends Node

signal assignment_changed()

# A building has at most one resident. Ordinary residents retain the original
# boolean value; a legendary person is stored as
# { "legendary_person": <person id> }. Keeping both kinds in one dictionary makes
# the one-resident invariant true for every caller, while the value preserves the
# identity needed by production, consumption and saves.
var assigned_buildings = {}

func _ready() -> void:
    # A claim is the event that unlocks a legendary person. city_updated also
    # covers a building completed after that claim and a newly restored map,
    # but its handler is only a cheap precheck; full sync runs when needed.
    if not CityData.specialization_changed.is_connected(sync_legendary_people):
        CityData.specialization_changed.connect(sync_legendary_people)
    if not CityData.city_updated.is_connected(sync_legendary_people):
        CityData.city_updated.connect(sync_legendary_people)

func _key(index: int) -> String:
    return str(index)

# Internal dictionary keys are canonical decimal strings. Do not coerce an
# arbitrary save key with int(): malformed input must be pruned, not guessed.
func _index_from_key(key) -> int:
    if not (key is String) or not key.is_valid_int():
        return -1
    var index := int(key)
    return index if str(index) == key else -1

func _assignment_index(value) -> int:
    if typeof(value) == TYPE_INT:
        return value
    if typeof(value) == TYPE_FLOAT and is_finite(float(value)) \
            and is_equal_approx(float(value), floor(float(value))):
        return int(value)
    return -1

func _is_legendary_value(value) -> bool:
    # Dictionary values are the legendary assignment format. An empty or
    # malformed dictionary is still not an ordinary resident: pruning must be
    # able to remove it instead of treating it as a valid worker.
    return value is Dictionary

func _legendary_id_from_value(value) -> String:
    if not _is_legendary_value(value):
        return ""
    var person_id = value.get("legendary_person", "")
    return person_id if person_id is String else ""

# A raw dictionary is not necessarily a resident: a hand-edited save can contain
# an empty or unknown legendary record. This helper is the validity check used
# by all production/consumption and population queries. Pruning uses the same
# rule so it cannot preserve an assignment that the rest of the game ignores.
func _valid_legendary_assignment(index: int, value) -> bool:
    if index < 0 or index >= CityData.city_built_buildings.size() \
            or not _is_legendary_value(value):
        return false
    var person_id := _legendary_id_from_value(value)
    var person := GameData.get_legendary_person(person_id)
    if person_id.is_empty() or person.is_empty() \
            or not CityData.is_legendary_person_unlocked(person):
        return false
    var building_id := str(CityData.city_built_buildings[index].get("id", ""))
    return building_id in GameData.get_legendary_person_buildings(person)

# Returns the one building index that represents a person. A hand-edited or
# partially restored dictionary can contain the same person more than once;
# the lowest valid building index is canonical until pruning removes the rest.
# This is deliberately separate from the per-record check above: uniqueness is
# a property of the whole assignment map, not of one dictionary value.
func _canonical_legendary_index(person_id: String) -> int:
    if person_id.is_empty():
        return -1
    var canonical := -1
    for key in assigned_buildings.keys():
        var index := _index_from_key(key)
        if index < 0 or index >= CityData.city_built_buildings.size():
            continue
        var value = assigned_buildings[key]
        if _legendary_id_from_value(value) != person_id \
                or not _valid_legendary_assignment(index, value):
            continue
        if canonical < 0 or index < canonical:
            canonical = index
    return canonical

func is_legendary(index: int) -> bool:
    return _is_legendary_value(assigned_buildings.get(_key(index), null))

func get_legendary_person_id(index: int) -> String:
    return _legendary_id_from_value(assigned_buildings.get(_key(index), null))

func get_legendary_person(index: int) -> Dictionary:
    return GameData.get_legendary_person(get_legendary_person_id(index))

func is_immortal(index: int) -> bool:
    return is_legendary(index) and bool(get_legendary_person(index).get("immortal", false))

func counts_as_population(index: int) -> bool:
    if not has_townsfolk(index):
        return false
    if not is_legendary(index):
        return true
    return bool(get_legendary_person(index).get("counts_as_population", false))

func find_vacancy() -> int:
    var city_built = CityData.city_built_buildings
    for i in range(city_built.size()):
        if not assigned_buildings.has(_key(i)):
            return i
    return -1

func assign_townsfolk(index: int = -1) -> bool:
    # A stale dictionary must not permanently occupy a workplace and hide the
    # vacancy from the ordinary assignment path.
    prune_invalid_assignments()
    # The ordinary path never displaces a legendary resident, even when that
    # resident's data makes them mortal or reassignable.
    if is_legendary(index):
        return false
    if index == -1:
        index = find_vacancy()
        if index == -1:
            return false

    if index < 0 or index >= CityData.city_built_buildings.size():
        return false
    if assigned_buildings.has(_key(index)):
        return false
    if CityData.idle_population <= 0:
        return false

    assigned_buildings[_key(index)] = true
    CityData.idle_population -= 1
    emit_signal("assignment_changed")
    return true

# Assigns one data-driven legendary person. Automatic assignment is invoked by
# sync_legendary_people only after the unlock condition (for the scholar, the
# successful higher_science claim) holds. An occupied ordinary building may be
# replaced only when the record explicitly allows it.
func assign_legendary_person(person_id: String, index: int = -1,
        require_unlock: bool = true) -> bool:
    prune_invalid_assignments()
    return _assign_legendary_person(person_id, index, require_unlock)

# The caller has already pruned the raw assignments. Keeping this separate from
# the public entry point avoids doing the same expensive pass twice during sync.
func _assign_legendary_person(person_id: String, index: int, require_unlock: bool) -> bool:
    if index < -1:
        return false
    var person := GameData.get_legendary_person(person_id)
    if person.is_empty():
        return false
    var existing := find_legendary_building(person_id)
    if existing >= 0:
        return _move_legendary_person(person, existing, index)
    if (require_unlock and not CityData.is_legendary_person_unlocked(person)) \
            or (not bool(person.get("automatic_assignment", false)) and index == -1):
        return false

    var target := index
    if target < 0:
        target = _find_legendary_target(person)
    if target < 0 or (index >= 0 and not _can_place_legendary(person, target)):
        return false
    return _place_new_legendary_person(person, target)

func _place_new_legendary_person(person: Dictionary, index: int) -> bool:
    var person_id := str(person.get("id", ""))
    if person_id.is_empty() or find_legendary_building(person_id) >= 0:
        return false
    var key := _key(index)
    var replaced_ordinary := assigned_buildings.has(key) and not is_legendary(index)
    if replaced_ordinary:
        if not bool(person.get("replace_worker", false)):
            return false
        assigned_buildings.erase(key)
        # The displaced ordinary citizen is still a city resident, now free.
        CityData.idle_population += 1

    assigned_buildings[key] = {"legendary_person": str(person.get("id", ""))}
    if bool(person.get("counts_as_population", false)):
        # A population-counting legendary person is an additional resident.
        # The scholar has this flag false and therefore does not change it.
        CityData.total_population += 1
    emit_signal("assignment_changed")
    return true

func _move_legendary_person(person: Dictionary, old_index: int, new_index: int) -> bool:
    if not bool(person.get("reassignable", false)) or new_index < 0 \
            or new_index == old_index or not _can_place_legendary(person, new_index):
        return false
    var new_key := _key(new_index)
    if assigned_buildings.has(new_key):
        if not bool(person.get("replace_worker", false)):
            return false
        assigned_buildings.erase(new_key)
        CityData.idle_population += 1
    assigned_buildings.erase(_key(old_index))
    assigned_buildings[new_key] = {"legendary_person": str(person.get("id", ""))}
    # Moving does not add or remove a resident; only a displaced ordinary
    # resident returns to the idle pool.
    emit_signal("assignment_changed")
    return true

func _can_place_legendary(person: Dictionary, index: int) -> bool:
    if index < 0 or index >= CityData.city_built_buildings.size():
        return false
    var building_id := str(CityData.city_built_buildings[index].get("id", ""))
    if not (building_id in GameData.get_legendary_person_buildings(person)):
        return false
    var key := _key(index)
    if assigned_buildings.has(key):
        if is_legendary(index):
            return false
        return bool(person.get("replace_worker", false))
    return true

func _find_legendary_target(person: Dictionary) -> int:
    for i in range(CityData.city_built_buildings.size()):
        if _can_place_legendary(person, i):
            return i
    return -1

func find_legendary_building(person_id: String) -> int:
    return _canonical_legendary_index(person_id)

# A cheap read-only check for the city_updated fast path. It deliberately does
# not sort keys or run the full pruning passes: on a clean city there is no
# reason to pay for those passes on every simulation tick. Invalid entries still
# request a real prune, so hand-edited saves are repaired.
func _legendary_sync_needed() -> bool:
    # Avoid allocating a duplicate-tracking dictionary in the common zero/one-
    # legendary case; it is needed only when multiple entries require tracking.
    var seen_people: Variant = null
    var single_person_id := ""
    var legendary_count := 0
    for key in assigned_buildings:
        var index := _index_from_key(key)
        if index < 0 or index >= CityData.city_built_buildings.size():
            return true
        var value = assigned_buildings[key]
        if not _is_legendary_value(value):
            if not (value is bool) or not bool(value):
                return true
            continue

        var person_id := _legendary_id_from_value(value)
        var person := GameData.get_legendary_person(person_id)
        var building_id := str(CityData.city_built_buildings[index].get("id", ""))
        if person_id.is_empty() or person.is_empty() \
                or not CityData.is_legendary_person_unlocked(person) \
                or not (building_id in GameData.get_legendary_person_buildings(person)):
            return true
        legendary_count += 1
        if legendary_count == 1:
            single_person_id = person_id
            continue
        if legendary_count == 2:
            seen_people = {single_person_id: true}
        if seen_people.has(person_id):
            return true
        seen_people[person_id] = true

    for person in GameData.legendary_persons:
        if not (person is Dictionary):
            continue
        var person_id := str(person.get("id", ""))
        if person_id.is_empty() or not bool(person.get("automatic_assignment", false)):
            continue
        if not CityData.is_legendary_person_unlocked(person):
            continue
        var present := false
        if legendary_count == 1:
            present = person_id == single_person_id
        elif legendary_count > 1:
            present = seen_people.has(person_id)
        if present:
            continue
        # An unlocked person without a legal workplace is not a reason to
        # repeat the full sync on every tick. A later building or assignment
        # change makes this check true again.
        if _find_legendary_target(person) >= 0:
            return true
    return false

# Assigns every unlocked person who does not have a resident slot yet. The
# read-only precheck keeps ordinary simulation ticks cheap; a real sync still
# prunes once before assigning, and the internal assignment does not prune again.
func sync_legendary_people() -> void:
    if not _legendary_sync_needed():
        return
    prune_invalid_assignments()
    for person in GameData.legendary_persons:
        if not (person is Dictionary):
            continue
        var person_id := str(person.get("id", ""))
        if person_id.is_empty() or find_legendary_building(person_id) >= 0:
            continue
        if not bool(person.get("automatic_assignment", false)):
            continue
        if not CityData.is_legendary_person_unlocked(person):
            continue
        _assign_legendary_person(person_id, -1, true)

# The death path passes false: the caller then decreases total_population and
# the deceased does not return to the idle pool. An ordinary dismissal passes
# true and returns a population-counting resident to the idle pool.
func remove_townsfolk(index: int, remove_from_population: bool = true) -> bool:
    if not assigned_buildings.has(_key(index)):
        return false
    if is_legendary(index) and is_immortal(index):
        return false
    var counted := counts_as_population(index)
    assigned_buildings.erase(_key(index))
    if counted and remove_from_population:
        CityData.idle_population += 1
    emit_signal("assignment_changed")
    return true

func has_townsfolk(index: int) -> bool:
    if not assigned_buildings.has(_key(index)):
        return false
    var value = assigned_buildings[_key(index)]
    if _is_legendary_value(value):
        if not _valid_legendary_assignment(index, value):
            return false
        # Only one entry may represent a unique person. Until pruning runs,
        # the other copies are malformed assignments and must not produce
        # workers, population, or serialized residents.
        return _canonical_legendary_index(_legendary_id_from_value(value)) == index
    return value is bool and bool(value)

# All valid residents, including legendary ones, occupy a building slot.
func get_assigned_count() -> int:
    var count := 0
    for key in assigned_buildings.keys():
        var index := _index_from_key(key)
        if index >= 0 and index < CityData.city_built_buildings.size() \
                and has_townsfolk(index):
            count += 1
    return count

# Only citizens counted by total_population belong in this count. This is used
# when restoring idle_population and when deriving the urban per-capita headcount.
func get_population_assigned_count() -> int:
    var count := 0
    for key in assigned_buildings.keys():
        var index := _index_from_key(key)
        if index < 0 or index >= CityData.city_built_buildings.size():
            continue
        if counts_as_population(index):
            count += 1
    return count

func get_legendary_count() -> int:
    var count := 0
    for key in assigned_buildings.keys():
        var index := _index_from_key(key)
        if index >= 0 and index < CityData.city_built_buildings.size() \
                and has_townsfolk(index) and is_legendary(index):
            count += 1
    return count

# The profession of the citizen working in the building with index index. A
# legendary record may name a profession different from the building's usual
# profession; ordinary residents keep the building-derived profession.
func get_profession(index: int) -> String:
    if not has_townsfolk(index):
        return ""
    if index < 0 or index >= CityData.city_built_buildings.size():
        return ""
    var bld_id := str(CityData.city_built_buildings[index].get("id", ""))
    var default_profession := GameData.get_profession_for_building(bld_id)
    if is_legendary(index):
        var person := get_legendary_person(index)
        if person.is_empty():
            return ""
        var resident_profession := str(person.get("profession", ""))
        # A legendary record may override the trade, but omitting the optional
        # profession means that it keeps the workplace's ordinary trade.
        return resident_profession if not resident_profession.is_empty() else default_profession
    return default_profession

# The data multiplier is separate from the ordinary profession/consumption
# multiplier. Thus a legendary scholar keeps the scientist's writing-set bonus
# and consumes the same goods, while the 1.5x efficiency is applied exactly once
# by the actual and planned production paths.
func get_efficiency_multiplier(index: int) -> float:
    if not has_townsfolk(index) or not is_legendary(index):
        return 1.0
    var person := get_legendary_person(index)
    return maxf(0.1, float(person.get("efficiency_multiplier", 1.0)))

# Ordinary entries remain integers. Legendary entries are dictionaries with a
# stable building index and person id; loading accepts both current forms.
func serialize_assignments() -> Array:
    var result = []
    var keys: Array = assigned_buildings.keys()
    keys.sort_custom(func(a, b): return _index_from_key(a) < _index_from_key(b))
    for key in keys:
        var index := _index_from_key(key)
        if index < 0 or index >= CityData.city_built_buildings.size() \
                or not has_townsfolk(index):
            continue
        if is_legendary(index):
            var person_id := get_legendary_person_id(index)
            if person_id.is_empty():
                continue
            result.append({
                "building": index,
                "legendary_person": person_id,
            })
        else:
            var value = assigned_buildings[key]
            if not (value is bool) or not bool(value):
                continue
            result.append(index)
    return result

func load_assignments(assignments) -> void:
    assigned_buildings.clear()
    # A malformed save field is equivalent to an empty assignment list. In
    # particular, do not let a Dictionary or scalar reach the typed loop and
    # abort the rest of map restoration.
    var items: Array = assignments if assignments is Array else []
    for item in items:
        var index := -1
        var person_id := ""
        if item is Dictionary:
            # The current legendary form is deliberately explicit. Do not
            # guess an identity from an unrelated dictionary key.
            if not item.has("building") or not item.has("legendary_person"):
                continue
            index = _assignment_index(item.get("building"))
            var raw_person_id = item.get("legendary_person", "")
            if not (raw_person_id is String):
                continue
            person_id = raw_person_id
            if person_id.is_empty():
                continue
        else:
            index = _assignment_index(item)
        if index < 0 or index >= CityData.city_built_buildings.size():
            continue
        var key := _key(index)
        if assigned_buildings.has(key):
            continue
        if person_id.is_empty():
            assigned_buildings[key] = true
            continue
        var person := GameData.get_legendary_person(person_id)
        if person.is_empty() or not CityData.is_legendary_person_unlocked(person) \
                or find_legendary_building(person_id) >= 0 \
                or not _can_place_legendary(person, index):
            continue
        assigned_buildings[key] = {"legendary_person": person_id}
    emit_signal("assignment_changed")

# A pruned assignment no longer occupies a workplace. If the value really was a
# population-counting resident, that resident becomes free again; malformed
# values never had a valid resident behind them and must not create one.
func _release_pruned_resident(value) -> void:
    var counted := false
    if value is bool:
        counted = bool(value)
    elif _is_legendary_value(value):
        var person_id := _legendary_id_from_value(value)
        var person := GameData.get_legendary_person(person_id)
        counted = not person.is_empty() and CityData.is_legendary_person_unlocked(person) \
                and bool(person.get("counts_as_population", false))
    if counted:
        CityData.idle_population = mini(CityData.idle_population + 1,
                maxi(CityData.total_population, 0))

# Removes assignments that cannot describe a current resident. Ordinary entries
# only need a valid building index; a legendary entry must also name a loaded,
# unlocked person, allow this building, and be unique in the city.
func prune_invalid_assignments() -> bool:
    var keys: Array = assigned_buildings.keys()
    keys.sort_custom(func(a, b): return _index_from_key(a) < _index_from_key(b))

    # A person can occur in more than one malformed entry (for example after a
    # hand-edited save). Find a valid surviving assignment before deciding whether
    # removing another entry returns a counted resident to the idle pool. Otherwise
    # two copies of one person could incorrectly create two free citizens.
    var valid_people := {}
    for key in keys:
        var index := _index_from_key(key)
        if index < 0 or index >= CityData.city_built_buildings.size():
            continue
        var value = assigned_buildings[key]
        if not _is_legendary_value(value):
            continue
        var person_id := _legendary_id_from_value(value)
        var person := GameData.get_legendary_person(person_id)
        if person_id.is_empty() or person.is_empty() \
                or not CityData.is_legendary_person_unlocked(person):
            continue
        var building_id := str(CityData.city_built_buildings[index].get("id", ""))
        if building_id in GameData.get_legendary_person_buildings(person):
            valid_people[person_id] = true

    var removed := false
    var seen_people := {}
    # Several malformed entries can name the same person. Only one of them can
    # represent that person's resident slot, so release that resident at most
    # once even when the save contains repeated stale dictionaries.
    var released_people := {}
    for key in keys:
        var index := _index_from_key(key)
        var value = assigned_buildings[key]
        if index < 0:
            # A non-canonical key is malformed input, not evidence of a resident
            # who used to occupy a workplace. Never manufacture idle population
            # from it.
            assigned_buildings.erase(key)
            removed = true
            continue
        if index >= CityData.city_built_buildings.size():
            # A canonical index beyond the current buildings is the stale
            # assignment left by a removed workplace. Return a real resident,
            # but not a malformed value or a duplicate of a surviving person.
            var stale_person_id := _legendary_id_from_value(value)
            if not valid_people.has(stale_person_id) and not released_people.has(stale_person_id):
                _release_pruned_resident(value)
                if not stale_person_id.is_empty():
                    released_people[stale_person_id] = true
            assigned_buildings.erase(key)
            removed = true
            continue
        if not _is_legendary_value(value):
            # Only the boolean true form denotes an ordinary resident. A
            # malformed scalar must not silently consume population.
            if not (value is bool) or not bool(value):
                assigned_buildings.erase(key)
                removed = true
            continue
        var person_id := _legendary_id_from_value(value)
        var person := GameData.get_legendary_person(person_id)
        var building_id := str(CityData.city_built_buildings[index].get("id", ""))
        var valid: bool = not person_id.is_empty() and not person.is_empty() \
                and not seen_people.has(person_id) \
                and CityData.is_legendary_person_unlocked(person) \
                and building_id in GameData.get_legendary_person_buildings(person)
        if not valid:
            # If another valid assignment for this person survives, this entry
            # is only a duplicate and does not release anybody. Otherwise a
            # counted resident becomes free; a non-population person has no
            # effect on the ordinary citizen pool.
            if not valid_people.has(person_id) and not released_people.has(person_id):
                _release_pruned_resident(value)
                if not person_id.is_empty():
                    released_people[person_id] = true
            assigned_buildings.erase(key)
            removed = true
            continue
        seen_people[person_id] = true
    if removed:
        emit_signal("assignment_changed")
    return removed

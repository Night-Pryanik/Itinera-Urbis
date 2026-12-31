# Headless regression tests for data-driven legendary residents.
#   godot --headless --path . --script res://tests/test_legendary_persons.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false
var _city = null
var _gdata = null
var _map = null
var _tm = null
var _wm = null

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _run() -> void:
    await process_frame
    _map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(_map)
    await process_frame
    await process_frame
    _city = root.get_node("CityData")
    _gdata = root.get_node("GameData")
    _tm = _map.get_node("TownsfolkManager")
    _wm = _map.get_node("WorkerManager")

    _reset_city()
    _test_data()
    _test_sync_fast_path()
    _test_assignment_and_immortality()
    _test_unlock_signal()
    _test_upgrade_protection()
    _test_serialization()
    _test_assignment_pruning()
    _test_duplicate_validity()
    _test_actual_and_planned_efficiency()
    _test_scholar_preserves_citizen_needs()
    _test_seigniorage_efficiency()
    _test_virtual_yield_efficiency()
    _test_consumption_headcounts()
    _test_mixed_profession_consumption()
    _test_counted_resident_death()
    _test_death_protection()

    _map.queue_free()
    WATCHDOG.report_skipped()
    print("LEGENDARY PERSONS TEST FAILED" if _failed else "LEGENDARY PERSONS TEST OK")
    quit(1 if _failed else 0)

func _reset_city() -> void:
    _city.food_consumption_enabled = false
    _city.food_per_citizen = 0
    _city.city_food_pool.clear()
    _city.total_population = 1
    _city.idle_population = 1
    _city.city_built_buildings = [
        {"id": "academy", "slots": ["science", "empty", "empty"], "quality_priority": "best"}
    ]
    _city.city_storage.clear()
    _city.city_quality_detail.clear()
    _city.unlocked_technologies = ["writing"]
    _city.chosen_specialization_ids.clear()
    _city.specialization_claimed = 0
    _city.specialization_challenge_picks = 0
    _city.education.clear()
    _city.education_workers.clear()
    _tm.assigned_buildings.clear()
    _wm.assigned_hexes.clear()
    _wm.building_consumption_timers.clear()
    _wm.city_consumption_timers.clear()

func _test_data() -> void:
    var person: Dictionary = _gdata.get_legendary_person("legendary_scholar")
    _check(not person.is_empty(), "the legendary scholar record must be loaded into GameData")
    if person.is_empty():
        return
    _check(str(person.get("profession", "")) == "scientist",
            "the legendary scholar keeps the scientist profession")
    _check(person.get("buildings", []) == ["academy"],
            "the legendary scholar works only in the Academy")
    _check(is_equal_approx(float(person.get("efficiency_multiplier", 0)), 1.5),
            "the legendary scholar has a 1.5x efficiency")
    _check(not bool(person.get("counts_as_population", true)),
            "the legendary scholar is not an ordinary city resident")
    _check(bool(person.get("immortal", false)), "the legendary scholar is immortal")

func _test_sync_fast_path() -> void:
    _reset_city()
    _check(not _tm._legendary_sync_needed(),
            "a clean city without an unlock must not request a full sync")

    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _city.city_built_buildings.clear()
    _check(not _tm._legendary_sync_needed(),
            "an unlocked person without a workplace must not cause repeated full syncs")

    _city.city_built_buildings = [{"id": "academy", "slots": ["science"]}]
    _check(_tm._legendary_sync_needed(),
            "a newly available Academy must request synchronization")
    _tm.sync_legendary_people()
    _check(_tm.is_legendary(0), "the fast-path test must assign the unlocked scholar")
    _check(not _tm._legendary_sync_needed(),
            "a clean assigned city must take the fast path")

    _tm.assigned_buildings["1"] = true
    _check(_tm._legendary_sync_needed(),
            "a stale assignment must still request pruning")
    _tm.prune_invalid_assignments()
    _check(not _tm._legendary_sync_needed(),
            "after pruning the fast path must be clean again")

    _city.city_built_buildings.append({"id": "academy", "slots": ["science"]})
    var entry := {"legendary_person": "legendary_scholar"}
    _tm.assigned_buildings = {"0": entry.duplicate(), "1": entry.duplicate()}
    _check(_tm._legendary_sync_needed(), "a duplicate legendary assignment must request sync")
    _tm.sync_legendary_people()
    _check(_tm.is_legendary(0) and not _tm.assigned_buildings.has("1"),
            "sync must prune duplicate assignments before automatic assignment")

    _tm.assigned_buildings["0"] = {}
    _check(_tm._legendary_sync_needed(), "a malformed legendary value must request sync")
    _tm.sync_legendary_people()
    _check(_tm.is_legendary(0), "sync must repair a malformed assignment")

    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _tm.assigned_buildings = {"0": true}
    _city.idle_population = 0
    _check(_tm._legendary_sync_needed(), "a replaceable ordinary worker must request sync")
    _tm.sync_legendary_people()
    _check(_tm.is_legendary(0) and _city.idle_population == 1,
            "sync must preserve the ordinary worker replacement behavior")


func _test_assignment_and_immortality() -> void:
    _reset_city()
    _tm.sync_legendary_people()
    _check(not _tm.is_legendary(0),
            "an unclaimed higher_science choice must not assign the scholar")
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _city.city_built_buildings[0]["id"] = "library"
    _check(not _tm.assign_legendary_person("legendary_scholar", 0),
            "the scholar must not work outside the Academy")
    _city.city_built_buildings[0]["id"] = "academy"
    _check(_tm.assign_townsfolk(0), "an ordinary scholar must occupy the Academy first")
    _check(not _tm.assign_townsfolk(0), "a building cannot have two residents")
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "a successful unlock may replace the ordinary Academy scholar")
    _check(_tm.is_legendary(0), "the Academy resident must be legendary after replacement")
    _check(_city.idle_population == 1 and _tm.get_population_assigned_count() == 0,
            "the displaced ordinary scholar becomes free, not deleted")
    _check(_tm.get_assigned_count() == 1, "replacement must not create a second resident")
    _check(not _tm.assign_townsfolk(0), "an ordinary citizen cannot replace a legendary person")
    _check(not _tm.remove_townsfolk(0), "the pause/removal path must protect a legendary person")
    _check(_tm.has_townsfolk(0), "a refused removal must leave the legendary resident in place")
    _check(not _tm.assign_legendary_person("legendary_scholar"),
            "a legendary person cannot be assigned twice or reassigned")

func _test_unlock_signal() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science"]
    _city.specialization_challenge_picks = 1
    _city.unlocked_technologies = ["writing", "chemistry"]
    _check(_city.choose_specialization("higher_science"),
            "the Higher Science claim must be available with Chemistry and the Academy")
    _check(_tm.is_legendary(0),
            "the specialization_changed signal must synchronize the legendary scholar")


func _test_upgrade_protection() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "the scholar must be present for the upgrade test")
    var academy: Dictionary = _gdata.get_building_data("academy")
    var had_upgrades: bool = academy.has("upgrades_into")
    var old_upgrades = academy.get("upgrades_into", null)
    academy["upgrades_into"] = "library"
    _check(_city.get_available_building_upgrade_ids(0).is_empty(),
            "the panel must not offer an upgrade that would strand the scholar")
    _check(not _city.can_upgrade_building(0),
            "the upgrade button must be hidden for the same resident")
    var completed: bool = _city.complete_building_upgrade(0, "library")
    if had_upgrades:
        academy["upgrades_into"] = old_upgrades
    else:
        academy.erase("upgrades_into")
    _check(not completed, "an upgrade must not strand a non-reassignable legendary resident")
    _check(str(_city.city_built_buildings[0].get("id", "")) == "academy"
            and _tm.is_legendary(0),
        "a refused upgrade must preserve both the building and the legendary assignment")


func _test_serialization() -> void:
    _reset_city()
    _tm.load_assignments([{"building": 0, "legendary_person": "legendary_scholar"}])
    _check(not _tm.has_townsfolk(0),
            "a locked legendary assignment must not be restored without its unlock")
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "the unlocked scholar must be assignable for the serialization test")
    var saved: Array = _tm.serialize_assignments()
    _check(saved.size() == 1 and saved[0] is Dictionary,
            "a legendary assignment must serialize its identity")
    if saved.size() != 1 or not (saved[0] is Dictionary):
        return
    _check(int(saved[0].get("building", -1)) == 0
            and str(saved[0].get("legendary_person", "")) == "legendary_scholar",
            "the serialized assignment must name the building and person")
    var json_round_trip = JSON.parse_string(JSON.stringify(saved))
    _tm.load_assignments(json_round_trip)
    _check(_tm.is_legendary(0), "the legendary identity must survive a JSON save/load round trip")
    _tm.load_assignments([0])
    _check(not _tm.is_legendary(0) and _tm.has_townsfolk(0),
            "the original integer assignment format must remain readable")
    _tm.load_assignments(saved)

    # Invalid records must not be written back into a save as if they were
    # residents, even though their dictionary still contains an id.
    _tm.assigned_buildings = {"0": {"legendary_person": "unknown_legendary_person"}}
    _check(_tm.serialize_assignments().is_empty(),
            "serialization must skip an unknown legendary resident")
    _city.chosen_specialization_ids.clear()
    _tm.assigned_buildings = {"0": {"legendary_person": "legendary_scholar"}}
    _check(_tm.serialize_assignments().is_empty(),
            "serialization must skip a locked legendary resident")

func _test_assignment_pruning() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _tm.assigned_buildings = {
        "0": {"legendary_person": "legendary_scholar"},
        "1": true,
        "not-an-index": true,
    }
    _check(_tm.prune_invalid_assignments(),
            "stale and malformed assignments must be reported as pruned")
    _check(_tm.is_legendary(0) and not _tm.has_townsfolk(1)
            and not _tm.assigned_buildings.has("not-an-index"),
        "pruning must preserve the valid scholar and remove invalid slots")

    _tm.assigned_buildings = {"0": {}}
    _check(not _tm.has_townsfolk(0),
            "a malformed legendary dictionary must not be treated as a worker before pruning")
    _check(_tm.prune_invalid_assignments() and not _tm.has_townsfolk(0),
            "an empty legendary dictionary must not become an ordinary worker")
    _tm.assigned_buildings = {"0": "not-a-resident"}
    _check(_tm.prune_invalid_assignments() and not _tm.has_townsfolk(0),
            "a malformed ordinary value must not count as a resident")
    _tm.assigned_buildings = {"0": {"legendary_person": 123}}
    _check(_tm.prune_invalid_assignments() and not _tm.has_townsfolk(0),
            "a non-string legendary identity must be pruned")

    _tm.load_assignments([{"building": "0", "legendary_person": "legendary_scholar"}])
    _check(not _tm.has_townsfolk(0),
            "a string building index is malformed, not an ordinary assignment")
    _tm.load_assignments([{"building": 0}])
    _check(not _tm.has_townsfolk(0),
            "a dictionary without a legendary identity must be ignored")
    _tm.load_assignments([{"building": 0, "legendary_person": 123}])
    _check(not _tm.has_townsfolk(0),
            "a numeric legendary identity must not be coerced to a string")
    _tm.load_assignments({"building": 0, "legendary_person": "legendary_scholar"})
    _check(_tm.get_assigned_count() == 0,
            "a non-array save payload must be ignored instead of aborting loading")
    _tm.assigned_buildings = {"0": true, 0: true}
    _check(_tm.prune_invalid_assignments() and not _tm.assigned_buildings.has(0)
            and _tm.has_townsfolk(0),
        "a non-string internal key must be pruned without coercion")

    # A building disappearing must not silently delete its ordinary resident:
    # the assignment is gone, but the citizen returns to the free pool.
    _reset_city()
    _city.total_population = 1
    _city.idle_population = 1
    _check(_tm.assign_townsfolk(0), "an ordinary resident must occupy the fixture building")
    _city.city_built_buildings.clear()
    _check(_tm.prune_invalid_assignments(), "the stale ordinary assignment must be pruned")
    _check(_city.idle_population == 1,
            "pruning a real resident must return that resident to the idle pool")

    # Repeated stale dictionaries must not create several free citizens from
    # one population-counting legendary person.
    _reset_city()
    var duplicate_person_id := "test_duplicate_pruned_resident"
    _gdata.legendary_persons.append({
        "id": duplicate_person_id,
        "name": "Test Duplicate Resident",
        "profession": "scientist",
        "buildings": ["academy"],
        "unlock": [],
        "efficiency_multiplier": 1.0,
        "counts_as_population": true,
        "immortal": false,
        "automatic_assignment": false,
        "replace_worker": false,
        "reassignable": false,
    })
    _city.city_built_buildings = [
        {"id": "academy", "slots": ["science"]},
        {"id": "academy", "slots": ["science"]},
        {"id": "academy", "slots": ["science"]},
    ]
    _city.total_population = 2
    _city.idle_population = 0
    _tm.assigned_buildings = {
        "0": true,
        "3": {"legendary_person": duplicate_person_id},
        "4": {"legendary_person": duplicate_person_id},
    }
    _check(_tm.prune_invalid_assignments(), "duplicate stale assignments must be pruned")
    _check(_city.idle_population == 1 and _tm.get_population_assigned_count() == 1,
            "one counted legendary person must return to idle exactly once")
    _gdata.legendary_persons.pop_back()


func _test_duplicate_validity() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    var person_id := "test_duplicate_valid_resident"
    _gdata.legendary_persons.append({
        "id": person_id,
        "name": "Test Duplicate Valid Resident",
        "profession": "scientist",
        "buildings": ["academy"],
        "unlock": [],
        "efficiency_multiplier": 1.0,
        "counts_as_population": true,
        "immortal": false,
        "automatic_assignment": false,
        "replace_worker": false,
        "reassignable": false,
    })
    _city.city_built_buildings = [
        {"id": "academy", "slots": ["science"]},
        {"id": "academy", "slots": ["science"]},
    ]
    _city.total_population = 1
    _city.idle_population = 0
    var entry := {"legendary_person": person_id}
    _tm.assigned_buildings = {"0": entry.duplicate(), "1": entry.duplicate()}

    # The raw map may be malformed, but every query must agree on one resident
    # even before the pruning pass repairs it.
    _check(_tm.has_townsfolk(0) and not _tm.has_townsfolk(1),
            "only the canonical copy of a duplicated person is a resident")
    _check(_tm.get_assigned_count() == 1 and _tm.get_population_assigned_count() == 1,
            "duplicate raw entries must not inflate resident counts")
    _check(_tm.serialize_assignments().size() == 1,
            "serialization must not write a duplicated person twice")
    _check(int(_city.get_townsfolk_professions_count().get("scientist", 0)) == 1,
            "production and consumption queries must count the person once")
    _check(_tm.prune_invalid_assignments() and _tm.has_townsfolk(0)
            and not _tm.has_townsfolk(1) and _city.idle_population == 0,
            "pruning a duplicate must not release an extra resident")
    _gdata.legendary_persons.pop_back()

    _reset_city()
    _tm.assigned_buildings = {"0": {"legendary_person": "unknown_legendary_person"}}
    _check(_tm.assign_townsfolk(0),
            "a stale raw entry must not block an ordinary assignment")
    _check(_tm.has_townsfolk(0) and not _tm.is_legendary(0),
            "the ordinary assignment must replace the stale entry")


func _test_actual_and_planned_efficiency() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "the legendary scholar must be assigned for the production test")
    # No writing materials and no writing set: the fixed Academy yield is the
    # only science contribution, making the 1.5x factor unambiguous.
    _city.do_tick()
    _check(is_equal_approx(_city.science_buildings_rate_per_sec, 7.5),
            "actual Academy science must be 5 × 1.5 (got %f)"
                    % _city.science_buildings_rate_per_sec)
    var entry := _science_entry()
    _check(is_equal_approx(float(entry.get("efficiency_bonus", 1.0)), 1.5),
            "the science breakdown must carry the legendary efficiency")
    _check(str(entry.get("legendary_person", "")) == "legendary_scholar",
            "the science breakdown must identify the legendary resident")

    # A synthetic ordinary-good recipe isolates the planned-production path;
    # it is removed again below. The real science recipe has no stored result.
    var recipe_id := "test_legendary_output"
    _gdata.crafts.append({
        "id": recipe_id,
        "name": "Test output",
        "produced_in": ["academy"],
        "resources": {},
        "result": {"wheat": 10},
        "time": 1.0,
    })
    _city.city_built_buildings[0]["slots"] = [recipe_id]
    var planned: Dictionary = _city.get_building_planned_production()
    _check(_planned_amount(planned, "wheat") == 15,
            "planned production must also apply the 1.5x efficiency")
    _city.city_storage.clear()
    _city.city_quality_detail.clear()
    _city.do_tick()
    _check(_city.get_storage_amount("wheat") == 15,
            "the actual one-cycle output must match the 1.5x plan")
    _gdata.crafts.pop_back()
    _gdata._craft_cache.erase(recipe_id)

    # The ordinary resident gives the unscaled planned amount.
    _reset_city()
    _city.city_built_buildings[0]["slots"] = [recipe_id]
    _gdata.crafts.append({
        "id": recipe_id,
        "name": "Test output",
        "produced_in": ["academy"],
        "resources": {},
        "result": {"wheat": 10},
        "time": 1.0,
    })
    _check(_tm.assign_townsfolk(0), "an ordinary scholar must staff the planned-production test")
    planned = _city.get_building_planned_production()
    _check(_planned_amount(planned, "wheat") == 10,
            "an ordinary scholar must not receive the legendary multiplier")
    _city.city_storage.clear()
    _city.city_quality_detail.clear()
    _city.do_tick()
    _check(_city.get_storage_amount("wheat") == 10,
            "the ordinary actual output must match the unscaled plan")
    _gdata.crafts.pop_back()
    _gdata._craft_cache.erase(recipe_id)

func _test_scholar_preserves_citizen_needs() -> void:
    _reset_city()
    _city.total_population = 4
    _city.idle_population = 4
    _city.city_built_buildings = [
        {"id": "academy", "slots": ["science"]},
        {"id": "courthouse", "slots": ["court_hearing"]},
        {"id": "healer_house", "slots": ["healing"]},
        {"id": "theater", "slots": ["entertainment"]},
    ]
    _city.unlocked_technologies = ["writing", "judiciary", "herbalism", "art_patronage"]
    _city.chosen_specialization_ids.clear()
    # Start from neutral flow-dependent modifiers so the two ticks differ only
    # by the arrival of the legendary scholar.
    _city.entertainment_balance = 0.0
    _city.entertainment_amount = 0.0
    _city.celebration_active = false
    _city.happiness_amount = 0.0
    _city.happiness_next_threshold = 1000000.0
    _city.health_death_debt = 0.0
    _city.birth_cooldown = 0.0
    _city.enacted_laws.clear()
    _city.law_cooldowns.clear()
    _city.decree_timers.clear()
    _city.health_improvements_income.clear()
    _city.entertainment_improvements_income.clear()

    # These ordinary workers make the control values non-zero. The Academy is
    # intentionally vacant until the legendary scholar arrives.
    _check(_tm.assign_townsfolk(1), "the control lawkeeper must be assigned")
    _check(_tm.assign_townsfolk(2), "the control healer must be assigned")
    _check(_tm.assign_townsfolk(3), "the control performer must be assigned")
    _city.do_tick()
    var before := _citizen_needs_snapshot()
    _check(int(before["working_lawkeepers"]) == 1
            and float(before["public_order_worker_income"]) > 0.0,
            "the control lawkeeper must produce public order")
    _check(float(before["health_worker_income"]) > 0.0,
            "the control healer must produce health")
    var theater_source: String = _gdata.building_source_id("theater")
    var theater_base := float(_gdata.get_building_additional_yield("theater").get("entertainment", 0))
    _check(float(before["entertainment_income"].get(theater_source, 0.0)) > theater_base,
            "the control performer must add entertainment above the theater base")
    var citizen_entertainment := float(before["entertainment_expense"].get(
            _city.ENTERTAINMENT_SOURCE_CITIZENS, 0.0))
    _check(citizen_entertainment > 0.0,
            "the control population must consume entertainment")
    _check(float(before["health_expense"]) > 0.0
            and float(before["public_order_expense"]) > 0.0,
            "the control population must have health and public-order expenses")

    # Keep the unlock claim out of the baseline tick: otherwise the automatic
    # assignment would happen before the baseline snapshot.
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar", 0),
            "the legendary scholar must arrive in the Academy")
    _check(_tm.is_legendary(0)
            and _tm.get_legendary_person_id(0) == "legendary_scholar",
            "the Academy must contain the legendary scholar for the comparison")
    _city.do_tick()
    var after := _citizen_needs_snapshot()

    # A non-population scholar must not change either the headcount or any of
    # the citizen-needs flows. Compare the complete snapshots, including the
    # source dictionaries, rather than checking only one aggregate number.
    for key in before:
        var expected = before[key]
        var actual = after.get(key)
        if expected is Dictionary:
            _check(expected == actual,
                    "the scholar must not change %s (before %s, after %s)"
                            % [key, expected, actual])
        else:
            _check(is_equal_approx(float(expected), float(actual)),
                    "the scholar must not change %s (before %s, after %s)"
                            % [key, expected, actual])


func _citizen_needs_snapshot() -> Dictionary:
    return {
        "population": _city.total_population,
        "idle_population": _city.idle_population,
        "entertainment_income": _city.get_entertainment_income_sources().duplicate(true),
        "entertainment_expense": _city.get_entertainment_expense_sources().duplicate(true),
        "entertainment_balance": _city.get_entertainment_balance(),
        "health_expense": _city.get_health_expense(),
        "health_income": _city.get_health_income(),
        "health_balance": _city.get_health_balance(),
        "health_worker_income": _city.health_worker_income,
        "public_order_expense": _city.get_public_order_expense(),
        "public_order_income": _city.get_public_order_income(),
        "public_order_balance": _city.get_public_order_balance(),
        "public_order_worker_income": _city.public_order_worker_income,
        "working_lawkeepers": _city.working_lawkeepers,
    }


func _test_seigniorage_efficiency() -> void:
    _reset_city()
    var person_id := "test_legendary_mint_worker"
    _gdata.legendary_persons.append({
        "id": person_id,
        "name": "Test Legendary Mint Worker",
        "profession": "mint_worker",
        "buildings": ["mint"],
        "unlock": [],
        "efficiency_multiplier": 2.0,
        "counts_as_population": false,
        "immortal": false,
        "automatic_assignment": false,
        "replace_worker": false,
        "reassignable": false,
    })
    _city.city_built_buildings = [{"id": "mint", "slots": ["strike_copper_coins"]}]
    _check(_tm.assign_legendary_person(person_id, 0),
            "the synthetic legendary Mint worker must be assignable")
    var recipe: Dictionary = _city.get_craft_by_id("strike_copper_coins")
    var craft_time: float = _city.get_craft_time(recipe)
    var expected: float = float(_city.get_seigniorage_per_cycle(recipe, 2.0)) / craft_time
    _check(is_equal_approx(_wm._planned_seigniorage_per_sec(), expected),
            "the planned seigniorage must include the resident efficiency (expected %f, got %f)"
                    % [expected, _wm._planned_seigniorage_per_sec()])
    _gdata.legendary_persons.pop_back()

    _reset_city()
    _city.city_built_buildings = [{"id": "mint", "slots": ["strike_copper_coins"]}]
    _check(_tm.assign_townsfolk(0), "the ordinary Mint worker control must be assignable")
    expected = float(_city.get_seigniorage_per_cycle(recipe, 1.0)) / craft_time
    _check(is_equal_approx(_wm._planned_seigniorage_per_sec(), expected),
            "an ordinary Mint worker must keep the unscaled seigniorage forecast")


func _test_virtual_yield_efficiency() -> void:
    _reset_city()
    var person_id := "test_legendary_lawkeeper"
    _gdata.legendary_persons.append({
        "id": person_id,
        "name": "Test Lawkeeper",
        "profession": "lawkeeper",
        "buildings": ["courthouse"],
        "unlock": [],
        "efficiency_multiplier": 2.0,
        "counts_as_population": false,
        "automatic_assignment": true,
        "replace_worker": true,
    })
    _city.city_built_buildings = [{"id": "courthouse", "slots": ["court_hearing"]}]
    _city.unlocked_technologies = ["writing", "judiciary"]
    _check(_tm.assign_legendary_person(person_id),
            "the synthetic legendary lawkeeper must be assignable")
    _city.do_tick()
    _check(is_equal_approx(_city.public_order_worker_income, 4.0),
            "public order must include the resident efficiency (got %f)"
            % _city.public_order_worker_income)
    _gdata.legendary_persons.pop_back()

    _reset_city()
    _city.city_built_buildings = [{"id": "courthouse", "slots": ["court_hearing"]}]
    _city.unlocked_technologies = ["writing", "judiciary"]
    _check(_tm.assign_townsfolk(0), "the ordinary lawkeeper fixture must be staffed")
    _city.do_tick()
    _check(is_equal_approx(_city.public_order_worker_income, 2.0),
            "an ordinary lawkeeper must keep the unscaled public-order yield (got %f)"
            % _city.public_order_worker_income)


func _test_consumption_headcounts() -> void:
    _reset_city()
    _city.total_population = 2
    _city.idle_population = 2
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "the legendary scholar must consume through the scientist profession")
    _city.city_storage["writing_set"] = 100
    _city.city_storage["clay_tablets"] = 1000
    _city.do_tick()
    _check(int(_city.city_storage.get("writing_set", 0)) < 100,
            "the legendary scholar must still consume ordinary scientist work goods")
    _check(int(_city.city_storage.get("clay_tablets", 0)) < 1000,
            "the Academy recipe must still consume its writing materials")

    # The professional row contains the legendary scientist, while the urban
    # row starts from the two ordinary residents and does not subtract them.
    var rows: Dictionary = _wm.get_population_consumption_map()
    var all_source: String = _gdata.profession_source_id("all")
    var fruits: Dictionary = rows.get("@fruits", {})
    var sources: Dictionary = fruits.get("sources", {})
    _check(sources.has(all_source) and int(sources[all_source].get("count", 0)) == 2,
            "the urban headcount must not subtract a non-resident legendary scholar")
    var scientist_source: String = _gdata.profession_source_id("scientist")
    var writing_set: Dictionary = rows.get("writing_set", {})
    var professional_sources: Dictionary = writing_set.get("sources", {})
    _check(professional_sources.has(scientist_source)
            and int(professional_sources[scientist_source].get("count", 0)) == 1,
            "the professional consumption row must include the legendary scientist")

func _test_mixed_profession_consumption() -> void:
    _reset_city()
    var person_id := "test_legendary_lawkeeper_in_academy"
    _gdata.legendary_persons.append({
        "id": person_id,
        "name": "Test Lawkeeper in Academy",
        "profession": "lawkeeper",
        "buildings": ["academy"],
        "unlock": [],
        "efficiency_multiplier": 1.0,
        "counts_as_population": false,
        "immortal": false,
        "automatic_assignment": false,
        "replace_worker": false,
        "reassignable": false,
    })
    _city.city_built_buildings = [
        {"id": "academy", "slots": ["science"]},
        {"id": "academy", "slots": ["science"]},
    ]
    _city.total_population = 2
    _city.idle_population = 1
    _tm.assigned_buildings = {
        "0": true,
        "1": {"legendary_person": person_id},
    }
    # This rule is deliberately building-scoped and has no unrestricted
    # lawkeeper counterpart. It makes the profession dimension observable.
    _gdata.consumption_rules.append({
        "resource": "clay_tablets",
        "profession": ["lawkeeper"],
        "buildings": ["academy"],
        "amount": 2,
        "interval": 10,
        "production_bonus": 0.0,
    })

    var nested: Dictionary = _city.get_working_buildings_profession_count()
    var academy_counts: Dictionary = nested.get("academy", {})
    _check(int(academy_counts.get("scientist", 0)) == 1
            and int(academy_counts.get("lawkeeper", 0)) == 1,
            "working buildings must retain each actual resident profession")
    var working: Dictionary = _city.get_working_buildings_count()
    var lawkeeper_buildings: Array = []
    for entry in _gdata.get_profession_building_scoped_consumption("lawkeeper"):
        if str(entry.get("display_key", "")) == "clay_tablets":
            lawkeeper_buildings.append_array(entry.get("buildings", []))
    _check(not lawkeeper_buildings.is_empty()
            and _wm._scoped_building_consumer_count(
                    "lawkeeper", lawkeeper_buildings, working, nested) == 1,
            "the lawkeeper must receive the Academy-scoped consumption rule")
    var scientist_scoped_buildings: Array = []
    for entry in _gdata.get_profession_building_scoped_consumption("scientist"):
        if str(entry.get("display_key", "")) == "clay_tablets":
            scientist_scoped_buildings.append_array(entry.get("buildings", []))
    _check(scientist_scoped_buildings.is_empty(),
            "the ordinary scientist must not receive the lawkeeper's scoped rule")

    var rows: Dictionary = _wm.get_population_consumption_map()
    var sources: Dictionary = rows.get("clay_tablets", {}).get("sources", {})
    var lawkeeper_source: String = _gdata.profession_source_id("lawkeeper")
    var scientist_source: String = _gdata.profession_source_id("scientist")
    _check(sources.has(lawkeeper_source)
            and int(sources[lawkeeper_source].get("count", 0)) == 1,
            "the consumption card must count the legendary lawkeeper once")
    _check(not sources.has(scientist_source),
            "the consumption card must not attribute the scoped rule to a scientist")

    _city.city_storage.clear()
    _city.add_to_storage("clay_tablets", 20, "common")
    _wm.building_consumption_timers.clear()
    _wm.tick_building_consumption(0, 10.0)
    _check(_city.get_storage_amount("clay_tablets") == 20,
            "the ordinary scientist must not spend the lawkeeper's scoped supply")
    _wm.tick_building_consumption(1, 10.0)
    _check(_city.get_storage_amount("clay_tablets") == 18,
            "the legendary lawkeeper must spend the scoped supply")

    _gdata.consumption_rules.pop_back()
    _gdata.legendary_persons.pop_back()


func _test_counted_resident_death() -> void:
    _reset_city()
    var person_id := "test_counted_legendary_resident"
    _gdata.legendary_persons.append({
        "id": person_id,
        "name": "Test Counted Resident",
        "profession": "scientist",
        "buildings": ["academy"],
        "unlock": [],
        "efficiency_multiplier": 1.0,
        "counts_as_population": true,
        "immortal": false,
        "automatic_assignment": false,
        "replace_worker": false,
        "reassignable": false,
    })
    # Start with no ordinary citizens. Assigning a counted legendary person
    # creates the one resident, so the death path has no idle citizen to take.
    _city.total_population = 0
    _city.idle_population = 0
    _check(_tm.assign_legendary_person(person_id, 0),
            "a counted mortal legendary resident must be assignable")
    _check(_city.total_population == 1 and _city.idle_population == 0
            and _tm.counts_as_population(0),
            "a counted legendary resident must join the population exactly once")
    _check(_city._remove_one_citizen(),
            "a counted mortal legendary resident must be removable by death")
    _check(_city.total_population == 0 and _city.idle_population == 0
            and not _tm.has_townsfolk(0),
            "death must remove a counted resident without returning them to idle")
    _gdata.legendary_persons.pop_back()


func _test_death_protection() -> void:
    _reset_city()
    _city.chosen_specialization_ids = ["science", "advanced_science", "higher_science"]
    _check(_tm.assign_legendary_person("legendary_scholar"),
            "the legendary scholar must be present for the death test")
    _city.total_population = 1
    _city.idle_population = 0
    _wm.assigned_hexes.clear()
    _check(not _city._remove_one_citizen(),
            "a death pass must not remove the last ordinary resident when none exists")
    _check(_city.total_population == 1 and _tm.is_legendary(0),
            "immortality must survive famine and epidemic removal logic")

    _city.total_population = 2
    _city.idle_population = 0
    _wm.assigned_hexes["0,0"] = true
    _check(_city._remove_one_citizen(), "an ordinary map worker must still be removable")
    _check(_city.total_population == 1 and _tm.is_legendary(0),
            "a death must skip the legendary resident and take an ordinary resident")

    _reset_city()
    _check(_tm.assign_townsfolk(0), "an ordinary resident must be present for the death test")
    _city.total_population = 1
    _city.idle_population = 0
    _check(_city._remove_one_citizen(), "an ordinary building resident must be removable")
    _check(_city.total_population == 0 and _city.idle_population == 0
            and not _tm.has_townsfolk(0),
            "a death must not return the deceased ordinary resident to the idle pool")

func _science_entry() -> Dictionary:
    var source: String = _gdata.building_source_id("academy")
    for entry in _city.science_breakdown.get("buildings", []):
        if str(entry.get("name", "")) == source:
            return entry
    return {}

func _planned_amount(planned: Dictionary, pid: String) -> int:
    var by_source: Dictionary = planned.get(pid, {})
    var total := 0
    for source in by_source:
        total += int(by_source[source].get("amount", 0))
    return total

func _check(condition: bool, message: String) -> void:
    if condition:
        return
    _failed = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: ", message)

extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
var failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func check(ok: bool, message: String) -> void:
    if not ok:
        failed = true
        push_error(message)

func _run() -> void:
    var data = root.get_node("GameData")
    data.load_all_data()
    root.get_node("SaveManager").new_game()
    var map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(map)
    await process_frame
    await process_frame
    var city = root.get_node("CityData")
    var tm = map.get_node("TownsfolkManager")
    tm.assigned_buildings.clear()
    city.unlocked_technologies = []
    check(not city.is_building_unlocked("school"), "Schools research must unlock the building")
    city.unlocked_technologies.append("professional_schools")
    check(city.is_building_unlocked("school"), "School should now be available")
    for course in ["general_school", "labor_school", "craft_school", "agricultural_school"]:
        check(city.is_craft_available(data.get_craft(course)), "Initial curriculum: " + course)
    for pair in [["arts_school", "art_patronage"], ["administrative_school", "civil_service"], ["scientific_school", "mathematics"]]:
        var recipe: Dictionary = data.get_craft(pair[0])
        check(not city.is_craft_available(recipe), "Advanced curriculum should be locked")
        city.unlocked_technologies.append(pair[1])
        check(city.is_craft_available(recipe), "Missing curriculum: " + str(pair[0]))
    # The saturation and coverage checks below assume unrestricted access.
    city.unlocked_technologies.append_array(["code_of_laws", "printing"])
    check(city.enact_law("education_access", "everyone"), "Universal access after printing")
    # Repeated ticks without farms must not starve the teachers or the idle recruits.
    city.food_consumption_enabled = false
    city.total_population = 8
    city.idle_population = 8
    city.city_built_buildings = [{"id": "school", "slots": ["general_school"]}]
    city.remove_from_storage("writing_set", city.get_storage_amount("writing_set"))
    var farm_base: float = city.get_improvement_production_multiplier("farm", false)
    city.do_tick()
    check(city.education_points("general_education") == 1, "Passive education without a teacher")
    check(tm.assign_townsfolk(0), "Assign a teacher")
    for i in range(3):
        city.do_tick({"farmer": 1})
        check(city.education_points("general_education") == 11, "No education accumulation or feedback")
    check(city.education_bonus("teacher") == 0, "Teaching cannot amplify itself")
    check(is_equal_approx(city.get_improvement_production_multiplier("farm", false), farm_base * 1.10), "Map production")
    var general := "general_education"
    check(is_equal_approx(city.education_effect(general, 1000).bonus, 0.10), "Surplus cannot exceed the ceiling")
    city.total_population = 0
    check(city.education_effect(general).bonus == 0, "No bonus in an empty city")
    city.total_population = 40
    # The health dynamics is kept neutral for these samples: the consumption of the
    # health is turned off (a field set here would be overwritten by the publish of
    # the next tick, and the epidemic would otherwise thin the population).
    root.get_node("GameData").game_balance["health_per_citizen"] = 0.0
    city.idle_population = 39
    city.do_tick({"farmer": 1})
    check(is_equal_approx(city.education_bonus("farmer"), 0.10 * 11.0 / 40.0), "Idle residents count toward general demand")
    check(is_equal_approx(city.education_effect(general, 11).bonus, 0.055), "Forecast includes the new building and teacher")
    city.add_to_storage("writing_set", 30)
    city.do_tick()
    check(city.education_points("general_education") == 13, "Only taught output gains 20%")
    check(is_equal_approx(city.education_effect(general).bonus, 0.0325), "Writing sets increase coverage")
    check(city.get_storage_amount("writing_set") == 29, "Standard professional consumption")
    city.remove_from_storage("writing_set", city.get_storage_amount("writing_set"))
    city.city_built_buildings = [{"id": "school", "slots": ["labor_school"]},
            {"id": "school", "slots": ["craft_school"]}]
    check(tm.assign_townsfolk(1), "Second teacher")
    city.do_tick()
    check(city.education_bonus("mason") == 0.0, "Idle professions receive no bonus")
    city.do_tick({"mason": 1, "farmer": 10})
    check(is_equal_approx(city.education_bonus("mason"), 0.505), "Two overlapping curricula plus passive output")
    check(is_equal_approx(city.education_bonus("farmer"), 0.005), "Only the passive bonus reaches farmers")
    var field := "agricultural_education"
    var extra: float = city.school_yield(field)
    check(is_equal_approx(city.education_effect(field, extra).bonus, 0.10), "Forecast before first school")
    city.city_built_buildings[0].slots[0] = "agricultural_school"
    city.do_tick({"farmer": 10, "miner": 50})
    check(is_equal_approx(city.education_bonus("farmer", field), 0.10), "Other industries do not affect demand")
    check(city.education_bonus("herder", field) == 0, "Unstaffed professions cannot benefit")
    check(is_equal_approx(city.education_effect(field, extra).bonus, 0.15), "Forecast for second teacher")
    var diverse := {"farmer": 4, "herder": 1, "stockman": 1, "swineherd": 1,
            "beekeeper": 1, "vinedresser": 1, "planter": 1}
    city.do_tick(diverse)
    var actual: Dictionary = city.education_effect(field)
    check(actual.workers == 10 and actual.professions == 7, "Count distinct active professions")
    check(is_equal_approx(actual.capacity, 55.0) and is_equal_approx(actual.ceiling, 0.9), "Diversity raises both factors")
    check(is_equal_approx(actual.bonus, 0.9 * 55 / 105), "Saturation at full diversity")
    var forecast: float = city.education_effect(field, extra).bonus
    city.city_built_buildings[1].slots[0] = "agricultural_school"
    city.do_tick(diverse)
    check(is_equal_approx(city.education_bonus("farmer", field), forecast), "Forecast matches actual second school")
    city.do_tick()
    check(city.education_effect(field).bonus == 0.0, "No demand means no specialized bonus")
    city.unlocked_technologies.append("judiciary")
    city.city_built_buildings.append({"id": "courthouse", "slots": ["court_hearing"]})
    check(tm.assign_townsfolk(2), "Assign lawkeeper")
    city.do_tick()
    check(city.education_workers.get("lawkeeper", 0) == 1, "An active building adds one worker")
    tm.remove_townsfolk(2)
    city.do_tick()
    check(not city.education_workers.has("lawkeeper"), "Vacant building removes the profession")
    var tab = map.get_node("CityUI").resources_tab
    tab._switch_section("education")
    check(tab.education_section.visible and tab.education_list.get_child_count() >= 6, "Both education panels")
    tm.remove_townsfolk(1)
    city.do_tick()
    check(city.education_points(field) == 25, "Dismissal stops the course")
    city.setup()
    check(city.education.is_empty(), "A new game clears education")
    print("EDUCATION TEST FAILED" if failed else "EDUCATION TEST OK")
    quit(1 if failed else 0)

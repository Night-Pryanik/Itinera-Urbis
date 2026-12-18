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
    city.total_population = 8
    city.idle_population = 8
    city.city_built_buildings = [{"id": "school", "slots": ["general_school"]}]
    city.remove_from_storage("writing_set", city.get_storage_amount("writing_set"))
    var farm_base: float = city.get_improvement_production_multiplier("farm", false)
    city.do_tick()
    check(city.education_points("general_education") == 1, "Passive education without a teacher")
    check(tm.assign_townsfolk(0), "Assign a teacher")
    for i in range(3):
        city.do_tick()
        check(city.education_points("general_education") == 11, "No education accumulation or feedback")
    check(city.education_bonus("teacher") == 0, "Teaching cannot amplify itself")
    check(is_equal_approx(city.get_improvement_production_multiplier("farm", false), farm_base * 1.11), "Map production")
    city.add_to_storage("writing_set", 30)
    city.do_tick()
    check(city.education_points("general_education") == 13, "Only taught output gains 20%")
    check(city.get_storage_amount("writing_set") == 29, "Standard professional consumption")
    city.remove_from_storage("writing_set", city.get_storage_amount("writing_set"))
    city.city_built_buildings = [{"id": "school", "slots": ["labor_school"]},
            {"id": "school", "slots": ["craft_school"]}]
    check(tm.assign_townsfolk(1), "Second teacher")
    city.do_tick()
    check(is_equal_approx(city.education_bonus("mason"), 0.52), "Two overlapping curricula plus passive output")
    check(is_equal_approx(city.education_bonus("blacksmith"), 0.27), "Craft training")
    check(is_equal_approx(city.education_bonus("farmer"), 0.02), "Only the passive bonus reaches farmers")
    var tab = map.get_node("CityUI").resources_tab
    tab._switch_section("education")
    check(tab.education_section.visible and tab.education_list.get_child_count() >= 6, "Both education panels")
    tm.remove_townsfolk(1)
    city.do_tick()
    check(city.education_points("craft_education") == 0, "Dismissal stops the course")
    city.setup()
    check(city.education.is_empty(), "A new game clears education")
    print("EDUCATION TEST FAILED" if failed else "EDUCATION TEST OK")
    quit(1 if failed else 0)

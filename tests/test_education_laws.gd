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
    var city = root.get_node("CityData")
    city.setup()
    city.total_population = 12
    city.unlocked_technologies.append("code_of_laws")
    check(not city.law_available("tuition"), "Schools research is required")
    city.unlocked_technologies.append("professional_schools")
    city.city_built_buildings = [{"id": "school"}]
    city.education = {"general_education": {"passive": 1.0, "taught": 0.0}}
    check(city.education_budget().total == 50, "An empty school only costs upkeep")
    check(city.education_budget("tuition", "scholarships").happiness == 0, "No passive scholarships")
    check(not city.enact_law("tuition", "scholarships"), "Scholarships require Civil Service")
    for option in ["wealthy", "privileged", "everyone"]:
        check(not city.enact_law("education_access", option), "Cannot bypass research: " + option)
    city.education.general_education.taught = 10.0
    var initial: Dictionary = city.education_budget()
    check(initial.reach == 0.25 and initial.students == 2.0, "Passive coverage is not billed")
    check(initial.teaching == 10 and initial.total == 60, "Free tuition is funded by the city")
    var panel = load("res://scripts/management_tab.gd").new()
    root.add_child(panel)
    panel._draft("paid", "tuition")
    check(city.education_budget() == initial, "Draft must not affect city expenses")
    panel._confirm("tuition")
    var paid: Dictionary = city.education_budget()
    check(paid.reach == 0.1875 and paid.total == 25, "Paid tuition multiplies access and halves upkeep")
    city.unlocked_technologies.append("civil_service")
    check(not city.enact_law("education_access", "wealthy"), "Shared education cooldown")
    city.law_cooldowns.clear()
    check(city.enact_law("education_access", "wealthy"), "Civil Service unlocks wealthy access")
    city.law_cooldowns.clear()
    check(city.enact_law("tuition", "scholarships"), "Civil Service unlocks scholarships")
    var grants: Dictionary = city.education_budget()
    check(grants.students == 5 and grants.upkeep == 100 and grants.teaching == 50, "Scholarship costs")
    check(is_equal_approx(city.get_happiness_source_rates()["State scholarships"], 0.5), "Happiness per student")
    city.treasury = 1000
    city.tick_maintenance()
    check(city.treasury == 850 and city.treasury_expense_accum.get(data.SRC_TUITION) == 50, "Separate treasury charges")
    city.education = {"agricultural_education": {"taught": 25.0}}
    city.education_workers = {"farmer": 10}
    check(is_equal_approx(city.education_budget().students, 10.0 / 3.0), "Fractional specialized attendance")
    city.tick_maintenance()
    city.tick_maintenance()
    city.tick_maintenance()
    check(city.treasury == 450, "Fractional expenses carry across ticks")
    for pair in [["education", "privileged", 0.75], ["printing", "everyone", 1.0]]:
        city.law_cooldowns.clear()
        check(not city.enact_law("education_access", pair[1]), "Locked access level")
        city.unlocked_technologies.append(pair[0])
        check(city.enact_law("education_access", pair[1]), "Research unlocks access")
        check(city.education_budget().reach == pair[2], "Correct coverage limit")
    panel.queue_free()
    print("EDUCATION LAWS TEST FAILED" if failed else "EDUCATION LAWS TEST OK")
    quit(1 if failed else 0)

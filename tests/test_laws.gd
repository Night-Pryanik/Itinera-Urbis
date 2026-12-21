extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
var failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func check(ok: bool, message: String) -> void:
    if not ok:
        push_error(message)
        failed = true

func _run() -> void:
    root.get_node("GameData").load_all_data()
    var city = root.get_node("CityData")
    city.setup()
    city.unlocked_technologies.append("code_of_laws")
    check(not city.law_available("poll_tax") and not city.enact_law("poll_tax", 80),
            "Unlocking laws alone must not enable an ineffective tax slider")
    city.unlocked_technologies.erase("code_of_laws")
    city.total_population = 10
    check(city.collect_taxes() == 0, "No taxes before Taxation")
    city.unlocked_technologies.append("taxation")
    check(city.collect_taxes() == 20, "Taxation alone collects the base tax")
    check(not city.enact_law("poll_tax", 0), "Code of Laws is required")
    city.unlocked_technologies.append("code_of_laws")
    city.total_population = 1
    check(city.tax_forecast(80) == 8.0 and city.tax_forecast(20) == 2.0, "Single citizen tax preview")
    check(is_equal_approx(city.get_public_order_balance(80), 9.35), "Single citizen order preview")
    check(is_equal_approx(city.get_happiness_rate_per_sec(20) - city.get_happiness_rate_per_sec(80), 0.6),
            "Single citizen happiness preview")
    check(city.crime_income_loss(80) == 0, "Positive order prevents crime losses")
    city.total_population = 10
    var panel = load("res://scripts/management_tab.gd").new()
    root.add_child(panel)
    var children: Array = panel.content.get_children()
    var texts := []
    var goto_buttons := []
    for child in children:
        if child is Label:
            texts.append(child.text)
        elif child is HBoxContainer:
            for sub in child.get_children():
                if sub is Label:
                    texts.append(sub.text)
                elif sub is Button and sub.name == "TechGotoButton":
                    goto_buttons.append(sub)
    var locked_techs := []
    for category in city.LAW_CATEGORIES:
        var tech: String = city.LAW_CATEGORIES[category].tech
        if city.is_tech_unlocked(tech):
            continue
        locked_techs.append(tech)
        var heading := tr(city.LAW_CATEGORIES[category].name)
        check(texts.has(heading), "A locked category keeps its heading")
        check(texts.has(tr("Requires research:")) and texts.has(city.get_tech_name(tech)),
                "A locked category explains which research it needs")
        var at := -1
        for i in children.size():
            if children[i] is Label and children[i].text == heading:
                at = i
        check(at > 0 and at < children.size() - 1 and children[at - 1] is HSeparator and children[at + 1] is HSeparator,
                "A category heading is fenced off by separators on both sides")
    check(goto_buttons.size() == locked_techs.size(), "Every locked category carries a go-to button")
    var requested := []
    panel.tech_focus_requested.connect(func(tech_id: String): requested.append(tech_id))
    for button in goto_buttons:
        button.pressed.emit()
    for tech in locked_techs:
        check(requested.has(tech), "The go-to button asks for its own technology")
    panel._draft(90, "poll_tax")
    check(city.tax_percent() == 20 and city.law_cooldowns.is_empty(), "Draft must not change policy")
    check(city.get_happiness_rate_per_sec(90) < city.get_happiness_rate_per_sec(), "Tax burden")
    check(city.get_public_order_balance(90) < city.get_public_order_balance(), "Tax pressure")
    check(not city.enact_law("poll_tax", 91) and not city.enact_law("poll_tax", -1), "Bounds")
    check(not city.enact_law("poll_tax", 23), "Tax rates must use five-point increments")
    panel._confirm("poll_tax")
    check(city.tax_percent() == 90 and city.collect_taxes() == 90, "Confirmed rate")
    check(not city.enact_law("lawkeeper_powers", "extended"), "Lawkeeper powers require Judiciary")
    city.unlocked_technologies.append("judiciary")
    panel._refresh()
    city.public_order_building_income = 1.0
    check(city.get_public_order_income("unlimited") == 11.0, "No bonus for an empty court")
    check(city.lawkeeper_happiness("unlimited") == 0 and city.lawkeeper_happiness("minimal") == 0, "Empty courts have no happiness effect")
    city.working_lawkeepers = 1
    city.public_order_worker_income = 2.0
    check(not city.enact_law("lawkeeper_powers", "invalid"), "Reject unknown powers")
    for sample in [["minimal", 1.2], ["limited", 1.6], ["ordinary", 2.0], ["extended", 2.4], ["unlimited", 2.8]]:
        check(is_equal_approx(city.lawkeeper_income(sample[0]), sample[1]), "Lawkeeper efficiency")
    panel._draft("extended", "lawkeeper_powers")
    check(city.get_public_order_income() == 13.0, "Draft must not affect output")
    panel._confirm("lawkeeper_powers")
    check(is_equal_approx(city.get_public_order_income(), 13.4), "Justice is independent of tax cooldown")
    check(city.get_happiness_source_rates()["Lawkeeper powers"] == city.happiness_per_lawkeeper(), "Powers affect happiness per worker")
    city.working_lawkeepers = 2
    check(city.lawkeeper_happiness() == 2 * city.happiness_per_lawkeeper(), "Each worker counts once")
    check(not city.enact_law("lawkeeper_powers", "ordinary"), "Justice cooldown")
    for i in range(29):
        city._tick_laws()
    check(not city.enact_law("poll_tax", 0), "Taxes still on cooldown")
    city._tick_laws()
    check(city.enact_law("poll_tax", 0) and city.collect_taxes() == 0, "Independent category cooldowns")
    check(city.get_happiness_rate_per_sec() > city.get_happiness_rate_per_sec(20), "Tax relief")
    city.setup()
    check(city.enacted_laws.is_empty() and city.law_cooldowns.is_empty(), "New game clears legislation")
    panel.queue_free()
    print("LAWS TEST FAILED" if failed else "LAWS TEST OK")
    quit(1 if failed else 0)

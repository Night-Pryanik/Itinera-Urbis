extends VBoxContainer

const UI_THEME = preload("res://scripts/ui_theme.gd")
const UiHelpers = preload("res://scripts/ui_helpers.gd")
const PAGE_ICONS := {"Policies": "laws.png", "Decrees": "decrees.png", "Administration": "administration.png", "Currency": "coin_stack.png"}
const PAGES := {"Policies": "code_of_laws", "Decrees": "recordkeeping", "Administration": "civil_service", "Currency": "paper_money"}
const ICON_GO_TO := "goto.svg"
const GOTO_BUTTON_SIZE := 24
const GOTO_ICON_SIZE := 18
# The same left inset as the sections of the Resources tab, so the text of every page
# does not touch the left edge of the panel.
const SECTION_MARGIN_LEFT := 8
# A "Requires research" line asks the city window to open the technology tree on that
# technology: the tab itself does not know how the window switches tabs.
signal tech_focus_requested(tech_id: String)
var page := "Policies"
var content := VBoxContainer.new()
var buttons: Dictionary = {}
var editors: Dictionary = {}
var decree_rows: Dictionary = {}
var fingerprint: Array = []

func _ready() -> void:
    add_theme_constant_override("separation", 14)
    var header := VBoxContainer.new()
    header.add_theme_constant_override("separation", 4)
    add_child(header)
    _label(header, tr("City management"))
    var tabs := HBoxContainer.new()
    tabs.add_theme_constant_override("separation", 4)
    header.add_child(tabs)
    for key in PAGES:
        var button := Button.new()
        button.custom_minimum_size = Vector2(54, 54)
        button.tooltip_text = _page_title(key)
        button.expand_icon = true
        button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
        button.add_theme_constant_override("icon_max_width", 50)
        button.add_theme_constant_override("icon_max_height", 50)
        button.pressed.connect(_select.bind(key))
        buttons[key] = button
        tabs.add_child(button)
    _refresh_icons()
    IconRegistry.overrides_changed.connect(_refresh_icons)
    var scroll := ScrollContainer.new()
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    add_child(scroll)
    var margin := MarginContainer.new()
    margin.name = "SectionMargin"
    margin.add_theme_constant_override("margin_left", SECTION_MARGIN_LEFT)
    margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll.add_child(margin)
    content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    content.add_theme_constant_override("separation", 12)
    margin.add_child(content)
    visibility_changed.connect(_refresh)
    CityData.city_updated.connect(_refresh)
    ThemeManager.theme_applied.connect(_reset)
    _refresh()

func _refresh_icons() -> void:
    for key in buttons:
        buttons[key].icon = IconRegistry.get_texture(PAGE_ICONS[key])

func _select(key: String) -> void:
    page = key
    _refresh()

# Opens a page from outside the tab: the status bar of the map sends the coins
# to Policies through city_ui.
func select_page(key: String) -> void:
    if not PAGES.has(key):
        return
    _select(key)

func _label(parent: Node, caption: String, heading := false) -> Label:
    var label := Label.new()
    label.text = caption
    if heading:
        label.add_theme_color_override("font_color", UI_THEME.color("accent"))
        label.add_theme_font_size_override("font_size", 19)
    parent.add_child(label)
    return label

func _refresh() -> void:
    if not is_visible_in_tree() or buttons.is_empty():
        fingerprint.clear()
        return
    var state := [page, TranslationServer.get_locale(), CityData.unlocked_technologies.duplicate(), CityData.enacted_laws.duplicate(), CityData.currency_mode]
    if state != fingerprint:
        fingerprint = state
        _rebuild()
    for id in editors:
        _preview(id)
    for id in decree_rows:
        _update_decree(id)

func _page_title(key: String) -> String:
    match key:
        "Policies":
            return tr("Policies")
        "Decrees":
            return tr("Decrees")
        "Administration":
            return tr("Administration")
        "Currency":
            return tr("Currency")
        _:
            return key

func _rebuild() -> void:
    for key in buttons:
        buttons[key].tooltip_text = _page_title(key)
        UiHelpers.highlight_toggle_button(buttons[key], page == key)
    editors.clear()
    decree_rows.clear()
    for child in content.get_children():
        content.remove_child(child)
        child.queue_free()
    var tech: String = PAGES[page]
    if not CityData.is_tech_unlocked(tech):
        _research_requirement(tech)
        return
    if page == "Decrees":
        _build_decrees()
        return
    if page == "Currency":
        _build_currency()
        return
    if page != "Policies":
        _label(content, tr("No administrative actions available."))
        return
    # A locked category keeps its heading and separators: the "Requires research" line
    # then says which category it belongs to. The leading separator fences the category
    # off from the block above, so the line cannot be read as part of the previous one.
    for category in CityData.LAW_CATEGORIES:
        var listed := []
        for id in CityData.LAWS:
            var law: Dictionary = CityData.LAWS[id]
            if law.category == category and (not law.has("tech") or CityData.is_tech_unlocked(law.tech)):
                listed.append(id)
        if listed.is_empty():
            continue
        content.add_child(HSeparator.new())
        _label(content, tr(CityData.LAW_CATEGORIES[category].name), true)
        content.add_child(HSeparator.new())
        var required: String = CityData.LAW_CATEGORIES[category].tech
        if not CityData.is_tech_unlocked(required):
            _research_requirement(required)
            continue
        for id in listed:
            if CityData.law_available(id):
                _editor(id, CityData.LAWS[id])

# The line of a technology the page or its category needs: the caption, a small button that
# opens the technology tree on that technology, and the name of the technology.
func _research_requirement(tech: String) -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    content.add_child(row)
    _label(row, tr("Requires research:")).size_flags_vertical = Control.SIZE_SHRINK_CENTER
    var button := Button.new()
    button.name = "TechGotoButton"
    button.custom_minimum_size = Vector2(GOTO_BUTTON_SIZE, GOTO_BUTTON_SIZE)
    button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    var tex := IconRegistry.get_texture(ICON_GO_TO)
    if tex != null:
        button.icon = tex
        button.expand_icon = true
        button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
        button.add_theme_constant_override("icon_max_width", GOTO_ICON_SIZE)
        button.add_theme_constant_override("icon_max_height", GOTO_ICON_SIZE)
    button.tooltip_text = tr("Go to the technology")
    button.pressed.connect(func(): tech_focus_requested.emit(tech))
    row.add_child(button)
    _label(row, CityData.get_tech_name(tech)).size_flags_vertical = Control.SIZE_SHRINK_CENTER

# --- THE CURRENCY PAGE ---
# Paper money is a monetary policy, not a law with a cooldown. The selector is
# available as soon as its technology is researched and writes the same saved
# CityData.currency_mode used by the simulation.
func _build_currency() -> void:
    _label(content, tr("Currency"), true)
    var introduction := _label(content, tr("Choose how the Mint produces virtual seigniorage. Paper credit is not a storable banknote good and creates no trade bonus."))
    introduction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    var selector := OptionButton.new()
    selector.name = "CurrencyModeSelector"
    for mode in CityData.CURRENCY_MODES:
        selector.add_item(_currency_mode_name(mode))
        selector.set_item_metadata(selector.item_count - 1, mode)
    selector.select(maxi(0, CityData.CURRENCY_MODES.find(CityData.currency_mode)))
    selector.item_selected.connect(_on_currency_mode_selected)
    content.add_child(selector)
    var details := _label(content, _currency_mode_description(CityData.currency_mode))
    details.name = "CurrencyModeDetails"
    details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

func _currency_mode_name(mode: String) -> String:
    match mode:
        "paper":
            return tr("Paper only")
        "mixed":
            return tr("Mixed")
        _:
            return tr("Coins only")

func _currency_mode_description(mode: String) -> String:
    match mode:
        "paper":
            return tr("Paper only: the Mint uses paper credit, coin strikes and Assaying are disabled, and Mint and Tax Yard upkeep is increased. No physical banknote or trade bonus is created.")
        "mixed":
            return tr("Mixed: one coin-production slot and one virtual paper-credit slot. Upkeep of all built buildings is slightly increased.")
        _:
            return tr("Coins only: the default mode, with the ordinary coin strikes, seigniorage and building upkeep.")

func _on_currency_mode_selected(index: int) -> void:
    if index < 0 or index >= CityData.CURRENCY_MODES.size():
        return
    # Defer the write so the city_updated signal cannot free the OptionButton
    # while its own item_selected callback is still running.
    call_deferred("_set_currency_mode", CityData.CURRENCY_MODES[index])

func _set_currency_mode(mode: String) -> void:
    CityData.set_currency_mode(mode)
    _refresh()

# --- THE DECREES PAGE ---
#
# A row per decree: the name, what it does, the price and the duration, and one button —
# "Issue the decree" while it is silent, the countdown while it is in force. The rows are
# grouped by the categories of the decrees, exactly like the laws: a category with its
# technology not researched keeps its heading and shows the "Requires research" line, a
# category with no decrees is not drawn at all. The rows are built once per page state and are refreshed in place
# every tick (_update_decree).
func _build_decrees() -> void:
    if CityData.DECREES.is_empty():
        _label(content, tr("No temporary decrees available."))
        return
    for category in CityData.DECREE_CATEGORIES:
        var listed := []
        for id in CityData.DECREES:
            if str(CityData.DECREES[id].get("category", "")) == category:
                listed.append(id)
        if listed.is_empty():
            continue
        content.add_child(HSeparator.new())
        _label(content, tr(CityData.DECREE_CATEGORIES[category].name), true)
        content.add_child(HSeparator.new())
        var required: String = CityData.DECREE_CATEGORIES[category].tech
        if not CityData.is_tech_unlocked(required):
            _research_requirement(required)
            continue
        for id in listed:
            if not CityData.decree_available(id):
                continue
            var decree: Dictionary = CityData.DECREES[id]
            _label(content, tr(decree.name), true)
            content.add_child(HSeparator.new())
            var description := _label(content, tr(decree.description))
            description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
            var effect := _label(content, "")
            effect.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
            var price := _label(content, "")
            price.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
            var actions := HBoxContainer.new()
            content.add_child(actions)
            var issue := Button.new()
            issue.text = tr("Issue the decree")
            issue.pressed.connect(_issue.bind(id))
            actions.add_child(issue)
            var timer := _label(actions, "")
            decree_rows[id] = {"effect": effect, "price": price, "issue": issue, "timer": timer}
    for id in decree_rows:
        _update_decree(id)

func _update_decree(id: String) -> void:
    var row: Dictionary = decree_rows[id]
    var saved := 1.0 - float(GameData.game_balance.get("quarantine_health_expense_factor", 0.5))
    var gain := CityData.get_health_population_expense() * saved
    row.effect.text = tr("Health drain of the population: −%d%%") % roundi(saved * 100.0) \
            + " · " + tr("Health dynamics: +%s per second") % str(snappedf(gain, 0.01))
    row.price.text = tr("Cost: %d coins") % CityData.decree_cost(id) \
            + " · " + tr("Duration: %d s") % int(CityData.decree_duration(id))
    var left := ceili(float(CityData.decree_timers.get(id, 0.0)))
    row.issue.disabled = left > 0 or CityData.treasury < CityData.decree_cost(id) \
            or CityData.decree_issue_locked(id)
    row.timer.text = tr("In force: %d s left") % left if left > 0 else ""

func _issue(id: String) -> void:
    CityData.issue_decree(id)
    _refresh()

func _editor(id: String, law: Dictionary) -> void:
    var initial: Variant = CityData.law_value(id)
    var title := _label(content, tr(law.name))
    var input: Control
    match law.kind:
        "number":
            var slider := HSlider.new()
            slider.min_value = law.min
            slider.max_value = law.max
            slider.step = law.get("step", 1)
            slider.value = initial
            slider.value_changed.connect(func(v: float): _draft(int(v), id))
            input = slider
        "binary":
            var toggle := CheckButton.new()
            toggle.button_pressed = initial
            toggle.toggled.connect(_draft.bind(id))
            input = toggle
        "choice":
            var options := OptionButton.new()
            for key in law.options:
                var required := CityData.law_option_tech(id, key)
                var locked := not required.is_empty() and not CityData.is_tech_unlocked(required)
                var caption := tr(law.options[key])
                if locked:
                    caption += " — " + tr("Requires research: %s") % CityData.get_tech_name(required)
                options.add_item(caption)
                options.set_item_disabled(options.item_count - 1, locked)
                if key == initial:
                    options.select(options.item_count - 1)
            options.item_selected.connect(func(index: int): _draft(law.options.keys()[index], id))
            input = options
        _:
            return
    if law.kind != "number":
        input.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
    if id != "poll_tax":
        content.add_child(input)
    var description := _label(content, "")
    description.visible = id == "lawkeeper_powers"
    description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    var grid := GridContainer.new()
    # Equal expanding outer columns center the two value columns as a pair.
    grid.columns = 4
    grid.add_theme_constant_override("h_separation", 24)
    grid.add_theme_constant_override("v_separation", 8)
    content.add_child(grid)
    if id == "poll_tax":
        # Extend the first cell across the gap to the start of the Current column.
        var cell := _comparison_spacer(grid)
        cell.custom_minimum_size = input.get_combined_minimum_size()
        cell.add_child(input)
        input.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
        input.offset_right = grid.get_theme_constant("h_separation")
        for i in range(3):
            grid.add_child(Control.new())
    _label(grid, "").size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _label(grid, tr("Current"))
    _label(grid, tr("Proposed"))
    _comparison_spacer(grid)
    var rows := []
    var captions := []
    if id == "poll_tax":
        captions = [tr("Tax rate"), tr("Coins per citizen"), tr("Tax revenue per second"), tr("Happiness per second"), tr("Public Order"), tr("Crime losses on income")]
    elif id == "lawkeeper_powers":
        captions = [tr("Lawkeeper powers"), tr("Lawkeeper efficiency"), tr("Happiness per lawkeeper"),
                tr("Working lawkeepers"), tr("Order from lawkeepers"), tr("Happiness from powers"),
                tr("Happiness per second"), tr("Public Order"), tr("Crime losses on income")]
    elif law.category == "education":
        captions = [tr(law.name), tr("Maximum reach"), tr("Students"), tr("School upkeep rate"),
                tr("Cost per student per second"), tr("School upkeep per second"), tr("Teaching expenses per second"),
                tr("Total education expenses per second"), tr("Happiness from scholarships")]
        for pid in _education_fields():
            captions.append(GameData.format_resource_name(pid))
    for caption in captions:
        var metric := HBoxContainer.new()
        metric.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        grid.add_child(metric)
        _label(metric, caption)
        var dots := _comparison_spacer(metric)
        dots.draw.connect(_draw_leader.bind(dots))
        rows.append([_label(grid, ""), _label(grid, "")])
        _comparison_spacer(grid)
    grid.visible = not rows.is_empty()
    var warning := _label(content, "")
    warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    warning.add_theme_color_override("font_color", UI_THEME.color("expense"))
    var actions := HBoxContainer.new()
    content.add_child(actions)
    var confirm := Button.new()
    confirm.text = tr("Enact law")
    confirm.pressed.connect(_confirm.bind(id))
    actions.add_child(confirm)
    var cancel := Button.new()
    cancel.text = tr("Cancel")
    cancel.pressed.connect(_reset)
    actions.add_child(cancel)
    var timer := _label(actions, "")
    editors[id] = {"description": description, "value": initial, "title": title, "rows": rows, "warning": warning,
            "confirm": confirm, "cancel": cancel, "timer": timer}

func _comparison_spacer(parent: Container) -> Control:
    var spacer := Control.new()
    spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    parent.add_child(spacer)
    return spacer

func _draw_leader(dots: Control) -> void:
    var color := dots.get_theme_color("font_color", "Label")
    color.a *= 0.65
    var y := floorf(dots.size.y * 0.7)
    for x in range(4, int(dots.size.x), 6):
        dots.draw_circle(Vector2(x, y), 1.0, color)

func _draft(value: Variant, id: String) -> void:
    editors[id].value = value
    _preview(id)

func _reset() -> void:
    fingerprint.clear()
    _refresh()

func _confirm(id: String) -> void:
    CityData.enact_law(id, editors[id].value)
    _refresh()

func _preview(id: String) -> void:
    var editor: Dictionary = editors[id]
    var law: Dictionary = CityData.LAWS[id]
    var wait := ceili(float(CityData.law_cooldowns.get(law.category, 0)))
    var changed: bool = editor.value != CityData.law_value(id)
    editor.confirm.disabled = not changed or wait > 0
    editor.cancel.disabled = not changed
    editor.timer.text = tr("Next change in %d s") % wait if wait > 0 else tr("Cooldown: %d s") % int(GameData.game_balance.get("law_cooldown_sec", 30))
    if law.kind == "number":
        editor.title.text = tr(law.name) + ": " + str(editor.value) + law.get("unit", "")
    var current := []
    var proposal := []
    if id == "poll_tax":
        current = _forecast(CityData.tax_percent())
        proposal = _forecast(editor.value)
        editor.warning.text = CityData.crime_description(editor.value)
    elif id == "lawkeeper_powers":
        editor.description.text = _powers_description(editor.value)
        current = _justice_forecast(CityData.law_value(id))
        proposal = _justice_forecast(editor.value)
        editor.warning.text = CityData.crime_description(-1, editor.value)
        if CityData.working_lawkeepers == 0:
            editor.warning.text = (tr("Without working lawkeepers, powers have no effect on public order or happiness.") + "\n" + editor.warning.text).strip_edges()
    elif law.category == "education":
        current = _education_forecast(id, str(CityData.law_value(id)))
        proposal = _education_forecast(id, str(editor.value))
    for i in current.size():
        editor.rows[i][0].text = current[i]
        editor.rows[i][1].text = proposal[i]
    editor.warning.visible = not editor.warning.text.is_empty()

func _education_fields() -> Array:
    var fields := []
    for pid in GameData.education_types:
        if CityData.is_tech_unlocked(GameData.products[pid].unlock_tech):
            fields.append(pid)
    return fields

func _education_forecast(id: String, value: String) -> Array:
    var budget := CityData.education_budget(id, value)
    var rows := [tr(CityData.LAWS[id].options[value]), str(snappedf(budget.reach * 100, 0.01)) + "%",
            str(snappedf(budget.students, 0.001)), str(snappedf(budget.upkeep_factor * 100, 0.01)) + "%",
            str(budget.unit_cost), str(snappedf(budget.upkeep, 0.01)), str(snappedf(budget.teaching, 0.01)),
            str(snappedf(budget.total, 0.01)), str(snappedf(budget.happiness, 0.001))]
    for pid in _education_fields():
        rows.append(str(snappedf(float(budget.bonuses.get(pid, 0.0)) * 100, 0.01)) + "%")
    return rows

func _powers_description(policy: String) -> String:
    match policy:
        "minimal": return tr("Lawkeepers may intervene only when they witness an offense. Suspicion alone is not grounds for detention.")
        "limited": return tr("Lawkeepers must present convincing evidence before detaining a suspect. This protects the innocent but slows investigations.")
        "ordinary": return tr("Lawkeepers may detain suspects, question witnesses and rule on cases according to the law.")
        "extended": return tr("Lawkeepers may search homes and detain people on suspicion alone. Residents fear unjust accusations.")
        "unlimited": return tr("A lawkeeper may decide guilt, pass sentence and carry it out immediately. There is no right of appeal.")
    return ""

func _justice_forecast(policy: String) -> Array:
    return [tr(CityData.LAWS.lawkeeper_powers.options[policy]),
            "%d%%" % roundi(CityData.lawkeeper_efficiency(policy) * 100),
            str(snappedf(CityData.happiness_per_lawkeeper(policy), 0.001)),
            str(CityData.working_lawkeepers),
            str(snappedf(CityData.lawkeeper_income(policy), 0.001)),
            str(snappedf(CityData.lawkeeper_happiness(policy), 0.001)),
            str(snappedf(CityData.get_happiness_rate_per_sec(-1, policy), 0.001)),
            str(snappedf(CityData.get_public_order_balance(-1, policy), 0.001)),
            str(CityData.crime_income_loss(-1, policy)) + "%"]

func _forecast(rate: int) -> Array:
    return [str(rate) + "%", str(CityData.poll_tax_per_person(rate)),
            str(snappedf(CityData.tax_forecast(rate), 0.001)),
            str(snappedf(CityData.get_happiness_rate_per_sec(rate), 0.001)),
            str(snappedf(CityData.get_public_order_balance(rate), 0.001)),
            str(CityData.crime_income_loss(rate)) + "%"]

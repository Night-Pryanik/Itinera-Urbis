# effects_tab.gd
#
# The tab "Effects" of the city: what acts on the city right now. Two sections, switched by a
# row of small icon buttons — the same idiom as the sections of the "Resources" tab:
#   · "effects"   — the active effects: the numbers and the availability the city really has;
#   · "diversity" — the bonuses for the variety of goods available to the city.
#
# The list is a view of CityData.get_city_effects(): the tab does not decide what acts on the
# city, it only draws it. The effects change on structural events (a research completed, a
# building built), never on a tick, therefore the list is rebuilt on a full refresh only.
extends Node

# The "single source of truth" script for the styling constants shared with the other tabs.
const UiHelpers = preload("res://scripts/ui_helpers.gd")
const UI_THEME = preload("res://scripts/ui_theme.gd")

# The sections of the tab.
const SECTION_EFFECTS := "effects"
const SECTION_DIVERSITY := "diversity"

# The icons of the section buttons. They are taken from the common registry
# IconRegistry (autoload), the same way the buttons of the other tabs take theirs.
const ICON_SECTION_EFFECTS := "additional_info.png"
const ICON_SECTION_DIVERSITY := "production_bonus.png"

var title_label: Label = null
var effects_section: Control = null
var diversity_section: Control = null
var effects_list: Node = null
var diversity_list: Node = null
# The buttons of the section bar: [{ "button": Button, "id": section }].
var section_buttons: Array = []
var active_section: String = SECTION_EFFECTS
# Whether the last rebuild showed a celebration row; used to refresh the live countdown.
var _had_celebration: bool = false

func setup(panel: Control):
    if panel == null or not is_instance_valid(panel):
        return
    title_label = panel.get_node_or_null("TitleLabel")
    effects_section = panel.get_node_or_null("EffectsSection")
    diversity_section = panel.get_node_or_null("DiversitySection")
    effects_list = panel.get_node_or_null("EffectsSection/ScrollContainer/EffectsList")
    diversity_list = panel.get_node_or_null("DiversitySection/ScrollContainer/DiversityList")
    section_buttons = [
        {"button": panel.get_node_or_null("SectionsBar/EffectsButton"), "id": SECTION_EFFECTS},
        {"button": panel.get_node_or_null("SectionsBar/DiversityButton"), "id": SECTION_DIVERSITY},
    ]
    _setup_section_icons()
    _connect_section_buttons()
    _switch_section(active_section)

# The icons of the section buttons — the same size as the icons of the section
# buttons of the other tabs.
func _setup_section_icons() -> void:
    _set_button_icon(_button_of(SECTION_EFFECTS), ICON_SECTION_EFFECTS, 30)
    _set_button_icon(_button_of(SECTION_DIVERSITY), ICON_SECTION_DIVERSITY, 30)

func _set_button_icon(button: Button, icon_name: String, max_size: int) -> void:
    if button == null or not is_instance_valid(button):
        return
    var tex := IconRegistry.get_texture(icon_name)
    if tex == null:
        return
    button.icon = tex
    button.expand_icon = true
    button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
    button.add_theme_constant_override("icon_max_width", max_size)
    button.add_theme_constant_override("icon_max_height", max_size)

func _connect_section_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button != null and not button.pressed.is_connected(_on_section_pressed):
            button.pressed.connect(_on_section_pressed.bind(str(entry["id"])))

func _button_of(section_id: String) -> Button:
    for entry in section_buttons:
        if str(entry["id"]) == section_id:
            return entry["button"]
    return null

# The switch of the sections: ordinary panels with a manual visibility — the same approach as
# with the tabs of the city (city_ui._switch_tab). The title repeats the name of the section:
# the section buttons are icons without a caption, and the row of them says nothing about what
# is open right now.
func _switch_section(section_id: String) -> void:
    active_section = section_id
    if effects_section != null and is_instance_valid(effects_section):
        effects_section.visible = section_id == SECTION_EFFECTS
    if diversity_section != null and is_instance_valid(diversity_section):
        diversity_section.visible = section_id == SECTION_DIVERSITY
    if title_label != null and is_instance_valid(title_label):
        title_label.text = tr("Diversity") if section_id == SECTION_DIVERSITY else tr("City effects")
    _update_section_buttons()

func _on_section_pressed(section_id: String) -> void:
    _switch_section(section_id)

# The active section is highlighted with the same accent as the tab bar of the city.
func _update_section_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button == null or not is_instance_valid(button):
            continue
        UiHelpers.highlight_toggle_button(button, str(entry["id"]) == active_section)

func refresh() -> void:
    _clear_list(effects_list)
    _clear_list(diversity_list)
    _fill_effects_section()
    _fill_diversity_section()
    # The highlight of the buttons of the sections is a per-node override, so a rebuild of the
    # column re-asserts it together with the rows; on a change of the palette it is the only
    # thing that has to change there.
    _update_section_buttons()
    _had_celebration = CityData.is_celebration_active()

# Refreshes the list when a celebration is running (or has just ended), so the countdown of the
# "Celebration" effect moves in real time. The rest of the effects do not change per tick, so
# the rebuild is skipped otherwise.
func update_celebration() -> void:
    var celebrating := CityData.is_celebration_active()
    if not celebrating and not _had_celebration:
        return
    refresh()
    _had_celebration = celebrating

# Rebuilds only the diversity list from the current city state. The food variety changes with
# the stocks and the flow ages, so the list follows the resource display interval while the
# tab is open.
func update_diversity() -> void:
    if diversity_list == null or not is_instance_valid(diversity_list):
        return
    _clear_list(diversity_list)
    _fill_diversity_section()

# Empties the list of a section. The rows are recreated from scratch on every full refresh.
func _clear_list(list: Node) -> void:
    if list == null or not is_instance_valid(list):
        return
    for child in list.get_children():
        child.queue_free()

# --- The section "City effects" ---

# The active effects grouped by their source. The order of the groups and of the rows inside them
# is the order CityData returns (the city hex first, then the technologies in the order of
# data/modifiers.json), so an effect keeps its place between two rebuilds.
func _fill_effects_section() -> void:
    if effects_list == null or not is_instance_valid(effects_list):
        return
    var by_group := {}
    var group_order: Array = []
    for effect in CityData.get_city_effects():
        var group := String(effect.get("group", ""))
        if not by_group.has(group):
            by_group[group] = []
            group_order.append(group)
        by_group[group].append(effect)

    for i in group_order.size():
        var group: String = group_order[i]
        var rows: Array = by_group[group]
        if rows.is_empty():
            continue
        # A gap before every group but the first: the header of a group must read as a new
        # block, not as another row of the previous one.
        if i > 0:
            var gap := Control.new()
            gap.custom_minimum_size = Vector2(0, 6)
            effects_list.add_child(gap)
        var header := Label.new()
        header.text = _group_title(group)
        header.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        effects_list.add_child(header)
        for effect in rows:
            effects_list.add_child(_build_effect_row(effect))

    if group_order.is_empty():
        effects_list.add_child(_build_empty_label(tr("No effects act on the city")))

# The caption of a group of the effects. CityData names a group by a stable id, the tab says it
# in the language of the player. The ids are spelled out one by one, and not looked up in a
# dictionary: a caption has to be a literal `tr("...")` for the catalogue, otherwise the group
# header stays untranslated. An unknown id is shown as it is, so a new group never disappears
# from the list.
func _group_title(group: String) -> String:
    match group:
        "environment":
            return tr("City hex")
        "technologies":
            return tr("Technologies")
        "specializations":
            return tr("Specializations")
        "mastery":
            return tr("Production mastery")
        "celebration":
            return tr("Celebration")
        "public_order":
            return tr("Public Order")
        "entertainment":
            return tr("Entertainment")
    return group

# A row: the icon and one flowing line — the effect and, right behind it in brackets, what the
# effect belongs to or the state the city has. The line wraps as a whole, so the qualifier never
# drifts away from the effect it explains.
func _build_effect_row(effect: Dictionary) -> Control:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)

    var icon_name := String(effect.get("icon", ""))
    if icon_name != "":
        var tex := IconRegistry.get_texture(icon_name)
        if tex != null:
            var icon_rect := TextureRect.new()
            icon_rect.texture = tex
            icon_rect.custom_minimum_size = Vector2(32, 32)
            icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
            icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
            # The icon does not stretch along the height of a wrapped row: it stays 32×32 and is
            # centred.
            icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
            row.add_child(icon_rect)

    # One label, not two: a wrapping name label always takes the whole free width, so a second
    # label placed after it is pushed to the far edge of the row. The qualifier is added to the
    # same flow instead, in a muted colour of its own.
    var text := RichTextLabel.new()
    text.bbcode_enabled = false
    text.fit_content = true
    text.scroll_active = false
    text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    text.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    text.mouse_filter = Control.MOUSE_FILTER_PASS
    text.add_text(String(effect.get("name", "")))
    var detail := _detail_text(effect)
    if detail != "":
        text.push_color(UI_THEME.color("text_muted"))
        text.add_text(" (%s)" % detail)
        text.pop()
    row.add_child(text)

    return row

# The bracketed qualifier of an effect: the state the city has ("direct access") or the
# technology the effect comes from ("Wheel"). A record that carries both is joined into one pair
# of brackets.
func _detail_text(effect: Dictionary) -> String:
    var parts: Array = []
    var value := String(effect.get("value", ""))
    if value != "":
        parts.append(value)
    var source := String(effect.get("source", ""))
    if source != "":
        parts.append(source)
    return ", ".join(parts)

# A muted line for a section that has nothing to show. An empty list without it reads as a
# broken tab, not as "there is nothing yet".
func _build_empty_label(text: String) -> Label:
    var label := Label.new()
    label.text = text
    label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    return label

# --- The section "Diversity" ---

# One row per declared diversity bonus: which group it watches, how many kinds
# are available now, and every tier of the bonus with what it grants — the reached
# one stands out, the rest are listed so the player can weigh the thresholds.
func _fill_diversity_section() -> void:
    if diversity_list == null or not is_instance_valid(diversity_list):
        return
    var bonuses: Array = CityData.get_diversity_bonuses()
    if bonuses.is_empty():
        diversity_list.add_child(_build_empty_label(tr("No diversity bonuses yet")))
        return
    for i in bonuses.size():
        if i > 0:
            diversity_list.add_child(HSeparator.new())
        var bonus = bonuses[i]
        if str(bonus.get("bonus_type", "")) == "food_variety":
            diversity_list.add_child(_build_food_variety_row(bonus))
        else:
            diversity_list.add_child(_build_diversity_row(bonus))

# The two-level food-variety bonus: the breadth of the diet (how many diet categories are on
# the table) with its tiers, the depth per category with its reached value, and the total
# relief the Health section applies to the drain.
func _build_food_variety_row(bonus: Dictionary) -> Control:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)

    var tex := IconRegistry.get_texture(ICON_SECTION_DIVERSITY)
    if tex != null:
        var icon_rect := TextureRect.new()
        icon_rect.texture = tex
        icon_rect.custom_minimum_size = Vector2(32, 32)
        icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
        icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(icon_rect)

    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 2)
    column.size_flags_horizontal = Control.SIZE_EXPAND_FILL

    var header := HBoxContainer.new()
    header.add_theme_constant_override("separation", 2)
    var name_label := Label.new()
    name_label.text = tr(str(bonus.get("name", "")))
    header.add_child(name_label)
    var summary := Label.new()
    summary.text = " (%s: %d, %s: %s)" % [
            tr("Categories"),
            int(bonus.get("categories", 0)),
            tr("Health relief"),
            _bonus_value_label(float(bonus.get("value", 0.0)), "food_variety")]
    summary.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    header.add_child(summary)
    column.add_child(header)

    _append_tier_strip(column, "%s:" % tr("Breadth"),
            bonus.get("breadth_tiers", []), "min_categories",
            int(bonus.get("categories", 0)), "food_variety")

    var depth_caption := Label.new()
    depth_caption.text = tr("Depth per category (cap: −%d%%):") \
            % int(round(float(bonus.get("depth_cap", 0.0)) * 100.0))
    depth_caption.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    column.add_child(depth_caption)

    var depth_tier_tooltip := _tier_list_tooltip(bonus.get("depth_tiers", []),
            "min_varieties", "food_variety")
    for entry in bonus.get("category_rows", []):
        if not (entry is Dictionary):
            continue
        var category_name := str(entry.get("name", ""))
        if category_name.is_empty():
            category_name = str(entry.get("group_id", ""))
        var varieties := int(entry.get("varieties", 0))
        var gain := float(entry.get("value", 0.0))
        var line := Label.new()
        if gain > 0.0:
            line.text = "• %s: %d — %s" % [category_name, varieties,
                    _bonus_value_label(gain, "food_variety")]
            line.add_theme_color_override("font_color", UI_THEME.color("income"))
        else:
            line.text = "• %s: %d" % [category_name, varieties]
            line.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        line.tooltip_text = depth_tier_tooltip
        column.add_child(line)

    row.add_child(column)
    return row

# A line of the diversity section: the caption of a tier set and every tier with its threshold
# and grant; the reached tiers stand out in the income colour, the rest are muted.
func _append_tier_strip(parent: Control, caption_text: String, tiers: Array,
        threshold_key: String, reached_value: int, bonus_type: String) -> void:
    var line := HBoxContainer.new()
    line.add_theme_constant_override("separation", 2)
    var caption := Label.new()
    caption.text = caption_text
    caption.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    line.add_child(caption)
    var first := true
    for tier in tiers:
        if not (tier is Dictionary):
            continue
        var need := int(tier.get(threshold_key, 0))
        var gain := float(tier.get("value", 0.0))
        if not first:
            var comma := Label.new()
            comma.text = ","
            comma.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
            line.add_child(comma)
        first = false
        var threshold := Label.new()
        threshold.text = " %d:" % need
        threshold.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        line.add_child(threshold)
        var value_label := Label.new()
        value_label.text = _bonus_value_label(gain, bonus_type)
        value_label.add_theme_color_override("font_color",
                UI_THEME.color("income") if reached_value >= need else UI_THEME.color("text_muted"))
        value_label.tooltip_text = _bonus_text(gain, bonus_type)
        line.add_child(value_label)
    parent.add_child(line)

# The full list of tiers as a tooltip: "2: −1% health drain\n3: −2% health drain".
func _tier_list_tooltip(tiers: Array, threshold_key: String, bonus_type: String) -> String:
    var parts := PackedStringArray()
    for tier in tiers:
        if not (tier is Dictionary):
            continue
        parts.append("%d: %s" % [
                int(tier.get(threshold_key, 0)),
                _bonus_text(float(tier.get("value", 0.0)), bonus_type)])
    return "\n".join(parts)

func _build_diversity_row(bonus: Dictionary) -> Control:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)

    var tex := IconRegistry.get_texture(ICON_SECTION_DIVERSITY)
    if tex != null:
        var icon_rect := TextureRect.new()
        icon_rect.texture = tex
        icon_rect.custom_minimum_size = Vector2(32, 32)
        icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
        icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(icon_rect)

    var body := HBoxContainer.new()
    body.add_theme_constant_override("separation", 2)
    body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    body.size_flags_vertical = Control.SIZE_SHRINK_CENTER

    var name_label := Label.new()
    name_label.text = tr(str(bonus.get("name", "")))
    name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    body.add_child(name_label)

    var variety_count := int(bonus.get("varieties", 0))
    var prefix := Label.new()
    prefix.text = " (%s" % tr("Varieties: %d") % variety_count
    prefix.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    prefix.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    body.add_child(prefix)

    # Every tier of the bonus is listed with what it grants; the reached one stands
    # out so the player can weigh the thresholds without reaching them first. A tier
    # with an icon shows a compact value beside it; hovering the icon explains it.
    var bonus_type := str(bonus.get("bonus_type", ""))
    for tier in bonus.get("tiers", []):
        if not (tier is Dictionary):
            continue
        var need := int(tier.get("min_varieties", 0))
        var gain := float(tier.get("value", 0.0))
        var reached := variety_count >= need
        var color: Color = UI_THEME.color("income") if reached \
                else UI_THEME.color("text_muted")
        var sep := Label.new()
        sep.text = ","
        sep.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        sep.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        body.add_child(sep)
        var threshold := Label.new()
        threshold.text = " %d:" % need
        threshold.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        threshold.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        body.add_child(threshold)
        var icon_name := _bonus_icon(bonus_type)
        if icon_name == "":
            # A type without an icon keeps its full text (a display-only bonus).
            var plain := Label.new()
            plain.text = _bonus_text(gain, bonus_type)
            plain.add_theme_color_override("font_color", color)
            plain.size_flags_vertical = Control.SIZE_SHRINK_CENTER
            body.add_child(plain)
            continue
        var value_label := Label.new()
        value_label.text = _bonus_value_label(gain, bonus_type)
        value_label.add_theme_color_override("font_color", color)
        value_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        body.add_child(value_label)
        var tier_tex := IconRegistry.get_texture(icon_name)
        if tier_tex != null:
            var tier_icon := TextureRect.new()
            tier_icon.texture = tier_tex
            tier_icon.custom_minimum_size = Vector2(16, 16)
            tier_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
            tier_icon.stretch_mode = TextureRect.STRETCH_SCALE
            tier_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
            tier_icon.tooltip_text = _bonus_text(gain, bonus_type)
            body.add_child(tier_icon)

    var close := Label.new()
    close.text = ")"
    close.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    body.add_child(close)

    row.add_child(body)
    return row

# The icon of a bonus type, shown beside its compact value in a diversity row; ""
# when the type has no icon of its own and keeps its full text.
func _bonus_icon(bonus_type: String) -> String:
    match bonus_type:
        "construction_speed":
            return "time_bonus.png"
        "happiness":
            return "happiness.png"
    return ""

# The compact value of a reached tier for a row with an icon; the tooltip of the
# icon carries the full description (_bonus_text).
func _bonus_value_label(value: float, bonus_type: String) -> String:
    match bonus_type:
        "happiness":
            return tr("+%.1f/s") % value
        "food_variety":
            return "−%d%%" % int(round(value * 100.0))
    return "+%d%%" % int(round(value * 100.0))

# The effect a reached tier grants. A type without its own implementation is
# still shown (a display-only bonus), so the player can see what is being tracked.
func _bonus_text(value: float, bonus_type: String) -> String:
    var pct := int(round(value * 100.0))
    match bonus_type:
        "construction_speed":
            return tr("+%d%% construction speed") % pct
        "food_variety":
            return tr("−%d%% health drain") % pct
        "happiness":
            return tr("+%.1f happiness per second") % value
    return tr("Bonus: +%d%% (%s)") % [pct, bonus_type]

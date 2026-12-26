# building_panel.gd
# The details panel of a building: shows the information about a building
# (possibly several of the same type) and about their slots, allows changing
# the recipe in every slot, and pausing/resuming the individual buildings.
extends Control

const UI_THEME = preload("res://scripts/ui_theme.gd")
const EXTRAS_RADIO = preload("res://scripts/extras_radio.gd")

# The layer of the recipe and addition lists. They are Controls, not Windows: a
# Window is composited over every Control of the canvas, and the tooltip of a
# group resource would be cut off by the very list it describes. Below the
# tooltips of the panel (the upgrade one is 1050, the group one is 1100) and
# above the plate of the window.
const LISTS_Z_INDEX := 900

# The width reserved for the vertical scrollbar of a list that overflows the
# screen (the ScrollContainer takes it from the content's row width).
const POPUP_SCROLLBAR_WIDTH := 14.0

# A consumption list longer than this gets a toggle in its header. Collapsed,
# such a list shows no rows at all — only the header with the toggle.
const CONSUMPTION_COLLAPSE_THRESHOLD := 3

# The side of an icon in a recipe row. The recipe list and the button of the slot
# share _make_craft_content(), so one constant sizes the icons in both.
const RECIPE_ICON_SIZE := 32

var building_id: String = ""
var products: Dictionary = {}
var raw_resources: Dictionary = {}
var buildings_data: Array = []
var crafts_data: Array = []
var ui_helpers: Node

var panel: Panel
var content_root: VBoxContainer
var content_vbox: VBoxContainer
var close_button: Button
var title_label: Label
var info_label: Label
# The profession that works in the buildings of this type (the "profession"
# field in data/buildings.json), shown under the title as a clickable link to its
# page in the encyclopedia. The row is rebuilt in _refresh() and hidden for a
# building without a profession.
var profession_box: VBoxContainer
signal profession_link_clicked(prof_id: String)
var slots_container: VBoxContainer
# The "Consumes:" section — the professional consumption of the profession of a
# citizen in the buildings of this type. It lives between "Buildings: N" and the
# list of the slots, and is rebuilt in _refresh() (the container itself is
# created once in _ready()).
var consumption_box: VBoxContainer
var _consumption_rows: VBoxContainer
var _consumption_toggle: Button
# The rebuilds of the section on city_updated must not discard the choice of the player.
var _consumption_expanded := false

var popups_list: Array = []
var popup_map: Dictionary = {}
var open_popup = null

# The snapshot of the state at which _refresh() was last done.
# It holds the number of buildings, the recipes in the slots, the presence of a
# worker and the quality priority for every index. It is used in order NOT to
# rebuild the panel of the slots on every game tick: city_updated is emitted
# once per SIMULATION_TICK by do_tick(), and without this _refresh() would
# destroy the header buttons (toggle_btn, quality_btn) together with their OS
# tooltips (the pause/resume one and the quality priority one) on every tick.
# Format: {"count": int, "items": {b_index: {"slots": [..], "priority": String, "has_worker": bool, "can_upgrade": bool}}}
var _last_panel_state: Dictionary = {}

# The progress bars of the building upgrades that are under way: b_index ->
# ProgressBar. They are updated every frame in _process() WITHOUT rebuilding
# the UI (otherwise the tooltips would die).
var _upgrade_progress_bars: Dictionary = {}

# The progress bars of the crafting of the slots: "b_index:slot_idx" ->
# ProgressBar. They show how much of the time of the recipe (data/crafts, the
# "time" field) the slot has already accumulated
# (CityData.get_slot_progress_ratio). These are updated in _process() as well,
# without rebuilding the UI. A bar is created only for the recipes whose time
# is longer than one tick — for the rest the crafting happens on every
# simulation tick anyway.
var _slot_progress_bars: Dictionary = {}

# The tooltip of the "Upgrade" button: a panel of its own with rich content
# (the icons of the building and of the materials — the plain tooltip_text
# cannot show pictures). A panel of its own, and not
# ui_helpers.detail_tooltip_panel: that one is shared with the "Buildings" tab,
# and the panel of the building is drawn on top of the CityUi.
#
# The panel STICKS: after the cursor has been held on the button for
# UPGRADE_TOOLTIP_DELAY, the panel is pinned in place, and the cursor can be moved
# onto it — onto a group resource in its rows, to unfold the composition of the
# group. The pinned panel disappears as soon as the cursor leaves it and the button
# (see _process_upgrade_tooltip).
var upgrade_tooltip_panel: Panel = null
var upgrade_tooltip_content: VBoxContainer = null
# The choice window of a building with several upgrade options. A Control panel, not a
# Window: it belongs to the layer of the lists of the details panel and must not cut off
# the tooltips drawn on top of it.
var upgrade_choice_popup: Panel = null
# The reason the chosen upgrade could not be started. It is shown inside the choice
# window: the message line of the city interface lies under the details panel.
var _upgrade_choice_error: String = ""
# The improved version a successful upgrade of the shown type is heading for. When
# the old id disappears from the city, the window follows this one instead of
# showing an empty "Buildings: 0" page.
var _upgrade_follow_id: String = ""
# The building whose upgrade button is under the cursor, and the panel pinned for it.
var _hovered_upgrade_btn: Button = null
var _hovered_upgrade_index: int = -1
var _upgrade_tooltip_locked: bool = false
var _upgrade_tooltip_index: int = -1
var _upgrade_hover_timer: float = 0.0
var _upgrade_leave_timer: float = 0.0

# The delay of the sticking and the grace on leaving — the same values as for the
# building details tooltip in city_ui (building_detail_delay /
# BUILDING_DETAIL_LEAVE_GRACE): the grace protects against the flickering when the
# cursor crosses the gap between the button and the panel.
const UPGRADE_TOOLTIP_DELAY: float = 0.5
const UPGRADE_TOOLTIP_LEAVE_GRACE: float = 0.35

func _ready():
    # We subscribe to the changes of the worker assignments, so that the panel
    # is updated in real time (for example, on the birth of a resident who
    # automatically takes a job).
    call_deferred("_setup_assignments_listener")
    # We create the overlay panel on top of the CityUI.
    # IMPORTANT: the CityUI is a child node of a Node2D scene, therefore it has
    # no rect of its own. The sizes of the root Control are set by hand in open().
    var dim := Scrim.new()
    dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(dim)

    var center = CenterContainer.new()
    center.set_anchors_preset(Control.PRESET_FULL_RECT)
    add_child(center)

    panel = Panel.new()
    panel.custom_minimum_size = Vector2(460, 400)
    panel.add_theme_stylebox_override("panel", UI_THEME.window_plate())
    center.add_child(panel)

    var outer = VBoxContainer.new()
    content_root = outer
    outer.set_anchors_preset(Control.PRESET_FULL_RECT)
    outer.offset_left = 20
    outer.offset_top = 20
    outer.offset_right = -20
    outer.offset_bottom = -20
    outer.add_theme_constant_override("separation", 10)
    panel.add_child(outer)

    # One scroll for the whole window: whatever the content — supplies, upgrade
    # rows, many slots — the player can reach every part of it. The close button
    # stays outside, so the window can always be dismissed.
    var window_scroll = ScrollContainer.new()
    window_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    window_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    window_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    outer.add_child(window_scroll)

    # The scroll takes its extent from the size of this box. Full-rect anchors
    # would pin the box to the viewport and leave nothing to scroll.
    var vbox = VBoxContainer.new()
    content_vbox = vbox
    vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    vbox.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    vbox.add_theme_constant_override("separation", 10)
    window_scroll.add_child(vbox)

    title_label = Label.new()
    title_label.add_theme_font_size_override("font_size", 20)
    vbox.add_child(title_label)

    info_label = Label.new()
    vbox.add_child(info_label)

    profession_box = VBoxContainer.new()
    profession_box.add_theme_constant_override("separation", 4)
    profession_box.visible = false
    vbox.add_child(profession_box)

    # The section of the professional consumption of the building ("Consumes:").
    # Its content is assembled by _refresh() — that way the section does not
    # depend on the slots being rebuilt.
    consumption_box = VBoxContainer.new()
    consumption_box.add_theme_constant_override("separation", 4)
    consumption_box.visible = false
    vbox.add_child(consumption_box)

    var slots_title = Label.new()
    slots_title.text = tr("Production slots:")
    vbox.add_child(slots_title)

    slots_container = VBoxContainer.new()
    slots_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    vbox.add_child(slots_container)

    var close_btn = Button.new()
    close_btn.text = tr("Close")
    close_btn.pressed.connect(_on_close_pressed)
    close_button = close_btn
    outer.add_child(close_btn)

    # The tooltip of the "Upgrade" button: a panel with icons (the building, the
    # materials). mouse_filter IGNORE — the tooltip does not intercept the input;
    # z_index is lower than the one of group_tooltip (1100), so that on hovering
    # a group resource the composition of the group is drawn on top of it.
    upgrade_tooltip_panel = Panel.new()
    upgrade_tooltip_panel.visible = false
    upgrade_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_STOP
    upgrade_tooltip_panel.z_index = 1050
    upgrade_tooltip_panel.add_theme_stylebox_override("panel", UI_THEME.tooltip())
    add_child(upgrade_tooltip_panel)

    # The content does not catch the mouse: the cursor passes through to the panel
    # behind it, which is what makes the hovering of a group resource in a row work
    # (the row handlers fire, and the panel itself keeps the "stuck" state).
    upgrade_tooltip_content = VBoxContainer.new()
    upgrade_tooltip_content.add_theme_constant_override("separation", 4)
    upgrade_tooltip_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
    upgrade_tooltip_panel.add_child(upgrade_tooltip_content)

    # The plate of the window, its popups and the tooltip are per-node overrides, which win
    # over the project theme, so a new palette has to be written into them by hand.
    ThemeManager.theme_applied.connect(_on_theme_applied)

func _on_theme_applied() -> void:
    panel.add_theme_stylebox_override("panel", UI_THEME.window_plate())
    upgrade_tooltip_panel.add_theme_stylebox_override("panel", UI_THEME.tooltip())
    for popup in popups_list:
        if is_instance_valid(popup):
            popup.add_theme_stylebox_override("panel", UI_THEME.panel_inset())
    _refresh()

func open(building_id_arg: String, data: Dictionary):
    # We clear the old popups on opening (the content may have become stale, for
    # example after a new technology has been researched). On a periodic
    # _refresh() the popups are reused and stay open.
    for key in popup_map.keys():
        var old_popup = popup_map[key]
        if is_instance_valid(old_popup):
            old_popup.queue_free()
    popup_map.clear()
    popups_list.clear()
    open_popup = null
    building_id = building_id_arg
    products = data.get("products", {})
    raw_resources = data.get("raw_resources", {})
    crafts_data = data.get("crafts_data", [])
    ui_helpers = data.get("ui_helpers", null)
    # We reset the width of the panel to the base one, so that it does not stay wide from the previous building
    panel.custom_minimum_size.x = 460
    # We set the size of the root Control = the size of the viewport, so that the overlay covers everything
    var vp_size = get_viewport_rect().size
    size = vp_size
    position = Vector2.ZERO
    # We reset the state cache, so that _refresh() is guaranteed to do its work
    # when the panel opens (otherwise it would return right away on "the state
    # has not changed").
    _last_panel_state = {}
    _consumption_expanded = false
    _upgrade_follow_id = ""
    _close_upgrade_choice()
    _refresh()
    show()

func _refresh():
    # An upgrade replaces the id in the city. Follow the improved version so that
    # the window shows the building the player has just built, not an empty page.
    if _upgrade_follow_id != "":
        var upgraded_built := false
        for bld in CityData.city_built_buildings:
            if bld.get("id", "") == _upgrade_follow_id:
                upgraded_built = true
                break
        if upgraded_built:
            building_id = _upgrade_follow_id
            _upgrade_follow_id = ""

    # We collect the indices of the built buildings with the required id
    var indices = []
    for idx in range(CityData.city_built_buildings.size()):
        if CityData.city_built_buildings[idx].get("id", "") == building_id:
            indices.append(idx)

    if indices.is_empty():
        # All the buildings of this type have been upgraded (an upgrade changes
        # the id) or demolished — we clear the panel, so that it does not show
        # the stale slots.
        for child in slots_container.get_children():
            child.queue_free()
        info_label.text = tr("Buildings: 0")
        _clear_profession_section()
        _clear_consumption_section()
        _upgrade_progress_bars.clear()
        _slot_progress_bars.clear()
        return

    var bdata = null
    for b in GameData.buildings:
        if b["id"] == building_id:
            bdata = b
            break

    var building_name = bdata["name"] if bdata else building_id
    title_label.text = building_name

    info_label.text = tr("Buildings: %d") % indices.size()

    _fill_profession_section()

    # We clear the old slots
    for child in slots_container.get_children():
        child.queue_free()
    _upgrade_progress_bars.clear()
    _slot_progress_bars.clear()
    # The header buttons are recreated — the tooltip of the upgrade may have
    # stayed hanging (the mouse_exited of a button being removed will not fire),
    # so we hide it explicitly. The choice window points at the old button and is
    # discarded with it.
    _hide_upgrade_tooltip()
    _close_upgrade_choice()
    # The popup of the additional ingredient dies with the row it was opened from: its
    # radio buttons point at the buttons of that row.
    for p in popups_list:
        if is_instance_valid(p) and p.visible and p.has_meta("extras_popup"):
            _close_popup(p)

    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null

    # The professional consumption of the buildings of this type: the sum over
    # the WORKING buildings (there is a citizen and at least one non-empty slot —
    # the supplies of an idle building are not spent, see
    # CityData.get_townsfolk_professions_count).
    # The width of the section takes part in fitting the width of the panel below.
    var consumption_width := _fill_consumption_section(tm, indices)

    var max_popup_content_width = 0.0
    var max_slot_row_width = 0.0
    var popups = []
    var new_popup_map = {}
    var building_number = 0
    for b_index in indices:
        building_number += 1
        var bld = CityData.city_built_buildings[b_index]
        var slots = bld.get("slots", [])

        # The header of a single building, with the pause/resume button
        var header = HBoxContainer.new()
        header.add_theme_constant_override("separation", 8)

        var has_worker = tm.has_townsfolk(b_index) if tm else false
        var is_idle = has_worker and CityData.are_all_slots_empty(b_index)
        var status = tr(" (idle)") if is_idle else (tr(" (working)") if has_worker else tr(" (not working)"))

        var header_label = Label.new()
        header_label.text = tr("Building %d%s") % [building_number, status]
        if is_idle:
            header_label.add_theme_color_override("font_color",
                    UI_THEME.color("warning").lerp(UI_THEME.color("expense"), 0.35))
        else:
            header_label.add_theme_color_override("font_color",
                    UI_THEME.color("income") if has_worker else UI_THEME.color("expense"))
        header_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        header.add_child(header_label)

        # The "Upgrade" button — next to a building with an unlocked improved version
        # (the upgrades_into field in buildings.json). The tooltip shows the cost of
        # the first available version; when there are several, the button opens the
        # choice window. While the upgrade is under way the building works as usual,
        # and a progress bar is displayed instead of the button.
        var upgrade_data = CityData.get_building_upgrade_data(b_index)
        if not upgrade_data.is_empty():
            # The upgrade of this building is already under way — we show the
            # progress (it is updated in _process() without rebuilding the UI).
            var upgrade_bar = ProgressBar.new()
            upgrade_bar.custom_minimum_size = Vector2(90, 18)
            upgrade_bar.show_percentage = false
            upgrade_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
            upgrade_bar.max_value = maxf(1.0, float(upgrade_data.get("work_cost", 1)))
            upgrade_bar.value = float(upgrade_data.get("progress", 0.0))
            upgrade_bar.tooltip_text = tr("Upgrading to \"%s\"") % upgrade_data.get("upgrade_name", upgrade_data.get("upgrade_to", ""))
            header.add_child(upgrade_bar)
            _upgrade_progress_bars[b_index] = upgrade_bar
        elif CityData.can_upgrade_building(b_index):
            var upgrade_btn = Button.new()
            upgrade_btn.custom_minimum_size = Vector2(28, 28)
            upgrade_btn.expand_icon = true
            if _is_upgrade_queued(b_index):
                # The upgrade is only waiting in the queue of the active pause. The
                # button that would start it takes it out again — nothing was spent.
                upgrade_btn.text = "✕"
                upgrade_btn.tooltip_text = tr("Take this upgrade out of the queue")
                upgrade_btn.pressed.connect(_on_cancel_queued_upgrade_pressed.bind(b_index))
            else:
                upgrade_btn.icon = _get_toggle_icon("upgrade")
                upgrade_btn.pressed.connect(_on_upgrade_pressed.bind(b_index, upgrade_btn))
            # The tooltip with the icons is drawn by a panel of its own on hover
            # (see _on_upgrade_btn_hovered) — the plain tooltip_text is not able
            # to show pictures. The panel sticks after a delay, therefore the mouse_exited
            # only arms the grace timer of leaving (the cursor may be on its way to the panel).
            upgrade_btn.mouse_entered.connect(_on_upgrade_btn_hovered.bind(upgrade_btn, b_index))
            upgrade_btn.mouse_exited.connect(_on_upgrade_btn_unhovered)
            header.add_child(upgrade_btn)

        var toggle_btn = Button.new()
        toggle_btn.custom_minimum_size = Vector2(28, 28)
        toggle_btn.expand_icon = true
        var legendary_resident = tm and tm.has_method("is_legendary") and tm.is_legendary(b_index)
        if legendary_resident:
            toggle_btn.disabled = true
            toggle_btn.tooltip_text = tr("Legendary people cannot be paused")
        elif has_worker:
            toggle_btn.icon = _get_toggle_icon("pause")
            toggle_btn.tooltip_text = tr("Pause")
            toggle_btn.pressed.connect(_on_toggle_pressed.bind(b_index, false))
        else:
            toggle_btn.icon = _get_toggle_icon("resume")
            toggle_btn.tooltip_text = tr("Start")
            toggle_btn.pressed.connect(_on_toggle_pressed.bind(b_index, true))
        header.add_child(toggle_btn)

        # The quality priority button: best (the best) / worst (the worst)
        var quality_btn = Button.new()
        quality_btn.custom_minimum_size = Vector2(28, 28)
        quality_btn.expand_icon = true
        quality_btn.tooltip_text = tr("Quality priority: use best/worst")
        quality_btn.pressed.connect(_on_quality_priority_pressed.bind(b_index))
        _update_quality_button(quality_btn, b_index)
        header.add_child(quality_btn)

        slots_container.add_child(header)

        for i in range(slots.size()):
            var row = HBoxContainer.new()
            row.add_theme_constant_override("separation", 8)

            var slot_label = Label.new()
            slot_label.text = tr("Slot %d:") % (i + 1)
            slot_label.custom_minimum_size = Vector2(70, 0)
            row.add_child(slot_label)

            # We collect the available recipes: "empty" + all the ones that can
            # be crafted in this building (filtered by the researched technologies and by
            # the challenges of the era)
            var available = []
            available.append("empty")
            for craft in crafts_data:
                if craft["id"] == "empty":
                    continue
                if not CityData.can_craft_in(craft["id"], building_id):
                    continue
                if not CityData.is_craft_available(craft):
                    continue
                if not CityData.can_assign_recipe_to_slot(
                        craft["id"], building_id, i, slots):
                    continue
                available.append(craft["id"])

            var current = slots[i]

            # The recipe selection button
            var select_btn = Button.new()
            select_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
            select_btn.add_theme_constant_override("icon_max_width", 24)
            select_btn.clip_text = true

            var popup_key = "%d:%d" % [b_index, i]
            var popup = null
            # We reuse the existing popup, if there is one
            if popup_map.has(popup_key) and is_instance_valid(popup_map[popup_key]):
                popup = popup_map[popup_key]
                # The popup exists — we replace its content with the actual button
                for child in popup.get_children():
                    popup.remove_child(child)
                    child.free()
            else:
                # The list of the recipes (it supports several result icons).
                # IMPORTANT: the list has to be in the tree BEFORE the content is
                # added, otherwise the layout is not recalculated.
                popup = Panel.new()
                popup.z_index = LISTS_Z_INDEX
                popup.add_theme_stylebox_override("panel", UI_THEME.panel_inset())
                popup.set_meta("popup_key", popup_key)
                add_child(popup)
                popup.hide()
            # The content is filled after the popup is in the tree: the project
            # theme (project.godot: theme/custom) applies its font to controls
            # only in the tree, and the widths measured out of the tree
            # underestimate long recipe rows.
            var fill_data = _fill_popup_content(popup, b_index, i, available, select_btn)
            if float(fill_data["max_content_width"]) > max_popup_content_width:
                max_popup_content_width = float(fill_data["max_content_width"])
            popups.append(popup)
            popups_list.append(popup)
            new_popup_map[popup_key] = popup
            select_btn.pressed.connect(_on_slot_button_pressed.bind(b_index, i, popup, select_btn))
            row.add_child(select_btn)

            # The progress bar of the crafting of a slot: how much of the time of
            # the recipe (time) has already been accumulated. It is shown only for
            # the recipes that last longer than a simulation tick (for an instant
            # recipe the progress is always "full").
            # It is updated in _process() without rebuilding the UI.
            # In the continuous model the progress bar shows the completion_ratio
            # (0..1): min(the filling of the ingredients, time/craft_time). When
            # there is a shortage of the raw materials the bar still grows while
            # the time accumulates, but it does not exceed 1.0 — that is the "real
            # degree of readiness taking the shortage into account".
            var craft_time = CityData.get_slot_craft_time(b_index, i)
            if craft_time > CityData.SIMULATION_TICK:
                var craft_bar = ProgressBar.new()
                craft_bar.custom_minimum_size = Vector2(70, 14)
                craft_bar.show_percentage = false
                craft_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
                craft_bar.max_value = 1.0
                craft_bar.value = CityData.get_slot_progress_ratio(b_index, i)
                # The name of the recipe is in the label of the bar: the tooltip is
                # updated in _process() without a lookup in the recipe registry on
                # every frame.
                craft_bar.set_meta("craft_name", _get_craft_name(str(current)))
                craft_bar.tooltip_text = ""
                craft_bar.mouse_entered.connect(_on_craft_bar_mouse_entered.bind(craft_bar))
                craft_bar.mouse_exited.connect(_on_craft_bar_mouse_exited)
                row.add_child(craft_bar)
                _slot_progress_bars["%d:%d" % [b_index, i]] = craft_bar

            # The "Additional ingredients" button. It appears for every recipe that accepts them
            # (extra_kinds), even before any technology has opened a good of those kinds: the
            # player has to see what a recipe can take in order to plan research. The radio buttons
            # choose one concrete good per kind, and the result is a good generated on the fly
            # (see GameData, "Additional ingredients of a recipe").
            var extras_btn = null
            if not _extra_options_for(str(current)).is_empty():
                extras_btn = Button.new()
                extras_btn.custom_minimum_size = Vector2(28, 28)
                extras_btn.text = _extras_button_text(str(current))
                extras_btn.tooltip_text = tr("Additional ingredients")
                extras_btn.pressed.connect(_on_extras_pressed.bind(b_index, i, select_btn, extras_btn))
                row.add_child(extras_btn)

            # The button content is filled when the row is already in the tree:
            # the project theme (project.godot: theme/custom) applies its font
            # to controls only in the tree, and an out-of-tree measurement
            # underestimates the width of long recipe names.
            slots_container.add_child(row)
            _update_slot_button(select_btn, current)
            var slot_row_width = slot_label.get_combined_minimum_size().x + 8.0
            slot_row_width += select_btn.get_combined_minimum_size().x
            if craft_time > CityData.SIMULATION_TICK:
                slot_row_width += 8.0 + 70.0
            if extras_btn != null:
                slot_row_width += 8.0 + 28.0
            max_slot_row_width = maxf(max_slot_row_width, slot_row_width)

    # The base width of the panel: the actual width of the slot rows (they grow
    # with the recipe button, which is sized from the real content in
    # _update_slot_button), plus a margin for the paddings of the header and the
    # "Consumes:" section.
    var needed_width = maxf(max_slot_row_width + 40 + 16, 460.0)
    # The "Consumes:" section is one more row of content: its label would
    # otherwise stick out past the edge of the panel, which is calculated from
    # the slots and the popups alone.
    needed_width = maxf(needed_width, consumption_width + 40 + 16)
    # The widest recipe row of the popups (measured from the real content at
    # fill time): the popups must fit it already when the panel opens, and not
    # only after a recipe is selected in the slot.
    needed_width = maxf(needed_width, max_popup_content_width + 70 + 40 + 16)
    # We do not let the panel go beyond the limits of the viewport
    var max_panel_width = get_viewport_rect().size.x - 40
    if needed_width > max_panel_width:
        needed_width = max_panel_width
    if needed_width > panel.custom_minimum_size.x:
        panel.custom_minimum_size.x = needed_width

    _fit_panel_height()

    # We bring the width of the popups in line with the width of the panel
    var popup_width = panel.custom_minimum_size.x - 70 - 40
    for popup in popups:
        popup.custom_minimum_size.x = popup_width
        # The base width _fit_popup_size counts from: without it the scrollbar
        # allowance of one opening would be added again on the next one.
        popup.set_meta("popup_base_width", popup_width)

    # We update popup_map and remove the popups that are no longer needed
    for key in popup_map.keys():
        if not new_popup_map.has(key):
            var old_popup = popup_map[key]
            if is_instance_valid(old_popup):
                old_popup.queue_free()
    popup_map = new_popup_map
    popups_list.clear()
    for key in popup_map.keys():
        if is_instance_valid(popup_map[key]):
            popups_list.append(popup_map[key])

    # We record the state snapshot, so that the subsequent
    # _on_assignments_changed() on the idle ticks does not do a repeated
    # _refresh() and does not kill the OS tooltips of the header buttons
    # (toggle_btn, quality_btn).
    _last_panel_state = _collect_panel_state(tm)

# The profession of the buildings of this type: a blue underlined link under the
# title. A left click emits profession_link_clicked, which city_ui routes to the
# page of the profession in the encyclopedia.
func _fill_profession_section() -> void:
    _clear_profession_section()
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null
    var indices: Array = []
    for idx in range(CityData.city_built_buildings.size()):
        if CityData.city_built_buildings[idx].get("id", "") == building_id:
            indices.append(idx)
    var professions := _professions_for_indices(tm, indices)
    for prof_id in professions:
        if not GameData.professions.has(prof_id):
            continue
        var row = HBoxContainer.new()
        row.add_theme_constant_override("separation", 4)
        row.mouse_filter = Control.MOUSE_FILTER_IGNORE
        var prefix = Label.new()
        prefix.text = tr("Profession:")
        prefix.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        prefix.mouse_filter = Control.MOUSE_FILTER_IGNORE
        row.add_child(prefix)
        row.add_child(ui_helpers.make_profession_link(prof_id,
                func(p: String): profession_link_clicked.emit(p)))
        profession_box.add_child(row)
    profession_box.visible = profession_box.get_child_count() > 0


# The professions actually held by the residents of this building type. If
# several copies have different residents, show every distinct profession rather
# than attributing all of them to the building's default trade. With no resident,
# retain the type-level preview used before construction.
func _professions_for_indices(tm, indices: Array) -> Array:
    var result: Array = []
    var default_profession := GameData.get_profession_for_building(building_id)
    for idx in indices:
        if tm == null or not tm.has_townsfolk(idx):
            continue
        var prof_id: String = tm.get_profession(idx)
        if prof_id.is_empty():
            prof_id = default_profession
        if not prof_id.is_empty() and not result.has(prof_id):
            result.append(prof_id)
    if result.is_empty() and not default_profession.is_empty():
        result.append(default_profession)
    return result


# Working residents grouped by their actual profession. The count is the number
# of buildings sharing that profession, which is exactly the multiplier expected
# by ConsumptionUi. If nobody is working, keep the default per-building preview.
func _working_consumption_groups(tm, indices: Array) -> Dictionary:
    var result: Dictionary = {}
    var default_profession := GameData.get_profession_for_building(building_id)
    for idx in indices:
        if tm == null or not tm.has_townsfolk(idx) or CityData.are_all_slots_empty(idx):
            continue
        var prof_id: String = tm.get_profession(idx)
        if prof_id.is_empty():
            prof_id = default_profession
        if prof_id.is_empty():
            continue
        result[prof_id] = int(result.get(prof_id, 0)) + 1
    if result.is_empty() and not default_profession.is_empty():
        result[default_profession] = 0
    return result

# Clears the profession row and hides the section: for a building without a
# profession there is nothing to show.
func _clear_profession_section() -> void:
    if profession_box == null:
        return
    for child in profession_box.get_children():
        profession_box.remove_child(child)
        child.queue_free()
    profession_box.visible = false

# Fills (or hides) the "Consumes:" section — the professional consumption of the
# profession of a citizen in the buildings of THIS type. The sum over the working
# buildings is shown: the rate of the row is multiplied by their number, and the
# label gains a "(2 buildings)"; with a single working building the row is the
# same as in the tooltip of the hex.
# The format of the rows is given by the shared ConsumptionUi — the same one as
# in the extended tooltip of the hex, in the left column of the control panel and
# in the details tooltip of the building.
# Returns the width of the content of the section: it takes part in fitting the
# width of the panel together with the slots and the popups.
func _fill_consumption_section(tm, indices: Array) -> float:
    _clear_consumption_section()
    var groups := _working_consumption_groups(tm, indices)
    var display_groups: Array = []
    for prof_id in groups:
        var rows = ConsumptionUi.build_rows_for_building(
                building_id, int(groups[prof_id]), str(prof_id))
        if not rows.is_empty():
            display_groups.append({"profession": str(prof_id), "rows": rows})
    if display_groups.is_empty():
        return 0.0

    var header_box := HBoxContainer.new()
    header_box.add_theme_constant_override("separation", 8)
    var header = Label.new()
    header.text = tr("Consumes:")
    header.add_theme_font_size_override("font_size", 16)
    header.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    header.mouse_filter = Control.MOUSE_FILTER_IGNORE
    header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    header_box.add_child(header)

    _consumption_toggle = Button.new()
    _consumption_toggle.flat = true
    _consumption_toggle.custom_minimum_size = Vector2(24, 24)
    _consumption_toggle.pressed.connect(_on_consumption_toggled)
    header_box.add_child(_consumption_toggle)
    consumption_box.add_child(header_box)

    _consumption_rows = VBoxContainer.new()
    _consumption_rows.add_theme_constant_override("separation", 4)
    consumption_box.add_child(_consumption_rows)

    var all_resources := _get_all_resources()
    var font = get_theme_default_font()
    var font_size = get_theme_default_font_size()
    var content_width := font.get_string_size(tr("Consumes:"), HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x + 32.0
    var multiple_professions := display_groups.size() > 1
    for group in display_groups:
        var prof_id := str(group.get("profession", ""))
        if multiple_professions:
            # A panel can contain several copies of one building with different
            # residents. Label each group so its rows are not attributed to the
            # wrong trade.
            var profession_label = Label.new()
            profession_label.text = GameData.get_profession_name(prof_id)
            profession_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
            profession_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
            _consumption_rows.add_child(profession_label)
        for row in group.get("rows", []):
            var line = HBoxContainer.new()
            line.add_theme_constant_override("separation", 6)
            line.mouse_filter = Control.MOUSE_FILTER_IGNORE
            var indent = Control.new()
            indent.custom_minimum_size.x = 18
            indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
            line.add_child(indent)
            var bullet = Label.new()
            bullet.text = "◦"
            bullet.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
            bullet.mouse_filter = Control.MOUSE_FILTER_IGNORE
            line.add_child(bullet)
            # The name of the resource with the icon is drawn by the shared helper
            # (for an @-group it is an underlined name with the composition on
            # hover), the rate and the bonus are appended to the right.
            line.add_child(ui_helpers.make_resource_entry(
                str(row.get("display_key", "")), all_resources))
            var rate_label = Label.new()
            rate_label.text = ": %s" % str(row.get("rate_label", ""))
            rate_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
            rate_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
            line.add_child(rate_label)
            _consumption_rows.add_child(line)
            # The width of the row: the name of the resource + ": " + the tail of the
            # label, plus the indent, the marker, the icon (20 px) and the separators
            # of the HBox.
            var row_width := font.get_string_size(
                    str(row.get("name", "")), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x \
                + font.get_string_size(" " + str(row.get("rate_label", "")),
                    HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x \
                +18.0 + 12.0 + 20.0 + 24.0
            content_width = maxf(content_width, row_width)
    _apply_consumption_collapse()
    consumption_box.visible = true
    return content_width

# Hides a long list of supplies behind the toggle in its header. The state
# survives the periodic rebuilds of the section, so a click of the player is not
# undone by the next simulation tick.
func _apply_consumption_collapse() -> void:
    if _consumption_toggle == null or _consumption_rows == null:
        return
    var collapsible := _consumption_rows.get_child_count() > CONSUMPTION_COLLAPSE_THRESHOLD
    if not collapsible:
        _consumption_expanded = false
    _consumption_toggle.visible = collapsible
    _consumption_toggle.text = "▾" if _consumption_expanded else "▸"
    _consumption_toggle.tooltip_text = tr("Collapse panel") if _consumption_expanded else tr("Expand panel")
    for child in _consumption_rows.get_children():
        child.visible = _consumption_expanded
    _fit_panel_height()

func _on_consumption_toggled() -> void:
    _consumption_expanded = not _consumption_expanded
    _apply_consumption_collapse()

# The window grows with its content up to the viewport. Called after a rebuild of
# the supplies and after the player expands or collapses the list.
func _fit_panel_height() -> void:
    # The margins, the close button and the separation are outside the scroll, so
    # they are added to the content when the target height is calculated.
    var chrome := 40.0 + close_button.get_combined_minimum_size().y \
        + float(content_root.get_theme_constant("separation"))
    var needed_height := content_vbox.get_combined_minimum_size().y + chrome
    var max_height := maxf(400.0, get_viewport_rect().size.y - 40.0)
    panel.custom_minimum_size.y = maxf(400.0, minf(needed_height, max_height))

# The number of the buildings of this type that really spend the supplies: there
# is a citizen and at least one non-empty slot. When there are no such buildings,
# the section shows the rate "per one building" with the note
# "(there are no working buildings)".
func _count_working_buildings(tm, indices: Array) -> int:
    var result := 0
    if tm == null:
        return result
    for b_index in indices:
        if not tm.has_townsfolk(b_index):
            continue
        if CityData.are_all_slots_empty(b_index):
            continue
        result += 1
    return result

# Clears the "Consumes:" section and hides it: for a building without a profession
# (or without any supplies for it) there is nothing to show.
func _clear_consumption_section():
    if consumption_box == null:
        return
    for child in consumption_box.get_children():
        consumption_box.remove_child(child)
        child.queue_free()
    _consumption_rows = null
    _consumption_toggle = null
    consumption_box.visible = false

# The content of a list lives in a ScrollContainer: a long recipe list must not
# spill past the lower edge of the screen — on overflow the container shows a
# vertical scrollbar (_fit_popup_size caps the height of the popup).
func _wrap_popup_scroll(popup: Panel, content: Control, margin: float) -> ScrollContainer:
    var scroll := ScrollContainer.new()
    scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
    scroll.offset_left = margin
    scroll.offset_top = 6
    scroll.offset_right = - margin
    scroll.offset_bottom = -6
    scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    popup.add_child(scroll)
    scroll.add_child(content)
    return scroll

# Fills the content of the popup with the list of the available recipes.
# Returns the real minimum width of the widest recipe row — it participates in
# fitting the width of the panel in _refresh(), so that the recipe rows fit
# already when the panel opens, and not only after a recipe is selected.
func _fill_popup_content(popup, b_index: int, slot_idx: int, available: Array, button) -> Dictionary:
    var result = {"max_content_width": 0.0}

    var popup_vbox = VBoxContainer.new()
    popup_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    popup_vbox.add_theme_constant_override("separation", 2)
    var scroll = _wrap_popup_scroll(popup, popup_vbox, 6)
    popup.set_meta("popup_scroll", scroll)

    for craft_id in available:
        var recipe := GameData.get_craft(craft_id)
        var craft_name: String = GameData.get_craft_display_name(recipe)
        var craft_resources = recipe.get("resources", {})
        # display_result — a UI hint for the "non-material" outputs
        # (science and the future pseudo-resources): it is not read by
        # the mechanics.
        var craft_result: Dictionary = recipe.get("display_result", recipe.get("result", {}))
        # An item of the list — a Button with the content and a built-in highlight on hover
        var item_btn = Button.new()
        item_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
        item_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        item_btn.custom_minimum_size.y = RECIPE_ICON_SIZE + 6
        item_btn.focus_mode = Control.FOCUS_NONE

        var normal_style = UI_THEME.row(Color.TRANSPARENT)
        var hover_style = UI_THEME.row(UI_THEME.color("row_hover"))
        item_btn.add_theme_stylebox_override("normal", normal_style)
        item_btn.add_theme_stylebox_override("hover", hover_style)
        item_btn.add_theme_stylebox_override("pressed", hover_style)
        item_btn.add_theme_stylebox_override("focus", hover_style)

        var content = _make_craft_content(craft_name, craft_resources, craft_result)
        content.set_anchors_preset(Control.PRESET_FULL_RECT)
        content.offset_left = 8
        content.offset_right = -8
        item_btn.add_child(content)
        # The width is measured after the item is added to the tree: the project
        # theme (project.godot: theme/custom) applies its font to controls only
        # in the tree, and an out-of-tree measurement underestimates the width
        # of long recipe rows (icons + names + "xN" amounts).
        item_btn.pressed.connect(_on_craft_item_selected.bind(b_index, slot_idx, craft_id, popup, button))
        popup_vbox.add_child(item_btn)
        var content_min_width = content.get_combined_minimum_size().x + 16.0
        if content_min_width > float(result["max_content_width"]):
            result["max_content_width"] = content_min_width

    return result

func _setup_assignments_listener():
    # We connect to the signal of the change of the assignments of the citizens,
    # in order to update the panel in real time (for example, when a new resident
    # automatically takes a job).
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null
    if tm and not tm.assignment_changed.is_connected(_on_assignments_changed):
        tm.assignment_changed.connect(_on_assignments_changed)
    # We subscribe to the update of the city, so that the panel is updated when
    # the recipes change (the "idle" status appears/disappears at once).
    if not CityData.city_updated.is_connected(_on_assignments_changed):
        CityData.city_updated.connect(_on_assignments_changed)

func _on_assignments_changed():
    if not visible:
        return
    # If the popup with the list of the recipes is open — we do NOT call
    # _refresh(), so that the popup is not rebuilt and does not close on every
    # game tick.
    # (city_updated is emitted on every simulation tick — SIMULATION_TICK — by
    # do_tick.) The window itself stays, but the amounts of the additions in it
    # are refreshed in place: the warehouse changes every tick.
    if open_popup != null:
        _refresh_extras_popup()
        return
    # If the tooltip of the list of the products (of a group resource) is open —
    # we do not call _refresh() either, so that it does not disappear when the
    # rows of the costs are rebuilt.
    if ui_helpers != null and is_instance_valid(ui_helpers):
        var gtp = ui_helpers.group_tooltip_panel
        if is_instance_valid(gtp) and gtp.visible:
            return
    # The upgrade tooltip is pinned (or shown) — the rows of the costs under the cursor
    # must not be rebuilt: the panel would be destroyed together with the resource
    # entries the player is hovering to unfold the composition of a group.
    if upgrade_tooltip_panel != null and upgrade_tooltip_panel.visible:
        return

    # We compare the current state with the one at which the last _refresh() was
    # done. If nothing has changed (and on an ordinary tick of do_tick() only the
    # content of the storages changes, not the composition of the
    # buildings/slots/workers) — we return without rebuilding the UI. Otherwise
    # the header buttons and their OS tooltips die on every tick.
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null
    var current_state = _collect_panel_state(tm)
    if _panel_state_equal(_last_panel_state, current_state):
        return
    _last_panel_state = current_state
    _refresh()

# Assembles a snapshot of the data that the look of the panel of the slots
# depends on.
func _collect_panel_state(tm) -> Dictionary:
    var state = {"count": 0, "items": {}}
    for idx in range(CityData.city_built_buildings.size()):
        if CityData.city_built_buildings[idx].get("id", "") != building_id:
            continue
        var bld = CityData.city_built_buildings[idx]
        state["count"] += 1
        var has_worker = tm.has_townsfolk(idx) if tm else false
        state["items"][idx] = {
            "slots": (bld.get("slots", []) as Array).duplicate(),
            "priority": bld.get("quality_priority", GameData.get_quality_priority_default()),
            "has_worker": has_worker,
            "legendary": tm != null and tm.has_method("is_legendary") and tm.is_legendary(idx),
            # The availability of the upgrade: the start of the upgrade and the
            # research of the technology that opens it have to rebuild the panel
            # (the "Upgrade" button <-> the progress bar). During the upgrade
            # can_upgrade == false.
            "can_upgrade": CityData.can_upgrade_building(idx),
        }
    return state

# Compares two snapshots of the state of the panel. It ignores the quantitative
# changes of the storages/production — they must not cause a rebuild of the UI of
# the slots.
func _panel_state_equal(a: Dictionary, b: Dictionary) -> bool:
    if a.get("count", 0) != b.get("count", 0):
        return false
    var a_items: Dictionary = a.get("items", {})
    var b_items: Dictionary = b.get("items", {})
    if a_items.size() != b_items.size():
        return false
    for idx in a_items:
        if not b_items.has(idx):
            return false
        var ai: Dictionary = a_items[idx]
        var bi: Dictionary = b_items[idx]
        if ai.get("priority", "") != bi.get("priority", ""):
            return false
        if ai.get("has_worker", false) != bi.get("has_worker", false):
            return false
        if ai.get("legendary", false) != bi.get("legendary", false):
            return false
        if ai.get("can_upgrade", false) != bi.get("can_upgrade", false):
            return false
        var a_slots: Array = ai.get("slots", [])
        var b_slots: Array = bi.get("slots", [])
        if a_slots.size() != b_slots.size():
            return false
        for i in a_slots.size():
            if a_slots[i] != b_slots[i]:
                return false
    return true

func _on_toggle_pressed(b_index: int, enable: bool):
    var main_map = get_tree().root.find_child("MainMap", true, false)
    var tm = main_map.get_node("TownsfolkManager") if main_map else null
    if not tm:
        return

    if not enable and tm.has_method("is_legendary") and tm.is_legendary(b_index):
        # A legendary resident is not an ordinary worker the player can dismiss.
        return

    if enable:
        if CityData.idle_population <= 0:
            # We show the message through the city UI, if it is available
            var city_ui = get_tree().root.find_child("CityUi", true, false)
            if city_ui and city_ui.has_method("set_message"):
                city_ui.set_message(tr("No free citizens!"))
            return
        tm.assign_townsfolk(b_index)
    else:
        tm.remove_townsfolk(b_index)

    # We hide the open popups before rebuilding the slots, so that they do not
    # refer to the elements being removed and do not stay hanging.
    for p in popups_list:
        if is_instance_valid(p) and p.visible:
            _close_popup(p)
    _refresh()

# Switches the quality priority of the building and updates the button.
func _on_quality_priority_pressed(b_index: int):
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var bld = CityData.city_built_buildings[b_index]
    var current = bld.get("quality_priority", GameData.get_quality_priority_default())
    var options = GameData.get_quality_priority_options()
    var new_priority = options[0] if not options.is_empty() else "best"
    # We switch cyclically: best → worst → random → best
    if not options.is_empty():
        var idx = options.find(current)
        if idx < 0:
            idx = 0
        idx = (idx + 1) % options.size()
        new_priority = options[idx]
    bld["quality_priority"] = new_priority
    # We show the message
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map and main_map.has_node("HUD"):
        var hud = main_map.get_node("HUD")
        if hud and hud.has_method("show_message"):
            var label = bld.get("id", "")
            var bdata = null
            for b in GameData.buildings:
                if b["id"] == label:
                    bdata = b
                    break
            var bname = bdata.get("name", label) if bdata else label
            var priority_text = GameData.get_quality_priority_name(new_priority)
            hud.show_message(tr("%s: quality priority — %s") % [bname, priority_text], GameData.HUD_MESSAGE_NORMAL)
    # We update the button in the interface
    _refresh()
    CityData.emit_signal("city_updated")

# Updates the text/tooltip of the quality priority button.
func _update_quality_button(button: Button, b_index: int):
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var bld = CityData.city_built_buildings[b_index]
    var priority = bld.get("quality_priority", GameData.get_quality_priority_default())
    var levels = GameData.get_quality_levels()
    # The indication of the priority: the stars of the best/worst quality, or 🎲 for random.
    if priority == "best" and levels.size() > 0:
        button.text = GameData.get_quality_stars(levels.back())
    elif priority == "worst" and levels.size() > 0:
        button.text = GameData.get_quality_stars(levels.front())
    elif priority == "random":
        button.text = "🎲"
    else:
        button.text = "★"
    button.tooltip_text = tr("Quality priority: %s (click to switch)") % GameData.get_quality_priority_name(priority)

func _get_toggle_icon(icon_name: String) -> Texture2D:
    if icon_name == "resume":
        return IconRegistry.get_texture("building_resume.png")
    if icon_name == "upgrade":
        return IconRegistry.get_texture("building_upgrade.png")
    return IconRegistry.get_texture("building_pause.png")

# Updates the progress bars of the building upgrades that are under way on every
# frame, WITHOUT rebuilding the UI of the slots (a full rebuild of the panel would
# kill the tooltips; the progress changes continuously, and not only on the ticks
# of city_updated).
func _process(delta):
    _process_upgrade_tooltip(delta)
    if _upgrade_progress_bars.is_empty() and _slot_progress_bars.is_empty():
        return
    var finished: Array = []
    for b_index in _upgrade_progress_bars:
        var bar = _upgrade_progress_bars[b_index]
        if not is_instance_valid(bar):
            finished.append(b_index)
            continue
        var upgrade_data = CityData.get_building_upgrade_data(b_index)
        if upgrade_data.is_empty():
            # The upgrade is finished — the next rebuild of the panel will remove the bar.
            finished.append(b_index)
            continue
        bar.max_value = maxf(1.0, float(upgrade_data.get("work_cost", 1)))
        bar.value = float(upgrade_data.get("progress", 0.0))
    for b_index in finished:
        _upgrade_progress_bars.erase(b_index)

    # The progress bars of the crafting of the slots: the value is recalculated
    # from the completion_ratio (CityData.get_slot_progress_ratio), also without
    # rebuilding the UI. In the continuous model it is
    # min(the filling, time/craft_time) — that is the real degree of readiness
    # taking the shortage of the raw materials into account.
    var stale: Array = []
    for key in _slot_progress_bars:
        var craft_bar = _slot_progress_bars[key]
        if not is_instance_valid(craft_bar):
            stale.append(key)
            continue
        var parts = str(key).split(":", false)
        if parts.size() != 2:
            stale.append(key)
            continue
        var craft_time = CityData.get_slot_craft_time(int(parts[0]), int(parts[1]))
        if craft_time <= 0.0:
            # The slot is emptied or the recipe is removed — the next rebuild will remove the bar.
            stale.append(key)
            continue
        craft_bar.max_value = 1.0
        craft_bar.value = CityData.get_slot_progress_ratio(int(parts[0]), int(parts[1]))
        # We keep the tooltip fresh: "X/Y (T sec)" — the filling of the
        # ingredients and how many seconds have passed since the start of the
        # crafting.
        var status_text = CityData.get_slot_status_text(int(parts[0]), int(parts[1]))
        if get_viewport().gui_get_hovered_control() == craft_bar:
            _update_craft_bar_tooltip(craft_bar, status_text)
    for key in stale:
        _slot_progress_bars.erase(key)

func _on_craft_bar_mouse_entered(craft_bar: ProgressBar):
    _update_craft_bar_tooltip(craft_bar, CityData.get_slot_status_text(
        _get_craft_bar_index(craft_bar), _get_craft_bar_slot(craft_bar)))

func _on_craft_bar_mouse_exited():
    if ui_helpers != null and is_instance_valid(ui_helpers):
        ui_helpers.hide_progress_tooltip()

func _update_craft_bar_tooltip(craft_bar: ProgressBar, status_text: String):
    if ui_helpers == null or not is_instance_valid(ui_helpers):
        return
    ui_helpers.progress_tooltip_label.text = tr("Crafting \"%s\": %s") % [
        str(craft_bar.get_meta("craft_name", "")),
        status_text if not status_text.is_empty() else "—"
    ]
    ui_helpers.show_progress_tooltip(get_viewport().get_mouse_position())
    ui_helpers.progress_tooltip_panel.visible = true

func _get_craft_bar_index(craft_bar: ProgressBar) -> int:
    for key in _slot_progress_bars:
        if _slot_progress_bars[key] == craft_bar:
            return int(str(key).split(":", false)[0])
    return -1

func _get_craft_bar_slot(craft_bar: ProgressBar) -> int:
    for key in _slot_progress_bars:
        if _slot_progress_bars[key] == craft_bar:
            return int(str(key).split(":", false)[1])
    return -1

# Hovering the "Upgrade" button: we remember the button and start the timer of the
# sticking. The panel itself is shown by _process — after UPGRADE_TOOLTIP_DELAY,
# like the details tooltip of a building on the "Buildings" tab.
func _on_upgrade_btn_hovered(btn: Button, b_index: int):
    if upgrade_choice_popup != null and upgrade_choice_popup.visible:
        return
    if _hovered_upgrade_btn == btn and _hovered_upgrade_index == b_index:
        return
    # We moved from one upgrade button straight onto another: the panel of the
    # previous one is not pinned and must not stay hanging over the new button.
    if not _upgrade_tooltip_locked:
        _hide_upgrade_tooltip()
    _hovered_upgrade_btn = btn
    _hovered_upgrade_index = b_index
    _upgrade_hover_timer = 0.0

# The cursor has left the button. The panel is not hidden here: it may be pinned,
# and the cursor may be on its way onto it — the decision is taken by _process
# after the grace timer.
func _on_upgrade_btn_unhovered():
    _hovered_upgrade_btn = null
    _hovered_upgrade_index = -1
    _upgrade_hover_timer = 0.0

# The sticking of the upgrade tooltip. The pattern is the same as for the details
# tooltip of a building on the "Buildings" tab (see city_ui._process): the cursor is
# polled every frame (the mouse_entered of a node does not tell whether the cursor has
# moved onto the panel of the tooltip), the panel is shown once after the delay and is
# then PINNED in place, and the grace on leaving gives the cursor time to cross the gap
# between the button and the panel.
func _process_upgrade_tooltip(delta):
    if upgrade_tooltip_panel == null:
        return
    if not visible:
        _hide_upgrade_tooltip()
        return
    # The choice window owns the explanation while it is open: the tooltip must not
    # come back under the cursor and cover the list of variants.
    if upgrade_choice_popup != null and upgrade_choice_popup.visible:
        _hide_upgrade_tooltip()
        _upgrade_hover_timer = 0.0
        _upgrade_leave_timer = 0.0
        return
    var mouse_pos := get_viewport().get_mouse_position()
    # The content of the tooltip does not catch the mouse (mouse_filter = IGNORE), so
    # the hovering of the panel is given by its rectangle, and the cursor reaches the
    # rows with the group resources through it.
    var over_panel := upgrade_tooltip_panel.visible \
        and upgrade_tooltip_panel.get_global_rect().has_point(mouse_pos)
    if over_panel:
        _upgrade_leave_timer = 0.0
        # The cursor is on the panel (a group tooltip may be unfolded next to it) —
        # we keep it pinned so that it does not disappear under the cursor.
        _upgrade_tooltip_locked = true
        return
    var over_btn := _hovered_upgrade_btn != null and is_instance_valid(_hovered_upgrade_btn) \
        and _hovered_upgrade_btn.get_global_rect().has_point(mouse_pos)
    # A pinned panel is removed as soon as the cursor leaves it: otherwise it would hang
    # over the interface of the building until the window is closed.
    if _upgrade_tooltip_locked:
        if over_btn:
            return
        _upgrade_leave_timer += delta
        if _upgrade_leave_timer >= UPGRADE_TOOLTIP_LEAVE_GRACE:
            _hide_upgrade_tooltip()
        return
    if over_btn:
        _upgrade_leave_timer = 0.0
        _upgrade_hover_timer += delta
        if _upgrade_hover_timer >= UPGRADE_TOOLTIP_DELAY:
            _upgrade_hover_timer = 0.0
            if _fill_upgrade_tooltip_content(_hovered_upgrade_index):
                _show_upgrade_tooltip_panel(_hovered_upgrade_btn)
                _upgrade_tooltip_locked = true
                _upgrade_tooltip_index = _hovered_upgrade_index
        return
    # The cursor is over neither the button nor the panel.
    if upgrade_tooltip_panel.visible:
        _upgrade_leave_timer += delta
        if _upgrade_leave_timer >= UPGRADE_TOOLTIP_LEAVE_GRACE:
            _hide_upgrade_tooltip()
    else:
        _upgrade_hover_timer = 0.0

# Fills the content of the upgrade tooltip. With a single version it shows the cost
# of that version; with a branching upgrade it names no variant at all — the choice
# is made in the window that the button opens.
# Returns false if there is nothing to show.
func _fill_upgrade_tooltip_content(b_index: int) -> bool:
    # We clear the previous content (remove_child + queue_free — as in
    # ui_helpers.show_group_tooltip, so that the size is recalculated correctly).
    for child in upgrade_tooltip_content.get_children():
        upgrade_tooltip_content.remove_child(child)
        child.queue_free()

    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return false
    var targets: Array = CityData.get_available_building_upgrade_ids(b_index)
    if targets.is_empty():
        return false

    if targets.size() > 1:
        var title := Label.new()
        title.text = tr("Choose an upgrade")
        title.add_theme_font_size_override("font_size", 16)
        title.mouse_filter = Control.MOUSE_FILTER_IGNORE
        upgrade_tooltip_content.add_child(title)
        var hint := Label.new()
        hint.text = tr("Click to choose one of %d upgrades") % targets.size()
        hint.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
        upgrade_tooltip_content.add_child(hint)
        return true

    var upgrade_to := String(targets[0])
    var up_data: Dictionary = GameData.get_building_data(upgrade_to)
    if up_data.is_empty():
        return false
    upgrade_tooltip_content.add_child(_make_upgrade_details(upgrade_to, up_data))
    return true

# The rich content of one upgrade: the header "Upgrade to <icon> «Name»", the
# labour, the materials line by line ("<icon> Planks x8") and the additional_req
# condition. Used in the tooltip of the upgrade button.
func _make_upgrade_details(upgrade_to: String, up_data: Dictionary) -> VBoxContainer:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", 4)
    box.mouse_filter = Control.MOUSE_FILTER_IGNORE

    var header = HBoxContainer.new()
    header.add_theme_constant_override("separation", 6)
    header.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var header_label = Label.new()
    header_label.text = tr("Upgrade to")
    header_label.add_theme_font_size_override("font_size", 16)
    header_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    header.add_child(header_label)
    var icon_name = String(up_data.get("icon", ""))
    if not icon_name.is_empty():
        var tex = IconRegistry.get_texture(icon_name)
        if tex:
            var icon_rect = TextureRect.new()
            icon_rect.texture = tex
            icon_rect.custom_minimum_size = Vector2(24, 24)
            icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
            icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
            icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
            header.add_child(icon_rect)
    var name_label = Label.new()
    name_label.text = "«%s»" % up_data.get("name", upgrade_to)
    name_label.add_theme_font_size_override("font_size", 16)
    name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    header.add_child(name_label)
    box.add_child(header)

    # The labour — the same as for the actual upgrade (with the construction
    # modifier).
    var work_cost = int(ceil(float(up_data.get("work_cost", 0)) * MapHelpers.get_construction_cost_mult()))
    if work_cost > 0:
        var labor_label = Label.new()
        labor_label.text = tr("Work: %d") % work_cost
        labor_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        labor_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        box.add_child(labor_label)

    # The materials: a row "<icon> Name xN" for every resource of every batch of
    # additional_cost. The icons and the group references are given by
    # ui_helpers.make_resource_entry.
    if up_data.has("additional_cost"):
        var bundles = GameData.parse_additional_cost(up_data["additional_cost"])
        var products_data = _get_all_resources()
        for bundle in bundles:
            for res_id in bundle:
                box.add_child(ui_helpers.make_resource_entry(
                    res_id, products_data, int(bundle[res_id])))

    var additional_req = String(up_data.get("additional_req", ""))
    if additional_req != "":
        var req_label = Label.new()
        req_label.text = tr("Requirement: city access to fresh water") if additional_req == "running_water" else tr("Requirement: ") + additional_req
        req_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        req_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        box.add_child(req_label)

    return box

# The size, the position and the showing of the tooltip: under the button (as the
# popups of the recipe selection), with a shift inside the screen at the edges.
# keep_position — the redraw of an already pinned panel: the panel stays where it is,
# only its size is recalculated (the content may have grown). Otherwise the panel
# runs away from under the cursor and the sticking becomes impossible.
func _show_upgrade_tooltip_panel(btn: Button, keep_position: bool = false):
    upgrade_tooltip_content.reset_size()
    var content_min_size = upgrade_tooltip_content.get_minimum_size()
    var pad_left = 6
    var pad_top = 6
    var pad_right = 6
    var pad_bottom = 6
    upgrade_tooltip_content.position = Vector2(pad_left, pad_top)
    upgrade_tooltip_panel.size = content_min_size + Vector2(pad_left + pad_right, pad_top + pad_bottom)
    var viewport_size = get_viewport().get_visible_rect().size
    var pos: Vector2
    if keep_position and upgrade_tooltip_panel.visible:
        pos = upgrade_tooltip_panel.position
    else:
        var btn_rect = btn.get_global_rect()
        pos = btn_rect.position + Vector2(0, btn_rect.size.y + 4)
    pos.x = clampf(pos.x, 0.0, maxf(0.0, viewport_size.x - upgrade_tooltip_panel.size.x))
    pos.y = clampf(pos.y, 0.0, maxf(0.0, viewport_size.y - upgrade_tooltip_panel.size.y))
    upgrade_tooltip_panel.position = pos
    upgrade_tooltip_panel.show()

func _hide_upgrade_tooltip():
    _upgrade_tooltip_locked = false
    _upgrade_tooltip_index = -1
    _upgrade_leave_timer = 0.0
    if upgrade_tooltip_panel != null:
        upgrade_tooltip_panel.hide()

# Is the upgrade of this building waiting in the queue of the active pause?
func _is_upgrade_queued(b_index: int) -> bool:
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null or main_map.active_pause == null:
        return false
    return main_map.active_pause.has_pending_key("upgrade:" + str(b_index))

func _on_cancel_queued_upgrade_pressed(b_index: int):
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map == null or main_map.active_pause == null:
        return
    main_map.active_pause.cancel_by_key("upgrade:" + str(b_index))
    var city_ui = get_tree().root.find_child("CityUi", true, false)
    if city_ui and city_ui.has_method("set_message"):
        city_ui.set_message(tr("Upgrade cancelled"))
    _refresh()

# The handler of the "Upgrade" button: a single available version starts at once,
# several versions open the choice window.
func _on_upgrade_pressed(b_index: int, button = null):
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var targets: Array = CityData.get_available_building_upgrade_ids(b_index)
    if targets.is_empty():
        return
    if targets.size() > 1:
        if upgrade_choice_popup != null and upgrade_choice_popup.visible \
                and int(upgrade_choice_popup.get_meta("upgrade_choice_index", -1)) == b_index:
            _upgrade_choice_error = ""
            _close_popup(upgrade_choice_popup)
            return
        _upgrade_choice_error = ""
        if _open_upgrade_choice(b_index, targets, button):
            _hide_upgrade_tooltip()
        return
    _start_building_upgrade(b_index, String(targets[0]))

# Starts a chosen upgrade. On failure the reason is shown both in the HUD and in
# the choice window, because the message line of the city interface is covered by
# the details panel. Returns whether the upgrade started.
func _start_building_upgrade(b_index: int, upgrade_to: String) -> bool:
    var result = CityData.start_building_upgrade(b_index, upgrade_to)
    if not result.get("ok", false):
        var reason := String(result.get("reason", ""))
        _upgrade_choice_error = reason
        var city_ui = get_tree().root.find_child("CityUi", true, false)
        if city_ui and city_ui.has_method("set_message"):
            city_ui.set_message(reason)
        var main_map = get_tree().root.find_child("MainMap", true, false)
        if main_map and main_map.has_node("HUD"):
            var hud = main_map.get_node("HUD")
            if hud.has_method("show_message"):
                hud.show_message(reason, GameData.HUD_MESSAGE_IMPORTANT)
        return false
    _upgrade_choice_error = ""
    _upgrade_follow_id = upgrade_to
    # We hide the open popups before rebuilding the slots, so that they do not
    # refer to the elements being removed.
    for p in popups_list:
        if is_instance_valid(p) and p.visible:
            _close_popup(p)
    _hide_upgrade_tooltip()
    _refresh()
    return true

# Opens the small list of the available upgrades of one building. The list lives
# among the lists of the details panel, so Escape and a click outside close it in
# the same way as a recipe list.
func _open_upgrade_choice(b_index: int, targets: Array, button = null) -> bool:
    if targets.size() <= 1:
        return false
    if upgrade_choice_popup == null or not is_instance_valid(upgrade_choice_popup):
        upgrade_choice_popup = Panel.new()
        upgrade_choice_popup.z_index = LISTS_Z_INDEX + 10
        add_child(upgrade_choice_popup)
    upgrade_choice_popup.add_theme_stylebox_override("panel", UI_THEME.panel_inset())
    for child in upgrade_choice_popup.get_children():
        upgrade_choice_popup.remove_child(child)
        child.queue_free()

    var vbox := VBoxContainer.new()
    vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    vbox.add_theme_constant_override("separation", 6)
    var title := Label.new()
    title.text = tr("Choose an upgrade")
    title.add_theme_font_size_override("font_size", 18)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    vbox.add_child(title)
    var scroll := _wrap_popup_scroll(upgrade_choice_popup, vbox, 8)
    upgrade_choice_popup.set_meta("popup_scroll", scroll)
    upgrade_choice_popup.set_meta("upgrade_choice_index", b_index)

    for item in targets:
        var id := String(item)
        var data: Dictionary = GameData.get_building_data(id)
        if data.is_empty():
            continue
        var option := Button.new()
        option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        var content := _make_upgrade_option_content(id, data)
        content.set_anchors_preset(Control.PRESET_FULL_RECT)
        content.offset_left = 8
        content.offset_top = 6
        content.offset_right = -8
        content.offset_bottom = -6
        option.add_child(content)
        content.reset_size()
        var content_size := content.get_combined_minimum_size()
        option.custom_minimum_size = Vector2(maxf(240.0, content_size.x + 16.0),
                maxf(28.0, content_size.y + 12.0))
        option.set_meta("upgrade_choice_target", id)
        option.pressed.connect(_on_upgrade_choice_selected.bind(b_index, id))
        vbox.add_child(option)

    if _upgrade_choice_error != "":
        var error_label := Label.new()
        error_label.text = _upgrade_choice_error
        error_label.add_theme_color_override("font_color", UI_THEME.color("expense"))
        error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        error_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        error_label.set_meta("upgrade_choice_error", true)
        vbox.add_child(error_label)

    var cancel := Button.new()
    cancel.text = tr("Cancel")
    cancel.pressed.connect(_on_cancel_upgrade_choice)
    vbox.add_child(cancel)

    for p in popups_list:
        if is_instance_valid(p) and p != upgrade_choice_popup and p.visible:
            _close_popup(p)
    upgrade_choice_popup.custom_minimum_size.x = 300
    var opener: Control = button if button is Control and is_instance_valid(button) else null
    var pos := Vector2(200, 200)
    if opener != null:
        pos = opener.global_position + Vector2(0, opener.size.y)
    _fit_popup_size(upgrade_choice_popup, pos, opener)
    if opener != null:
        upgrade_choice_popup.set_meta("opener", opener)
    elif upgrade_choice_popup.has_meta("opener"):
        upgrade_choice_popup.remove_meta("opener")
    if not popups_list.has(upgrade_choice_popup):
        popups_list.append(upgrade_choice_popup)
    upgrade_choice_popup.show()
    open_popup = upgrade_choice_popup
    # A pinned tooltip would otherwise be rebuilt a moment later while the cursor
    # still stands on the button, and would cover the list.
    _on_upgrade_btn_unhovered()
    _hide_upgrade_tooltip()
    return true

# One row of the choice window: the name of the improved building, the labour, the
# materials and the requirement. Every label ignores the mouse so that a click on
# the row reaches the button underneath.
func _make_upgrade_option_content(upgrade_to: String, up_data: Dictionary) -> Control:
    var box := VBoxContainer.new()
    box.add_theme_constant_override("separation", 2)
    box.mouse_filter = Control.MOUSE_FILTER_IGNORE

    var head := HBoxContainer.new()
    head.add_theme_constant_override("separation", 6)
    head.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var icon_name := String(up_data.get("icon", ""))
    if not icon_name.is_empty():
        var tex = IconRegistry.get_texture(icon_name)
        if tex:
            var icon_rect := TextureRect.new()
            icon_rect.texture = tex
            icon_rect.custom_minimum_size = Vector2(24, 24)
            icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
            icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
            icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
            head.add_child(icon_rect)
    var name_label := Label.new()
    name_label.text = "«%s»" % up_data.get("name", upgrade_to)
    name_label.add_theme_font_size_override("font_size", 16)
    name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    head.add_child(name_label)
    box.add_child(head)

    var work_cost = int(ceil(float(up_data.get("work_cost", 0)) * MapHelpers.get_construction_cost_mult()))
    if work_cost > 0:
        var labor_label := Label.new()
        labor_label.text = tr("Work: %d") % work_cost
        labor_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        labor_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        box.add_child(labor_label)

    var materials: Array = []
    for bundle in GameData.parse_additional_cost(up_data.get("additional_cost", [])):
        for res_id in bundle:
            materials.append("%s ×%d" % [GameData.format_resource_name(String(res_id)), int(bundle[res_id])])
    if not materials.is_empty():
        var mat_label := Label.new()
        mat_label.text = tr("Materials") + ": " + ", ".join(materials)
        mat_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        mat_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        box.add_child(mat_label)

    var additional_req := String(up_data.get("additional_req", ""))
    if additional_req != "":
        var req_label := Label.new()
        req_label.text = tr("Requirement: city access to fresh water") if additional_req == "running_water" else tr("Requirement: ") + additional_req
        req_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        req_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        box.add_child(req_label)
    return box

# A choice that fails keeps the window open: the player sees the reason in it and
# can take another variant. A successful one closes it through _start_building_upgrade.
func _on_upgrade_choice_selected(b_index: int, upgrade_to: String):
    if _start_building_upgrade(b_index, upgrade_to):
        return
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var targets: Array = CityData.get_available_building_upgrade_ids(b_index)
    if targets.size() <= 1:
        _close_popup(upgrade_choice_popup)
        return
    var opener: Control = null
    if upgrade_choice_popup != null and is_instance_valid(upgrade_choice_popup) \
            and upgrade_choice_popup.has_meta("opener"):
        var candidate = upgrade_choice_popup.get_meta("opener")
        if candidate is Control and is_instance_valid(candidate):
            opener = candidate
    _open_upgrade_choice(b_index, targets, opener)

func _on_cancel_upgrade_choice():
    _upgrade_choice_error = ""
    _close_popup(upgrade_choice_popup)

func _close_upgrade_choice():
    _upgrade_choice_error = ""
    if upgrade_choice_popup != null and is_instance_valid(upgrade_choice_popup) \
            and upgrade_choice_popup.visible:
        _close_popup(upgrade_choice_popup)

func _on_slot_button_pressed(_b_index: int, _slot_idx: int, popup, button):
    # Pressing the button of an already open list closes it. _input() leaves the
    # opener out of the click-to-close rule so that the button's own handler
    # decides what the press does.
    if popup.visible:
        _close_popup(popup)
        return
    # We close the other open popups
    for p in popups_list:
        if is_instance_valid(p) and p != popup and p.visible:
            _close_popup(p)
    _fit_popup_size(popup, button.global_position + Vector2(0, button.size.y), button)
    popup.set_meta("opener", button)
    popup.show()
    open_popup = popup

# The size of a list follows its content, capped at the space between the given
# position and the lower edge of the screen: A Control does not derive its
# minimum from an anchored child the way a popup window does, so the content is
# measured here and written into the minimum size of the panel. On overflow the
# ScrollContainer inside shows a vertical scrollbar, whose width is reserved so
# that the recipe rows do not shrink under it. A list that does not fit to the
# right of its opener moves to the left side of it, the same rule the tooltips
# follow.
func _fit_popup_size(popup, pos: Vector2, opener: Control = null) -> void:
    # The counting starts from the width _refresh() gave the list, not from its
    # current minimum: otherwise the scrollbar allowance reserved here would be
    # added again on every next opening.
    var widest: float = popup.get_meta("popup_base_width") \
            if popup.has_meta("popup_base_width") else popup.custom_minimum_size.x
    var tallest: float = 0.0
    var scroll = popup.get_meta("popup_scroll") if popup.has_meta("popup_scroll") else null
    for child in popup.get_children():
        var content_node := child as Control
        if content_node == null:
            continue
        var insets := Vector2(content_node.offset_left - content_node.offset_right,
                content_node.offset_top - content_node.offset_bottom)
        # A ScrollContainer reports no minimum height of its content in the
        # scrollable axis, so the inner list of the popup is measured instead.
        var measured: Control = content_node
        if scroll != null and content_node == scroll:
            measured = content_node.get_child(0) as Control
        var content: Vector2 = measured.get_combined_minimum_size() + insets
        widest = maxf(widest, content.x)
        tallest = maxf(tallest, content.y)
    var available_height := maxf(0.0, get_viewport_rect().size.y - pos.y)
    if scroll != null and tallest > available_height:
        scroll.scroll_vertical = 0
        widest += POPUP_SCROLLBAR_WIDTH
        tallest = available_height
    popup.custom_minimum_size = Vector2(widest, tallest)
    popup.reset_size()
    var viewport_width := get_viewport_rect().size.x
    if pos.x + popup.size.x > viewport_width and opener != null:
        pos.x = opener.global_position.x - popup.size.x
    pos.x = clampf(pos.x, 0.0, maxf(0.0, viewport_width - popup.size.x))
    popup.global_position = pos

# Closing a list: the recipe lists stay in popup_map and are reused by _refresh(),
# the list of the additions is built anew on every opening and is freed on close.
func _close_popup(popup):
    if not is_instance_valid(popup):
        return
    popup.hide()
    if open_popup == popup:
        open_popup = null
    if popup.has_meta("extras_popup"):
        popup.queue_free()

# Escape belongs to an open list rather than to the interface under it. Returns whether
# the key was used. InputHandler asks the panel before its own rules: its node receives
# the key first, so a handler here would never run.
func close_open_popup() -> bool:
    var popup = open_popup
    if popup == null or not is_instance_valid(popup) or not popup.visible:
        return false
    _close_popup(popup)
    return true

func _on_craft_item_selected(b_index: int, slot_idx: int, craft_id: String, popup, button):
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var bld = CityData.city_built_buildings[b_index]
    var slots = bld.get("slots", [])
    if slot_idx < 0 or slot_idx >= slots.size():
        return
    if not CityData.can_assign_recipe_to_slot(
            craft_id, str(bld.get("id", building_id)), slot_idx, slots):
        return
    slots[slot_idx] = craft_id
    bld["slots"] = slots
    # The new recipe may have a different time (time) — the accumulated
    # progress of the slot is reset, so that the old crafting is not
    # "finished off".
    CityData.reset_slot_progress(b_index, slot_idx)
    if button != null:
        _update_slot_button(button, craft_id)
    # The list closes BEFORE the signal: _on_assignments_changed skips the rebuild
    # while a popup is open, and the row would keep the look of the previous recipe
    # (the "+1" mark of the additions, the progress bar of the old craft time).
    _close_popup(popup)
    if ui_helpers:
        ui_helpers.hide_group_tooltip()
    CityData.emit_signal("city_updated")

# Builds the content of the row: "[icon] Required resource [xN] -> [icon] Product
# [xN]"
# For the group resources (@...) it is a label with a tooltip.
# If the resources and the result are empty (the recipe "Empty"), we show the name
# of the recipe.
# Builds the contents of the recipe row. craft_resources may be a Dictionary
# (the classical form) or an Array (the alternative ingredients): both are
# normalized by GameData.craft_alternatives().
func _make_craft_content(craft_name: String, craft_resources, craft_result: Dictionary) -> HBoxContainer:
    var content = HBoxContainer.new()
    content.add_theme_constant_override("separation", 6)
    content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    content.mouse_filter = Control.MOUSE_FILTER_IGNORE

    # A recipe without resources and result (for example, "Empty") — we show only
    # the name
    if craft_resources.is_empty() and craft_result.is_empty():
        var empty_label = Label.new()
        empty_label.text = craft_name
        empty_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        content.add_child(empty_label)
        return content

    # The required resources in the normalized form: an array of OR-groups (see
    # the alternative ingredients in GameData). A group with one variant is drawn
    # as an ordinary ingredient; with several — the variants are separated by "/"
    # ("any of the listed is enough").
    var first_res = true
    for or_group in GameData.craft_alternatives({"resources": craft_resources}):
        if or_group.is_empty():
            continue
        if not first_res:
            var sep_label = Label.new()
            sep_label.text = "+"
            sep_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
            sep_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
            content.add_child(sep_label)
        first_res = false

        var first_variant = true
        for variant in or_group:
            if not first_variant:
                var or_label = Label.new()
                or_label.text = "/"
                or_label.add_theme_color_override("font_color", UI_THEME.color("warning").darkened(0.15))
                or_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
                content.add_child(or_label)
            first_variant = false

            # A group resource — a label with a tooltip (through the single helper).
            # We use MOUSE_FILTER_PASS, so that the hover shows the tooltip and the
            # click passes through to the parent button (the recipe selection).
            content.add_child(ui_helpers.make_resource_entry(str(variant.get("key", "")), _get_all_resources(), -1, "x", RECIPE_ICON_SIZE))
            var amount = int(variant.get("amount", 0))
            if amount >= 1:
                var amount_label = Label.new()
                amount_label.text = "x%d" % amount
                amount_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
                amount_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
                content.add_child(amount_label)

    # The arrow
    if not craft_resources.is_empty() and not craft_result.is_empty():
        var arrow_label = Label.new()
        arrow_label.text = "->"
        arrow_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        arrow_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        content.add_child(arrow_label)

    # The producible products
    var first_prod = true
    for prod_id in craft_result:
        if not first_prod:
            var sep_label = Label.new()
            sep_label.text = ","
            sep_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
            sep_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
            content.add_child(sep_label)
        first_prod = false

        var pdata = products.get(prod_id, {})
        var icon_name = pdata.get("icon", "")
        var tex = _get_icon_texture(icon_name)
        if tex:
            var icon_rect = TextureRect.new()
            icon_rect.texture = tex
            icon_rect.custom_minimum_size = Vector2(RECIPE_ICON_SIZE, RECIPE_ICON_SIZE)
            icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
            icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
            icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
            content.add_child(icon_rect)
        var prod_label = Label.new()
        prod_label.text = GameData.get_product_name(prod_id)
        prod_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
        content.add_child(prod_label)
        var amount = craft_result[prod_id]
        if amount >= 1:
            var amount_label = Label.new()
            amount_label.text = "x%d" % amount
            amount_label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
            amount_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
            content.add_child(amount_label)

    return content

# The human-readable name of a recipe by its id (for the tooltips; an unknown id is
# left as is). A recipe with additional ingredients gets the generated name, which carries
# them: "Gold Jewelry (+Lazurite, Pearl)". The tooltip and the label of the slot button must
# speak the same name, so both take it from the same lookup — including the brand good, whose
# name carries the city instead of the recipe.
func _get_craft_name(craft_id: String) -> String:
    var recipe := GameData.get_craft(craft_id)
    if recipe.is_empty():
        return craft_id
    var display_name := GameData.get_craft_display_name(recipe)
    return display_name if not display_name.is_empty() else craft_id

# Updates the content of the recipe selection button: the icons are drawn next to
# the products, and not at the left edge.
#
# A recipe with an additional ingredient shows the RESULT alone: the generated name already
# carries the addition, while the full ingredient row would widen the panel with every
# attached good. The ingredients of such a recipe are visible in the list of the recipes.
func _update_slot_button(button, craft_id: String):
    var recipe := GameData.get_craft(craft_id)
    var craft_name: String = GameData.get_craft_display_name(recipe)
    var craft_resources = recipe.get("resources", {})
    # display_result — a UI hint for the "non-material" outputs
    # (science and the future pseudo-resources): it is not read by the mechanics.
    var craft_result: Dictionary = recipe.get("display_result", recipe.get("result", {}))
    if not recipe.get("extras", []).is_empty():
        craft_resources = {}
    # We remove the old content of the button
    for child in button.get_children():
        child.queue_free()
    var content = _make_craft_content(craft_name, craft_resources, craft_result)
    content.set_anchors_preset(Control.PRESET_FULL_RECT)
    content.offset_left = 8
    content.offset_right = -8
    # We pass the minimum size of the content to the button, so that a long
    # recipe is taken into account by the parent row when the width of the panel
    # is calculated, and so that the row grows as tall as its icons: the content
    # is anchored to the button, so the button does not learn its height on its
    # own.
    button.custom_minimum_size.x = content.get_minimum_size().x + 16
    button.custom_minimum_size.y = maxf(content.get_minimum_size().y, RECIPE_ICON_SIZE) + 6
    button.add_child(content)

func _input(event: InputEvent):
    if not visible:
        return
    if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
        open_popup = null
        for p in popups_list:
            if is_instance_valid(p) and p.visible:
                open_popup = p
                break
        if open_popup != null:
            # A click anywhere but on the list closes the list and leaves the panel open.
            # The button that opened the list is left out: its handler shows the list again
            # on the same click, so closing it here would only make the list blink.
            var click: Vector2 = event.global_position
            var opener = null
            if open_popup.has_meta("opener"):
                opener = open_popup.get_meta("opener")
            var on_opener: bool = opener != null and is_instance_valid(opener) \
                    and opener.get_global_rect().has_point(click)
            if not open_popup.get_global_rect().has_point(click) and not on_opener:
                _close_popup(open_popup)
                get_viewport().set_input_as_handled()
            return
        # A click outside the panel (on the dimming) closes it
        if not panel.get_global_rect().has_point(event.global_position):
            if ui_helpers:
                ui_helpers.hide_group_tooltip()
            hide()
            get_viewport().set_input_as_handled()

func _get_icon_texture(icon_file: String) -> Texture2D:
    return IconRegistry.get_texture(icon_file)

func _on_close_pressed():
    if ui_helpers:
        ui_helpers.hide_group_tooltip()
    _hide_upgrade_tooltip()
    hide()

# --- THE ADDITIONAL INGREDIENTS OF A RECIPE ---
#
# The radio buttons of one kind. A recipe accepts one good of EACH declared kind, so every kind
# has its own ButtonGroup and its own "No addition" radio: picking a good puts it into the recipe
# id of the slot ("wool_clothes" -> "wool_clothes+woad+baleen"), replacing the previous pick of
# that kind, and the slot starts the cycle from scratch — the same rule as a change of the recipe
# itself. Goods whose technology is not researched yet stay in the list, disabled, with the
# required technology in the tooltip: the player sees what the recipe can take and can plan
# research (see _extra_item_selectable / _extra_item_tooltip). The list closes on "Done", on a
# second press of "+", on Escape, or on a click outside it.
func _extra_options_for(recipe_id: String) -> Array:
    return GameData.get_recipe_extra_options(recipe_id)

# The technology that opens this addition, if any.
func _extra_item_locked(item: Dictionary) -> bool:
    var tech := str(item.get("unlock_tech", ""))
    return not tech.is_empty() and not CityData.is_tech_unlocked(tech)

# A locked good cannot be picked, except the one already in the slot — otherwise the player could
# not take it back and the kind's radio group would be stuck with it.
func _extra_item_selectable(item: Dictionary, chosen: Array) -> bool:
    if _extra_item_locked(item):
        return str(item.get("product", "")) in chosen
    return bool(item.get("selectable", true))

# The tooltip of an addition: the stock, plus the technology needed to unlock it when it is
# still locked. Showing the requirement turns the disabled row into a hint for planning research.
func _extra_item_tooltip(item: Dictionary) -> String:
    var tip := _extra_stock_tooltip(int(item.get("in_stock", 0)))
    var tech := str(item.get("unlock_tech", ""))
    if not tech.is_empty() and not CityData.is_tech_unlocked(tech):
        tip = (tr("Requires research: %s") % CityData.get_tech_name(tech)) + " — " + tip
    return tip

# The chosen good of one kind, or "" when the kind has no addition yet.
func _chosen_extra_of_kind(group: Dictionary, chosen: Array) -> String:
    for item in group.get("items", []):
        var product_id := str(item["product"])
        if product_id in chosen:
            return product_id
    return ""

# "+" — nothing chosen, "+N" — the number of kinds with an addition attached.
func _extras_button_text(recipe_id: String) -> String:
    var extras: Array = GameData.parse_generated_id(recipe_id).get("extras", [])
    if extras.is_empty():
        return "+"
    return "+%d" % extras.size()

# The open list of additions of one slot, or null. Identified by the slot, not by open_popup:
# _input() sets open_popup to the first visible list, which may be a recipe list of another slot.
func _find_open_extras_popup(b_index: int, slot_idx: int):
    for p in popups_list:
        if not is_instance_valid(p) or not p.visible or not p.has_meta("extras_popup"):
            continue
        var slot_ref: Array = p.get_meta("extras_slot", [])
        if slot_ref.size() == 2 and int(slot_ref[0]) == b_index and int(slot_ref[1]) == slot_idx:
            return p
    return null

func _on_extras_pressed(b_index: int, slot_idx: int, recipe_button, extras_button):
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var slots: Array = CityData.city_built_buildings[b_index].get("slots", [])
    if slot_idx < 0 or slot_idx >= slots.size():
        return
    # Pressing "+" again closes the open list of this slot — the same toggle as the recipe list
    # (_on_slot_button_pressed). A press on the opener is left out of the click-to-close rule of
    # _input(), so this handler decides what the press does.
    var open_extras = _find_open_extras_popup(b_index, slot_idx)
    if open_extras != null:
        _close_popup(open_extras)
        return
    var recipe_id := str(slots[slot_idx])
    var groups := _extra_options_for(recipe_id)
    if groups.is_empty():
        return
    var chosen: Array = GameData.parse_generated_id(recipe_id).get("extras", [])

    for p in popups_list:
        if is_instance_valid(p) and p.visible:
            _close_popup(p)

    var popup := Panel.new()
    popup.z_index = LISTS_Z_INDEX
    popup.add_theme_stylebox_override("panel", UI_THEME.panel_inset())
    popup.set_meta("extras_popup", true)
    # The slot the list was opened for: the amounts of the goods are refreshed from it on
    # every tick of the simulation without rebuilding the list.
    popup.set_meta("extras_slot", [b_index, slot_idx])
    add_child(popup)
    var vbox := VBoxContainer.new()
    vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    vbox.add_theme_constant_override("separation", 2)
    var scroll := _wrap_popup_scroll(popup, vbox, 8)
    popup.set_meta("popup_scroll", scroll)

    # An explicit confirmation button at the top: the picks take effect on each radio press,
    # so "Done" just closes the list. "+" and Escape close it too.
    var done_row := HBoxContainer.new()
    var done_spacer := Label.new()
    done_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    done_row.add_child(done_spacer)
    var done_btn := Button.new()
    done_btn.text = tr("Done")
    done_btn.tooltip_text = tr("Close")
    done_btn.pressed.connect(_close_popup.bind(popup))
    done_row.add_child(done_btn)
    vbox.add_child(done_row)

    for group in groups:
        var kind_id := str(group["kind"])
        var chosen_for_kind := _chosen_extra_of_kind(group, chosen)
        # One ButtonGroup per kind: a good replaces the previous pick of the SAME kind, while
        # picks of other kinds stay. allow_unpress = false — the "No addition" radio is what takes
        # the choice of this kind back.
        var buttons := ButtonGroup.new()
        buttons.allow_unpress = false

        var header := Label.new()
        header.text = str(group["name"])
        header.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        vbox.add_child(header)

        var none_radio := _make_extra_radio(buttons, tr("No addition"), "", "", "", true,
                chosen_for_kind.is_empty())
        none_radio.toggled.connect(_on_extra_toggled.bind(b_index, slot_idx, kind_id, "",
                recipe_button, extras_button))
        vbox.add_child(none_radio)

        var grid := GridContainer.new()
        grid.columns = 2
        grid.add_theme_constant_override("h_separation", 10)
        vbox.add_child(grid)
        for item in group["items"]:
            var product_id := str(item["product"])
            # A good that is locked by technology or missing from the warehouse cannot be chosen
            # (an addition already in the slot stays clickable, or it could not be unchosen).
            var radio := _make_extra_radio(buttons, str(item["name"]), product_id,
                    str(item.get("icon", "")), _extra_item_tooltip(item),
                    _extra_item_selectable(item, chosen), product_id == chosen_for_kind)
            radio.toggled.connect(_on_extra_toggled.bind(b_index, slot_idx, kind_id,
                    product_id, recipe_button, extras_button))
            grid.add_child(radio)

    popups_list.append(popup)
    _fit_popup_size(popup, extras_button.global_position + Vector2(0, extras_button.size.y),
            extras_button)
    popup.set_meta("opener", extras_button)
    popup.show()
    open_popup = popup

# One radio of the addition list. The state is set BEFORE the connection: assigning
# button_pressed emits toggled, and a listener would rewrite the slot right while the popup is
# being built. An empty product_id is the "no addition" row, which carries no stock of its own.
func _make_extra_radio(buttons: ButtonGroup, label: String, product_id: String, icon_file: String,
        tooltip: String, selectable: bool, is_chosen: bool) -> CheckBox:
    var radio: CheckBox = EXTRAS_RADIO.new()
    radio.button_group = buttons
    radio.text = label
    radio.focus_mode = Control.FOCUS_NONE
    var tex := _get_icon_texture(icon_file)
    if tex:
        radio.icon = tex
        radio.add_theme_constant_override("icon_max_width", 20)
    radio.button_pressed = is_chosen
    radio.disabled = not selectable
    if not product_id.is_empty():
        radio.set_meta("extra_product", product_id)
        radio.set_tooltip_amount(tooltip)
    return radio

func _extra_stock_tooltip(in_stock: int) -> String:
    return tr("In storage: %d") % in_stock if in_stock > 0 else tr("Not in storage")

# The warehouse changes on every tick of the simulation, and the window is built once: the
# amounts and the availability of the goods are refreshed in place, the window is not rebuilt
# (a rebuild would close it under the cursor).
func _refresh_extras_popup():
    var popup = open_popup
    if not is_instance_valid(popup) or not popup.has_meta("extras_slot"):
        return
    var slot_ref: Array = popup.get_meta("extras_slot")
    var b_index := int(slot_ref[0])
    var slot_idx := int(slot_ref[1])
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var slots: Array = CityData.city_built_buildings[b_index].get("slots", [])
    if slot_idx < 0 or slot_idx >= slots.size():
        return
    var chosen: Array = GameData.parse_generated_id(str(slots[slot_idx])).get("extras", [])
    var fresh := {}
    for group in _extra_options_for(str(slots[slot_idx])):
        for item in group.get("items", []):
            fresh[str(item["product"])] = item
    for radio in popup.find_children("*", "CheckBox", true, false):
        var product_id := str(radio.get_meta("extra_product", ""))
        if not fresh.has(product_id):
            continue
        var item: Dictionary = fresh[product_id]
        radio.disabled = not _extra_item_selectable(item, chosen)
        radio.set_tooltip_amount(_extra_item_tooltip(item))

# Only the radio that has just been pressed writes the slot: the one that loses the choice emits
# toggled(false) in the same click, and it says nothing about what the slot should hold.
func _on_extra_toggled(pressed: bool, b_index: int, slot_idx: int, kind_id: String,
        extra_id: String, recipe_button, extras_button):
    if not pressed:
        return
    if b_index < 0 or b_index >= CityData.city_built_buildings.size():
        return
    var bld: Dictionary = CityData.city_built_buildings[b_index]
    var slots: Array = bld.get("slots", [])
    if slot_idx < 0 or slot_idx >= slots.size():
        return
    var parsed := GameData.parse_generated_id(str(slots[slot_idx]))
    var base_id := str(parsed.get("base", slots[slot_idx]))
    var extras: Array = parsed.get("extras", []).duplicate()
    # Replace the pick of this kind only; an empty extra_id is its "No addition" radio.
    var kept: Array = []
    for e in extras:
        if str(GameData.craft_extras.get(str(e), {}).get("kind", "")) != kind_id:
            kept.append(e)
    if not extra_id.is_empty():
        kept.append(extra_id)
    var new_id := GameData.make_generated_id(base_id, kept)
    if new_id == str(slots[slot_idx]):
        return
    slots[slot_idx] = new_id
    bld["slots"] = slots
    # The new ingredient changes the recipe — the accumulated progress of the slot is dropped,
    # exactly as on a change of the recipe itself.
    CityData.reset_slot_progress(b_index, slot_idx)
    # The row may already have been rebuilt (the panel refreshes on every change of the state):
    # the slot itself is updated anyway, only the look of the row is lost with the button.
    if is_instance_valid(recipe_button):
        _update_slot_button(recipe_button, new_id)
    if is_instance_valid(extras_button):
        extras_button.text = _extras_button_text(new_id)
    CityData.emit_signal("city_updated")

# Returns the merged dictionary of all the resources (the raw materials + the goods)
func _get_all_resources() -> Dictionary:
    var all = {}
    for key in raw_resources:
        all[key] = raw_resources[key]
    for key in products:
        all[key] = products[key]
    return all

# Returns the icon name of a resource (from the goods or from the raw materials)
func _get_resource_icon(res_id: String) -> String:
    if products.has(res_id):
        return products[res_id].get("icon", "")
    if raw_resources.has(res_id):
        return raw_resources[res_id].get("icon", "")
    return ""

# Returns the human-readable name of a resource (from the goods or from the raw materials)
func _get_resource_name(res_id: String) -> String:
    return GameData.get_product_name(res_id)

# tech_popup.gd
# A window that appears after the completion of a technology research.
# It shows the technology name, the list of added features (description)
# and a historical note (flavor). Buttons: "OK" and
# "Go to the technology list".
#
# The window works also when get_tree().paused == true (PROCESS_MODE_ALWAYS),
# so that the player cannot interact with the map while the popup is open.
extends Control

const UI_THEME = preload("res://scripts/ui_theme.gd")
const UiHelpers = preload("res://scripts/ui_helpers.gd")

const PANEL_MIN_SIZE := Vector2(620, 520)
const CANVAS_MARGIN := 12.0

var _ui_helpers: UiHelpers

var center: CenterContainer
var panel: Panel
var title_label: Label
var description_label: RichTextLabel
var flavor_label: RichTextLabel
var techs_btn: Button   # "Go to the technology list" — hidden if the player is already there
# The labels that do not depend on the researched technology: they keep references
# so that we can put them back on the new language (see _apply_static_text).
var desc_title: Label
var flavor_title: Label
var ok_btn: Button
# What is currently shown in the window — needed to rebuild it on a language change.
var _current_tech_id: String = ""
var _current_found_resources: Array = []

signal go_to_technologies()

func _ready():
    process_mode = Node.PROCESS_MODE_ALWAYS
    _ui_helpers = UiHelpers.new()

    var dim := Scrim.new()
    dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(dim)

    center = CenterContainer.new()
    center.set_anchors_preset(Control.PRESET_FULL_RECT)
    add_child(center)

    panel = Panel.new()
    # The dimensions — min. The Panel will grow in height if there is much content,
    # but it will never shrink below these values. 620×520 leaves room for a long
    # title and a typical flavor text without scrolling.
    panel.custom_minimum_size = PANEL_MIN_SIZE
    center.add_child(panel)

    var vbox = VBoxContainer.new()
    vbox.set_anchors_preset(Control.PRESET_FULL_RECT)
    vbox.offset_left = 24
    vbox.offset_top = 24
    vbox.offset_right = -24
    vbox.offset_bottom = -24
    vbox.add_theme_constant_override("separation", 10)
    panel.add_child(vbox)

    title_label = Label.new()
    title_label.add_theme_font_size_override("font_size", 22)
    title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    vbox.add_child(title_label)

    # We wrap the long text (description + flavor + resources) in a
    # ScrollContainer with size_flags_vertical = EXPAND_FILL: it will take all
    # the free space between the heading and the buttons, and if there is more
    # content than fits — a vertical scroll will appear inside. The buttons
    # are always pressed to the bottom and do not get out.
    var scroll = ScrollContainer.new()
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    vbox.add_child(scroll)

    var scroll_body = VBoxContainer.new()
    scroll_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll_body.add_theme_constant_override("separation", 10)
    scroll.add_child(scroll_body)

    var desc_title_local = Label.new()
    desc_title = desc_title_local
    scroll_body.add_child(desc_title)

    description_label = _ui_helpers.make_entity_link_text("", _on_entity_link_clicked)
    description_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    # A fixed minimum width keeps the wrap height from being computed at ~0 px
    # (which would make the label report an enormous minimum height to the scroll).
    description_label.custom_minimum_size = Vector2(420, 0)
    scroll_body.add_child(description_label)

    var flavor_title_local = Label.new()
    flavor_title = flavor_title_local
    scroll_body.add_child(flavor_title)

    flavor_label = _ui_helpers.make_entity_link_text("", _on_entity_link_clicked)
    flavor_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    flavor_label.custom_minimum_size = Vector2(420, 0)
    scroll_body.add_child(flavor_label)

    var buttons = HBoxContainer.new()
    buttons.alignment = BoxContainer.ALIGNMENT_CENTER
    buttons.add_theme_constant_override("separation", 16)
    vbox.add_child(buttons)

    var ok_btn_local = Button.new()
    ok_btn = ok_btn_local
    ok_btn.custom_minimum_size = Vector2(140, 36)
    ok_btn.pressed.connect(_on_ok_pressed)
    buttons.add_child(ok_btn)

    var techs_btn_local = Button.new()
    techs_btn = techs_btn_local  # we save the reference for the conditional hiding
    techs_btn.custom_minimum_size = Vector2(260, 36)
    techs_btn.pressed.connect(_on_techs_pressed)
    buttons.add_child(techs_btn)

    _apply_theme_colors()
    _apply_static_text()
    # The colours of the window are per-node overrides, which win over the project theme:
    # a new palette has to be written into the same nodes by hand.
    ThemeManager.theme_applied.connect(_apply_theme_colors)

# The surface and the text colours of the window, one place for the build and for every
# later palette.
func _apply_theme_colors() -> void:
    panel.add_theme_stylebox_override("panel", UI_THEME.window_plate())
    title_label.add_theme_color_override("font_color", UI_THEME.color("income").lightened(0.35))
    desc_title.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    flavor_title.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    flavor_label.add_theme_color_override("default_color", UI_THEME.color("text_muted"))

# The window labels that do not depend on the technology. They are set once on creation and
# once more on a language change: the nodes built in code are not translated by Godot itself.
func _apply_static_text():
    if desc_title:
        desc_title.text = tr("What the technology gives:")
    if flavor_title:
        flavor_title.text = tr("Historical background:")
    if ok_btn:
        ok_btn.text = tr("OK")
    if techs_btn:
        techs_btn.text = tr("Go to the technology list")

# Rebuilds the window on the new language. Called from LocalizationManager
# (see main_map._on_locale_changed); it does nothing on a hidden window.
func refresh() -> void:
    _apply_static_text()
    if visible and not _current_tech_id.is_empty():
        show_tech(_current_tech_id, _current_found_resources)

func show_tech(tech_id: String, found_resources: Array = []):
    var tech_data = null
    for t in GameData.technologies:
        if t["id"] == tech_id:
            tech_data = t
            break
    if tech_data == null:
        return

    # We remember what is shown: on this basis the window is rebuilt on a language change.
    _current_tech_id = tech_id
    _current_found_resources = found_resources

    title_label.text = tr("Technology researched: %s") % tech_data.get("name", tech_id)
    _ui_helpers.set_entity_link_text(description_label,
            str(tech_data.get("description", tr("No description."))))
    _ui_helpers.set_entity_link_text(flavor_label, str(tech_data.get("flavor", "")))

    # If the player is already on the Technologies tab — the "Go to the technology
    # list" button is meaningless, we hide it.
    if techs_btn:
        var main_map = get_tree().root.find_child("MainMap", true, false)
        var already_on_tab: bool = false
        if main_map and main_map.city_ui and main_map.city_ui.visible \
                and main_map.city_ui.active_tab == "technologies":
            already_on_tab = true
        techs_btn.visible = not already_on_tab

    # The window is placed on the canvas, and the plate is centred in the part the
    # control panel of the hex leaves free, so the panel stays readable while the
    # world is stopped (see _place_panel).
    _place_panel()
    show()

# The plate is centred in the part of the canvas the control panel of the hex leaves
# free. At a large interface size the canvas is smaller than the design size of the
# plate, so the plate gives up size and the list scrolls.
func _place_panel() -> void:
    UiHelpers.place_centered_over_panel(self, center, panel, PANEL_MIN_SIZE, CANVAS_MARGIN)

func _on_entity_link_clicked(section: String, id: String) -> void:
    hide()
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map != null and main_map.has_method("open_encyclopedia_from_map"):
        main_map.open_encyclopedia_from_map(section, id)
    _close_and_resume()

func _on_ok_pressed():
    hide()
    _close_and_resume()

func _close_and_resume() -> void:
    # The flag belongs to the map: a menu, the active pause or an era offer may still
    # be holding the world stopped when this window closes.
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map != null and main_map.has_method("apply_pause_state"):
        main_map.apply_pause_state()
    else:
        get_tree().paused = false

func _on_techs_pressed():
    hide()
    emit_signal("go_to_technologies")

func _input(event):
    # We handle ESC only when the popup is open.
    # Otherwise a hidden popup intercepts ESC and breaks the pause/settings menu.
    if not is_visible_in_tree():
        return
    if event.is_action_pressed("ui_cancel"):
        _on_ok_pressed()
        get_viewport().set_input_as_handled()

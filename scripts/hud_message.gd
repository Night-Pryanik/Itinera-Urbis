@tool
extends Panel

# The bounds of the "HUD message display time" setting (the Interface tab of the settings
# menu). set_message_duration() clamps to them, so a hand-edited user://settings.cfg cannot
# make a message flash out or stay forever.
const MIN_MESSAGE_DURATION := 1.0
const MAX_MESSAGE_DURATION := 30.0

enum MessageType { NORMAL, IMPORTANT }

# Messages are shown as round icon buttons in a grid to the right of the HUD panel,
# under the status bar. When the available width runs out, later buttons continue
# on the next row. Every message gets its own button and timer. A type from
# data/messages.json replaces the generic icon, so the event is recognizable
# without opening the tooltip.
const MESSAGE_ICON := "additional_info.png"
const MESSAGE_ICON_PATH := "res://icons/additional_info.png"
const BUTTON_SIZE := 64.0
const BUTTON_GAP := 6.0
const ICON_MARGIN := 12.0
const TRAY_GAP := 8.0
const SHIFT_DURATION := 0.18

# The buttons pulse in the last seconds before disappearing, drawing attention to a
# message that is about to leave the screen.
const BLINK_LEAD := 5.0
const BLINK_PERIOD := 0.5
const BLINK_MIN_ALPHA := 0.35

const UI_THEME = preload("res://scripts/ui_theme.gd")

var message_duration: float = 15.0
var hud_original_size: Vector2

# The row of message buttons. It is anchored to the right edge of the panel, so it follows
# the HUD when the treasury or the era label changes the width of the panel.
var _tray: Control = null

# The active messages, oldest first: {"button": Button, "text": String, "age": float, "tween": Tween}.
var _messages: Array[Dictionary] = []

# The journal of the important messages (see journal.gd). Every message passes through
# show_message(), so the copy is made here: a caller reports its message once and never
# has to remember to push the same text into the history as well. The dot on the
# journal button follows the unread count of the same node.
var journal: Node = null

func _ready():
    var vbox = $VBoxContainer
    hud_original_size = size
    if not Engine.is_editor_hint():
        # The treasury row changes width with the balance and reflows a frame later.
        # Refit the panel in that same frame: a container taller than the panel
        # would otherwise grow upwards and push its first row above the screen.
        vbox.minimum_size_changed.connect(_fit_size)
        _build_tray()
    # The width adapts to the contents immediately: the "Treasury" line has become
    # longer ("Treasury: N [+X≈ / -Y≈]"), while the HUD in the scene has a fixed 184 px.
    _fit_size()

# The dimensions of the HUD contents. The container is vertical: the heights of the
# children add up (plus a 4 px gap), and the width is the MAXIMUM of the children widths,
# not the sum (otherwise the panel would inflate fourfold). The width must be not less
# than the original one (the "City"/"Growth" buttons), the height — as before, the maximum
# of the contents and the original one.
func _content_size() -> Vector2:
    var vbox = $VBoxContainer
    var content := Vector2.ZERO
    for child in vbox.get_children():
        if not child.visible:
            continue
        var child_min: Vector2 = child.get_combined_minimum_size()
        content.x = maxf(content.x, child_min.x)
        content.y += child_min.y + 4
    return content

# Fits the panel size to the contents. In the editor we do not touch the size: the
# label text is set only during the game, and a size change of a @tool script in
# the editor would be saved into the scene.
func _fit_size() -> void:
    if Engine.is_editor_hint():
        return
    var content := _content_size()
    size = Vector2(
        maxf(content.x, hud_original_size.x),
        maxf(content.y, hud_original_size.y)
    )

func _build_tray() -> void:
    if _tray != null and is_instance_valid(_tray):
        return
    _tray = Control.new()
    _tray.name = "MessageTray"
    _tray.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _tray.anchor_left = 1.0
    _tray.anchor_right = 1.0
    _tray.offset_left = TRAY_GAP
    _tray.offset_right = TRAY_GAP
    _tray.offset_top = 0.0
    _tray.offset_bottom = BUTTON_SIZE
    add_child(_tray)
    get_viewport().size_changed.connect(_on_viewport_resized)

func _on_viewport_resized() -> void:
    _relayout(false)

func _layout_columns_for_available_width(available_width: float) -> int:
    return maxi(1, int(floor((available_width + BUTTON_GAP) / (BUTTON_SIZE + BUTTON_GAP))))

func _layout_columns() -> int:
    if _tray == null or not is_instance_valid(_tray):
        return 1
    var viewport_right := get_viewport().get_visible_rect().end.x
    var available_width := viewport_right - _tray.get_global_rect().position.x
    return _layout_columns_for_available_width(available_width)

func _target_position_for_index(index: int, columns: int) -> Vector2:
    var column := index % maxi(1, columns)
    var row := index / maxi(1, columns)
    return Vector2(
        float(column) * (BUTTON_SIZE + BUTTON_GAP),
        float(row) * (BUTTON_SIZE + BUTTON_GAP)
    )

func _target_position(index: int) -> Vector2:
    var columns := _layout_columns()
    return _target_position_for_index(index, columns)

func _fit_tray_height() -> void:
    if _tray == null or not is_instance_valid(_tray) or _messages.is_empty():
        _tray.offset_bottom = BUTTON_SIZE if _tray != null else 0.0
        return
    var columns := _layout_columns()
    var row_count := int(ceil(float(_messages.size()) / float(columns)))
    _tray.offset_bottom = float(row_count) * BUTTON_SIZE \
            + float(maxi(0, row_count - 1)) * BUTTON_GAP

func _message_icon_texture(icon_name: String = MESSAGE_ICON) -> Texture2D:
    var name_to_load := icon_name if not icon_name.is_empty() else MESSAGE_ICON
    var tree := Engine.get_main_loop() as SceneTree
    if tree != null and tree.root != null:
        var registry := tree.root.get_node_or_null("IconRegistry")
        if registry != null and registry.has_method("get_texture"):
            var tex: Texture2D = registry.get_texture(name_to_load)
            if tex != null:
                return tex
    if name_to_load == MESSAGE_ICON:
        return load(MESSAGE_ICON_PATH) as Texture2D
    return null

func _round_style(fill: Color, border: Color) -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = fill
    style.border_color = border
    style.set_border_width_all(1)
    style.set_corner_radius_all(int(BUTTON_SIZE * 0.5))
    style.content_margin_left = 0.0
    style.content_margin_right = 0.0
    style.content_margin_top = 0.0
    style.content_margin_bottom = 0.0
    return style

func _apply_button_style(button: Button) -> void:
    var border: Color = UI_THEME.color("control_border")
    button.add_theme_stylebox_override("normal", _round_style(UI_THEME.color("control_bg"), border))
    button.add_theme_stylebox_override("hover", _round_style(UI_THEME.color("control_hover"), border))
    button.add_theme_stylebox_override("pressed", _round_style(UI_THEME.color("control_pressed"), border))
    button.add_theme_stylebox_override("focus", _round_style(UI_THEME.color("control_bg"), UI_THEME.color("focus_border")))

func _make_message_button(text: String, icon_name: String) -> Button:
    var button := Button.new()
    button.name = "MessageButton"
    button.custom_minimum_size = Vector2(BUTTON_SIZE, BUTTON_SIZE)
    button.size = Vector2(BUTTON_SIZE, BUTTON_SIZE)
    button.focus_mode = Control.FOCUS_NONE
    _apply_button_style(button)

    var icon := TextureRect.new()
    icon.name = "Icon"
    icon.texture = _message_icon_texture(icon_name)
    icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
    button.add_child(icon)
    icon.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    icon.offset_left = ICON_MARGIN
    icon.offset_top = ICON_MARGIN
    icon.offset_right = -ICON_MARGIN
    icon.offset_bottom = -ICON_MARGIN

    WrappedTooltip.attach(button, text)
    return button

func _target_x(index: int) -> float:
    return _target_position(index).x

func _game_data() -> Node:
    var tree := Engine.get_main_loop() as SceneTree
    if tree != null and tree.root != null:
        return tree.root.get_node_or_null("GameData")
    return null

# The ordinary calls keep working: without a type id the message keeps the generic icon.
# A typed call carries the id into the icon lookup and into the journal record.
func show_message(text: String, type: MessageType = MessageType.NORMAL,
        type_id: String = "", context: Dictionary = {}):
    if text.strip_edges().is_empty():
        return
    var icon_name := MESSAGE_ICON
    var gd := _game_data()
    if gd != null and not type_id.is_empty() and gd.has_method("message_icon"):
        var resolved := str(gd.message_icon(type_id, context))
        if not resolved.is_empty():
            icon_name = resolved
    # Only the important messages are worth keeping: the ordinary ones report routine
    # actions (a road built, a road cancelled) and would bury the journal under noise.
    if type == MessageType.IMPORTANT and journal != null:
        journal.add_message(text, type_id, icon_name)
    _build_tray()
    if _tray == null:
        return
    var button := _make_message_button(text, icon_name)
    _tray.add_child(button)
    var entry := {
        "button": button, "text": text, "type_id": type_id,
        "age": 0.0, "tween": null, "blink_tween": null,
    }
    button.gui_input.connect(_on_message_button_gui_input.bind(entry))
    _messages.append(entry)
    _relayout(false)
    _update_blink(entry)

# A caller that wants the registry to own the text and the importance uses this entry point.
# The template is already localized by the data loader; args only substitute the numbers.
func show_message_type(type_id: String, args: Array = [], context: Dictionary = {}) -> void:
    var gd := _game_data()
    if gd == null or not gd.has_method("message_text"):
        return
    var text := str(gd.message_text(type_id, args))
    if text.is_empty():
        return
    var importance: int = int(gd.message_importance(type_id))
    show_message(text, importance, type_id, context)

func _on_message_button_gui_input(event: InputEvent, entry: Dictionary) -> void:
    if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
        var index := _messages.find(entry)
        if index < 0:
            return
        _discard_message(entry)
        _messages.remove_at(index)
        _relayout(true)
        get_viewport().set_input_as_handled()

func get_message_buttons() -> Array:
    var buttons: Array = []
    for entry in _messages:
        buttons.append(entry["button"])
    return buttons

func get_message_texts() -> Array:
    var texts: Array = []
    for entry in _messages:
        texts.append(str(entry["text"]))
    return texts

func get_message_type_ids() -> Array:
    var ids: Array = []
    for entry in _messages:
        ids.append(str(entry.get("type_id", "")))
    return ids

# Whether the point lies on the row of message buttons (including the gaps between
# them). The map handler asks this so that the map under the buttons does not react
# to the cursor: no hex highlight, no hex tooltip, no selection, no zoom.
func is_point_over_messages(point: Vector2) -> bool:
    var left := INF
    var top := INF
    var right := -INF
    var bottom := -INF
    for entry in _messages:
        var button: Button = entry.get("button")
        if button == null or not is_instance_valid(button):
            continue
        var rect: Rect2 = button.get_global_rect()
        left = minf(left, rect.position.x)
        top = minf(top, rect.position.y)
        right = maxf(right, rect.end.x)
        bottom = maxf(bottom, rect.end.y)
    if left > right:
        return false
    return Rect2(left, top, right - left, bottom - top).has_point(point)

# The history the HUD feeds, and whose unread count the dot on the journal button
# shows. The connection is made once: two calls with the same journal must not refresh
# the dot twice on every change.
func set_journal(source: Node) -> void:
    if journal == source:
        return
    if journal != null and is_instance_valid(journal) and journal.changed.is_connected(_refresh_unread_dot):
        journal.changed.disconnect(_refresh_unread_dot)
    journal = source
    if journal != null and not journal.changed.is_connected(_refresh_unread_dot):
        journal.changed.connect(_refresh_unread_dot)
    _refresh_unread_dot()

func _refresh_unread_dot() -> void:
    # Looked up by name: the panel is also built by hand in tests, where the journal
    # button does not exist and there is nothing to mark.
    var dot := get_node_or_null("VBoxContainer/JournalButton/UnreadDot")
    if dot == null:
        return
    dot.visible = journal != null and journal.unread_count() > 0

# Applies the "HUD message display time" setting (the key interface/hud_message_duration in
# user://settings.cfg). Called by main_map from apply_settings() and at map start. The timer
# counts up, so shortening the duration while a message is on screen hides it right away.
func set_message_duration(value: float) -> void:
    message_duration = clampf(value, MIN_MESSAGE_DURATION, MAX_MESSAGE_DURATION)
    for entry in _messages:
        _update_blink(entry)

func _process(delta):
    # The active pause keeps the interface processing (the HUD is switched to
    # PROCESS_MODE_ALWAYS), but the message timers belong to the simulation time
    # and must freeze while the game is paused.
    if get_tree().paused:
        return
    _process_messages(delta, get_global_mouse_position())

func _process_messages(delta: float, mouse_pos: Vector2) -> void:
    if _messages.is_empty():
        return
    var removed := false
    var i := 0
    while i < _messages.size():
        var entry: Dictionary = _messages[i]
        var button: Button = entry.get("button")
        var hovered: bool = button != null and is_instance_valid(button) \
                and button.is_visible_in_tree() and button.get_global_rect().has_point(mouse_pos)
        if not hovered:
            entry["age"] = float(entry["age"]) + delta
        if float(entry["age"]) >= message_duration:
            _discard_message(entry)
            _messages.remove_at(i)
            removed = true
        else:
            _update_blink(entry)
            i += 1
    if removed:
        _relayout(true)

func _update_blink(entry: Dictionary) -> void:
    var button: Button = entry.get("button")
    if button == null or not is_instance_valid(button):
        return
    var remaining: float = message_duration - float(entry["age"])
    var should_blink: bool = remaining > 0.0 and remaining <= BLINK_LEAD
    if not should_blink:
        _stop_blink(entry, button)
        return
    var existing: Tween = entry.get("blink_tween")
    if existing != null and existing.is_valid():
        return
    var blink := button.create_tween()
    # The pulse keeps running while the simulation is paused, although the message
    # timer itself is frozen there.
    blink.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
    blink.set_loops()
    blink.tween_property(button, "modulate:a", BLINK_MIN_ALPHA, BLINK_PERIOD * 0.5)\
            .set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
    blink.tween_property(button, "modulate:a", 1.0, BLINK_PERIOD * 0.5)\
            .set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
    entry["blink_tween"] = blink

func _stop_blink(entry: Dictionary, button: Button) -> void:
    var blink: Tween = entry.get("blink_tween")
    if blink != null and blink.is_valid():
        blink.kill()
    entry["blink_tween"] = null
    if button != null and is_instance_valid(button):
        button.modulate.a = 1.0

func _discard_message(entry: Dictionary) -> void:
    var button: Button = entry.get("button")
    _stop_blink(entry, button)
    var tween: Tween = entry.get("tween")
    if tween != null and tween.is_valid():
        tween.kill()
    if button != null and is_instance_valid(button):
        if button.get_parent() == _tray:
            _tray.remove_child(button)
        button.queue_free()

func _relayout(animated: bool) -> void:
    _fit_tray_height()
    for i in _messages.size():
        var entry: Dictionary = _messages[i]
        var tween: Tween = entry.get("tween")
        if tween != null and tween.is_valid():
            tween.kill()
        entry["tween"] = null
        var button: Button = entry.get("button")
        if button == null or not is_instance_valid(button):
            continue
        var target := _target_position(i)
        if not animated or is_equal_approx(button.position.x, target.x):
            button.position = target
        else:
            var shift := button.create_tween()
            shift.set_pause_mode(Tween.TWEEN_PAUSE_STOP)
            shift.set_trans(Tween.TRANS_CUBIC)
            shift.set_ease(Tween.EASE_OUT)
            shift.tween_property(button, "position", target, SHIFT_DURATION)
            entry["tween"] = shift

# A public entry point for external code: recalculate the panel size after someone
# has changed the label text. It is needed because the "Treasury" line grows along
# with the balance ("Treasury: 100 [+2≈ / -0≈]" is shorter than
# "Treasury: 123456 [+1234≈ / -4567≈]"),
# while the HUD width in the scene is fixed (184 px). From main_map this is triggered in
# _update_treasury_hud() — the same place where the new treasury text is set.
func refresh_size() -> void:
    _fit_size()

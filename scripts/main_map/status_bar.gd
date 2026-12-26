# status_bar.gd
extends Control

# The status bar over the top of the map: the always-visible readouts of the city
# (population, treasury, happiness and, later, health) and the controls of the
# world screen (the clock, the pause, the FPS counter, the menu).
#
# The readouts are segments of an icon and a value. The icon is the word: the
# bar says "icon: number", not the name of the quantity. Every segment shows a
# breakdown on hover (the treasury reuses the panel of the HUD) and answers a
# click with a jump to the city screen — population opens the window, the coins
# go to Policies of city management, and the other four readouts go to their
# own sections of the Resources tab. A touch has no hover: a single tap makes
# the same jump, while a long tap opens the breakdown tooltip of the segment.
#
# The bar is built for the map only: it is not shown over the city window (the
# window has its own top bar). It survives the active pause — its per-frame
# tooltip polling is forwarded through active_pause like the treasury tooltip.

const UI_THEME = preload("res://scripts/ui_theme.gd")

# The segments of the bar, keyed for the hover polling.
const SEG_POPULATION := "population"
const SEG_TREASURY := "treasury"
const SEG_ORDER := "public_order"
const SEG_HAPPINESS := "happiness"
const SEG_ENTERTAINMENT := "entertainment"
const SEG_HEALTH := "health"

# The gap between the segments of the data cluster. The separators between the
# segments are drawn in the hairline colour of the theme.
const SEGMENT_SEPARATION := 10.0

# The height of the vertical rules between the segments.
const SEPARATOR_HEIGHT := 20.0

# The height of the icons in the segments.
const ICON_SIZE := 28.0

# The icons. The new ones (population, health) live in the root of res://icons.
const ICON_POPULATION := "population.png"
const ICON_TREASURY := "coin_stack.png"
const ICON_HAPPINESS := "happiness.png"
const ICON_CELEBRATION := "celebration.png"
const ICON_ENTERTAINMENT := "entertainment.png"
const ICON_HEALTH := "health.png"

var main_map: Node = null
var map_ui_helpers: Node = null

# The value labels, by segment key. The treasury is a RichTextLabel (the flow
# wears colours); the rest are plain Labels.
var _value_labels: Dictionary = {}
var _segment_roots: Dictionary = {}
# The icon of the happiness segment: it becomes the celebration icon while the
# citizens celebrate (the label then reads just the countdown).
var _happiness_icon: TextureRect = null

# The root of the health segment: the dynamics of the health of the city, like the
# dynamics of the public order beside it.
var _health_root: Control = null

# The tooltip panels of the population and the happiness segments. The treasury
# reuses ui_helpers.treasury_tooltip_panel.
var _population_tooltip_panel: Panel = null
var _population_tooltip_label: Label = null
var _population: int = 0
var _idle_population: int = 0
var _population_snapshot_valid := false
var _flow_tooltip_panel: Panel = null
var _flow_tooltip_content: VBoxContainer = null
var _flow_tooltip_snapshot: Dictionary = {}

# --- hover/breakdown state ------------------------------------------------

var _flow_segment := SEG_HAPPINESS
var _flow_hover_timer := 0.0
var _flow_locked := false
var _population_hover_timer := 0.0
var _population_locked := false
var _hover_leave_timer := 0.0

const TOOLTIP_LEAVE_GRACE := 0.25

# --- touch gestures --------------------------------------------------------

# A finger has no hover, so the bar times the hold of a touch itself: a short
# tap jumps to the city screen on release, a hold opens the breakdown tooltip
# of the segment at the finger. The tooltip stays after the lift until a new
# touch, a click or a window dismisses it.
const LONG_TAP_MOVE_TOLERANCE := 12.0
var _touch_index: int = -1
var _touch_segment: String = ""
var _touch_start_pos: Vector2 = Vector2.ZERO
var _touch_elapsed: float = 0.0
var _touch_long_shown: bool = false
var _touch_tooltip_segment: String = ""
var _touch_tooltip_pos: Vector2 = Vector2.ZERO

func setup(map_node: Node) -> void:
    main_map = map_node
    _population_snapshot_valid = false
    if main_map != null and main_map.has_method("get_ui_helpers"):
        map_ui_helpers = main_map.get_ui_helpers()
    # The bar sits on an opaque panel of its own: the icons must not be drawn over
    # the map. The HUD is lowered below the bar in the scene, so the segments start
    # at the left edge of the window. The plate comes from the project theme, so a
    # palette switch reaches an already built bar without recreating it.
    theme_type_variation = &"SurfaceRaised"
    _build_ui()

func _icon_texture(icon_name: String) -> Texture2D:
    var tree := Engine.get_main_loop() as SceneTree
    if tree == null or tree.root == null:
        return null
    var registry := tree.root.get_node_or_null("IconRegistry")
    if registry == null or not registry.has_method("get_texture"):
        return null
    return registry.get_texture(icon_name)

func _make_icon(icon_name: String) -> TextureRect:
    var icon := TextureRect.new()
    icon.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
    icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var tex := _icon_texture(icon_name)
    if tex != null:
        icon.texture = tex
    return icon

func _build_ui() -> void:
    var segments_box := get_node_or_null("StatusBarBox/SegmentsBox")
    if segments_box == null:
        return
    segments_box.add_theme_constant_override("separation", SEGMENT_SEPARATION)

    _build_population_segment(segments_box)
    segments_box.add_child(_make_separator())
    _build_treasury_segment(segments_box)
    segments_box.add_child(_make_separator())
    _build_happiness_segment(segments_box)
    segments_box.add_child(_make_separator())
    var entertainment := _make_segment(SEG_ENTERTAINMENT, ICON_ENTERTAINMENT, false)
    segments_box.add_child(entertainment)
    segments_box.add_child(_make_separator())
    var order := _make_segment(SEG_ORDER, "public_order.png", false)
    segments_box.add_child(order)
    segments_box.add_child(_make_separator())
    _build_health_segment(segments_box)
    _build_tooltip_panels()

# The vertical rule between two neighbouring segments.
func _make_separator() -> VSeparator:
    var separator := VSeparator.new()
    separator.custom_minimum_size = Vector2(0.0, SEPARATOR_HEIGHT)
    separator.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    separator.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return separator

func _make_segment(key: String, icon_name: String, richtext: bool) -> HBoxContainer:
    var seg := HBoxContainer.new()
    seg.name = "Segment" + key.capitalize()
    seg.add_theme_constant_override("separation", 5)
    seg.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    seg.mouse_filter = Control.MOUSE_FILTER_STOP
    seg.add_child(_make_icon(icon_name))

    var value: Control
    if richtext:
        var richtext_value := RichTextLabel.new()
        richtext_value.bbcode_enabled = true
        richtext_value.fit_content = true
        richtext_value.scroll_active = false
        richtext_value.autowrap_mode = TextServer.AUTOWRAP_OFF
        value = richtext_value
    else:
        value = Label.new()
    value.name = "Value"
    value.mouse_filter = Control.MOUSE_FILTER_IGNORE
    value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    seg.add_child(value)

    seg.gui_input.connect(_on_segment_gui_input.bind(key))
    _value_labels[key] = value
    _segment_roots[key] = seg
    return seg

func _on_segment_gui_input(event: InputEvent, seg_key: String) -> void:
    if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
        # The emulated mouse of a touch must not jump on the press: the touch
        # handler decides on the release whether the gesture is a tap or a hold.
        if event.device == InputEvent.DEVICE_ID_EMULATION or _touch_index >= 0:
            return
        _on_segment_clicked(seg_key)

func _build_population_segment(segments_box: HBoxContainer) -> void:
    var seg := _make_segment(SEG_POPULATION, ICON_POPULATION, false)
    segments_box.add_child(seg)

func _build_treasury_segment(segments_box: HBoxContainer) -> void:
    var seg := _make_segment(SEG_TREASURY, ICON_TREASURY, true)
    segments_box.add_child(seg)

func _build_happiness_segment(segments_box: HBoxContainer) -> void:
    var seg := _make_segment(SEG_HAPPINESS, ICON_HAPPINESS, false)
    _happiness_icon = seg.get_child(0) as TextureRect
    segments_box.add_child(seg)

func _build_health_segment(segments_box: HBoxContainer) -> void:
    var seg := _make_segment(SEG_HEALTH, ICON_HEALTH, false)
    _health_root = seg
    segments_box.add_child(seg)

# The tooltips of the population and the happiness segments. The treasury reuses
# the shared ui_helpers panel, so it needs no panel of its own.
func _build_tooltip_panels() -> void:
    _population_tooltip_panel = _make_tooltip_panel("PopulationTooltip")
    _population_tooltip_label = Label.new()
    _population_tooltip_label.add_theme_constant_override("separation", 0)
    _population_tooltip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _population_tooltip_panel.add_child(_population_tooltip_label)

    _flow_tooltip_panel = _make_tooltip_panel("FlowTooltip")
    _flow_tooltip_content = VBoxContainer.new()
    _flow_tooltip_content.add_theme_constant_override("separation", 4)
    _flow_tooltip_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _flow_tooltip_panel.add_child(_flow_tooltip_content)

func _make_tooltip_panel(name: String) -> Panel:
    var panel := Panel.new()
    panel.name = name
    panel.visible = false
    panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    panel.theme_type_variation = &"SurfaceTooltip"
    add_child(panel)
    return panel

# --- updates ---------------------------------------------------------------

func update_population(population: int, idle: int) -> void:
    _population = population
    _idle_population = idle
    _population_snapshot_valid = true
    var label: Label = _value_labels.get(SEG_POPULATION)
    if label != null and is_instance_valid(label):
        label.text = str(population)

func update_treasury(value: int) -> void:
    var label: RichTextLabel = _value_labels.get(SEG_TREASURY)
    if label == null or not is_instance_valid(label):
        return
    var flow := ""
    if CityData != null and CityData.has_method("get_treasury_flow_text"):
        flow = str(CityData.get_treasury_flow_text())
    var text := str(value)
    if not flow.is_empty():
        text += "  " + flow
    label.text = text

func update_happiness() -> void:
    var label: Label = _value_labels.get(SEG_HAPPINESS)
    if label == null or not is_instance_valid(label):
        return
    if CityData == null:
        return
    var entertainment_label: Label = _value_labels.get(SEG_ENTERTAINMENT)
    if entertainment_label != null:
        var entertainment_balance := CityData.get_entertainment_balance()
        entertainment_label.text = ("+" if entertainment_balance > 0 else "") \
                + str(entertainment_balance).trim_suffix(".0")
    var order_label: Label = _value_labels.get(SEG_ORDER)
    if order_label != null:
        var balance := CityData.get_public_order_balance()
        order_label.text = ("+" if balance > 0 else "") + str(balance).trim_suffix(".0")
    var health_label: Label = _value_labels.get(SEG_HEALTH)
    if health_label != null:
        var health_balance := CityData.get_health_balance()
        health_label.text = ("+" if health_balance > 0 else "") + str(health_balance).trim_suffix(".0")
    var amount := CityData.get_happiness_amount()
    if CityData.is_celebration_active():
        var left := int(ceil(CityData.get_celebration_timer()))
        _set_happiness_icon(ICON_CELEBRATION)
        label.text = tr("%d s") % left
        return
    _set_happiness_icon(ICON_HAPPINESS)
    var rate := CityData.get_happiness_rate_per_sec()
    var amount_text := str(int(round(amount)))
    var rate_value := _fmt_flow_rate(absf(rate))
    if rate > 0.0:
        label.text = tr("%d  +%s") % [int(round(amount)), rate_value]
    elif rate < 0.0:
        label.text = tr("%d  -%s") % [int(round(amount)), rate_value]
    else:
        label.text = amount_text

func _set_happiness_icon(icon_name: String) -> void:
    if _happiness_icon == null or not is_instance_valid(_happiness_icon):
        return
    if _happiness_icon.texture == null or _happiness_icon.get_meta("icon_name", "") != icon_name:
        var tex := _icon_texture(icon_name)
        if tex != null:
            _happiness_icon.texture = tex
            _happiness_icon.set_meta("icon_name", icon_name)

# Preserve fractional contributions such as +0.25 happiness.
static func _fmt_flow_rate(rate: float) -> String:
    return str(snappedf(rate, 0.001))

# --- the breakdown tooltips --------------------------------------------------

# The cursor over a segment. The treasury and the happiness/time tooltips poll
# their hover like the treasury tooltip of the HUD; the segment itself must be
# visible and no window (the pause or settings menu, the city window) may cover
# the bar.
func _is_segment_hovered(mouse_pos: Vector2) -> String:
    return _segment_at(mouse_pos)

# The segment under a point, or an empty string. The bar must be visible and no
# window may cover it.
func _segment_at(pos: Vector2) -> String:
    if not is_instance_valid(self) or not visible:
        return ""
    if main_map != null and is_instance_valid(main_map) \
            and main_map.has_method("is_status_bar_blocked") and main_map.is_status_bar_blocked():
        return ""
    if main_map != null and is_instance_valid(main_map) and main_map.has_method("is_city_ui_visible") \
            and main_map.is_city_ui_visible():
        return ""
    for key in _segment_roots:
        var seg: Control = _segment_roots[key]
        if seg != null and seg.visible and seg.get_global_rect().has_point(pos):
            return key
    return ""

# The rectangle of a segment in screen coordinates. The treasury tooltip of the
# HUD asks it for its hover check, so the two places agree on what the segment is.
func segment_global_rect(seg_key: String) -> Rect2:
    var seg: Control = _segment_roots.get(seg_key)
    if seg == null or not is_instance_valid(seg):
        return Rect2()
    return seg.get_global_rect()

func _process_tooltips(delta: float, mouse_pos: Vector2) -> void:
    _advance_touch(delta)
    if _touch_index >= 0 and not _touch_long_shown:
        # The hold is being timed: the emulated mouse under the finger must not
        # turn it into an ordinary hover before the long tap fires.
        return
    if not _touch_tooltip_segment.is_empty():
        if _touch_tooltip_segment == SEG_TREASURY:
            _forward_treasury_tooltip(delta)
        _refresh_touch_tooltip()
        return
    _forward_treasury_tooltip(delta)
    _poll_segment_tooltip(delta, mouse_pos, SEG_POPULATION, _population_tooltip_panel)
    # Happiness and public order share one breakdown panel and hover delay.
    var hovered := _is_segment_hovered(mouse_pos)
    if hovered in [SEG_HAPPINESS, SEG_ENTERTAINMENT, SEG_ORDER, SEG_HEALTH] and hovered != _flow_segment:
        _flow_segment = hovered
        _flow_hover_timer = 0.0
        _flow_locked = false
        _flow_tooltip_panel.hide()
    _poll_segment_tooltip(delta, mouse_pos, _flow_segment, _flow_tooltip_panel)
    _refresh_flow_tooltip()

func _forward_treasury_tooltip(delta: float) -> void:
    if main_map != null and is_instance_valid(main_map) and main_map.has_method("_process_treasury_tooltip"):
        main_map._process_treasury_tooltip(delta)

# --- touch gestures ---------------------------------------------------------

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        _handle_touch(event as InputEventScreenTouch)
    elif event is InputEventScreenDrag:
        _handle_touch_drag(event as InputEventScreenDrag)

func _handle_touch(touch: InputEventScreenTouch) -> void:
    if touch.pressed:
        if _touch_index >= 0:
            # A second finger cancels the hold instead of starting another one.
            _cancel_touch_hold()
            if not _touch_tooltip_segment.is_empty():
                _hide_touch_tooltip()
            return
        if not _touch_tooltip_segment.is_empty():
            _hide_touch_tooltip()
        var seg_key := _segment_at(touch.position)
        if seg_key.is_empty():
            return
        _touch_index = touch.index
        _touch_segment = seg_key
        _touch_start_pos = touch.position
        _touch_elapsed = 0.0
        _touch_long_shown = false
        return
    if touch.index != _touch_index:
        return
    var seg_key := _touch_segment
    var long_shown := _touch_long_shown
    _cancel_touch_hold()
    if long_shown:
        return
    if _segment_at(touch.position) == seg_key:
        _on_segment_clicked(seg_key)

func _handle_touch_drag(drag: InputEventScreenDrag) -> void:
    if drag.index != _touch_index or _touch_long_shown:
        return
    if drag.position.distance_to(_touch_start_pos) > LONG_TAP_MOVE_TOLERANCE:
        _cancel_touch_hold()

func _cancel_touch_hold() -> void:
    _touch_index = -1
    _touch_segment = ""
    _touch_elapsed = 0.0
    _touch_long_shown = false

func _advance_touch(delta: float) -> void:
    if _touch_index < 0 or _touch_long_shown:
        return
    if _segment_at(_touch_start_pos) != _touch_segment:
        _cancel_touch_hold()
        return
    _touch_elapsed += delta
    if _touch_elapsed < _hover_delay():
        return
    _touch_long_shown = true
    _show_touch_tooltip(_touch_segment, _touch_start_pos)

func _show_touch_tooltip(seg_key: String, pos: Vector2) -> void:
    _touch_tooltip_segment = seg_key
    _touch_tooltip_pos = pos
    match seg_key:
        SEG_POPULATION:
            _population_hover_timer = 0.0
            _population_locked = _show_population_tooltip(pos)
            if not _population_locked:
                _touch_tooltip_segment = ""
        SEG_TREASURY:
            var shown := false
            if main_map != null and is_instance_valid(main_map) \
                    and main_map.has_method("show_map_treasury_tooltip_touch"):
                shown = bool(main_map.show_map_treasury_tooltip_touch(pos))
            if not shown:
                _touch_tooltip_segment = ""
        _:
            _flow_segment = seg_key
            _flow_hover_timer = 0.0
            _flow_locked = _show_flow_tooltip(pos)
            if not _flow_locked:
                _touch_tooltip_segment = ""

func _refresh_touch_tooltip() -> void:
    if _touch_tooltip_segment.is_empty():
        return
    if _touch_tooltip_segment == SEG_POPULATION:
        if not _show_population_tooltip(_touch_tooltip_pos):
            _hide_touch_tooltip()
        return
    if _touch_tooltip_segment == SEG_TREASURY:
        return
    if _flow_tooltip_panel == null or not _flow_tooltip_panel.visible:
        _hide_touch_tooltip()
        return
    _refresh_flow_tooltip()

func _hide_touch_tooltip() -> void:
    var seg_key := _touch_tooltip_segment
    _touch_tooltip_segment = ""
    _touch_tooltip_pos = Vector2.ZERO
    match seg_key:
        SEG_POPULATION:
            _population_locked = false
            _population_hover_timer = 0.0
            if is_instance_valid(_population_tooltip_panel):
                _population_tooltip_panel.hide()
        SEG_TREASURY:
            if main_map != null and is_instance_valid(main_map) \
                    and main_map.has_method("hide_map_treasury_tooltip"):
                main_map.hide_map_treasury_tooltip()
        "":
            pass
        _:
            _flow_locked = false
            _flow_hover_timer = 0.0
            if is_instance_valid(_flow_tooltip_panel):
                _flow_tooltip_panel.hide()

func _poll_segment_tooltip(delta: float, mouse_pos: Vector2, seg_key: String, panel: Panel) -> void:
    if panel == null or not is_instance_valid(panel):
        return
    var hovered := _is_segment_hovered(mouse_pos) == seg_key
    if hovered:
        _hover_leave_timer = 0.0
        if seg_key == _flow_segment:
            _flow_hover_timer += delta
            if _flow_hover_timer >= _hover_delay() and not _flow_locked:
                _flow_locked = _show_flow_tooltip(mouse_pos)
        else:
            _population_hover_timer += delta
            if _population_hover_timer >= _hover_delay() and not _population_locked:
                _population_locked = _show_population_tooltip(mouse_pos)
    else:
        var locked := _population_locked if seg_key == SEG_POPULATION else _flow_locked
        _hover_leave_timer += delta
        if not locked or _hover_leave_timer >= TOOLTIP_LEAVE_GRACE:
            panel.hide()
            if seg_key == SEG_POPULATION:
                _population_locked = false
                _population_hover_timer = 0.0
            else:
                _flow_locked = false
                _flow_hover_timer = 0.0

func _hover_delay() -> float:
    if main_map != null and is_instance_valid(main_map) and main_map.has_method("get_hover_delay"):
        return main_map.get_hover_delay()
    return 0.5

func _show_population_tooltip(mouse_pos: Vector2) -> bool:
    if _population_tooltip_panel == null or CityData == null:
        return false
    var population := CityData.total_population
    var idle := CityData.idle_population
    if _population_snapshot_valid:
        population = _population
        idle = _idle_population
    var text := tr("Population: %d") % population
    if idle > 0:
        text += "\n" + tr("Free citizens: %d") % idle

    # The food of the citizens and its dynamics: the same facts the city top bar
    # shows, but here they answer the player's question "is the population going
    # to grow or to shrink?". A stored surplus above the settler threshold grows
    # it, an empty warehouse with a deficit starves it (CityData._check_population_change).
    var food_sum := 0
    var total_prod := 0.0
    var total_cons := 0.0
    for pid in CityData.city_food_pool:
        if CityData.city_food_pool[pid]:
            food_sum += int(CityData.city_storage.get(pid, 0))
            total_prod += float(CityData.production_rates.get(pid, 0.0))
            total_cons += float(CityData.consumption_rates.get(pid, 0.0))
    var prod_mark := ""
    var cons_mark := ""
    var planned_prod: Dictionary = CityData.get_planned_production_map()
    var planned_cons: Dictionary = {}
    var wm = null
    if main_map != null and is_instance_valid(main_map) and "worker_manager" in main_map:
        wm = main_map.worker_manager
    if wm != null and is_instance_valid(wm) and wm.has_method("get_planned_consumption_map"):
        planned_cons = wm.get_planned_consumption_map(false)
    if total_prod <= 0.0:
        total_prod = _planned_food_rate(planned_prod, CityData.city_food_pool)
        if total_prod > 0.0:
            prod_mark = "≈"
    if total_cons <= 0.0:
        total_cons = _planned_food_rate(planned_cons, CityData.city_food_pool)
        if total_cons > 0.0:
            cons_mark = "≈"
    text += "\n" + tr("Food: %d [+%.1f%s / -%.1f%s]") % [
        food_sum, total_prod, prod_mark, total_cons, cons_mark]
    var threshold := int(CityData.food_for_new_settler)
    if food_sum >= threshold:
        text += "\n" + tr("Enough food for a new citizen (%d)") % threshold
    else:
        text += "\n" + tr("Not enough food for a new citizen (%d)") % threshold

    _population_tooltip_label.text = text
    _population_tooltip_label.reset_size()
    var text_size := _population_tooltip_label.get_minimum_size()
    _population_tooltip_panel.size = text_size + Vector2(12, 10)
    _population_tooltip_label.position = Vector2(6, 5)
    return _place_panel(_population_tooltip_panel, mouse_pos)

# The planned per-second food rate of the active food products from a map of the
# form {product id: rate}.
static func _planned_food_rate(map: Dictionary, pool: Dictionary) -> float:
    var total := 0.0
    for pid in pool:
        if pool[pid]:
            total += float(map.get(pid, 0.0))
    return total

func _show_flow_tooltip(mouse_pos: Vector2) -> bool:
    if _flow_tooltip_panel == null or CityData == null:
        return false
    _rebuild_flow_tooltip(_get_flow_tooltip_snapshot())
    return _place_panel(_flow_tooltip_panel, mouse_pos)

func _get_flow_tooltip_snapshot() -> Dictionary:
    if _flow_segment == SEG_ENTERTAINMENT:
        var balance := CityData.get_entertainment_balance()
        return {
            "title": tr("Entertainment") + ": " + ("+" if balance > 0 else "") + _fmt_flow_rate(balance),
            "income": CityData.get_entertainment_income_sources().duplicate(),
            "expense": CityData.get_entertainment_expense_sources().duplicate(),
        }
    if _flow_segment == SEG_ORDER:
        var income := {"City": CityData.get_public_order_base_income()}
        if CityData.public_order_building_income > 0:
            income[GameData.building_source_id("courthouse")] = CityData.public_order_building_income
        if CityData.lawkeeper_income() > 0:
            income[GameData.profession_source_id("lawkeeper")] = CityData.lawkeeper_income()
        var balance := CityData.get_public_order_balance()
        return {
            "title": tr("Public Order") + ": " + ("+" if balance > 0 else "") + _fmt_flow_rate(balance),
            "income": income,
            "expense": {"Citizens": CityData.get_public_order_expense()},
        }
    if _flow_segment == SEG_HEALTH:
        var income := {"City": CityData.get_health_base_income()}
        if CityData.health_building_income > 0:
            income[GameData.building_source_id("healer_house")] = CityData.health_building_income
        if CityData.health_worker_income > 0:
            income[GameData.profession_source_id("healer")] = CityData.health_worker_income
        if CityData.get_health_improvement_income() > 0:
            income[GameData.improvement_source_id("resort")] = CityData.get_health_improvement_income()
        var balance := CityData.get_health_balance()
        return {
            "title": tr("Health") + ": " + ("+" if balance > 0 else "") + _fmt_flow_rate(balance),
            "income": income,
            "expense": {"Citizens": CityData.get_health_expense()},
        }
    var gains := {}
    var losses := {}
    var rates := CityData.get_happiness_source_rates()
    for source in rates:
        var rate := float(rates[source])
        if rate > 0:
            gains[source] = rate
        elif rate < 0:
            losses[source] = -rate
    return {
        "title": tr("Happiness: %d / %d") % [int(round(CityData.get_happiness_amount())),
                int(round(CityData.get_happiness_next_threshold()))],
        "income": gains,
        "expense": losses,
    }

func _refresh_flow_tooltip() -> void:
    if _flow_tooltip_panel == null or not _flow_tooltip_panel.visible or CityData == null:
        return
    var snapshot := _get_flow_tooltip_snapshot()
    if snapshot == _flow_tooltip_snapshot:
        return
    _rebuild_flow_tooltip(snapshot)
    var viewport_size := get_viewport().get_visible_rect().size
    _flow_tooltip_panel.position.x = clampf(
            _flow_tooltip_panel.position.x, 0.0,
            maxf(0.0, viewport_size.x - _flow_tooltip_panel.size.x))
    _flow_tooltip_panel.position.y = clampf(
            _flow_tooltip_panel.position.y, 0.0,
            maxf(0.0, viewport_size.y - _flow_tooltip_panel.size.y))

func _rebuild_flow_tooltip(snapshot: Dictionary) -> void:
    for child in _flow_tooltip_content.get_children():
        _flow_tooltip_content.remove_child(child)
        child.queue_free()
    var title := Label.new()
    title.text = snapshot["title"]
    title.add_theme_font_size_override("font_size", 16)
    title.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _flow_tooltip_content.add_child(title)
    _add_flow_sources(_flow_tooltip_content, tr("Income"), snapshot["income"], true)
    _add_flow_sources(_flow_tooltip_content, tr("Expense"), snapshot["expense"], false)
    _flow_tooltip_content.reset_size()
    var content_min := _flow_tooltip_content.get_minimum_size()
    _flow_tooltip_panel.size = content_min + Vector2(12, 10)
    _flow_tooltip_content.set_anchors_preset(Control.PRESET_FULL_RECT)
    _flow_tooltip_content.offset_left = 6
    _flow_tooltip_content.offset_top = 5
    _flow_tooltip_content.offset_right = -6
    _flow_tooltip_content.offset_bottom = -5
    _flow_tooltip_snapshot = snapshot

func _add_flow_sources(container: VBoxContainer, header: String, sources: Dictionary, is_income: bool) -> void:
    if sources.is_empty():
        return
    var head := Label.new()
    head.text = header
    head.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    head.mouse_filter = Control.MOUSE_FILTER_IGNORE
    container.add_child(head)
    for source in sources:
        var src := str(source)
        var row := Label.new()
        var amount := float(sources[src])
        var sign := "+" if is_income else "-"
        row.text = "• %s: %s%s" % [_source_label(src), sign, _fmt_flow_rate(amount)]
        row.add_theme_color_override("font_color",
                UI_THEME.color("income") if is_income else UI_THEME.color("expense"))
        row.mouse_filter = Control.MOUSE_FILTER_IGNORE
        container.add_child(row)

func _source_label(source: String) -> String:
    if GameData == null:
        return source
    if source.begins_with("@"):
        return GameData.get_source_display_name(source)
    return tr(source)

func _place_panel(panel: Panel, mouse_pos: Vector2) -> bool:
    var viewport_size := get_viewport().get_visible_rect().size
    var pos := mouse_pos + Vector2(15, 15)
    if pos.x + panel.size.x > viewport_size.x:
        pos.x = mouse_pos.x - panel.size.x - 15
    if pos.y + panel.size.y > viewport_size.y:
        pos.y = mouse_pos.y - panel.size.y - 15
    pos.x = max(0.0, min(pos.x, viewport_size.x - panel.size.x))
    pos.y = max(0.0, min(pos.y, viewport_size.y - panel.size.y))
    panel.position = pos
    panel.show()
    return true

func hide_all_tooltips() -> void:
    _cancel_touch_hold()
    _touch_tooltip_segment = ""
    _touch_tooltip_pos = Vector2.ZERO
    _population_locked = false
    _flow_locked = false
    _population_hover_timer = 0.0
    _flow_hover_timer = 0.0
    if is_instance_valid(_population_tooltip_panel):
        _population_tooltip_panel.hide()
    if is_instance_valid(_flow_tooltip_panel):
        _flow_tooltip_panel.hide()
    if main_map != null and is_instance_valid(main_map) and main_map.has_method("hide_map_treasury_tooltip"):
        main_map.hide_map_treasury_tooltip()

# --- navigation --------------------------------------------------------------

# A click on a segment jumps to the city screen: population opens the window,
# the coins go to Policies, and the flow readouts go to their own sections of
# the Resources tab.
func _on_segment_clicked(seg_key: String) -> void:
    if main_map == null or not is_instance_valid(main_map):
        return
    if main_map.has_method("is_city_ui_visible") and main_map.is_city_ui_visible():
        return
    match seg_key:
        SEG_TREASURY:
            if main_map.has_method("open_city_management_policies"):
                main_map.open_city_management_policies()
        SEG_HAPPINESS, SEG_ENTERTAINMENT, SEG_ORDER, SEG_HEALTH:
            if main_map.has_method("open_city_resources"):
                main_map.open_city_resources(_resource_section_of(seg_key))
        _:
            if main_map.has_method("open_city"):
                main_map.open_city()

func _resource_section_of(seg_key: String) -> String:
    match seg_key:
        SEG_ORDER:
            return "public_order"
        SEG_ENTERTAINMENT:
            return "culture"
        SEG_HEALTH:
            return "health"
        _:
            return "happiness"

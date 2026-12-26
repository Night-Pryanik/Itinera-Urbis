# Headless test of the status bar over the map:
#   godot --headless --path . --script res://tests/test_status_bar.gd
#
# The bar is built by status_bar.setup from a scene skeleton. The test verifies
# the structure it builds: the six segments exist and the health one is shown
# together with the rest, the treasury is a RichTextLabel while the rest
# are plain Labels, the bar fits the viewport width, and its plate follows a
# palette switch made while the bar is already built.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _check(condition: bool, label: String, state: Dictionary) -> void:
    if not condition:
        state["failed"] = true
        print("FAIL: " + label)

class MockMap:
    extends Node
    var opened: Array = []
    var city_visible: bool = false
    var blocked: bool = false
    var treasury_shown: bool = false
    var hide_treasury_calls: int = 0
    func is_city_ui_visible() -> bool:
        return city_visible
    func is_status_bar_blocked() -> bool:
        return blocked or city_visible
    func open_city() -> void:
        opened.append("city")
    func open_city_resources(section_id: String) -> void:
        opened.append("resources:" + section_id)
    func open_city_management_policies() -> void:
        opened.append("policies")
    func show_map_treasury_tooltip_touch(_pos: Vector2) -> bool:
        treasury_shown = true
        return true
    func hide_map_treasury_tooltip() -> void:
        treasury_shown = false
        hide_treasury_calls += 1
    func _process_treasury_tooltip(_delta: float) -> void:
        pass

func _touch(bar: Control, index: int, pos: Vector2, pressed: bool) -> void:
    var event := InputEventScreenTouch.new()
    event.index = index
    event.position = pos
    event.pressed = pressed
    bar._input(event)

func _touch_drag(bar: Control, index: int, pos: Vector2) -> void:
    var event := InputEventScreenDrag.new()
    event.index = index
    event.position = pos
    bar._input(event)

func _run() -> void:
    var state := {"failed": false}

    var bar: Control = load("res://scripts/main_map/status_bar.gd").new()
    bar.set_anchors_preset(Control.PRESET_FULL_RECT)

    var box := HBoxContainer.new()
    box.name = "StatusBarBox"
    var segments_box := HBoxContainer.new()
    segments_box.name = "SegmentsBox"
    var spacer := Control.new()
    spacer.name = "Spacer"
    var right_box := HBoxContainer.new()
    right_box.name = "TopRightBox"
    box.add_child(segments_box)
    box.add_child(spacer)
    box.add_child(right_box)
    bar.add_child(box)

    # A plain node as the map stub: setup reads nothing from it that the node does
    # not answer (no method exists, so every has_method() guard is false).
    bar.setup(Node.new())
    get_root().add_child(bar)
    await process_frame
    await process_frame

    # The plate is a named surface of the project theme, not a stylebox captured
    # when the bar was built: changing the palette must repaint an open map.
    var theme_manager = get_root().get_node_or_null("ThemeManager")
    _check(theme_manager != null, "the ThemeManager autoload is there", state)
    if theme_manager != null:
        _check(bar.theme_type_variation == &"SurfaceRaised",
            "the status bar uses the themed raised surface", state)
        var original_palette: Dictionary = theme_manager.get_palette().duplicate(true)
        var original_metrics := {
            "panel_radius": theme_manager.metric("panel_radius"),
            "control_radius": theme_manager.metric("control_radius"),
        }
        var original_id: String = theme_manager.current_id
        var plate := bar.get_theme_stylebox("panel") as StyleBoxFlat
        _check(plate != null and plate.bg_color.is_equal_approx(theme_manager.color("control_bg")),
            "the status bar takes its plate from the current palette", state)
        var alternate := original_palette.duplicate(true)
        alternate["control_bg"] = Color(0.08, 0.24, 0.14)
        _check(theme_manager.apply_palette(alternate, original_metrics, "test_status_bar"),
            "an alternate palette applies", state)
        plate = bar.get_theme_stylebox("panel") as StyleBoxFlat
        _check(plate != null and plate.bg_color.is_equal_approx(alternate["control_bg"]),
            "the status bar follows a palette switch made at run time", state)
        theme_manager.apply_palette(original_palette, original_metrics, original_id)

    var segments := 0
    var separated := true
    for i in range(segments_box.get_child_count()):
        var child: Node = segments_box.get_child(i)
        if child is VSeparator:
            if i == 0 or i == segments_box.get_child_count() - 1 or i % 2 == 0:
                separated = false
        else:
            segments += 1
            if i % 2 != 0:
                separated = false
    _check(segments == 6, "six segments", state)
    _check(separated, "vertical separators stand between every pair of segments", state)
    _check(segments_box.get_child(4).name == "SegmentHappiness"
        and segments_box.get_child(6).name == "SegmentEntertainment"
        and str(segments_box.get_child(8).name).begins_with("SegmentPublic"),
        "entertainment sits between happiness and public order", state)
    _check(bar._resource_section_of("entertainment") == "culture",
        "entertainment jumps to the culture section of the Resources tab", state)
    var health: Control = bar.get_node_or_null("StatusBarBox/SegmentsBox/SegmentHealth")
    _check(health != null and health.visible, "health segment is visible", state)

    _check(bar.get_node("StatusBarBox/SegmentsBox/SegmentTreasury/Value") is RichTextLabel,
        "treasury value is a RichTextLabel", state)
    _check(bar.get_node("StatusBarBox/SegmentsBox/SegmentPopulation/Value") is Label,
        "population value is a Label", state)

    var view_width: float = get_root().get_visible_rect().size.x
    _check(bar.size.x > 0.0 and bar.size.x <= view_width + 0.5,
        "bar fits the viewport width (got %s of %s)" % [bar.size.x, view_width], state)
    var treasury_rect: Rect2 = bar.segment_global_rect("treasury")
    _check(treasury_rect.size.x > 0.0, "treasury segment lays out", state)

    # During a celebration the happiness icon becomes the celebration icon and
    # the label reads just the countdown; when it ends both return to normal.
    var city = get_root().get_node("CityData")
    city.setup()
    var happiness_icon: TextureRect = bar.get_node(
            "StatusBarBox/SegmentsBox/SegmentHappiness").get_child(0) as TextureRect
    var happiness_value: Label = bar.get_node(
            "StatusBarBox/SegmentsBox/SegmentHappiness/Value") as Label
    bar.update_happiness()
    _check(happiness_icon.get_meta("icon_name", "") == "happiness.png",
        "the ordinary happiness icon is shown", state)
    # Before the first tick the seeded entertainment flow drives both readouts.
    var seeded_entertainment: Label = bar.get_node(
            "StatusBarBox/SegmentsBox/SegmentEntertainment/Value") as Label
    _check(seeded_entertainment != null and seeded_entertainment.text == "+9",
        "the seeded entertainment flow is shown before the first tick (got: %s)"
            % (seeded_entertainment.text if seeded_entertainment != null else "<none>"), state)
    _check(happiness_value.text.contains("+4.5"),
        "the seeded entertainment flow feeds the happiness rate (got: %s)"
            % happiness_value.text, state)
    city.happiness_amount = 4000.0
    city.happiness_next_threshold = 3000.0
    city._start_celebration()
    city.celebration_timer = 28.0
    bar.update_happiness()
    _check(happiness_icon.get_meta("icon_name", "") == "celebration.png",
        "the celebration icon replaces the happiness icon", state)
    _check(happiness_value.text == "28 s",
        "the countdown reads just the number of seconds (got: %s)" % happiness_value.text, state)
    city._end_celebration()
    bar.update_happiness()
    _check(happiness_icon.get_meta("icon_name", "") == "happiness.png",
        "the ordinary happiness icon comes back", state)

    # The population tooltip shows the stored food and its dynamics so the player
    # can tell whether the population will grow or shrink.
    bar._show_population_tooltip(Vector2(100, 100))
    var pop_tooltip: Label = bar.get_node("PopulationTooltip").get_child(0) as Label
    _check(pop_tooltip != null and pop_tooltip.text.contains("1000"),
        "the population tooltip shows the food and the settler threshold (got: %s)"
            % (pop_tooltip.text if pop_tooltip != null else "<none>"), state)

    # The tooltip uses the same population snapshot as the bar, rather than
    # reading a different idle count from CityData while the HUD is refreshed.
    var old_population: int = city.total_population
    var old_idle: int = city.idle_population
    bar.update_population(123, 7)
    city.idle_population = 99
    bar._show_population_tooltip(Vector2(100, 100))
    _check(pop_tooltip != null and pop_tooltip.text.contains("Population: 123")
            and pop_tooltip.text.contains("Free citizens: 7"),
        "the population tooltip follows the HUD snapshot (got: %s)"
            % (pop_tooltip.text if pop_tooltip != null else "<none>"), state)
    city.total_population = old_population
    city.idle_population = old_idle
    bar.update_population(old_population, old_idle)

    city.happiness_amount = 140.0
    city.happiness_next_threshold = 1000.0
    bar._show_flow_tooltip(Vector2(100, 100))
    var happiness_title: Label = bar._flow_tooltip_content.get_child(0) as Label
    _check(happiness_title != null and happiness_title.text.contains("140 / 1000"),
        "the happiness tooltip shows the current amount and threshold", state)
    city.happiness_amount = 141.0
    bar._flow_locked = true
    bar._process_tooltips(0.1, bar.segment_global_rect("happiness").get_center())
    happiness_title = bar._flow_tooltip_content.get_child(0) as Label
    _check(happiness_title != null and happiness_title.text.contains("141 / 1000"),
        "the open happiness tooltip refreshes when the amount changes", state)

    city.total_population = 21
    city.entertainment_balance = -3.5
    city.entertainment_income_sources = {"City": 10.0, "Theater": 4.0}
    city.entertainment_expense_sources = {"Citizens": 17.5}
    bar.update_happiness()
    var entertainment_value: Label = bar.get_node(
            "StatusBarBox/SegmentsBox/SegmentEntertainment/Value") as Label
    _check(entertainment_value != null and entertainment_value.text == "-3.5",
        "the entertainment segment shows the signed balance (got: %s)"
            % (entertainment_value.text if entertainment_value != null else "<none>"), state)
    var entertainment_pos = bar.segment_global_rect("entertainment").get_center()
    bar._process_tooltips(10.0, entertainment_pos)
    var entertainment_rows = bar._flow_tooltip_content
    _check(entertainment_rows.get_child_count() == 6
        and entertainment_rows.get_child(0).text.contains("-3.5")
        and entertainment_rows.get_child(2).text.contains("+10")
        and entertainment_rows.get_child(3).text.contains("+4")
        and entertainment_rows.get_child(5).text.contains("-17.5"),
        "entertainment shows income sources and citizens", state)

    city.public_order_building_income = 1.0
    city.public_order_worker_income = 3.0
    var order_pos = bar.segment_global_rect("public_order").get_center()
    bar._process_tooltips(10.0, order_pos)
    var rows = bar._flow_tooltip_content
    _check(rows.get_child_count() == 7 and rows.get_child(0).text.contains("+3.5")
        and rows.get_child(6).text.contains("-10.5"), "order shows income sources and citizens", state)
    city.public_order_worker_income = 0.0
    bar._process_tooltips(0.1, order_pos)
    _check(rows.get_child_count() == 6 and rows.get_child(0).text.contains("+0.5"),
        "order refreshes when the lawkeeper stops working", state)

    # Touch gestures: a single tap jumps to the city screen on release, a long
    # tap opens the breakdown tooltip and does not navigate.
    bar.hide_all_tooltips()
    var mock := MockMap.new()
    bar.main_map = mock
    var away := Vector2(500, 500)
    var tap_map := {
        "population": ["city", ""],
        "treasury": ["policies", ""],
        "happiness": ["resources:happiness", "Happiness"],
        "entertainment": ["resources:culture", "Entertainment"],
        "public_order": ["resources:public_order", "Public Order"],
        "health": ["resources:health", "Health"],
    }
    for key in tap_map:
        var pos: Vector2 = bar.segment_global_rect(key).get_center()
        mock.opened.clear()
        _touch(bar, 0, pos, true)
        _check(mock.opened.is_empty(), "a touch press on %s does not navigate yet" % key, state)
        var emulated := InputEventMouseButton.new()
        emulated.button_index = MOUSE_BUTTON_LEFT
        emulated.pressed = true
        emulated.device = InputEvent.DEVICE_ID_EMULATION
        bar._on_segment_gui_input(emulated, key)
        _check(mock.opened.is_empty(), "the emulated mouse press of %s does not navigate" % key, state)
        _touch(bar, 0, pos, false)
        _check(mock.opened == [tap_map[key][0]],
            "a single tap on %s navigates on release (got %s)" % [key, str(mock.opened)], state)
        bar.hide_all_tooltips()
        mock.treasury_shown = false
        mock.hide_treasury_calls = 0
        _touch(bar, 0, pos, true)
        bar._process_tooltips(0.1, away)
        _check(not bar._touch_long_shown, "the long tap of %s waits out the delay" % key, state)
        bar._process_tooltips(1.0, away)
        var shown := false
        match key:
            "population":
                shown = bar._population_tooltip_panel.visible
            "treasury":
                shown = mock.treasury_shown
            _:
                shown = bar._flow_tooltip_panel.visible \
                        and bar._flow_segment == key \
                        and bar._flow_tooltip_content.get_child(0).text.contains(tap_map[key][1])
        _check(shown, "a long tap on %s opens its tooltip" % key, state)
        _touch(bar, 0, pos, false)
        _check(mock.opened == [tap_map[key][0]],
            "the long tap on %s does not navigate" % key, state)
        bar._process_tooltips(0.1, away)
        var still_shown := false
        match key:
            "population":
                still_shown = bar._population_tooltip_panel.visible
            "treasury":
                still_shown = mock.treasury_shown
            _:
                still_shown = bar._flow_tooltip_panel.visible
        _check(still_shown, "the %s tooltip stays after the lift" % key, state)
        _touch(bar, 0, away, true)
        var dismissed := false
        match key:
            "population":
                dismissed = not bar._population_tooltip_panel.visible
            "treasury":
                dismissed = not mock.treasury_shown and mock.hide_treasury_calls > 0
            _:
                dismissed = not bar._flow_tooltip_panel.visible
        _check(dismissed, "a new touch dismisses the %s tooltip" % key, state)
        _touch(bar, 0, away, false)
        mock.opened.clear()

    # A moving finger cancels the hold instead of opening a tooltip or a tab.
    bar.hide_all_tooltips()
    var pop_pos: Vector2 = bar.segment_global_rect("population").get_center()
    mock.opened.clear()
    _touch(bar, 0, pop_pos, true)
    _touch_drag(bar, 0, pop_pos + Vector2(30, 0))
    bar._process_tooltips(1.0, away)
    _check(not bar._population_tooltip_panel.visible,
        "a drag cancels the hold before the tooltip opens", state)
    _touch(bar, 0, pop_pos + Vector2(30, 0), false)
    _check(mock.opened.is_empty(), "a drag does not navigate", state)

    # A real mouse press keeps its immediate jump.
    mock.opened.clear()
    var mouse := InputEventMouseButton.new()
    mouse.button_index = MOUSE_BUTTON_LEFT
    mouse.pressed = true
    mouse.device = 0
    bar._on_segment_gui_input(mouse, "population")
    _check(mock.opened == ["city"], "a real mouse press still navigates at once", state)

    bar.queue_free()
    if state["failed"]:
        print("STATUS BAR TEST FAILED")
        quit(1)
    else:
        print("STATUS BAR TEST OK")
        quit(0)

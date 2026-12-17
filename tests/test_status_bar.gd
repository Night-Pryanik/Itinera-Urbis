# Headless test of the status bar over the map:
#   godot --headless --path . --script res://tests/test_status_bar.gd
#
# The bar is built by status_bar.setup from a scene skeleton. The test verifies
# the structure it builds: the four segments exist, the health one stays hidden
# (the mechanic is not wired yet), the treasury is a RichTextLabel while the rest
# are plain Labels, and the bar fits the viewport width.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _check(condition: bool, label: String, state: Dictionary) -> void:
    if not condition:
        state["failed"] = true
        print("FAIL: " + label)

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

    _check(segments_box.get_child_count() == 5, "five segments", state)
    var health: Control = bar.get_node_or_null("StatusBarBox/SegmentsBox/SegmentHealth")
    _check(health != null and not health.visible, "health segment is hidden", state)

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

    bar.queue_free()
    if state["failed"]:
        print("STATUS BAR TEST FAILED")
        quit(1)
    else:
        print("STATUS BAR TEST OK")
        quit(0)

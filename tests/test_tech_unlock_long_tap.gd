# Headless test of the long tap on an icon of the unlocked content of a technology.
#   godot --headless --path . --script res://tests/test_tech_unlock_long_tap.gd
#
# On a touch screen there is no hover, so Godot never shows the tooltip of the small
# icons on a technology button by itself. A hold must start the hover delay from the
# raw touch, open the same wrapping tooltip at the finger, keep it after the lift and
# yield to a short tap, a pan, a pinch or the next gesture.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const WrappedTooltip = preload("res://scripts/wrapped_tooltip.gd")
const SETTLE_FRAMES := 4

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state := {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", state)
    if city_ui == null:
        _finish(state)
        return
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var tree = city_ui.tech_tree
    tree.set_zoom(1.0)
    await process_frame

    var icon := _visible_unlock_icon(tree)
    check(icon != null and not str(icon.tooltip_text).is_empty(),
            "a technology button has a visible unlock icon with a tooltip", state)
    if icon == null:
        _finish(state)
        return
    var pos: Vector2 = icon.get_global_rect().get_center()
    var tip: String = str(icon.tooltip_text)
    var carrier := WrappedTooltip.find_carrier(icon)
    check(carrier != null and str(carrier.tooltip_text) == tip,
            "hover uses a wrapping tooltip with the same text", state)
    check(tree._unlock_tooltip_panel != null
            and tree._unlock_tooltip_panel.theme_type_variation == &"SurfaceTooltip"
            and tree._unlock_tooltip_panel.mouse_filter == Control.MOUSE_FILTER_IGNORE,
            "the touch tooltip uses the tooltip surface and does not block input", state)

    # A short tap keeps its old meaning: it does not open the tooltip.
    _touch(0, pos, true)
    await process_frame
    check(tree._unlock_long_tap_index == 0, "a touch on an icon starts the hold", state)
    tree._process_unlock_long_tap(tree._unlock_long_tap_delay * 0.5)
    check(not tree._unlock_tooltip_panel.visible, "the tooltip waits out the delay", state)
    _touch(0, pos, false)
    await process_frame
    check(tree._unlock_long_tap_index == -1, "lifting early cancels the hold", state)
    check(not tree._unlock_tooltip_panel.visible, "a short tap does not show the tooltip", state)
    check(not tree._suppress_click, "a short tap still presses the technology button", state)

    # A hold shows the very same tip as the hover of the icon, anchored at the finger.
    _touch(0, pos, true)
    await process_frame
    check(tree._unlock_long_tap_index == 0, "a second touch starts a new hold", state)
    tree._process_unlock_long_tap(tree._unlock_long_tap_delay + 0.1)
    check(tree._unlock_tooltip_panel.visible, "a long tap shows the unlock tooltip", state)
    check(tree._unlock_tooltip_label.text == tip,
            "the tooltip holds the text of the hover tooltip", state)
    check(tree._unlock_tooltip_label.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART,
            "the tooltip wraps long hints", state)
    var tip_rect: Rect2 = tree._unlock_tooltip_panel.get_global_rect()
    check(tip_rect.grow(20.0).has_point(pos), "the tooltip is anchored at the finger", state)
    var tip_end: Vector2 = tip_rect.position + tip_rect.size
    var vp_size: Vector2 = tree.get_viewport_rect().size
    check(tip_rect.position.x >= -1.0 and tip_rect.position.y >= -1.0
            and tip_end.x <= vp_size.x + 1.0 and tip_end.y <= vp_size.y + 1.0,
            "the tooltip stays inside the viewport", state)
    check(tree._suppress_click,
            "the emulated release of a long tap does not select the tech", state)
    check(tree._unlock_long_tap_index == -1, "the hold is spent once the tooltip is shown", state)

    # There is no hover after the lift, so the tooltip stays until the next gesture.
    _touch(0, pos, false)
    await process_frame
    check(tree._unlock_tooltip_panel.visible, "the tooltip stays after the finger is lifted", state)

    # A new touch dismisses it and can begin another hold.
    _touch(0, pos + Vector2(2, 2), true)
    await process_frame
    check(not tree._unlock_tooltip_panel.visible, "a new touch dismisses the tooltip", state)
    check(not tree._suppress_click, "the next short tap is not suppressed", state)
    _touch(0, pos + Vector2(2, 2), false)
    await process_frame

    # A drag scrolls the tree instead of inspecting an icon.
    _touch(0, pos, true)
    await process_frame
    _drag(0, pos + Vector2(40, 0))
    await process_frame
    check(tree._unlock_long_tap_index == -1, "a drag cancels the hold", state)
    check(not tree._unlock_tooltip_panel.visible, "a drag dismisses the tooltip", state)
    tree._process_unlock_long_tap(tree._unlock_long_tap_delay + 0.1)
    check(not tree._unlock_tooltip_panel.visible, "a cancelled hold cannot open the tooltip", state)
    _touch(0, pos + Vector2(40, 0), false)
    await process_frame

    # The finger can hold still until the tooltip opens and then drag the tree without
    # lifting: the pan (driven by the emulated mouse of the touch) is never blocked,
    # and the tooltip gives way to the scroll.
    _touch(0, pos, true)
    await process_frame
    _mouse_button(pos, true)
    tree._process_unlock_long_tap(tree._unlock_long_tap_delay + 0.1)
    check(tree._unlock_tooltip_panel.visible, "the hold opens the tooltip before scrolling", state)
    var scroll_before: int = tree._scroll.scroll_horizontal
    _mouse_motion(pos - Vector2(40, 0))
    _mouse_motion(pos - Vector2(120, 0))
    check(tree._dragging, "a drag after the long tap still pans the tree", state)
    check(not tree._unlock_tooltip_panel.visible,
            "scrolling with the same finger hides the tooltip", state)
    check(tree._scroll.scroll_horizontal > scroll_before,
            "the tree really scrolls under the held finger", state)
    _mouse_button(pos - Vector2(120, 0), false)
    _touch(0, pos - Vector2(120, 0), false)
    await process_frame
    check(tree._unlock_long_tap_index == -1, "the scrolling gesture ends the hold", state)

    # A second finger is a pinch, not an inspection: it cancels the hold and hides the tip.
    # The previous scroll moved the icon away, so return to it first.
    tree._apply_scroll_position(float(scroll_before), float(tree._scroll.scroll_vertical))
    await process_frame
    icon = _visible_unlock_icon(tree)
    pos = icon.get_global_rect().get_center()
    _touch(0, pos, true)
    await process_frame
    tree._process_unlock_long_tap(tree._unlock_long_tap_delay + 0.1)
    check(tree._unlock_tooltip_panel.visible,
            "the hold shows the tooltip for the pinch check", state)
    _touch(1, pos + Vector2(20, 0), true)
    await process_frame
    check(tree._pinching, "two fingers start a pinch", state)
    check(not tree._unlock_tooltip_panel.visible, "a pinch dismisses the tooltip", state)
    _touch(0, pos, false)
    _touch(1, pos + Vector2(20, 0), false)
    await process_frame

    # A rebuild must not leave a stale tooltip on screen.
    tree._show_unlock_tooltip(tip, pos)
    check(tree._unlock_tooltip_panel.visible, "the tooltip can be shown again", state)
    tree.rebuild()
    check(not tree._unlock_tooltip_panel.visible, "rebuilding the tree hides the tooltip", state)

    _finish(state)

func _visible_unlock_icon(tree) -> TextureRect:
    var scroll: ScrollContainer = tree._scroll
    var clip := scroll.get_global_rect().grow(-24.0)
    for entry in tree._tech_nodes.values():
        var btn: Button = entry.get("button")
        if not is_instance_valid(btn) or not clip.has_point(btn.get_global_rect().get_center()):
            continue
        var strip := btn.get_node_or_null("UnlockIconsScroll") as ScrollContainer
        if strip == null or not clip.has_point(strip.get_global_rect().get_center()):
            continue
        var row := strip.get_node_or_null("UnlockIconsRow") as HBoxContainer
        if row == null:
            continue
        for child in row.get_children():
            if child is TextureRect and not str(child.tooltip_text).is_empty():
                var rect: Rect2 = child.get_global_rect()
                var center: Vector2 = rect.get_center()
                if clip.has_point(center) and strip.get_global_rect().has_point(center):
                    return child as TextureRect
    return null

func _touch(index: int, pos: Vector2, pressed: bool) -> void:
    var event := InputEventScreenTouch.new()
    event.index = index
    event.position = pos
    event.pressed = pressed
    get_root().push_input(event, true)

func _drag(index: int, pos: Vector2) -> void:
    var event := InputEventScreenDrag.new()
    event.index = index
    event.position = pos
    get_root().push_input(event, true)

func _mouse_button(pos: Vector2, pressed: bool) -> void:
    var event := InputEventMouseButton.new()
    event.button_index = MOUSE_BUTTON_LEFT
    event.position = pos
    event.global_position = pos
    event.pressed = pressed
    get_root().push_input(event, true)

func _mouse_motion(pos: Vector2) -> void:
    var event := InputEventMouseMotion.new()
    event.position = pos
    event.global_position = pos
    event.button_mask = MOUSE_BUTTON_MASK_LEFT
    get_root().push_input(event, true)

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH UNLOCK LONG TAP TEST FAILED")
        quit(1)
    else:
        print("TECH UNLOCK LONG TAP TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if cond:
        print("OK: ", msg)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + msg)

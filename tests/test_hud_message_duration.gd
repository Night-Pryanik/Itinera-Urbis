# Headless test for the "HUD message display time" setting:
#   godot --headless --path . --script res://tests/test_hud_message_duration.gd
#
# Verifies:
#   1. The slider in the settings (the "Interface" tab): range 1..10, step 0.5; the
#      key interface/hud_message_duration is saved to user://settings.cfg and read
#      back when the settings are reopened; the value label follows the slider.
#   2. The HUD timer (hud_message.gd) on a bare panel: set_message_duration()
#      clamps to 1..10, a message stays visible for the whole duration and hides
#      on the first tick past it.
#   3. On the live scene MainMap.tscn: the value saved by the settings menu is read
#      by main_map._load_settings() and applied to the HUD at start; a change of the
#      slider reaches the running HUD at once (through apply_settings()).
#
# The panel of the HUD is built by hand instead of being taken from MainMap.tscn:
# the timing is then driven by explicit _process() calls, with the engine tick
# switched off, and does not depend on the real frame rate.
extends SceneTree

# Hang watchdog: without it a break in the _run() coroutine looks like eternal
# silence from the outside. Details — in tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}

    # --- 1. Settings menu: the slider, the label and the config key ---
    var settings = load("res://scenes/settings_menu.tscn").instantiate()
    get_root().add_child(settings)
    await process_frame
    var slider = settings.find_child("HudMessageDurationSlider", true, false)
    var value_label = settings.find_child("HudMessageDurationValueLabel", true, false)
    check(slider != null, "slider HudMessageDurationSlider found", state)
    check(value_label != null, "label HudMessageDurationValueLabel found", state)
    if slider != null:
        check(is_equal_approx(slider.min_value, 1.0) and is_equal_approx(slider.max_value, 30.0),
            "slider is set from 1 to 30 seconds", state)
        check(is_equal_approx(slider.step, 0.5), "slider step is 0.5 second", state)
        check(is_equal_approx(slider.value, 15.0),
            "without a settings file the slider starts at 15 seconds", state)
        slider.value = 5.0
    settings.save_settings()
    check(value_label != null and value_label.text == "5.0 sec",
        "the value label shows \"5.0 sec\" (got: %s)"
            % (value_label.text if value_label else "null"), state)
    var cfg = ConfigFile.new()
    var err = cfg.load("user://settings.cfg")
    check(err == OK, "settings.cfg saved", state)
    if err == OK:
        check(is_equal_approx(float(cfg.get_value("interface", "hud_message_duration", 0.0)), 5.0),
            "key interface/hud_message_duration saved with value 5", state)

    # Reopening the settings reads the saved value.
    settings.queue_free()
    await process_frame
    var settings2 = load("res://scenes/settings_menu.tscn").instantiate()
    get_root().add_child(settings2)
    await process_frame
    var slider2 = settings2.find_child("HudMessageDurationSlider", true, false)
    check(slider2 != null and is_equal_approx(slider2.value, 5.0),
        "the slider reads the saved value 5", state)

    # --- 2. The HUD messages on a bare panel ---
    var hud_script = load("res://scripts/hud_message.gd")
    var hud = hud_script.new()
    var vbox = VBoxContainer.new()
    vbox.name = "VBoxContainer"
    hud.add_child(vbox)
    get_root().add_child(hud)
    await process_frame
    # The engine must not tick the panel: the timing below is driven by hand.
    hud.set_process(false)
    check(is_equal_approx(hud.message_duration, 15.0), "the HUD default duration is 15 seconds", state)
    hud.set_message_duration(100.0)
    check(is_equal_approx(hud.message_duration, 30.0), "clamp from above: 100 -> 30 seconds", state)
    hud.set_message_duration(0.0)
    check(is_equal_approx(hud.message_duration, 1.0), "clamp from below: 0 -> 1 second", state)
    hud.set_message_duration(4.0)
    hud.show_message("hello")
    check(hud.get_message_texts() == ["hello"], "show_message() adds a message", state)
    var buttons: Array = hud.get_message_buttons()
    check(buttons.size() == 1, "every message gets its own button", state)
    var first_button: Button = buttons[0] if not buttons.is_empty() else null
    if first_button != null:
        check(first_button.get_class() == "Button", "the message button is a button", state)
        check(is_equal_approx(first_button.size.x, first_button.size.y),
            "the message button is square before rounding", state)
        var normal_style = first_button.get_theme_stylebox("normal") as StyleBoxFlat
        check(normal_style != null and normal_style.corner_radius_top_left >= int(first_button.size.x / 2.0),
            "the message button is round", state)
        var tooltip = WrappedTooltip.find_carrier(first_button)
        check(tooltip != null and tooltip.tooltip_text == "hello",
            "the tooltip carries the message text", state)
        var icon = first_button.get_node_or_null("Icon")
        check(icon != null and icon.texture != null, "the message button shows an icon", state)
    hud._process(3.9)
    check(hud.get_message_texts().size() == 1, "3.9 s into a 4 s message the message stays", state)
    hud._process(0.2)
    check(hud.get_message_texts().is_empty(), "past the duration the message disappears", state)
    check(first_button != null and not first_button.is_inside_tree(),
        "the expired button leaves the screen", state)

    # Several messages in one row, each with its own timer; the survivors slide left.
    hud.show_message("first")
    hud.show_message("second")
    hud.show_message("third")
    buttons = hud.get_message_buttons()
    check(buttons.size() == 3, "three messages make three buttons", state)
    if buttons.size() == 3:
        var step: float = hud.BUTTON_SIZE + hud.BUTTON_GAP
        check(is_equal_approx(buttons[0].position.x, 0.0)
                and is_equal_approx(buttons[1].position.x, step)
                and is_equal_approx(buttons[2].position.x, step * 2.0),
            "the buttons are laid out in one horizontal row", state)
        check(buttons[1].position.x - buttons[0].position.x - hud.BUTTON_SIZE > 0.0,
            "there is a gap between neighbour buttons", state)
    hud._process(3.0)
    hud.show_message("fourth")
    hud._process(1.1)
    check(hud.get_message_texts() == ["fourth"], "each message expires on its own timer", state)
    buttons = hud.get_message_buttons()
    check(buttons.size() == 1, "one button remains after the other three expire", state)
    if buttons.size() == 1:
        var survivor: Button = buttons[0]
        check(survivor.position.x > 0.0, "the remaining button slides instead of jumping", state)
        await create_timer(0.5).timeout
        check(is_equal_approx(survivor.position.x, 0.0),
            "the remaining button reaches the edge of the HUD (got %.2f)" % survivor.position.x, state)
    hud.show_message("paused")
    paused = true
    hud._process(10.0)
    check(hud.get_message_texts() == ["fourth", "paused"],
        "the message timers freeze while the game is paused", state)
    paused = false
    hud._process(5.0)
    check(hud.get_message_texts().is_empty(),
        "the message timers resume after the pause", state)
    hud.set_message_duration(10.0)
    hud.show_message("blink")
    buttons = hud.get_message_buttons()
    var blink_button: Button = buttons[0] if not buttons.is_empty() else null
    hud._process(4.0)
    check(blink_button != null and is_equal_approx(blink_button.modulate.a, 1.0),
        "the button does not blink while more than 5 seconds remain", state)
    hud._process(1.25)
    await create_timer(0.25).timeout
    check(blink_button != null and blink_button.modulate.a < 0.95,
        "the button blinks during the last 5 seconds (alpha %.2f)"
            % (blink_button.modulate.a if blink_button != null else 1.0), state)
    paused = true
    var alpha_at_pause: float = blink_button.modulate.a if blink_button != null else 1.0
    await create_timer(0.25).timeout
    check(blink_button != null and blink_button.modulate.a > alpha_at_pause + 0.2,
        "the button keeps blinking while the game is paused (alpha %.2f -> %.2f)"
            % [alpha_at_pause, blink_button.modulate.a if blink_button != null else 1.0], state)
    paused = false
    await process_frame
    hud._process_messages(5.0, Vector2(-10000.0, -10000.0))
    check(hud.get_message_texts().is_empty(), "the blinking message expires at the end of its duration", state)

    # Hovering a button stops its timer, like a toast notification in Stellaris.
    hud.set_message_duration(10.0)
    hud.show_message("hover")
    await process_frame
    buttons = hud.get_message_buttons()
    var hover_button: Button = buttons[0] if not buttons.is_empty() else null
    var hover_point: Vector2 = hover_button.get_global_rect().get_center() if hover_button != null else Vector2.ZERO
    hud._process_messages(6.0, Vector2(-10000.0, -10000.0))
    check(hud.get_message_texts() == ["hover"],
        "the message ages while the cursor is away from the button", state)
    hud._process_messages(5.0, hover_point)
    check(hud.get_message_texts() == ["hover"],
        "the timer does not advance while the cursor is over the button", state)
    hud._process_messages(5.0, hover_point)
    check(hud.get_message_texts() == ["hover"],
        "the message survives past its duration while hovered", state)
    hud._process_messages(5.0, Vector2(-10000.0, -10000.0))
    check(hud.get_message_texts().is_empty(),
        "the timer resumes after the cursor leaves the button", state)

    # A right click on a button dismisses its message.
    hud.set_message_duration(20.0)
    hud.show_message("first click")
    hud.show_message("second click")
    buttons = hud.get_message_buttons()
    if buttons.size() == 2:
        var right_click := InputEventMouseButton.new()
        right_click.button_index = MOUSE_BUTTON_RIGHT
        right_click.pressed = true
        buttons[0].gui_input.emit(right_click)
        check(hud.get_message_texts() == ["second click"],
            "a right click removes the message button (left: %s)" % str(hud.get_message_texts()), state)
        var left_click := InputEventMouseButton.new()
        left_click.button_index = MOUSE_BUTTON_LEFT
        left_click.pressed = true
        buttons[1].gui_input.emit(left_click)
        check(hud.get_message_texts() == ["second click"],
            "a left click does not dismiss the message button", state)
        await create_timer(0.5).timeout
        var remaining: Array = hud.get_message_buttons()
        check(remaining.size() == 1 and is_equal_approx(remaining[0].position.x, 0.0),
            "the remaining button slides to the edge after the right-click dismissal", state)
    await process_frame
    get_root().remove_child(hud)
    hud.free()
    await process_frame

    # The message tray wraps by screen width instead of extending past the viewport.
    var wrap_hud = hud_script.new()
    var wrap_vbox = VBoxContainer.new()
    wrap_vbox.name = "VBoxContainer"
    wrap_hud.add_child(wrap_vbox)
    get_root().add_child(wrap_hud)
    await process_frame
    wrap_hud.set_message_duration(20.0)
    for message_index in 7:
        wrap_hud.show_message("wrap %d" % message_index)
    var wrap_buttons: Array = wrap_hud.get_message_buttons()
    check(wrap_hud._layout_columns_for_available_width(212.0) == 3,
        "the screen width produces three message columns", state)
    check(wrap_buttons.size() == 7,
        "all wrapped messages remain in the tray", state)
    if wrap_buttons.size() == 7:
        var second_row: Vector2 = wrap_hud._target_position_for_index(3, 3)
        var third_row: Vector2 = wrap_hud._target_position_for_index(6, 3)
        check(is_equal_approx(second_row.x, 0.0)
                and is_equal_approx(second_row.y, 70.0),
            "the fourth message starts the second row", state)
        check(is_equal_approx(third_row.x, 0.0)
                and is_equal_approx(third_row.y, 140.0),
            "the seventh message starts the third row", state)
    get_root().remove_child(wrap_hud)
    wrap_hud.free()
    await process_frame

    # --- 3. The live map: read at start, applied on a change ---
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    # The clock timer is created after the map applies the message duration.
    while main_map._clock_timer == null:
        await process_frame
    check(is_equal_approx(main_map.hud_message_duration, 5.0),
        "main_map._load_settings() read 5 from cfg (got: %s)" % main_map.hud_message_duration, state)
    check(is_equal_approx(main_map.hud.message_duration, 5.0),
        "the setting was applied to the HUD at map start", state)

    slider2.value = 7.5
    main_map.apply_settings()
    check(is_equal_approx(main_map.hud.message_duration, 7.5),
        "apply_settings() pushed the new value into the running HUD", state)

    # The message row sits to the right of the HUD panel, under the status bar.
    var game_data = get_root().get_node("GameData")
    main_map.hud.show_message("live", game_data.HUD_MESSAGE_NORMAL)
    main_map.hud.show_message("second", game_data.HUD_MESSAGE_NORMAL)
    await process_frame
    await process_frame
    var tray = main_map.hud.find_child("MessageTray", true, false)
    check(tray != null and tray.get_parent() == main_map.hud,
        "the message tray belongs to the HUD", state)
    check(main_map.hud.get_node_or_null("VBoxContainer/MapMessageLabel") == null,
        "the HUD no longer shows the message text inside the panel", state)
    var live_buttons: Array = main_map.hud.get_message_buttons()
    check(live_buttons.size() == 2, "two live messages give two buttons (got %d)" % live_buttons.size(), state)
    if live_buttons.size() == 2:
        var hud_rect: Rect2 = main_map.hud.get_global_rect()
        var first_rect: Rect2 = live_buttons[0].get_global_rect()
        var second_rect: Rect2 = live_buttons[1].get_global_rect()
        check(first_rect.position.x >= hud_rect.end.x,
            "the message row starts right of the HUD (button %.1f, HUD right %.1f)"
                % [first_rect.position.x, hud_rect.end.x], state)
        check(first_rect.position.y >= main_map.top_right_panel.get_global_rect().end.y - 0.5,
            "the message row sits under the status bar (got %.1f)" % first_rect.position.y, state)
        check(second_rect.position.x >= first_rect.end.x,
            "the second button lies to the right of the first", state)
        var ih = main_map.input_handler
        var center: Vector2 = first_rect.get_center()
        var motion := InputEventMouseMotion.new()
        motion.global_position = center
        ih.handle_input(motion)
        check(ih._hovered_hex == null,
            "the map does not react to the cursor over a message button", state)
        main_map.clear_selection()
        var press := InputEventMouseButton.new()
        press.button_index = MOUSE_BUTTON_LEFT
        press.pressed = true
        press.global_position = center
        ih.handle_input(press)
        var release := InputEventMouseButton.new()
        release.button_index = MOUSE_BUTTON_LEFT
        release.pressed = false
        release.global_position = center
        ih.handle_input(release)
        check(not main_map.control_panel.has_selection(),
            "a click on a message button does not select a hex", state)
        check(not ih._map_input_allowed_at(center),
            "zoom and touch input are blocked over a message button", state)

    settings2.queue_free()
    _finish(main_map, state)

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("HUD MESSAGE DURATION TEST FAILED")
        quit(1)
    else:
        print("HUD MESSAGE DURATION TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

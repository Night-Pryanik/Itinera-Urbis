# Headless test of the FOCUS RULE of the map scrolling: the map is scrolled only while the
# window of the game holds the focus.
#   godot --headless --path . --script res://tests/test_scroll_focus.gd
#
# The polled ways of moving the map — the cursor at the edge of the window and the arrow
# keys — do not stop by themselves when the game goes to the background: the cursor stays
# where it was, and a key pressed before the switch never sends its release here. They are
# therefore gated by the focus. The focus is simulated by the notifications the engine
# sends to the tree: the application ones (the game as a whole went to the background) and
# the window ones (the focus moved between the windows of the game).
#
# Checks (live MainMap scene):
#   1. The state starts from the window itself: a headless window reports the focus.
#   2. Edge scrolling: the bottom edge moves the map while focused, stands still after the
#      focus is lost (with the cursor still at the edge), and moves again after the return.
#   3. Keyboard scrolling: the same for a held arrow key (with the key still pressed in the
#      input state).
#   4. Drag: the loss of the focus ends a drag in flight, and a movement with the button
#      still held does not move the map until the focus returns; a new drag works then.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

# The starting offset of the measurements: away from the corners of the reachable area, so
# that a scroll towards either side is not stopped by the clamp at once.
var _start: Vector2 = Vector2.ZERO

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    # The cursor of a headless run sits at (0,0), inside the margin of the top left corner:
    # the map would scroll while the scene is coming up. The setting is assigned AFTER the
    # frames: in --script mode _ready() (and with it _load_settings) runs on the first frame
    # and would put the saved value back.
    main_map.use_edge_scrolling = false
    for _i in range(4):
        await process_frame
    main_map.use_edge_scrolling = false
    # The scroll is measured in world units: pin the zoom that converts the screen distance
    # into them, so the saved zoom of the machine does not shape the result.
    main_map.set_zoom(1.0)
    var max_scroll: Vector2 = main_map.get_max_scroll()
    _start = Vector2(minf(200.0, max_scroll.x * 0.5), minf(200.0, max_scroll.y * 0.5))

    var ih = main_map.input_handler
    var vp_size: Vector2 = get_root().get_visible_rect().size

    if WATCHDOG.wants_case("initial"):
        _test_initial(state, ih)
    if WATCHDOG.wants_case("edge"):
        await _test_edge(state, main_map, ih, vp_size)
    if WATCHDOG.wants_case("keyboard"):
        await _test_keyboard(state, main_map, ih)
    if WATCHDOG.wants_case("drag"):
        await _test_drag(state, main_map, ih, vp_size)

    _finish(state)

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("SCROLL FOCUS TEST FAILED")
        quit(1)
    else:
        print("SCROLL FOCUS TEST OK")
        quit(0)

# -------------------------------------------------------
# 1. The initial state
# -------------------------------------------------------
func _test_initial(state: Dictionary, ih) -> void:
    check(ih.window_focused,
            "the focus state must be taken from the window itself at start", state)

# -------------------------------------------------------
# 2. Edge scrolling
# -------------------------------------------------------
func _test_edge(state: Dictionary, main_map, ih, vp_size: Vector2) -> void:
    main_map.use_edge_scrolling = true
    main_map.scroll_offset = _start
    await _set_cursor(Vector2(vp_size.x * 0.5, vp_size.y - 1.0))

    var before: Vector2 = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset.y < before.y,
            "the bottom edge must scroll the map while the window is focused (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
    check(not ih.window_focused,
            "the loss of the application focus must reach the handler", state)
    # The experiment stays honest: the cursor is still at the edge, only the focus is gone.
    var mouse_pos: Vector2 = main_map.get_viewport().get_mouse_position()
    check(mouse_pos.y >= vp_size.y - 2.0,
            "the cursor must still stand at the bottom edge (cursor %s, viewport %s)"
            % [str(mouse_pos), str(vp_size)], state)

    before = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset == before,
            "an unfocused window must not scroll the map by the screen edge (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(NOTIFICATION_APPLICATION_FOCUS_IN)
    check(ih.window_focused,
            "the return of the application focus must reach the handler", state)
    before = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset.y < before.y,
            "the bottom edge must scroll the map again after the focus returns (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    main_map.use_edge_scrolling = false

# -------------------------------------------------------
# 3. Keyboard scrolling
# -------------------------------------------------------
func _test_keyboard(state: Dictionary, main_map, ih) -> void:
    check(not main_map.use_edge_scrolling, "the edge scrolling must be off in this case", state)
    main_map.scroll_offset = _start
    await _set_key(KEY_LEFT, true)

    var before: Vector2 = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset.x > before.x,
            "the held arrow key must move the map while the window is focused (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
    check(not ih.window_focused,
            "the loss of the window focus must reach the handler", state)
    # The key stays pressed in the input state: the map stands still because of the focus
    # and not because the key was released behind the back of the experiment.
    check(Input.is_key_pressed(KEY_LEFT),
            "the key must still be held in the input state", state)

    before = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset == before,
            "an unfocused window must not move the map by the arrow keys (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
    check(ih.window_focused,
            "the return of the window focus must reach the handler", state)
    before = main_map.scroll_offset
    ih.handle_process(0.1)
    check(main_map.scroll_offset.x > before.x,
            "the held arrow key must move the map again after the focus returns (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    _release_keys()
    await process_frame

# -------------------------------------------------------
# 4. Drag
# -------------------------------------------------------
func _test_drag(state: Dictionary, main_map, ih, vp_size: Vector2) -> void:
    main_map.use_edge_scrolling = false
    main_map.scroll_offset = _start
    var center: Vector2 = vp_size * 0.5

    await _mouse_button(center, true)
    await _mouse_motion(center + Vector2(60.0, 0.0), true)
    check(ih.is_dragging, "a movement with the button held must start a drag", state)
    check(main_map.scroll_offset.x > _start.x,
            "the drag must move the map (%s -> %s)" % [str(_start), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(NOTIFICATION_APPLICATION_FOCUS_OUT)
    check(not ih.is_dragging,
            "the loss of the focus must end the drag in flight", state)

    var before: Vector2 = main_map.scroll_offset
    await _mouse_motion(center + Vector2(160.0, 0.0), true)
    check(main_map.scroll_offset == before,
            "a movement with the button held in an unfocused window must not move the map (%s -> %s)"
            % [str(before), str(main_map.scroll_offset)], state)

    get_root().propagate_notification(NOTIFICATION_APPLICATION_FOCUS_IN)
    await _mouse_button(center + Vector2(160.0, 0.0), false)

    # A fresh drag after the return: the map must obey the mouse again.
    main_map.scroll_offset = _start
    await _mouse_button(center, true)
    await _mouse_motion(center + Vector2(60.0, 0.0), true)
    check(ih.is_dragging, "a new drag must start after the focus returns", state)
    check(main_map.scroll_offset.x > _start.x,
            "the new drag must move the map (%s -> %s)" % [str(_start), str(main_map.scroll_offset)], state)
    await _mouse_button(center + Vector2(60.0, 0.0), false)

# The cursor of a headless run does not move by itself, so it is fed through the input
# system. The position of an InputEvent is in WINDOW coordinates, and the window of a
# headless run is a scaled-down copy of the viewport, hence the conversion by the final
# transform of the root.
func _set_cursor(pos: Vector2) -> void:
    var ev = InputEventMouseMotion.new()
    ev.position = pos * get_root().get_final_transform().get_scale()
    ev.global_position = ev.position
    Input.parse_input_event(ev)
    await process_frame

func _mouse_button(pos: Vector2, pressed: bool) -> void:
    var ev = InputEventMouseButton.new()
    ev.button_index = MOUSE_BUTTON_LEFT
    ev.pressed = pressed
    ev.position = pos * get_root().get_final_transform().get_scale()
    ev.global_position = ev.position
    Input.parse_input_event(ev)
    await process_frame

func _mouse_motion(pos: Vector2, button_held: bool) -> void:
    var ev = InputEventMouseMotion.new()
    ev.position = pos * get_root().get_final_transform().get_scale()
    ev.global_position = ev.position
    if button_held:
        ev.button_mask = MOUSE_BUTTON_MASK_LEFT
    Input.parse_input_event(ev)
    await process_frame

# The keyboard state is fed through the input system: the handler polls Input, and a
# headless run has no real keyboard.
func _set_key(key, pressed: bool) -> void:
    var ev := InputEventKey.new()
    ev.keycode = key
    ev.physical_keycode = key
    ev.pressed = pressed
    Input.parse_input_event(ev)
    await process_frame

func _release_keys() -> void:
    for key in [KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
        var ev := InputEventKey.new()
        ev.keycode = key
        ev.physical_keycode = key
        ev.pressed = false
        Input.parse_input_event(ev)

func check(cond: bool, message: String, state: Dictionary) -> void:
    if cond:
        return
    state["failed"] = true
    push_error("ASSERT FAILED: %s" % message)

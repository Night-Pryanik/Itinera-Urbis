# Headless test of the "About" window on a small screen and a large interface size:
#   godot --headless --path . --script res://tests/test_about_window_fit.gd
#
# The plate of the window has a fixed preferred size, so on a phone or at a zoomed
# interface it used to hang below the screen edge with its "Close" button out of reach.
# The plate shrinks to the screen and the paragraphs scroll inside it instead.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const UiScale = preload("res://scripts/ui_scale.gd")

const MENU_SCENE := "res://scenes/main_menu.tscn"
const ABOUT_SCRIPT := "res://scripts/about_window.gd"
const SCREEN := Vector2i(1280, 720)

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _check(condition: bool, label: String, state: Dictionary) -> void:
    if not condition:
        state["failed"] = true
        print("FAIL: " + label)

func _run() -> void:
    var state := {"failed": false}
    var menu = (load(MENU_SCENE) as PackedScene).instantiate()
    get_root().add_child(menu)
    await process_frame
    await process_frame

    UiScale.apply(UiScale.MAXIMUM)
    menu.apply_ui_scale_compensation()
    get_root().size = SCREEN
    await process_frame
    await process_frame

    var screen: Vector2 = get_root().get_visible_rect().size
    _check(screen.y < 680.0,
            "the zoomed canvas is small enough to need a fit (got %s)" % str(screen), state)

    menu._on_about()
    await process_frame
    await process_frame

    var window := _find_about_window()
    _check(window != null and window.visible, "the About window is open", state)
    if window == null:
        _finish(state)
        return

    _check(is_equal_approx(get_root().content_scale_factor,
            UiScale.base_factor() * UiScale.MAXIMUM),
            "the window keeps the global interface scale", state)

    var panel := window._panel as Panel
    var close_button := window.find_child("CloseButton", true, false) as Button
    _check(panel != null, "the window has a plate", state)
    _check(close_button != null, "the window has the Close button", state)
    if panel == null or close_button == null:
        _finish(state)
        return

    var panel_rect := panel.get_global_rect()
    _check(panel_rect.position.x >= -1.0 and panel_rect.position.y >= -1.0
            and panel_rect.end.x <= screen.x + 1.0 and panel_rect.end.y <= screen.y + 1.0,
            "the plate stays inside the screen (%s of %s)" % [str(panel_rect), str(screen)], state)
    _check(panel_rect.size.y < window.PANEL_SIZE.y,
            "the plate shrinks to the screen (got %f)" % panel_rect.size.y, state)

    var button_rect := close_button.get_global_rect()
    _check(button_rect.position.x >= -1.0 and button_rect.position.y >= -1.0
            and button_rect.end.x <= screen.x + 1.0 and button_rect.end.y <= screen.y + 1.0,
            "the Close button stays on the screen (%s)" % str(button_rect), state)

    var scroll := _find_scroll(window)
    _check(scroll != null and scroll.size.y > 0.0,
            "the paragraphs have room to scroll", state)
    if scroll != null:
        var scroll_rect := scroll.get_global_rect()
        _check(scroll_rect.end.y <= button_rect.position.y + 1.0,
                "the scroll area ends above the Close button (%s / %s)"
                        % [str(scroll_rect), str(button_rect)], state)
        var content := scroll.get_child(0) as Control
        _check(content != null and content.size.y > scroll.size.y,
                "the paragraphs overflow the scroll area instead of the plate", state)

    window.queue_free()
    _finish(state)

func _finish(state: Dictionary) -> void:
    UiScale.apply(UiScale.DEFAULT)
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("ABOUT WINDOW FIT TEST FAILED")
        quit(1)
    else:
        print("ABOUT WINDOW FIT TEST OK")
        quit(0)

func _find_about_window() -> Node:
    for child in get_root().get_children():
        var script: Script = child.get_script()
        if script != null and script.resource_path == ABOUT_SCRIPT:
            return child
    return null

func _find_scroll(node: Node) -> ScrollContainer:
    for child in node.get_children():
        if child is ScrollContainer:
            return child
        var found := _find_scroll(child)
        if found != null:
            return found
    return null

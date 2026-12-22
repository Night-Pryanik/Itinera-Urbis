# Headless test of the SHAPE of the toggle buttons of the city interface:
#   godot --headless --path . --script res://tests/test_city_button_corners.gd
#
# The buttons of the top bar and the section buttons of the "Resources" tab carry their
# background as per-node overrides, so they do not inherit the rounded plate of the
# project theme. The helper that paints them must round the corners itself, from the
# control_radius metric of the palette — and must do it again on a palette switch.
#
# Checks:
#   1. Both groups use the control radius of the applied preset in all three button states.
#   2. A preset with another control radius re-styles both groups without reopening the city.
#
# IMPORTANT: the script is compiled BEFORE the autoloads are registered, so we take them
# through the scene tree.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const SETTLE_FRAMES := 3
const FIRST_PRESET := "classic"   # control_radius = 3
const SECOND_PRESET := "aquamarine" # control_radius = 6

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state := {"failed": false}
    var manager := get_root().get_node_or_null("ThemeManager")
    check(manager != null, "the ThemeManager autoload is there", state)
    if manager == null:
        _finish(state)
        return
    var saved_preset: String = str(manager.get_preset_id())
    manager.apply_preset(FIRST_PRESET)

    get_root().get_node("SaveManager").new_game()
    var city_ui = load("res://scenes/CityUI.tscn").instantiate()
    get_root().add_child(city_ui)
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var groups := [
        {"name": "top bar", "buttons": _children(city_ui, "TabBarPanel/TabBar")},
        {"name": "Resources sections", "buttons": _children(city_ui, "ContentPanel/ResourcesPanel/SectionsBar")},
    ]
    for group in groups:
        check(not group["buttons"].is_empty(),
            "the %s group has buttons" % group["name"], state)
    var first_radius := int(manager.metric("control_radius"))
    for group in groups:
        _check_group(group, first_radius, state)

    manager.apply_preset(SECOND_PRESET)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var second_radius := int(manager.metric("control_radius"))
    check(second_radius != first_radius,
        "the two presets have different control radii (got %d and %d)"
            % [first_radius, second_radius], state)
    for group in groups:
        _check_group(group, second_radius, state)

    manager.apply_preset(saved_preset)
    get_root().remove_child(city_ui)
    city_ui.free()
    _finish(state)

func _children(city_ui: Node, path: String) -> Array:
    var node := city_ui.get_node_or_null(path)
    return node.get_children() if node != null else []

func _check_group(group: Dictionary, expected: int, state: Dictionary) -> void:
    for button in group["buttons"]:
        if button == null or not is_instance_valid(button):
            check(false, "a button of the %s group is missing" % group["name"], state)
            continue
        for style_name in ["normal", "hover", "pressed"]:
            var style := button.get_theme_stylebox(style_name) as StyleBoxFlat
            var radii: Array[int] = []
            if style != null:
                radii = [
                    style.corner_radius_top_left,
                    style.corner_radius_top_right,
                    style.corner_radius_bottom_left,
                    style.corner_radius_bottom_right,
                ]
            check(style != null and radii.all(func(radius: int) -> bool: return radius == expected),
                "%s/%s: %s corners take the control radius %d (got %s)"
                    % [group["name"], button.name, style_name, expected, str(radii)], state)

func _finish(state: Dictionary) -> void:
    if state["failed"]:
        print("CITY BUTTON CORNERS TEST FAILED")
        quit(1)
    else:
        print("CITY BUTTON CORNERS TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

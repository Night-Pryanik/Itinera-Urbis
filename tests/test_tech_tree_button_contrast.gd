# Test of the caption contrast of the technology-tree buttons across every theme preset.
#   godot --headless --path . --script res://tests/test_tech_tree_button_contrast.gd
#
# The button's own `text` is empty: the caption is a child Label, so a font colour
# override on the Button does not reach it. On a light palette the theme's dark `text`
# would then sit on the darkened `income` surface of a researched technology and be
# unreadable. For every preset and every state of a technology button, the caption
# actually drawn by the child Label must keep body-text contrast against the fill.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const THEME_SCRIPT = preload("res://scripts/theme_manager.gd")
const SETTLE_FRAMES := 3
const MIN_CONTRAST := 4.5

var _state = {"failed": false}
var _tree = null
var _manager = null

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    _manager = get_root().get_node_or_null("ThemeManager")
    check(_manager != null, "the ThemeManager autoload is there", _state)
    if _manager == null:
        _finish()
        return

    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", _state)
    if city_ui == null:
        _finish()
        return
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    _tree = city_ui.tech_tree
    check(not _tree._tech_nodes.is_empty(), "the tree has technology buttons", _state)
    if _tree._tech_nodes.is_empty():
        _finish()
        return

    var preset_before: String = _manager.get_preset_id()
    var states := [
        ["researched", true, false, false],
        ["researching", false, true, false],
        ["available", false, false, true],
    ]
    for preset in _manager.available_presets():
        var id: String = str(preset["id"])
        check(_manager.apply_preset(id), "applies preset %s" % id, _state)
        for _i in range(SETTLE_FRAMES):
            await process_frame
        for entry in states:
            var label_name: String = str(entry[0])
            var is_unlocked: bool = entry[1]
            var is_current: bool = entry[2]
            var is_available: bool = entry[3]
            var btn: Button = _sample_button()
            _tree._style_button(btn, is_unlocked, is_current, is_available)
            var bg: Color = (btn.get_theme_stylebox("normal") as StyleBoxFlat).bg_color
            var label: Label = _tree._find_label_in_button(btn)
            check(label != null, "%s: the button has a caption label" % id, _state)
            if label == null:
                continue
            var caption: Color = label.get_theme_color("font_color")
            var ratio := THEME_SCRIPT.contrast_ratio(caption, bg)
            check(ratio >= MIN_CONTRAST,
                "%s: %s caption contrasts with the button (%.1f:1, min %.1f)"
                    % [id, label_name, ratio, MIN_CONTRAST], _state)

    _manager.apply_preset(preset_before)
    _finish()

func _sample_button() -> Button:
    for entry in _tree._tech_nodes.values():
        return entry["button"]
    return null

func _finish() -> void:
    WATCHDOG.report_skipped()
    if _state["failed"]:
        print("TECH TREE BUTTON CONTRAST TEST FAILED")
        quit(1)
    else:
        print("TECH TREE BUTTON CONTRAST TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

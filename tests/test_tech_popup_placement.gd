# Headless regression for the placement of the modal windows shown over the map
# relative to the control panel:
#   godot --headless --path . --script res://tests/test_tech_popup_placement.gd
#
# The plate of each such window is centred in the part of the canvas the control panel
# of the hex leaves free. It must never reach into the panel: the bottom of the plate
# stays above the top edge of the control panel at every interface size.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _check(condition: bool, label: String, state: Dictionary) -> void:
    if not condition:
        state["failed"] = true
        print("FAIL: " + label)

func _run() -> void:
    var state := {"failed": false}
    var root := get_root()
    root.get_node("SaveManager").new_game()

    var map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(map)
    for _i in range(4):
        await process_frame

    var control_panel := map.find_child("ControlPanel", true, false) as Control
    _check(control_panel != null, "the control panel is found", state)
    if control_panel == null:
        _finish(state)
        return

    var tech_id := str(root.get_node("GameData").technologies[0]["id"])

    # The window of a learned technology.
    var tech_popup = map.tech_popup
    tech_popup.show_tech(tech_id, [])
    await process_frame
    _check(_plate_stays_above(tech_popup.panel, control_panel) \
            and tech_popup.panel.get_global_rect().position.y >= -1.0,
        "the technology window stays above the control panel", state)
    tech_popup.hide()

    # The window of a specialization choice — it shares the same placement helper.
    var spec_popup = map.specialization_popup
    if spec_popup != null:
        spec_popup.open()
        await process_frame
        _check(_plate_stays_above(spec_popup.panel, control_panel) \
                and spec_popup.panel.get_global_rect().position.y >= -1.0,
            "the specialization window stays above the control panel", state)
        spec_popup.close()

    map.free()
    _finish(state)

func _plate_stays_above(plate: Control, control_panel: Control) -> bool:
    return plate.get_global_rect().end.y <= control_panel.get_global_rect().position.y + 1.0

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH POPUP PLACEMENT TEST FAILED")
        quit(1)
    else:
        print("TECH POPUP PLACEMENT TEST OK")
        quit(0)

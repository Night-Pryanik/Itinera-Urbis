# Headless regression for research notices:
#   godot --headless --path . --script res://tests/test_research_notice.gd
#
# A research notice must be shown exactly once: research_error used to be connected both
# to _on_research_error (which already calls the HUD) and straight to hud.show_message.
# A completed research must also keep its type id and draw the technologies icon.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state := {"failed": false}
    var gd = get_root().get_node("GameData")
    var city_data = get_root().get_node("CityData")
    get_root().get_node("SaveManager").new_game()

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame

    var hud = main_map.hud
    main_map.city_ui.hide()
    hud.show()
    var before: int = hud.get_message_texts().size()

    city_data.research_error.emit("Test research notice", 1)
    check(hud.get_message_texts().size() == before + 1,
        "a research notice is shown once", state)
    check(str(hud.get_message_texts()[before]) == "Test research notice",
        "the untyped notice keeps its text", state)
    check(str(hud.get_message_type_ids()[before]).is_empty(),
        "an error notice has no message type", state)

    var tech_id := str(gd.technologies[0].get("id", ""))
    check(not tech_id.is_empty(), "a technology is available to complete", state)
    main_map._on_research_completed(tech_id)

    var texts: Array = hud.get_message_texts()
    check(texts.size() == before + 2,
        "a completion notice is shown once", state)
    var expected := str(gd.message_text("research_completed", [city_data.get_tech_name(tech_id)]))
    check(str(texts[before + 1]) == expected,
        "the completion uses the registry template", state)
    check(str(hud.get_message_type_ids()[before + 1]) == "research_completed",
        "the HUD message carries the research type", state)

    var button: Button = hud.get_message_buttons()[before + 1]
    var icon := button.get_node_or_null("Icon") as TextureRect
    var icons = get_root().get_node("IconRegistry")
    check(icon != null and icon.texture == icons.get_texture("technologies.png"),
        "a research message draws the technologies icon", state)

    if main_map.tech_popup.visible:
        main_map.tech_popup.hide()
    main_map.apply_pause_state()
    main_map.queue_free()
    await process_frame

    if state["failed"]:
        print("RESEARCH NOTICE TEST FAILED")
        quit(1)
    else:
        print("RESEARCH NOTICE TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

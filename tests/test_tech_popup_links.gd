# Headless regression for the text and the links of the window of a learned technology:
#   godot --headless --path . --script res://tests/test_tech_popup_links.gd
#
# A long title wraps inside the plate instead of running past its edge; the [ref:...]
# markup of the description and the flavor becomes clickable encyclopedia links;
# clicking one closes the window and opens the encyclopedia on the target page.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state := {"failed": false}
    var root := get_root()
    root.get_node("SaveManager").new_game()
    var game_data = root.get_node("GameData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    root.add_child(main_map)
    await process_frame
    await process_frame

    var popup = main_map.tech_popup
    main_map._on_research_completed("deep_sea_fishing")
    await process_frame

    check(popup.visible and paused, "the research window opens and stops the world", state)

    # --- 1. The title and the plate fit a long technology name ---
    check(popup.panel.custom_minimum_size.x >= 620.0,
            "the plate is wide enough for a long title", state)
    check(popup.title_label.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART
            and popup.title_label.size_flags_horizontal == Control.SIZE_EXPAND_FILL,
            "the title wraps and expands with the plate", state)
    check(popup.title_label.get_minimum_size().x <= popup.panel.size.x - 48.0,
            "the title does not force the plate wider", state)

    # --- 2. The flavor is present and both texts render real links ---
    var missing_flavor := []
    for t in game_data.technologies:
        if str(t.get("flavor", "")).strip_edges().is_empty():
            missing_flavor.append(str(t["id"]))
    check(missing_flavor.is_empty(), "every technology has a flavor: %s" % str(missing_flavor), state)
    check(popup.description_label is RichTextLabel and popup.flavor_label is RichTextLabel,
            "description and flavor use rich text", state)
    var desc: String = popup.description_label.text
    var flavor: String = popup.flavor_label.text
    check("[url=resources:whales]" in desc and "[ref:" not in desc,
            "the description turns its entity references into links", state)
    check("[url=improvements:whaling_boats]" in flavor and "[ref:" not in flavor,
            "the flavor turns its entity references into links", state)

    # --- 3. Clicking a link opens the encyclopedia and leaves a live city UI ---
    popup.description_label.meta_clicked.emit("resources:whales")
    await process_frame
    check(not popup.visible, "the window closes on a link click", state)
    check(main_map.city_ui.visible and main_map.city_ui.active_tab == "encyclopedia",
            "the encyclopedia opens on a link click", state)
    check(str(main_map.city_ui.encyclopedia_tab.selected_key).begins_with("resources:Whales"),
            "the encyclopedia shows the linked entity", state)
    check(not paused, "the world runs after the link click", state)

    main_map.free()
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH POPUP LINKS TEST FAILED")
        quit(1)
    else:
        print("TECH POPUP LINKS TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

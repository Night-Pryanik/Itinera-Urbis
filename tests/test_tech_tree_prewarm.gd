# Test of the prewarm of the technology tree behind the loading screen.
#   godot --headless --path . --script res://tests/test_tech_tree_prewarm.gd
#
# The first opening of the tab builds the tree: the pictures of the buttons are loaded
# and every button is created. The loading screen of a new game or of a loaded save
# hides that work: the pictures are requested in the background and the tree is built
# before the overlay is removed. The first opening then only updates the ready buttons.
#
# Checks:
#   1. prefetch_technologies() requests the pictures of the tree without blocking on them.
#   2. prewarm_technologies() builds the tree and collects the pictures into the cache.
#   3. The first opening of the tab reuses the prebuilt buttons and adjusts the fonts
#      (the font selection waits until the labels have a layout, i.e. the tab is shown).
#   4. The second opening reuses the same buttons.
extends SceneTree

# The hang watchdog — see tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")
const SETTLE_FRAMES := 4

var _gdata = null
var _icons = null

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state: Dictionary = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    _gdata = get_root().get_node("GameData")
    _icons = get_root().get_node("IconRegistry")
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", state)
    if city_ui == null:
        _finish(state)
        return
    var tree = city_ui.tech_tree
    check(tree._rebuild_required, "the tree is not built before the prewarm", state)

    # --- 1. The pictures are requested in the background ---
    city_ui.prefetch_technologies()
    check(not _icons._prefetch_pending.is_empty(),
        "the prefetch requests the pictures of the tree", state)
    for _i in range(2):
        await process_frame

    # --- 2. The tree is built behind the loading screen ---
    city_ui.prewarm_technologies()
    check(tree._tech_nodes.size() == _gdata.technologies.size(),
        "the prewarm builds a button for every technology (%d of %d)"
            % [tree._tech_nodes.size(), _gdata.technologies.size()], state)
    check(not tree._rebuild_required, "the prewarm finishes the build", state)
    check(_icons._prefetch_pending.is_empty(),
        "the prefetched pictures are collected into the cache", state)

    # --- 3. The first opening reuses the prebuilt buttons and adjusts the fonts ---
    var sample := _sample_tech()
    check(sample != "", "the tree has a technology to look at", state)
    if sample == "":
        _finish(state)
        return
    var before := _button_id(tree, sample)
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, sample) == before,
        "the first opening reuses the prebuilt buttons", state)
    check(tree._fonts_adjusted, "the font selection runs when the tab is shown", state)
    var label: Label = tree._find_label_in_button(tree._tech_nodes[sample]["button"])
    check(label != null and label.size.x > 2.0,
        "the labels are laid out after the first opening", state)

    # --- 4. The second opening reuses the same buttons ---
    city_ui._switch_tab("resources")
    await process_frame
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, sample) == before,
        "the second opening reuses the buttons of the tree", state)

    _finish(state)

func _sample_tech() -> String:
    for tech in _gdata.technologies:
        var tech_id: String = tech.get("id", "")
        if tech_id != "":
            return tech_id
    return ""

func _button_id(tree, tech_id: String) -> int:
    if not tree._tech_nodes.has(tech_id):
        return 0
    return tree._tech_nodes[tech_id]["button"].get_instance_id()

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH TREE PREWARM TEST FAILED")
        quit(1)
    else:
        print("TECH TREE PREWARM TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

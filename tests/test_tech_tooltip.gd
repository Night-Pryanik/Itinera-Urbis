# Test the clickable, pinned tooltip of the technology tree.
#   godot --headless --path . --script res://tests/test_tech_tooltip.gd
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const WrappedTooltip = preload("res://scripts/wrapped_tooltip.gd")
const EntityRefs = preload("res://scripts/entity_refs.gd")

const SETTLE_FRAMES := 4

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

    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", state)
    if city_ui == null:
        _finish(state)
        return
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var tree = city_ui.tech_tree
    var nodes: Dictionary = tree._tech_nodes
    check(nodes.size() > 0, "the tree has technologies", state)

    var ref_tech_id := ""
    var first_ref: Dictionary = {}
    var longest_id := ""
    var longest_text := ""
    var parser = EntityRefs.new()
    for tech_id in nodes:
        var data := _tech_data(tech_id)
        var text: String = tree._tech_tooltip_text(tech_id)
        var refs: Array = parser.parse_refs(str(data.get("description", "")))
        if not refs.is_empty():
            if ref_tech_id.is_empty():
                ref_tech_id = str(tech_id)
                first_ref = refs[0]
            check(not text.contains("[ref:"),
                "the tooltip of %s must render references instead of raw tags" % tech_id, state)
            for ref in refs:
                var meta := "%s:%s" % [str(ref["collection"]), str(ref["id"])]
                if not tree._entity_ref_name(str(ref["collection"]), str(ref["id"])).is_empty():
                    check(text.contains("[url=%s]" % meta),
                        "the tooltip of %s must link %s" % [tech_id, meta], state)
        if text.length() > longest_text.length():
            longest_id = str(tech_id)
            longest_text = text
    check(not ref_tech_id.is_empty(), "some technology has entity references", state)
    check(not longest_id.is_empty(), "the tree has tooltip text", state)

    var btn: Button = nodes[ref_tech_id]["button"]
    var carrier = WrappedTooltip.find_carrier(btn)
    check(carrier != null, "the tooltip hover area exists", state)
    if carrier != null:
        check(str(btn.tooltip_text).is_empty(), "the engine tooltip stays disabled", state)
        check(carrier.mouse_filter == Control.MOUSE_FILTER_PASS,
            "the hover area keeps clicks available to the technology button", state)
        if btn.get_node_or_null("UnlockIconsScroll") != null:
            check(carrier.offset_bottom <= -43.0,
                "the hover area stops above unlock icons", state)

    tree._show_tech_tooltip(longest_id, Vector2(100, 100))
    check(tree.tech_tooltip_panel.visible, "the rich tooltip appears", state)
    check(tree.tech_tooltip_label is RichTextLabel and tree.tech_tooltip_label.bbcode_enabled,
        "the tooltip renders rich text", state)
    check(tree.tech_tooltip_panel.mouse_filter == Control.MOUSE_FILTER_STOP,
        "the tooltip captures the cursor for interaction", state)
    check(tree.tech_tooltip_label.text.contains("Science:"),
        "the tooltip includes research cost", state)
    tree.tech_tooltip_label.text = tree._bbcode_escape("[Required: %s]")
    check(tree.tech_tooltip_label.get_parsed_text() == "[Required: %s]",
        "the brackets of the state line stay literal", state)
    tree.tech_tooltip_label.text = tree._tech_tooltip_text(longest_id)
    check(tree.tech_tooltip_label.custom_minimum_size.x <= tree.TECH_TOOLTIP_MAX_WIDTH,
        "the tooltip wraps within its maximum width", state)

    var received_link: Array = []
    tree.encyclopedia_link_clicked.connect(
        func(section: String, id: String):
                    received_link.append([section, id]))
    var target_section := str(first_ref["collection"])
    var target_id := str(first_ref["id"])
    tree._hide_tech_tooltip()
    tree._hovered_tooltip_tech_id = "wheel"
    tree._process_tech_tooltip(tree.TECH_TOOLTIP_DELAY)
    check(tree._tech_tooltip_locked and tree.tech_tooltip_panel.visible,
        "hovering for the delay pins the tooltip", state)
    var panel: Panel = tree.tech_tooltip_panel
    get_root().get_node("CityData").unlocked_technologies.append("wheel")
    tree._update_tech_tooltip(null, "wheel")
    check(tree.tech_tooltip_panel == panel and tree.tech_tooltip_panel.visible,
        "a live state update keeps the pinned tooltip open", state)
    check(tree.tech_tooltip_label.text.contains("Researched"),
        "the pinned tooltip reflects the research state", state)
    tree._hovered_tooltip_tech_id = ""
    tree._process_tech_tooltip(tree.TECH_TOOLTIP_LEAVE_GRACE)
    check(not tree.tech_tooltip_panel.visible,
        "the tooltip closes after the cursor leaves its grace area", state)

    tree._on_tech_tooltip_meta_clicked("%s:%s" % [target_section, target_id])
    check(received_link == [[target_section, target_id]],
        "clicking a link requests its encyclopedia page", state)
    check(city_ui.active_tab == "encyclopedia"
            and city_ui.encyclopedia_tab.selected_section == target_section
            and not city_ui.encyclopedia_tab.selected_key.is_empty(),
        "the link opens the referenced encyclopedia page", state)
    var enc = city_ui.encyclopedia_tab
    check(arr_has(city_ui._return_origins, "technologies"),
        "the technology window becomes the return origin", state)
    check(not enc.back_button.disabled,
        "Back is available in the encyclopedia opened from the technology window", state)
    enc._on_back_pressed()
    check(city_ui.active_tab == "technologies",
        "Back returns to the technology window", state)

    # A link of the map opens an explicit page, not a link of a tab: the encyclopedia
    # keeps its "Back" inside itself.
    main_map.open_encyclopedia_from_map(target_section, target_id)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(city_ui.active_tab == "encyclopedia" and city_ui._return_origins.is_empty(),
        "a link of the map sets no return origin", state)
    var map_enc = city_ui.encyclopedia_tab
    map_enc._on_back_pressed()
    check(city_ui.active_tab == "encyclopedia",
        "Back of a map link stays inside the encyclopedia", state)

    _finish(state)

func arr_has(arr: Array, value: String) -> bool:
    for item in arr:
        if str(item) == value:
            return true
    return false

# The data of a technology. In --script mode the autoload names are unavailable at
# compile time, so the node is taken from the tree.
func _tech_data(tech_id: String) -> Dictionary:
    var gdata = get_root().get_node("GameData")
    for t in gdata.technologies:
        if str(t.get("id", "")) == str(tech_id):
            return t
    return {}

func _finish(state: Dictionary) -> void:
    if state["failed"]:
        print("TECH TOOLTIP TEST FAILED")
        quit(1)
    else:
        print("TECH TOOLTIP TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary) -> void:
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

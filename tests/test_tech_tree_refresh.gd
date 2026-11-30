# Test of the refresh of the technology tree.
#   godot --headless --path . --script res://tests/test_tech_tree_refresh.gd
#
# The tree of the technologies is not built from scratch on every opening of the tab: the
# buttons are updated in place. Building 105 buttons costs more than a tenth of a second,
# and a research changes the state of the buttons, not the structure of the tree.
#
# A rebuild is needed when the structure really changes:
#   - the static data of the technologies (a new game, a mod, a language reload);
#   - the pictures of a tileset and the palette of the interface;
#   - the fame of the city: a rung of a brand paid opens a premium recipe, and the badge of
#     the recipes stands on the button of the technology.
#
# Checks:
#   1. The first opening of the tab builds the tree.
#   2. The second opening reuses the same buttons.
#   3. The state of the buttons follows the city: the progress bar of the research and the
#      tooltip of a researched technology.
#   4. A request for a rebuild builds the tree again.
#   5. The invalidation of the layout builds the tree again.
#   6. A change of the palette builds the tree again.
#   7. The fame of the city builds the tree again, and the badge of the recipes names the
#      premium recipe that the rung has opened.
extends SceneTree

# The hang watchdog — see tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")
# Enough frames for the deferred layout of the freshly built tree.
const SETTLE_FRAMES := 4

var _gdata = null
var _cdata = null
var _mgr = null
# The constants of the tree. The script of the tree is not preloaded: a preload would compile
# it before the autoloads it names are registered, and the whole feature would fail to load.
var _const = {}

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
    # The autoloads are not resolvable at the compile time of a --script file.
    _gdata = get_root().get_node("GameData")
    _cdata = get_root().get_node("CityData")
    _mgr = main_map.get("challenge_manager")
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "CityUI is found", state)
    if city_ui == null:
        _finish(state)
        return

    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var tree = city_ui.tech_tree
    _const = tree.get_script().get_script_constant_map()

    # --- 1. The first opening builds the tree ---
    check(tree._tech_nodes.size() == _gdata.technologies.size(),
        "the tree has a button for every technology (%d of %d)"
            % [tree._tech_nodes.size(), _gdata.technologies.size()], state)

    # --- 2. The second opening reuses the buttons ---
    var sample := _sample_tech()
    check(sample != "", "the tree has a technology to look at", state)
    if sample == "":
        _finish(state)
        return
    # The identifier, not the node itself: a rebuild frees the old buttons, and a freed node
    # cannot be asked about anything.
    var before := _button_id(tree, sample)
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, sample) == before,
        "the second opening of the tab reuses the buttons of the tree", state)

    # --- 3. The state of the buttons follows the city ---
    var research_id := _available_tech()
    check(research_id != "", "the city has a technology to research", state)
    if research_id != "":
        await _check_state(tree, research_id, state)

    # --- 4. A request for a rebuild builds the tree again ---
    var before_request := _button_id(tree, sample)
    tree.request_rebuild()
    tree.refresh()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, sample) != before_request,
        "a request for a rebuild builds the tree again", state)

    # --- 5. The invalidation of the layout builds the tree again ---
    var before_layout := _button_id(tree, sample)
    tree.invalidate_layout_cache()
    tree.refresh()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, sample) != before_layout,
        "the invalidation of the layout builds the tree again", state)

    # --- 6. A change of the palette builds the tree again ---
    var theme_manager = get_root().get_node_or_null("ThemeManager")
    if theme_manager != null:
        var before_theme := _button_id(tree, sample)
        var preset_before: String = theme_manager.get_preset_id()
        theme_manager.apply_preset("graphite")
        for _i in range(SETTLE_FRAMES):
            await process_frame
        check(_button_id(tree, sample) != before_theme,
            "a change of the palette builds the tree again", state)
        theme_manager.apply_preset(preset_before)
        for _i in range(SETTLE_FRAMES):
            await process_frame

    # --- 7. The fame of the city builds the tree again ---
    await _check_fame(tree, state)

    _finish(state)

# The research of a technology: the progress bar of its button, and the tooltip that follows
# the state of the technology.
func _check_state(tree, tech_id: String, state: Dictionary) -> void:
    _cdata.start_research(tech_id)
    tree.refresh()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var btn_id := _button_id(tree, tech_id)
    var progress: ProgressBar = tree._tech_nodes[tech_id]["button"].get_node_or_null("TechProgress")
    check(progress != null and progress.visible,
        "the button of the research shows its progress bar", state)
    check(_tooltip_of(tree._tech_nodes[tech_id]["button"]).contains(tr("\n\n[Researching]")),
        "the tooltip of the technology says that it is being researched", state)

    # The science of the cost is credited, and the research completes.
    _cdata.research_science_accumulated = float(_cdata.current_research_science_cost)
    _cdata.tick_research_science_continuous(0.0)
    tree.refresh()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, tech_id) == btn_id,
        "the completion of a research reuses the buttons of the tree", state)
    var done_progress: ProgressBar = tree._tech_nodes[tech_id]["button"].get_node_or_null("TechProgress")
    check(done_progress != null and not done_progress.visible,
        "the progress bar is gone after the research", state)
    check(_tooltip_of(tree._tech_nodes[tech_id]["button"]).contains(tr("\n\n[Researched]")),
        "the tooltip of the technology says that it is researched", state)

# The fame of the city: a rung of a brand paid opens a premium recipe. The badge of the
# recipes stands on the button of the technology, therefore the tree has to be built again.
func _check_fame(tree, state: Dictionary) -> void:
    var ladder := _brand_ladder()
    check(not ladder.is_empty(),
        "the data has a ladder whose rung of the brand grants a recipe of a technology", state)
    if ladder.is_empty():
        return
    var recipe: Dictionary = ladder["recipe"]
    var tech_id: String = str(recipe.get("unlock_tech", ""))
    if tech_id == "" or not tree._tech_nodes.has(tech_id):
        check(false, "the technology of the premium recipe is in the tree", state)
        return
    var before := _button_id(tree, tech_id)
    _mgr.mark_tier_done(str(ladder["id"]), "brand")
    tree.refresh()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_button_id(tree, tech_id) != before,
        "the fame of the city builds the tree again", state)

    var tip := ""
    for item in tree._get_unlock_items(tech_id):
        if item.get("icon", "") == _const["ICON_NEW_RECIPES"]:
            tip = str(item.get("tip", ""))
    var brand_name: String = str(_gdata.get_product_name(str(ladder["brand"])))
    check(tip.contains(brand_name),
        "the badge of the recipes names the premium recipe \"%s\"" % brand_name, state)
    _mgr.done_tiers.erase("%s:brand" % str(ladder["id"]))

# The first ladder whose rung of the brand rewards a recipe the data attributes to a technology.
func _brand_ladder() -> Dictionary:
    var owners: Array = _gdata.products.values()
    owners.append_array(_gdata.fame_groups)
    for product in owners:
        var block = product.get("brand", null)
        if not (block is Dictionary):
            continue
        for reward in _mgr.rewards_of(block):
            if not (reward is Dictionary) or str(reward.get("type", "")) != "brand_product":
                continue
            var brand_id := str(reward.get("product", ""))
            var recipe := _recipe_of(brand_id)
            if str(recipe.get("unlock_tech", "")) == "":
                continue
            return {"id": _mgr.challenge_id(product, block), "brand": brand_id, "recipe": recipe}
    return {}

func _recipe_of(pid: String) -> Dictionary:
    for craft in _gdata.crafts:
        if craft.get("result", {}).has(pid):
            return craft
    return {}

# Any technology of the tree.
func _sample_tech() -> String:
    for tech in _gdata.technologies:
        var tech_id: String = tech.get("id", "")
        if tech_id != "":
            return tech_id
    return ""

# The first technology the city may research right now.
func _available_tech() -> String:
    for tech in _gdata.technologies:
        var tech_id: String = tech.get("id", "")
        if tech_id == "":
            continue
        if _cdata.is_tech_available(tech_id):
            return tech_id
    return ""

func _tooltip_of(btn: Button) -> String:
    var carrier = WrappedTooltip.find_carrier(btn)
    return carrier.tooltip_text if carrier != null else ""

# The identifier of the button of a technology. The node itself is not kept: a rebuild frees
# the old buttons, and a freed node cannot be asked about anything.
func _button_id(tree, tech_id: String) -> int:
    if not tree._tech_nodes.has(tech_id):
        return 0
    return tree._tech_nodes[tech_id]["button"].get_instance_id()

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH TREE REFRESH TEST FAILED")
        quit(1)
    else:
        print("TECH TREE REFRESH TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

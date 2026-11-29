# Test of the free-Y corridor search used by the arrows of the technology tree.
#   godot --headless --path . --script res://tests/test_tech_arrow_corridor.gd
#
# The corridor search collects the Y intervals occupied by the buttons of the columns
# between the two ends of an arrow. The intervals are cached in rebuild() instead of
# scanning every technology on every redraw; this test compares the result against a
# full scan of the live nodes, so the cache cannot go stale or change the drawn paths.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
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
    get_root().size = Vector2i(1280, 720)
    for _i in range(SETTLE_FRAMES):
        await process_frame
    main_map.open_city()
    for _i in range(SETTLE_FRAMES):
        await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    if city_ui == null:
        check(false, "CityUI is found", state)
        _finish(state)
        return
    city_ui.show_technologies_tab()
    for _i in range(SETTLE_FRAMES):
        await process_frame

    var tree = city_ui.tech_tree
    check(_cached_interval_count(tree) == tree._tech_nodes.size(),
        "the cache holds one interval per technology", state)

    var count: int = 0
    var last_col: int = tree._columns.size() - 1
    var targets: Array = [0.0, 100.0, tree._content.size.y * 0.5, tree._content.size.y]
    for a in range(last_col):
        for b in range(a + 2, last_col + 1):
            for target in targets:
                var expected: float = _reference_free_y(tree, a, b, target)
                var actual: float = tree._find_free_y_between(a, b, target)
                if absf(actual - expected) > 0.001:
                    check(false, "corridor %d -> %d at %.0f: %.3f vs %.3f"
                            % [a, b, target, actual, expected], state)
                    _finish(state)
                    return
                count += 1
    check(count > 0, "the corridor pairs are checked (%d)" % count, state)

    # A rebuild must replace the cache, not append to it.
    tree.rebuild()
    check(_cached_interval_count(tree) == tree._tech_nodes.size(),
        "a rebuild does not duplicate the cached intervals", state)
    check(absf(tree._find_free_y_between(0, last_col, 100.0)
            - _reference_free_y(tree, 0, last_col, 100.0)) <= 0.001,
        "the corridor is unchanged after a rebuild", state)

    _finish(state)

func _cached_interval_count(tree) -> int:
    var total: int = 0
    for intervals in tree._occupied_y_by_column.values():
        total += intervals.size()
    return total

# The original full scan over the live nodes, kept here as the reference.
func _reference_free_y(tree, parent_col: int, child_col: int, target_y: float) -> float:
    var occupied: Array = []
    for c in range(parent_col + 1, child_col):
        var col: Control = tree._columns[c]
        for tech_id in tree._tech_nodes:
            var entry = tree._tech_nodes[tech_id]
            if entry["column"] != c:
                continue
            var btn: Button = entry["button"]
            var y: float = col.position.y + btn.position.y
            occupied.append([y, y + tree.BUTTON_HEIGHT])
    if occupied.is_empty():
        return target_y
    occupied.sort()
    var margin: float = 4.0 * tree._zoom
    var best_y: float = -1.0
    var best_dist: float = INF
    var cursor: float = 0.0
    for interval in occupied:
        var y_start: float = interval[0]
        var y_end: float = interval[1]
        if y_start - cursor > margin * 2.0:
            var free_y: float = (cursor + y_start) * 0.5
            var dist: float = absf(free_y - target_y)
            if dist < best_dist:
                best_dist = dist
                best_y = free_y
        cursor = max(cursor, y_end)
    if tree._content.size.y - cursor > margin * 2.0:
        var free_y: float = (cursor + tree._content.size.y) * 0.5
        var dist: float = absf(free_y - target_y)
        if dist < best_dist:
            best_y = free_y
    return best_y

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TECH ARROW CORRIDOR TEST FAILED")
        quit(1)
    else:
        print("TECH ARROW CORRIDOR TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

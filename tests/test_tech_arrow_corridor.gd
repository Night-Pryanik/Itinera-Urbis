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

    _check_corridor_target(tree, state)
    _check_arrow_path(tree, state)
    _check_lane_reservation(tree, state)
    _check_entry_points(tree, state)
    _check_few_bends(tree, state)
    _check_crossing_avoidance(tree, state)
    _check_entry_order(tree, state)
    _check_approach_y(tree, state)
    _check_route_merging(tree, state)
    _check_visibility(tree, state)

    _finish(state)

func _cached_interval_count(tree) -> int:
    var total: int = 0
    for intervals in tree._occupied_y_by_column.values():
        total += intervals.size()
    return total

func _check_corridor_target(tree, state: Dictionary) -> void:
    var saved: Dictionary = tree._occupied_y_by_column.duplicate(true)

    # The buttons occupy [800, 900], so Y = 700 is free above them. The corridor must
    # use that Y instead of the middle of the empty space above the band.
    tree._occupied_y_by_column = { 1: [[800.0, 900.0]] }
    var above: float = tree._find_free_y_between(0, 2, 700.0)
    check(absf(above - 700.0) <= 0.001,
        "the corridor uses the target Y inside a free gap (%.1f)" % above, state)

    # With the target inside the occupied band the line hugs its edge, not the middle
    # of the empty space above or below the band.
    var edge: float = tree._find_free_y_between(0, 2, 850.0)
    check(edge >= 780.0 and edge <= 800.0,
        "the corridor hugs the occupied band when the target is inside it (%.1f)" % edge, state)

    # The strip of the era headings is not part of the routing area.
    tree._occupied_y_by_column = { 1: [[200.0, 900.0]] }
    var in_header: float = tree._find_free_y_between(0, 2, 20.0)
    var top_edge: float = tree._col_y() + 4.0 * tree._zoom
    check(absf(in_header - top_edge) <= 0.001,
        "the corridor does not run through the era headings (%.1f)" % in_header, state)

    tree._occupied_y_by_column = saved

func _arrow_ends(tree, parent_id: String, child_id: String) -> Array:
    var parent: Dictionary = tree._tech_nodes.get(parent_id)
    var child: Dictionary = tree._tech_nodes.get(child_id)
    if parent == null or child == null:
        return []
    var parent_col: Control = tree._columns[parent["column"]]
    var child_col: Control = tree._columns[child["column"]]
    var parent_btn: Button = parent["button"]
    var child_btn: Button = child["button"]
    var parent_right: Vector2 = parent_col.position + Vector2(
        parent_btn.position.x + parent_btn.size.x,
        parent_btn.position.y + parent_btn.size.y * 0.5
    )
    var child_left: Vector2 = child_col.position + Vector2(
        child_btn.position.x,
        child_btn.position.y + child_btn.size.y * 0.5
    )
    return [parent_right, child_left, parent["column"], child["column"]]

func _check_arrow_path(tree, state: Dictionary) -> void:
    var pairs: Array = [
        ["glassblowing", "mirror_making"],
        ["mirror_making", "silvered_glass"],
    ]
    for pair in pairs:
        var ends: Array = _arrow_ends(tree, pair[0], pair[1])
        if ends.is_empty():
            continue
        var path: PackedVector2Array = tree._build_arrow_path(
            ends[0], ends[1], ends[2], ends[3], {}, []
        )
        var low: float = minf(ends[0].y, ends[1].y) - tree.BUTTON_HEIGHT
        var high: float = maxf(ends[0].y, ends[1].y) + tree.BUTTON_HEIGHT
        var near_ends: bool = true
        for point in path:
            if point.y < low or point.y > high:
                near_ends = false
        check(near_ends, "the arrow %s -> %s stays near its ends" % [pair[0], pair[1]], state)

func _check_few_bends(tree, state: Dictionary) -> void:
    var ends: Array = _arrow_ends(tree, "mirror_making", "silvered_glass")
    if ends.is_empty():
        return
    # Another arrow has taken the middle lane of the column before the era boundary.
    var used: Dictionary = { 19: { 1: 1 } }
    var path: PackedVector2Array = tree._build_arrow_path(
        ends[0], ends[1], ends[2], ends[3], used, []
    )
    var verticals: int = 0
    for i in range(1, path.size()):
        if absf(path[i].x - path[i - 1].x) < 0.001:
            verticals += 1
    check(verticals <= 2,
        "the arrow keeps one lane across the era boundary (%d vertical turns)" % verticals, state)

func _check_lane_reservation(tree, state: Dictionary) -> void:
    var saved: Dictionary = tree._arrow_lanes_by_column.duplicate(true)
    tree._arrow_lanes_by_column = { 1: [[100.0, 108.0], [200.0, 208.0]] }
    var used: Dictionary = {}
    var first: float = tree._free_y_in_column(1, 150.0, used)
    var second: float = tree._free_y_in_column(1, 150.0, used)
    check(absf(first - second) > 4.0 * tree._zoom,
        "two arrows crossing the same column use different lanes (%.1f, %.1f)" % [first, second], state)

    var third: float = tree._free_y_in_column(1, 150.0, used)
    check(absf(third - first) >= 2.0 * tree._zoom and absf(third - second) >= 2.0 * tree._zoom,
        "a shared lane keeps the arrows apart (%.1f)" % third, state)
    tree._arrow_lanes_by_column = saved

func _check_entry_points(tree, state: Dictionary) -> void:
    var first: float = tree._arrow_entry_y(100.0, 0, 2)
    var second: float = tree._arrow_entry_y(100.0, 1, 2)
    check(absf(first - second) >= 8.0 * tree._zoom,
        "arrows entering one button use separate points (%.1f, %.1f)" % [first, second], state)

    var inside: bool = true
    for i in range(6):
        var y: float = tree._arrow_entry_y(100.0, i, 6)
        if y < 100.0 - tree.BUTTON_HEIGHT * 0.5 or y > 100.0 + tree.BUTTON_HEIGHT * 0.5:
            inside = false
    check(inside, "the entry points stay inside the button", state)

func _check_crossing_avoidance(tree, state: Dictionary) -> void:
    var saved: Dictionary = tree._arrow_lanes_by_column.duplicate(true)
    tree._arrow_lanes_by_column = { 1: [[100.0, 108.0], [200.0, 208.0]] }
    var plain: float = tree._choose_crossing_y(1, 140.0, 300.0, {}, [])
    check(absf(plain - 108.0) <= 0.001,
        "without a crossing the nearest lane is used (%.1f)" % plain, state)

    var crossing_path: Array = [PackedVector2Array([
        Vector2(300.0, 50.0), Vector2(300.0, 130.0)
    ])]
    var avoided: float = tree._choose_crossing_y(1, 140.0, 300.0, {}, crossing_path)
    check(absf(avoided - 200.0) <= 0.001,
        "the lane choice avoids crossing an earlier arrow (%.1f)" % avoided, state)
    tree._arrow_lanes_by_column = saved

func _check_entry_order(tree, state: Dictionary) -> void:
    var plans: Array = [
        {"edge": {"child_id": "crown_glass", "entry_index": 0, "child_left": Vector2(0.0, 899.0)},
            "approach_y": 949.0, "merged": false, "entry_y": 899.0},
        {"edge": {"child_id": "crown_glass", "entry_index": 0, "child_left": Vector2(0.0, 899.0)},
            "approach_y": 850.0, "merged": false, "entry_y": 899.0},
    ]
    tree._assign_entry_indices(plans)
    check(int(plans[1]["edge"]["entry_index"]) == 0 and int(plans[0]["edge"]["entry_index"]) == 1,
        "the upper incoming arrow gets the upper entry point", state)

func _check_approach_y(tree, state: Dictionary) -> void:
    var with_turn: PackedVector2Array = PackedVector2Array([
        Vector2(0.0, 100.0), Vector2(10.0, 100.0), Vector2(10.0, 150.0),
        Vector2(20.0, 150.0), Vector2(20.0, 200.0), Vector2(30.0, 200.0),
    ])
    check(absf(tree._approach_y(with_turn, 3) - 150.0) <= 0.001,
        "the approach Y is taken before the final turn (%.1f)" % tree._approach_y(with_turn, 3), state)

    var zigzag: PackedVector2Array = PackedVector2Array([
        Vector2(0.0, 100.0), Vector2(10.0, 100.0), Vector2(10.0, 200.0), Vector2(20.0, 200.0),
    ])
    check(absf(tree._approach_y(zigzag, 1) - 200.0) <= 0.001,
        "a neighbouring-column arrow approaches at the entry (%.1f)" % tree._approach_y(zigzag, 1), state)

func _check_route_merging(tree, state: Dictionary) -> void:
    var first_path: PackedVector2Array = PackedVector2Array([
        Vector2(626.0, 581.0), Vector2(666.0, 581.0), Vector2(666.0, 308.0), Vector2(706.0, 308.0),
    ])
    var second_path: PackedVector2Array = PackedVector2Array([
        Vector2(626.0, 763.0), Vector2(666.0, 763.0), Vector2(666.0, 308.0), Vector2(706.0, 308.0),
    ])
    check(tree._common_suffix_len(first_path, second_path) == 2,
        "the two routes to the button share their final segment", state)

    var plans: Array = []
    for path in [first_path, second_path]:
        plans.append({
            "edge": {"child_id": "winemaking", "child_left": Vector2(706.0, 308.0)},
            "path": path,
            "full_path": path,
            "merged": false,
        })
    tree._merge_shared_routes(plans)
    check(not plans[0]["merged"] and plans[1]["merged"],
        "the later arrow is the one that merges", state)
    var trimmed: PackedVector2Array = plans[1]["path"]
    check(trimmed.size() == 3 and trimmed[2].is_equal_approx(Vector2(666.0, 308.0)),
        "the merged arrow stops at the junction (%.0f points)" % trimmed.size(), state)

func _check_visibility(tree, state: Dictionary) -> void:
    var view: Rect2 = tree._visible_tree_rect()
    check(view.size.x > 0.0 and view.size.y > 0.0,
        "the visible part of the tree has a size (%.0f x %.0f)" % [view.size.x, view.size.y], state)

    var entry: Dictionary = tree._tech_nodes["mirror_making"]
    var col: Control = tree._columns[entry["column"]]
    var btn: Button = entry["button"]
    var center: Vector2 = col.position + btn.position + btn.size * 0.5
    check(tree._tech_is_visible(entry, Rect2(center - Vector2(10.0, 10.0), Vector2(20.0, 20.0))),
        "a technology inside the visible rect is shown", state)
    check(not tree._tech_is_visible(entry,
            Rect2(center + Vector2(1000.0, 1000.0), Vector2(20.0, 20.0))),
        "a technology outside the visible rect is skipped", state)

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
    var top: float = tree._col_y()
    var bottom: float = tree._content.size.y - tree.COL_PADDING
    var best_y: float = -1.0
    var best_dist: float = INF
    var cursor: float = top
    for interval in occupied:
        var y_start: float = interval[0]
        var y_end: float = interval[1]
        if y_start - cursor > margin * 2.0:
            var free_y: float = clampf(target_y, cursor + margin, y_start - margin)
            var dist: float = absf(free_y - target_y)
            if dist < best_dist:
                best_dist = dist
                best_y = free_y
        cursor = max(cursor, y_end)
    if bottom - cursor > margin * 2.0:
        var free_y: float = clampf(target_y, cursor + margin, bottom - margin)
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

# Headless test of the conversion notes of the "Happiness" section (resources_tab.gd):
#   godot --headless --path . --script res://tests/test_happiness_icons.gd
#
# The notes must stay icon-based: "<count> <source icon> = 1 <happiness icon>". Every icon
# carries a hover tooltip naming what it stands for. The public order note uses the same
# display and adds the excess-over-threshold condition to the source icon.
extends SceneTree

# Without the watchdog a broken coroutine inside _run() looks like a silent hang.
const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var gdata = get_root().get_node("GameData")

    # A panel with the section only: the tab finds its nodes by path in setup().
    var panel := Control.new()
    get_root().add_child(panel)
    var section := VBoxContainer.new()
    section.name = "HappinessSection"
    panel.add_child(section)

    var tab = load("res://scripts/resources_tab.gd").new()
    tab.setup(panel, null)
    get_root().add_child(tab)
    tab.refresh()

    var icons: Array = []
    _collect_icons(section, icons)
    for icon in icons:
        check(icon.texture != null, "an inline icon must resolve to a texture", state)
        check(not str(icon.tooltip_text).is_empty(),
            "an inline icon must carry a hover tooltip", state)

    var tips: Array = []
    for icon in icons:
        tips.append(str(icon.tooltip_text))
    var happiness_tip := tr("Happiness")
    var entertainment_tip := tr("Entertainment")
    var order_tip := tr("Public Order")
    var health_tip := tr("Health")
    # The headline and the conversion rows carry the happiness icon.
    var happiness_count := 0
    for tip in tips:
        if tip == happiness_tip:
            happiness_count += 1
    check(happiness_count >= 4,
        "the headline and the conversion rows must show a happiness icon (got %d)"
            % happiness_count, state)

    # Each conversion row holds exactly two icons and no sentence spelling out their names.
    var conversion_rows: Array = []
    for child in section.get_children():
        if not child is HBoxContainer:
            continue
        var row_icons: Array = []
        _collect_icons(child, row_icons)
        if row_icons.size() == 2:
            conversion_rows.append({"row": child, "icons": row_icons})
    check(conversion_rows.size() == 3,
        "the section must show three icon conversion rows (got %d)" % conversion_rows.size(), state)
    if conversion_rows.size() == 3:
        var ent_tips: Array = []
        for icon in conversion_rows[0]["icons"]:
            ent_tips.append(str(icon.tooltip_text))
        var order_tips: Array = []
        for icon in conversion_rows[1]["icons"]:
            order_tips.append(str(icon.tooltip_text))
        var health_tips: Array = []
        for icon in conversion_rows[2]["icons"]:
            health_tips.append(str(icon.tooltip_text))
        check(ent_tips.has(entertainment_tip) and ent_tips.has(happiness_tip),
            "the entertainment conversion must show the entertainment and happiness icons", state)
        check(order_tips.has(order_tip) and order_tips.has(happiness_tip),
            "the public order conversion must show the order and happiness icons", state)
        check(health_tips.has(health_tip) and health_tips.has(happiness_tip),
            "the health conversion must show the health and happiness icons", state)

        var balance: Dictionary = gdata.game_balance
        var ent_ratio := float(balance.get("happiness_entertainment_ratio", 2.0))
        var order_ratio := float(balance.get("happiness_public_order_ratio", 2.0))
        var threshold := float(balance.get("public_order_happiness_threshold", 10.0))
        var health_ratio := float(balance.get("happiness_health_ratio", 2.0))
        var health_threshold := float(balance.get("health_happiness_threshold", 10.0))
        var ent_text := _row_text(conversion_rows[0]["row"])
        var order_text := _row_text(conversion_rows[1]["row"])
        var health_text := _row_text(conversion_rows[2]["row"])
        check(ent_text.contains(tab._format_flow_rate(ent_ratio)),
            "the entertainment row must show the ratio (got \"%s\")" % ent_text, state)
        check(order_text.contains(tab._format_flow_rate(order_ratio))
                and order_text.contains(tab._format_flow_rate(threshold))
                and order_text.contains(tr("above")),
            "the public order row must show the ratio, the threshold and the condition (got \"%s\")"
                % order_text, state)
        check(health_text.contains(tab._format_flow_rate(health_ratio))
                and health_text.contains(tab._format_flow_rate(health_threshold))
                and health_text.contains(tr("above")),
            "the health row must show the ratio, the threshold and the condition (got \"%s\")"
                % health_text, state)

    _finish(state)

func _collect_icons(node: Node, out: Array) -> void:
    if node is TextureRect:
        out.append(node)
        return
    for child in node.get_children():
        _collect_icons(child, out)

func _row_text(node: Node) -> String:
    if node is Label:
        return str(node.text)
    var out := ""
    for child in node.get_children():
        out += _row_text(child)
    return out

func check(ok: bool, message: String, state: Dictionary) -> void:
    if ok:
        return
    state["failed"] = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: " + message)

func _finish(state: Dictionary) -> void:
    if bool(state["failed"]):
        print("HAPPINESS ICONS TEST FAILED")
        quit(1)
        return
    print("HAPPINESS ICONS TEST OK")
    quit(0)

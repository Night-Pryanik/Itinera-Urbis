# Headless test of the shared styling of the flow sections of the Resources tab:
#   godot --headless --path . --script res://tests/test_public_order_styling.gd
#
# Entertainment and public order read alike: their rows sit in the same small left
# margin, their income sources are green and their expense sources red. The same
# helpers must style a section that has only an empty container in the scene (a
# future "health" section), without copying scene nodes or styling numbers.
extends SceneTree

# Without the watchdog a broken coroutine inside _run() looks like a silent hang.
const WATCHDOG = preload("res://tests/watchdog.gd")
const UI_THEME = preload("res://scripts/ui_theme.gd")

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    for _i in range(3):
        await process_frame
    var city_ui = main_map.get_node_or_null("CityUI")
    check(city_ui != null, "the city interface is found", state)
    if city_ui == null:
        _finish(state)
        return

    var res = city_ui.resources_tab
    res.request_rebuild()
    res.refresh()

    var panel: Node = city_ui.get_node("ContentPanel/ResourcesPanel")
    var culture_margin = panel.get_node_or_null(
            "CultureSection/ScrollContainer/CultureMargin")
    var order_margin = panel.get_node_or_null(
            "OrderSection/ScrollContainer/OrderMargin")
    check(order_margin is MarginContainer,
        "the order section must hold a margin like the entertainment section", state)
    var culture_indent := -1
    if culture_margin is MarginContainer:
        culture_indent = int(culture_margin.get_theme_constant("margin_left"))
    if order_margin is MarginContainer:
        var order_indent := int(order_margin.get_theme_constant("margin_left"))
        check(order_indent == culture_indent and order_indent > 0,
            "the order rows must be indented by %d px like the entertainment rows (got %d)"
                % [culture_indent, order_indent], state)
    var happiness_section = panel.get_node_or_null("HappinessSection")
    var happiness_indent := -1
    if happiness_section is Control:
        happiness_indent = int(happiness_section.offset_left)
    check(happiness_indent == culture_indent and culture_indent > 0,
        "the happiness rows must be indented by %d px like the entertainment rows (got %d)"
            % [culture_indent, happiness_indent], state)

    # A section with no scaffolding gets the same list from the shared helper.
    var bare_section := VBoxContainer.new()
    get_root().add_child(bare_section)
    var bare_list = res._flow_list(bare_section)
    check(bare_list is VBoxContainer and bare_list.get_parent() is MarginContainer
            and int(bare_list.get_parent().get_theme_constant("margin_left")) == culture_indent,
        "a bare section gets the same indented list from the shared helper", state)

    check(res.order_list != null and is_instance_valid(res.order_list),
        "the order list is found in the panel", state)
    var income_label: Label = res.order_income
    var expense_label: Label = res.order_expense
    check(income_label != null and expense_label != null,
        "the order section shows its income and expense sources", state)
    if res.order_list != null:
        check(income_label != null and income_label.get_parent() == res.order_list
                and expense_label != null and expense_label.get_parent() == res.order_list,
            "the source rows must sit inside the left margin, not directly in the section", state)
    check(_has_color(income_label, UI_THEME.color("income")),
        "the income sources must be green", state)
    check(_has_color(expense_label, UI_THEME.color("expense")),
        "the expense sources must be red", state)

    # The line format is shared too: the sign belongs to the kind of the source.
    check(res._flow_source_text("Source", 2.0, true).contains("+2")
            and res._flow_source_text("Source", 2.0, false).contains("-2"),
        "income and expense lines use the shared signed format", state)

    _finish(state)

func _has_color(label: Label, expected: Color) -> bool:
    return label != null and is_instance_valid(label) \
            and label.has_theme_color_override("font_color") \
            and label.get_theme_color("font_color") == expected

func check(ok: bool, message: String, state: Dictionary) -> void:
    if ok:
        return
    state["failed"] = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: " + message)

func _finish(state: Dictionary) -> void:
    if bool(state["failed"]):
        print("PUBLIC ORDER STYLING TEST FAILED")
        quit(1)
        return
    print("PUBLIC ORDER STYLING TEST OK")
    quit(0)

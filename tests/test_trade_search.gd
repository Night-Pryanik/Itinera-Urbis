# Headless test of the goods search field of the shared trade window (towns and
# foreign partners):
#   godot --headless --path . --script res://tests/test_trade_search.gd
#
# The field stands above the two columns and filters both lists by any part of a good's
# name, case-insensitive — the same rule as the technology search. The rows are rebuilt on
# every keystroke, the field itself stays in place.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const TOWN_UI_SCENE := "res://scenes/TownUI.tscn"

const WOOD := "wood"
const PLANKS := "planks"
const GRAIN := "grain"

class StubMap extends Node:
    func get_route_to_city(_row: int, _col: int) -> Dictionary:
        return {"ok": true, "avg_speed": 10.0}
    func get_foreign_partner_buy_price(_partner_id: String, _product_id: String) -> float:
        return 5.0
    func get_foreign_partner_sell_price(_partner_id: String, _product_id: String) -> float:
        return 6.0
    func get_foreign_partner_options() -> Array:
        return []

var _failed := false
var _gdata = null

func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    _gdata = get_root().get_node("GameData")
    var host := Node2D.new()
    host.name = "Host"
    get_root().add_child(host)
    var ui = load(TOWN_UI_SCENE).instantiate()
    host.add_child(ui)
    ui.set_map(StubMap.new())
    for _i in range(4):
        await process_frame

    var field: LineEdit = ui._search_field
    check(field != null and field.is_visible_in_tree(), "the search field is shown", state())
    if field == null:
        _finish()
        return

    var wood_name := str(_gdata.get_product_name(WOOD))
    var planks_name := str(_gdata.get_product_name(PLANKS))
    var grain_name := str(_gdata.get_product_name(GRAIN))

    # 1. Town mode: the field sits above the columns and does not overlap them.
    ui.open_town({
        "id": "t1", "name": "Town",
        "sell_pool": [WOOD, PLANKS, GRAIN],
        "buy_pool": [PLANKS, WOOD],
        "storage": {}, "treasury": 1000,
    }, true)
    for _i in range(2):
        await process_frame
    var field_rect: Rect2 = field.get_global_rect()
    var columns_rect: Rect2 = ui.columns_hbox.get_global_rect()
    check(field_rect.end.y <= columns_rect.position.y,
            "the search field stands above the columns (field %.0f, columns %.0f)"
                % [field_rect.end.y, columns_rect.position.y])
    var initial_sell: Array = ui._visible_row_names(ui.sell_list)
    check(initial_sell.size() == 3 and initial_sell.has(wood_name)
            and initial_sell.has(planks_name) and initial_sell.has(grain_name),
            "all goods are shown before typing")
    check(ui._visible_row_names(ui.buy_list).size() == 2,
            "all purchase goods are shown before typing")

    # 2. A middle part of a name in another case filters both columns.
    field.text = "LAN"
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._visible_row_names(ui.sell_list) == [planks_name],
            "a middle part of a name in another case leaves only Planks on sale (got %s)"
                % str(ui._visible_row_names(ui.sell_list)))
    check(ui._visible_row_names(ui.buy_list) == [planks_name],
            "the purchase column is filtered by the same query (got %s)"
                % str(ui._visible_row_names(ui.buy_list)))
    var header_without_row := false
    var entries: Array = ui._visible_list_entries(ui.sell_list)
    for index in range(entries.size()):
        if entries[index]["kind"] == "header":
            if index + 1 >= entries.size() or entries[index + 1]["kind"] != "row":
                header_without_row = true
    check(not header_without_row, "a category header stays only above a matching row")

    # 3. A query without matches reports it in both columns.
    field.text = "zzzzzz"
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._visible_row_names(ui.sell_list).is_empty()
            and ui._visible_row_names(ui.buy_list).is_empty(),
            "a query without matches hides every row")
    var sell_children: Array = ui.sell_list.get_children()
    var buy_children: Array = ui.buy_list.get_children()
    check(sell_children.size() == 1 and sell_children[0] is Label
            and (sell_children[0] as Label).text == "Nothing found",
            "the empty purchase column reports that nothing was found")
    check(buy_children.size() == 1 and buy_children[0] is Label
            and (buy_children[0] as Label).text == "Nothing found",
            "the empty sale column reports that nothing was found")

    # 4. Clearing the query restores the full lists.
    field.text = ""
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._visible_row_names(ui.sell_list).size() == 3
            and ui._visible_row_names(ui.buy_list).size() == 2,
            "clearing the query restores every row")

    # 5. A selected row hidden by the search drops its selection and its trade panel.
    ui._toggle_selection("sell", WOOD, wood_name)
    await process_frame
    check(ui._selected_key == "sell:%s" % WOOD and ui._trade_panel != null,
            "selecting a row opens its trade panel")
    field.text = "lan"
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._selected_key.is_empty() and ui._trade_panel == null,
            "a selected row filtered out closes its trade panel")
    field.text = ""
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._selected_key.is_empty(),
            "clearing the query does not resurrect the dropped selection")

    # 6. Foreign-partner mode has the same field and filters the partner's goods.
    var partners := [{
        "id": "p1", "name": "Partner", "voyage_minutes": 5.0,
        "sell_pool": [WOOD, PLANKS],
        "buy_pool": [GRAIN, PLANKS],
        "quality": {},
    }]
    ui.open_foreign_trade(partners)
    for _i in range(2):
        await process_frame
    field_rect = field.get_global_rect()
    columns_rect = ui.columns_hbox.get_global_rect()
    check(ui._foreign_mode and field.is_visible_in_tree(),
            "the search field is shown in the partner trade window")
    check(field_rect.end.y <= columns_rect.position.y,
            "the search field stands above the partner columns (field %.0f, columns %.0f)"
                % [field_rect.end.y, columns_rect.position.y])
    check(field.text == "", "opening the partner window starts with an empty query")
    check(ui._visible_row_names(ui.sell_list).size() == 2
            and ui._visible_row_names(ui.buy_list).size() == 2,
            "the partner goods are shown before typing")
    field.text = "lan"
    field.text_changed.emit(field.text)
    await process_frame
    check(ui._visible_row_names(ui.sell_list) == [planks_name]
            and ui._visible_row_names(ui.buy_list) == [planks_name],
            "the partner goods are filtered by any part of the name")
    ui.open_foreign_trade(partners)
    await process_frame
    check(field.text == "" and ui._visible_row_names(ui.sell_list).size() == 2,
            "reopening the partner window resets the query")

    _finish()

func state() -> Dictionary:
    return {"failed": _failed}

func _finish() -> void:
    WATCHDOG.report_skipped()
    if _failed:
        print("TRADE SEARCH TEST FAILED")
        quit(1)
    else:
        print("TRADE SEARCH TEST OK")
        quit(0)

func check(condition: bool, message: String, _state: Dictionary = {}) -> void:
    if condition:
        print("OK: ", message)
    else:
        _failed = true
        push_error("ASSERT FAILED: " + message)

# Test of the refresh of the trade tab.
#   godot --headless --path . --script res://tests/test_trade_tab_refresh.gd
#
# The cards of the internal market are not built from scratch on every opening of the
# tab: a card is a whole scene with a dozen of nodes, and building the 22 cards of the
# city costs about 80 ms — the player sees it as a delay when he opens the tab. The
# cards are updated in place instead, and they are built anew only when the composition
# of the list really changes: a good that the city cannot obtain moves from the working
# list under the disclosure, and a good that has arrived moves back.
#
# Checks:
#   1. The first opening of the tab builds the cards.
#   2. The second opening reuses the same cards.
#   3. The values of the cards follow the storage.
#   4. A change of the composition builds the cards anew, and the card that became
#      obtainable leaves the disclosure.
extends SceneTree

# The hang watchdog — see tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")
# Enough frames for the deferred layout of the freshly built cards.
const SETTLE_FRAMES := 4

var _city = null

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state: Dictionary = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    _city = get_root().get_node("CityData")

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
    var trade = city_ui.trade_tab

    # A good in the storage makes its card obtainable: the working list is not empty, and
    # the card has a stock to show.
    var stocked := _first_unobtainable(trade)
    check(stocked != "", "the city consumes a good that it cannot obtain yet", state)
    if stocked == "":
        _finish(state)
        return
    var stocked_member := _first_member(trade, stocked)
    _city.add_to_storage(stocked_member, 7, "common")

    # --- 1. The first opening builds the cards ---
    city_ui._switch_tab("trade")
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(trade.cards.size() > 0,
        "the tab has cards after the first opening (%d)" % trade.cards.size(), state)
    if trade.cards.is_empty():
        _finish(state)
        return

    # --- 2. The second opening reuses the cards ---
    # The identifier, not the node itself: a rebuild frees the old cards, and a freed node
    # cannot be asked about anything.
    var before := _card_id(trade, stocked)
    city_ui._switch_tab("trade")
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_card_id(trade, stocked) == before,
        "the second opening of the tab reuses the cards of the list", state)

    # --- 3. The values of the cards follow the storage ---
    _city.add_to_storage(stocked_member, 13, "common")
    city_ui._switch_tab("trade")
    for _i in range(SETTLE_FRAMES):
        await process_frame
    check(_card_id(trade, stocked) == before,
        "the card that is on the screen is the one that is updated", state)
    var stock_label: Label = trade.cards[stocked]["stock"]
    var expected: int = int(trade._collect_data()[stocked]["stock"]["total"])
    check(stock_label.text == str(expected),
        "the card shows the amount of the good in the storage (got: \"%s\", expected \"%d\")"
            % [stock_label.text, expected], state)

    # --- 4. A change of the composition builds the cards anew ---
    var hidden := _first_unobtainable(trade)
    check(hidden != "", "the list has a good that the city cannot obtain", state)
    if hidden != "":
        var hidden_before := _card_id(trade, hidden)
        var hidden_member := _first_member(trade, hidden)
        # The good arrives in the storage: its card becomes obtainable and leaves the
        # disclosure under the toggle of the unavailable goods.
        _city.add_to_storage(hidden_member, 3, "common")
        city_ui._switch_tab("trade")
        for _i in range(SETTLE_FRAMES):
            await process_frame
        check(_card_id(trade, hidden) != hidden_before,
            "a change of the composition builds the cards anew", state)
        var card: PanelContainer = trade.cards[hidden]["card"]
        check(card.get_parent() == trade.internal_list,
            "the card that became obtainable leaves the disclosure", state)

    _finish(state)

# The first good of the list that the city cannot obtain right now.
func _first_unobtainable(trade) -> String:
    var data: Dictionary = trade._collect_data()
    for key in data:
        if not bool(data[key].get("available", true)):
            return str(key)
    return ""

# The first good of a row: a group is a list of the goods it stands for.
func _first_member(trade, display_key: String) -> String:
    var members: Array = trade._collect_data()[display_key].get("members", [])
    return str(members[0]) if members.size() > 0 else ""

# The identifier of the card of a row. The node itself is not kept: a rebuild frees the
# old cards, and a freed node cannot be asked about anything.
func _card_id(trade, display_key: String) -> int:
    if not trade.cards.has(display_key):
        return 0
    return trade.cards[display_key]["card"].get_instance_id()

func _finish(state: Dictionary) -> void:
    WATCHDOG.report_skipped()
    if state["failed"]:
        print("TRADE TAB REFRESH TEST FAILED")
        quit(1)
    else:
        print("TRADE TAB REFRESH TEST OK")
        quit(0)

func check(condition: bool, message: String, state: Dictionary) -> void:
    if condition:
        print("OK: ", message)
    else:
        state["failed"] = true
        push_error("ASSERT FAILED: " + message)

# Headless test of the Astronomy branch:
#   godot --headless --path . --script res://tests/test_astronomy.gd
#
# Checks:
#   1. The data: Astronomy, its era and prerequisites; Foreign Trade and its OR
#      prerequisites, which must not force Emporia on a coastal map.
#
# The +15% scholar output once carried by Astronomy now belongs to Natural
# Philosophy (see test_natural_philosophy.gd): Astronomy keeps its place in the
# tree — the gate of the star-lit road — and its own effect is a matter for the
# future. Only the durable identity is pinned here.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    var gdata = get_root().get_node("GameData")

    var astronomy: Dictionary = {}
    var foreign_trade: Dictionary = {}
    for t in gdata.technologies:
        var tid := str(t.get("id", ""))
        if tid == "astronomy":
            astronomy = t
        elif tid == "long_distance_trade":
            foreign_trade = t
    check(not astronomy.is_empty(), "the technology \"astronomy\" must exist", state)
    check(not foreign_trade.is_empty(), "the technology \"long_distance_trade\" must exist", state)
    check(str(astronomy.get("era", "")) == "antiquity",
            "Astronomy must belong to the Antiquity era", state)
    var prereqs: Array = astronomy.get("prerequisites", [])
    check(prereqs.size() == 1 and prereqs[0] == ["mathematics", "precision_instruments"],
            "Astronomy must require mathematics and precision instruments", state)
    var trade_prereqs: Array = foreign_trade.get("prerequisites", [])
    check(trade_prereqs.size() == 2 \
            and trade_prereqs[0] == ["astronomy", "coinage"] \
            and trade_prereqs[1] == ["navigation", "coinage"],
            "Foreign Trade must offer the land and the sea route without Emporia", state)

    if state["failed"]:
        print("ASTRONOMY TEST FAILED")
        quit(1)
    else:
        print("ASTRONOMY TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

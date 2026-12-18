# Headless test of the message-type registry (data/messages.json) and the icons it
# puts on HUD buttons and journal rows:
#   godot --headless --path . --script res://tests/test_message_types.gd
#
# Checks the registry itself, the dynamic icon of a type ("Completed: farm" draws the
# farm), the fallback of an untyped message, and the round trip of the resolved icon
# through the journal save file.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const HUD_SCRIPT := preload("res://scripts/hud_message.gd")
const JOURNAL_SCRIPT := preload("res://scripts/journal.gd")

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var icons = get_root().get_node("IconRegistry")

    check(gd.message_types.size() > 0, "the message registry is loaded", state)
    var seen := {}
    for id in gd.message_types:
        var record: Dictionary = gd.get_message_type(str(id))
        check(not seen.has(id), "the message id is unique: %s" % str(id), state)
        seen[id] = true
        check(str(record.get("id", "")) == str(id),
            "the record keeps its id: %s" % str(id), state)
        check(str(record.get("importance", "")) in ["normal", "important"],
            "the importance is known: %s" % str(id), state)
        check(not str(record.get("text", "")).is_empty(),
            "the record has a non-empty text template: %s" % str(id), state)
        var icon := str(record.get("icon", ""))
        check(icon.is_empty() or icons.get_texture(icon) != null,
            "the icon resolves in IconRegistry: %s" % icon, state)

    check(gd.message_importance("citizen_died") == gd.HUD_MESSAGE_IMPORTANT,
        "a death is important", state)
    check(gd.message_icon("citizen_died") == "population.png",
        "a death is drawn with the population icon", state)
    check(str(gd.message_text("citizen_died", [42])).contains("42"),
        "the message template substitutes its argument", state)
    check(gd.message_icon("improvement_completed", {"improvement": "farm"}) == "farm.png",
        "an improvement takes the icon of the built improvement", state)
    check(gd.message_icon("improvement_completed") == "building_upgrade.png",
        "a type keeps its own icon when no entity is given", state)
    check(str(gd.message_text("construction_rejected", ["blocked by another town"]))
            == "Cannot build: blocked by another town",
        "a rejection takes the reason from its caller", state)
    check(str(gd.message_text("scouting_rejected", ["already in progress"]))
            == "Cannot scout: already in progress",
        "a scouting refusal takes the reason from its caller", state)
    check(str(gd.message_text("construction_rejected")).is_empty(),
        "a placeholder without its argument is not shown half-written", state)

    var journal = JOURNAL_SCRIPT.new()
    journal.name = "Journal"
    get_root().add_child(journal)
    var hud = HUD_SCRIPT.new()
    var vbox := VBoxContainer.new()
    vbox.name = "VBoxContainer"
    hud.add_child(vbox)
    get_root().add_child(hud)
    await process_frame
    hud.set_process(false)
    hud.set_journal(journal)

    hud.show_message_type("citizen_died", [7])
    check(hud.get_message_type_ids() == ["citizen_died"],
        "the typed call passes its id to the HUD", state)
    check(journal.entries.size() == 1,
        "the important typed message reaches the journal", state)
    check(str(journal.entries[0]["type_id"]) == "citizen_died"
            and str(journal.entries[0]["icon"]) == "population.png",
        "the journal keeps the type and its resolved icon", state)
    var death_button: Button = hud.get_message_buttons()[0]
    var death_icon := death_button.get_node_or_null("Icon") as TextureRect
    check(death_icon != null and death_icon.texture == icons.get_texture("population.png"),
        "the HUD button shows the icon of a death", state)

    hud.show_message_type("improvement_completed", ["Farm"], {"improvement": "farm"})
    check(hud.get_message_type_ids() == ["citizen_died", "improvement_completed"],
        "the second typed call keeps its own id", state)
    var farm_button: Button = hud.get_message_buttons()[1]
    var farm_icon := farm_button.get_node_or_null("Icon") as TextureRect
    check(farm_icon != null and farm_icon.texture == icons.get_texture("farm.png"),
        "the HUD button shows the icon of the built improvement", state)
    check(journal.entries.size() == 1,
        "an ordinary typed message stays out of the journal", state)

    hud.show_message("plain")
    var plain_button: Button = hud.get_message_buttons()[2]
    var plain_icon := plain_button.get_node_or_null("Icon") as TextureRect
    check(plain_icon != null and plain_icon.texture == icons.get_texture(hud.MESSAGE_ICON),
        "a message without a type keeps the generic icon", state)

    var parsed = JSON.parse_string(JSON.stringify(journal.serialize()))
    var restored = JOURNAL_SCRIPT.new()
    get_root().add_child(restored)
    await process_frame
    restored.restore(parsed)
    check(restored.entries.size() == 1
            and str(restored.entries[0]["icon"]) == "population.png",
        "the resolved icon survives the save round trip", state)

    hud.show_message_type("construction_rejected", ["blocked by another town"])
    check(hud.get_message_type_ids()[3] == "construction_rejected"
            and hud.get_message_texts()[3] == "Cannot build: blocked by another town",
        "a typed rejection is displayed with the reason supplied by the caller", state)
    var rejected_button: Button = hud.get_message_buttons()[3]
    var rejected_icon := rejected_button.get_node_or_null("Icon") as TextureRect
    check(rejected_icon != null and rejected_icon.texture == icons.get_texture("lock.png"),
        "a rejection draws the lock icon", state)
    check(journal.entries.size() == 2
            and str(journal.entries[0]["type_id"]) == "construction_rejected",
        "the important rejection reaches the journal", state)

    hud.queue_free()
    journal.queue_free()
    restored.queue_free()
    await process_frame

    if state["failed"]:
        print("MESSAGE TYPES TEST FAILED")
        quit(1)
    else:
        print("MESSAGE TYPES TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

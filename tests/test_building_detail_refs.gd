# Headless test of the encyclopedia links in the building details tooltip:
#   godot --headless --path . --script res://tests/test_building_detail_refs.gd
#
# Bug scenario: the description of a building is authored text and may carry
# "[ref:<collection>:<id>]" links. The details tooltip rendered it with a plain
# Label, so the markup was shown verbatim and could not be clicked. The text must
# be rendered as rich text, the known references must become links to the
# encyclopedia, and an unknown reference must stay literal.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    await process_frame

    # Autoloads are taken as tree nodes: in --script mode their names are not
    # available at the compilation stage of this file.
    get_root().get_node("SaveManager").new_game()

    var holder := Control.new()
    get_root().add_child(holder)
    var ui = load("res://scripts/ui_helpers.gd").new()
    ui.setup(holder, Label.new())
    holder.add_child(ui)
    await process_frame
    await process_frame

    # The entities of the references are synthetic: the test must not depend on
    # which records the current data/mods happen to contain.
    var gdata = get_root().get_node("GameData")
    gdata.professions["test_ref_prof"] = {"id": "test_ref_prof", "name": "Test referee"}
    gdata.products["test_ref_product"] = {"id": "test_ref_product", "name": "Test material"}

    var tab = load("res://scripts/buildings_tab.gd").new()
    get_root().add_child(tab)
    tab.ui_helpers = ui
    tab.build_button = Button.new()
    tab.crafts_data = []
    tab.products = {}
    tab.raw_resources = {}
    var bdata := {
        "id": "test_ref_building",
        "name": "Test building",
        "description": "Uses [ref:professions:test_ref_prof] and [ref:products:test_ref_product]. Missing [ref:professions:test_ref_ghost].",
        "work_cost": 0,
    }
    tab.buildings_data = [bdata]
    var clicked: Array = []
    tab.encyclopedia_link_clicked.connect(func(section: String, id: String):
            clicked.append([section, id]))

    tab._show_building_details(bdata)
    await process_frame

    var desc_label: RichTextLabel = null
    for child in ui.detail_tooltip_content.get_children():
        if child is RichTextLabel and str(child.text).contains("Uses"):
            desc_label = child
            break
    check(desc_label != null,
            "the description of the building is rendered as rich text")

    if desc_label != null:
        var text := str(desc_label.text)
        check(not text.contains("[ref:professions:test_ref_prof]"),
                "a known profession reference is no longer raw markup")
        check(not text.contains("[ref:products:test_ref_product]"),
                "a known product reference is no longer raw markup")
        check(text.contains("[url=professions:test_ref_prof]"),
                "a known profession reference becomes an encyclopedia link")
        check(text.contains("[url=products:test_ref_product]"),
                "a known product reference becomes an encyclopedia link")
        check(text.contains("\\[ref:professions:test_ref_ghost\\]"),
                "an unknown reference stays literal in the text")

        desc_label.meta_clicked.emit("professions:test_ref_prof")
        desc_label.meta_clicked.emit("products:test_ref_product")
        check(clicked.size() == 2,
                "both links emit the encyclopedia navigation signal (got %d)" % clicked.size())
        if clicked.size() == 2:
            check(clicked[0] == ["professions", "test_ref_prof"]
                    and clicked[1] == ["products", "test_ref_product"],
                    "the links carry the right section and id: %s" % str(clicked))

    if not _failed:
        print("BUILDING DETAIL REFS TEST OK")
        quit(0)
    else:
        print("BUILDING DETAIL REFS TEST FAILED")
        quit(1)

func check(cond: bool, msg: String) -> void:
    if cond:
        print("OK: ", msg)
    else:
        _failed = true
        push_error("ASSERT FAILED: " + msg)
        print("ASSERT FAILED: ", msg)

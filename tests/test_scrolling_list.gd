# Headless test of the scrolling list — the content of a scroll area that keeps only
# the rows that are on the screen:
#   godot --headless --path . --script res://tests/test_scrolling_list.gd
#
# Checks:
#   1. The list keeps every name, but only the rows on the screen exist as nodes.
#   2. The rows show the names in the order of the list.
#   3. The scroll shows the names of the middle of the list.
#   4. The height of the content is the height of all the rows.
#   5. A click on a row gives the name of that row.
#   6. The chosen row is marked, and the mark follows the choice.
#   7. A name that does not fit into the row keeps the height of the row.
#   8. The picture of a row stands before the name, at the left edge of the row.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const ITEM_COUNT := 100
const ROW_HEIGHT := 32.0
const SEPARATION := 4.0

var _scroll: ScrollContainer = null
var _list: Node = null

func _initialize():
	WATCHDOG.arm(self)
	_run()

func _run() -> void:
	var state: Dictionary = {"failed": false}
	TranslationServer.set_locale("en")

	_scroll = ScrollContainer.new()
	_scroll.size = Vector2(320, 300)
	get_root().add_child(_scroll)
	var holder := VBoxContainer.new()
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(holder)

	# The script is loaded at runtime: a preload would compile it before the
	# autoload identifiers exist in --script mode.
	_list = load("res://scripts/scrolling_list.gd").new()
	_list.row_height = ROW_HEIGHT
	_list.separation = SEPARATION
	_list.toggle_rows = true
	holder.add_child(_list)
	_list.setup(_scroll)
	await process_frame

	var items: Array = []
	for i in range(ITEM_COUNT):
		items.append({"id": "good_%03d" % i, "text": "Good %03d" % i, "icon": ""})
	_list.set_items(items)
	await process_frame

	check(int(_list.item_count()) == ITEM_COUNT,
			"the list keeps every name (got %d)" % int(_list.item_count()), state)
	check(_list.get_child_count() > 0 and _list.get_child_count() < ITEM_COUNT,
			"the list holds only the rows on the screen (got %d)" % _list.get_child_count(), state)

	var rows := _visible_rows()
	check(rows.size() == _list.get_child_count(),
			"every node of the list is a row of the screen", state)
	if not rows.is_empty():
		check(str(rows[0].text) == "Good 000",
				"the first row shows the first name (got \"%s\")" % str(rows[0].text), state)
		check(is_equal_approx(rows[0].size.y, ROW_HEIGHT),
				"the row keeps the height of the row (got %.1f)" % rows[0].size.y, state)

	var expected_height := ITEM_COUNT * ROW_HEIGHT + (ITEM_COUNT - 1) * SEPARATION
	check(is_equal_approx(_list.get_combined_minimum_size().y, expected_height),
			"the content is as high as all the rows (got %.1f of %.1f)"
					% [_list.get_combined_minimum_size().y, expected_height], state)

	# The scroll shows the names of the middle of the list.
	_scroll.get_v_scroll_bar().value = 40.0 * (ROW_HEIGHT + SEPARATION)
	await process_frame
	rows = _visible_rows()
	if not rows.is_empty():
		check(str(rows[0].text) == "Good 039",
				"the scroll shows the names of the middle (got \"%s\")" % str(rows[0].text), state)

	# A click on a row gives the name of that row.
	var picked: Array = []
	_list.row_pressed.connect(func(id: String): picked.append(id))
	if not rows.is_empty():
		rows[0].pressed.emit()
	check(picked.size() == 1, "a click on a row gives its name (got %d)" % picked.size(), state)
	if picked.size() == 1:
		check(str(picked[0]) == "good_039",
				"the name of the clicked row is given (got \"%s\")" % str(picked[0]), state)

	# The chosen row is marked.
	_list.set_selected("good_040")
	await process_frame
	var marked := 0
	for row in _visible_rows():
		if row.button_pressed:
			marked += 1
	check(marked == 1, "one row of the screen is marked (got %d)" % marked, state)

	# A name that does not fit into the row keeps the height of the row.
	_list.set_items([{"id": "long", "text": "A very long name that does not fit into the row",
			"icon": ""}])
	await process_frame
	rows = _visible_rows()
	if not rows.is_empty():
		check(is_equal_approx(rows[0].size.y, ROW_HEIGHT),
				"a long name keeps the height of the row (got %.1f)" % rows[0].size.y, state)
		check(is_equal_approx(rows[0].size.x, _list.size.x),
				"a long name keeps the width of the row (got %.1f)" % rows[0].size.x, state)
		check(str(rows[0].tooltip_text) == str(rows[0].text),
				"the whole name stands in the tooltip of the row", state)

	# The picture of a row stands before the name, not in the middle of the row.
	if not rows.is_empty():
		check(rows[0].icon_alignment == HORIZONTAL_ALIGNMENT_LEFT,
				"the picture of a row stands before the name (got %d)"
						% rows[0].icon_alignment, state)

	WATCHDOG.report_skipped()
	if state["failed"]:
		print("SCROLLING LIST TEST FAILED")
		quit(1)
	else:
		print("SCROLLING LIST TEST OK")
		quit(0)

# The rows that are on the screen.
func _visible_rows() -> Array:
	var out: Array = []
	for child in _list.get_children():
		if child is Button and child.visible:
			out.append(child)
	return out

func check(condition: bool, message: String, state: Dictionary) -> void:
	if condition:
		print("OK: ", message)
	else:
		state["failed"] = true
		push_error("FAIL: " + message)

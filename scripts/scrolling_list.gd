# scrolling_list.gd
#
# The content of a scroll area for a list that is longer than the screen.
#
# The list of the goods of the city holds 421 rows, and the screen shows a dozen of
# them. A row that is off the screen still costs the shape of its name and its place
# in the layout, and the player waits for the whole list on every change of the
# section. This list keeps only the rows that are on the screen: the names are kept
# as text, and a row is written when it comes into the view.
#
# The rows are placed by hand and not by a container: a container measures every row
# on every pass, and the measurement of 421 names is the very cost this list is built
# to avoid.
#
# A row is a button of one height. The name of a good that does not fit into the row
# is cut off with an ellipsis, and the whole name stands in the tooltip of the row.

extends Control

signal row_pressed(id: String)

# A row of the list. Its size does not depend on its text: the height is the height
# of the row and the width is the width of the list. Without it the text server
# measures the name of every good of the list, and that measurement is the very cost
# this list is built to avoid.
class Row extends Button:
	var fixed_height := 32.0

	func _get_minimum_size() -> Vector2:
		return Vector2(0.0, fixed_height)

# The scroll area the list stands in. Its vertical scrollbar tells the list which
# rows are on the screen.
var scroll: ScrollContainer = null
# The height of a row and the gap between two rows.
var row_height := 32.0
var separation := 4.0
# The size of the picture of a row.
var icon_size := 32.0
# The place of the picture of a row. The picture stands at the left edge of the row,
# before the name: the name is written after it and is shifted by its width.
var icon_alignment := HORIZONTAL_ALIGNMENT_LEFT
# A row of a list that remembers the chosen one is a switch that stays pressed.
var toggle_rows := false

var _items: Array = []
var _rows: Array = []
var _row_ids: Array = []
var _selected := ""

# Every control between a row and the scroll area passes pointer events up
# instead of stopping them: a touch drag that starts on a row must reach the
# scroll area, and the area cancels the row's press once the drag passes its
# deadzone, so a tap still presses the row while a drag scrolls the list.
func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_PASS

# The list is put into the scroll area and follows its scrollbar.
func setup(scroll_area: ScrollContainer) -> void:
	scroll = scroll_area
	if scroll == null or not is_instance_valid(scroll):
		return
	var bar := scroll.get_v_scroll_bar()
	if not bar.value_changed.is_connected(_on_scroll_changed):
		bar.value_changed.connect(_on_scroll_changed)
	if not scroll.resized.is_connected(_update_rows):
		scroll.resized.connect(_update_rows)
	if not resized.is_connected(_update_rows):
		resized.connect(_update_rows)
	_update_rows()

# The names of the list. Every item is a dictionary with the id of the thing, the text
# of the row and the name of its picture.
func set_items(items: Array) -> void:
	_items = items
	update_minimum_size()
	_update_rows()

# The chosen thing of the list. The row of it is marked, if it is on the screen.
func set_selected(id: String) -> void:
	_selected = id
	_update_marks()

# The number of the things in the list.
func item_count() -> int:
	return _items.size()

# The ids of the things in the order of the list.
func item_ids() -> Array:
	var out: Array = []
	for item in _items:
		out.append(str(item.get("id", "")))
	return out

# The texts of the rows in the order of the list.
func item_texts() -> Array:
	var out: Array = []
	for item in _items:
		out.append(str(item.get("text", "")))
	return out

# The row of a thing that is on the screen, or nothing if the thing is off the screen.
func row_for(id: String) -> Row:
	for i in range(_row_ids.size()):
		if str(_row_ids[i]) == id:
			return _rows[i] as Row
	return null

# Scrolls the list so that the thing stands on the screen.
func scroll_to(id: String) -> void:
	for i in range(_items.size()):
		if str(_items[i].get("id", "")) == id:
			_scroll_to_index(i)
			return

# The height of the content is the height of all the rows.
func _get_minimum_size() -> Vector2:
	var count := _items.size()
	if count <= 0:
		return Vector2(0.0, 0.0)
	return Vector2(0.0, count * row_height + (count - 1) * separation)

func _scroll_to_index(index: int) -> void:
	if scroll == null or not is_instance_valid(scroll):
		return
	var bar := scroll.get_v_scroll_bar()
	var value := clampf(index * (row_height + separation), 0.0, bar.max_value)
	if not is_equal_approx(bar.value, value):
		bar.value = value
	_update_rows()

func _on_scroll_changed(_value: float) -> void:
	_update_rows()

# Writes the rows that are on the screen. The rows that were there before and are not
# on the screen now are hidden, and their place is taken by the names that come into
# the view.
func _update_rows() -> void:
	if not is_inside_tree():
		return
	var count := _items.size()
	var step := row_height + separation
	var viewport := 0.0
	var offset := 0.0
	if scroll != null and is_instance_valid(scroll):
		viewport = scroll.size.y
		offset = scroll.get_v_scroll_bar().value
	_ensure_rows(int(ceil(viewport / step)) + 2)
	var first := int(floor(offset / step)) - 1
	if first < 0:
		first = 0
	if first + _rows.size() > count:
		first = maxi(0, count - _rows.size())
	for i in range(_rows.size()):
		var row := _rows[i] as Row
		var index := first + i
		if index >= count:
			row.visible = false
			continue
		row.visible = true
		_write_row(i, row, _items[index], index)
# The rows are created once and reused: a row of the list is a button, and the
# buttons of the interface are not cheap.
func _ensure_rows(count: int) -> void:
	for row: Row in _rows:
		if row.fixed_height != row_height:
			row.fixed_height = row_height
			row.update_minimum_size()
		if row.toggle_mode != toggle_rows:
			row.toggle_mode = toggle_rows
		if row.icon_alignment != icon_alignment:
			row.icon_alignment = icon_alignment
	while _rows.size() < count:
		var row := Row.new()
		row.fixed_height = row_height
		row.update_minimum_size()
		row.alignment = HORIZONTAL_ALIGNMENT_LEFT
		row.autowrap_mode = TextServer.AUTOWRAP_OFF
		row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		row.custom_minimum_size = Vector2(0, row_height)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.focus_mode = Control.FOCUS_NONE
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.toggle_mode = toggle_rows
		row.expand_icon = true
		row.icon_alignment = icon_alignment
		row.add_theme_constant_override("icon_max_width", icon_size)
		row.add_theme_constant_override("icon_max_height", icon_size)
		row.pressed.connect(_on_row_pressed.bind(row))
		add_child(row)
		_rows.append(row)
		_row_ids.append("")

func _write_row(slot: int, row: Row, item: Dictionary, index: int) -> void:
	var id := str(item.get("id", ""))
	var text := str(item.get("text", ""))
	if row.text != text:
		row.text = text
		# The tooltip is put only when the text changes: Godot closes the shown
		# tooltip on every assignment of it.
		row.tooltip_text = text
	var picture: Texture2D = null
	var icon_name := str(item.get("icon", ""))
	if icon_name != "":
		picture = IconRegistry.get_texture(icon_name)
	if row.icon != picture:
		row.icon = picture
	row.position = Vector2(0.0, index * (row_height + separation))
	row.size = Vector2(size.x, row_height)
	_row_ids[slot] = id
	if toggle_rows:
		row.set_pressed_no_signal(id == _selected)

# The mark of the chosen thing follows the choice: the rows are reused, and the mark
# of a row that stands for another thing must go.
func _update_marks() -> void:
	for i in range(_rows.size()):
		var row := _rows[i] as Row
		if row == null:
			continue
		row.set_pressed_no_signal(toggle_rows and str(_row_ids[i]) == _selected)

func _on_row_pressed(row: Row) -> void:
	var index := _rows.find(row)
	var id := ""
	if index >= 0:
		id = str(_row_ids[index])
	if toggle_rows:
		_selected = id
		_update_marks()
	row_pressed.emit(id)

# tech_tree.gd
# The visualization of the technology tree in the style of Civilization.
#
#
# Horizontal scrolling, the vertical columns = the layers of the dependencies.
# The root (farming) — the left column (column 0).
#
# The technologies without predecessors — column 1.
# The rest — column = max(col[prereq]) + 1.
#
# The buttons of the same width, with an icon and the wrapping of the text onto 2 lines
# (with an automatic decrease of the font, if it does not fit).
# LMB — select the technology (highlights it and shows the arrows of the direct
# dependencies), or drag the tree when the cursor moves past DRAG_THRESHOLD
# before the button is released. The research itself is started by a separate
# button (request_research_selected).
# The wheel — zoom the tree (as the wheel zooms the map).
# Hover — the built-in tooltip with the description of the technology.
extends Control

const UI_THEME = preload("res://scripts/ui_theme.gd")
const EntityRefs = preload("res://scripts/entity_refs.gd")

const TECH_TOOLTIP_MAX_WIDTH: float = 360.0
const TECH_TOOLTIP_DELAY: float = 0.5
const TECH_TOOLTIP_LEAVE_GRACE: float = 0.35

# --- The search of technologies ---
const SEARCH_RESULT_HEIGHT: float = 28.0
const SEARCH_RESULT_SEPARATION: float = 2.0
const SEARCH_POPUP_MAX_HEIGHT: float = 240.0
const SEARCH_POPUP_GAP: float = 2.0

# --- The focusing of a technology from the search ---
# The tree glides to the found technology instead of jumping, and a pulsing ring
# around its button shows where it landed.
const FOCUS_SCROLL_DURATION: float = 0.65
const FOCUS_PULSE_DURATION: float = 1.1
const FOCUS_PULSE_PERIOD: float = 0.55
const FOCUS_PULSE_GROW: float = 22.0 # how far the ring expands beyond the button, layout px
const FOCUS_PULSE_WIDTH: int = 3

# --- The dimensions ---
# The metrics of the layout are variables, not constants: they are multiplied by the zoom of
# the tree (see _update_metrics). The BASE_* constants hold the values at zoom = 1.
const BASE_COL_GAP: float = 80.0 # the horizontal gap between the columns
const BASE_COL_PADDING: float = 24.0 # the indent from the edge of _inner
const BASE_BUTTON_HEIGHT: float = 75.0 # the fixed height of the button
const BASE_BUTTON_VERTICAL_GAP: float = 16.0 # the vertical gap between the buttons in a column
const BASE_ICON_SIZE: float = 65.0 # the size of the icon of the technology
const BASE_UNLOCK_ICON_SIZE: float = 40.0 # the size of the icon of the unlocked content on the button of the technology
const BASE_UNLOCK_ICONS_MARGIN: float = 3.0 # the distance from the icons to the edges of the button
const BASE_UNLOCK_ICONS_SEPARATION: float = 4.0 # the gap between the icons of the unlocked content
const BASE_UNLOCK_ARROW_SIZE: float = 22.0 # the side of the arrow that scrolls the row of unlocked icons

# The paddings inside the button of a technology.
const BUTTON_PADDING_H: float = 8.0 # the indent from the left/right edge of the button
const BUTTON_PADDING_V: float = 6.0 # the indent from the top/bottom edge of the button
const BUTTON_CONTENT_GAP: float = 8.0 # the gap between the icon of the technology and its name
const PROGRESS_HEIGHT: float = 6.0 # the height of the strip of the progress on the button

# The number of the slots of the row of the unlocked content (a count, not a metric).
const UNLOCK_ICONS_VISIBLE: int = 4

# The metrics of the layout at the current zoom (see _update_metrics).
var COL_GAP: float = BASE_COL_GAP
var COL_PADDING: float = BASE_COL_PADDING
var BUTTON_HEIGHT: float = BASE_BUTTON_HEIGHT
var BUTTON_VERTICAL_GAP: float = BASE_BUTTON_VERTICAL_GAP
var ICON_SIZE: float = BASE_ICON_SIZE
var UNLOCK_ICON_SIZE: float = BASE_UNLOCK_ICON_SIZE
var UNLOCK_ICONS_MARGIN: float = BASE_UNLOCK_ICONS_MARGIN
var UNLOCK_ICONS_SEPARATION: float = BASE_UNLOCK_ICONS_SEPARATION
var UNLOCK_ARROW_SIZE: float = BASE_UNLOCK_ARROW_SIZE
var UNLOCK_ICONS_LEFT: float = 0.0
var UNLOCK_ROW_SLOT: float = 0.0
var UNLOCK_ROW_PLAIN_WIDTH: float = 0.0
var BUTTON_WIDTH: float = 0.0

# --- The zoom of the tree ---
# The tree is laid out in pixels, therefore the zoom multiplies its metrics. The structure of
# the columns (the layers of the dependencies) does not depend on the zoom and stays cached.
#
# The tree is built once, for the zoom of that moment, and afterwards it is shown as a scaled
# picture: the wheel sets the target, and the tree approaches it smoothly, as the map does.
# The tree is not rebuilt for the zoom: a rebuild of the tree of 76 technologies costs about
# 0.12 s and would freeze the game right after the gesture, and the scaled picture is as
# sharp as the native one — the text of the tree is a distance field, and the icons are much
# larger than the places they take.
const ZOOM_MIN: float = 0.6
const ZOOM_MAX: float = 1.6
const ZOOM_STEP: float = 1.15 # one notch of the wheel
const ZOOM_SMOOTHING: float = 14.0 # the rate of the approach to the target (1/s): a notch settles in ~0.2 s
const ZOOM_SETTLED: float = 0.002 # the distance to the target at which the animation snaps
# The zoom lasts for this session only: a tree created for a loaded game starts at 100%.
# The zoom the tree is built for, the zoom the wheel asks for and the zoom that is shown now.
# The tree is drawn as a scaled picture, while the shown zoom differs from the built one.
var _zoom: float = 1.0
var _zoom_target: float = 1.0
var _zoom_visual: float = 1.0
# The point of the tree under the cursor (in the coordinates of the layout) and the place of
# the cursor on the screen: the point stays under the cursor while the tree zooms.
var _zoom_anchor: Vector2 = Vector2.ZERO
var _zoom_cursor: Vector2 = Vector2.ZERO
var _zoom_animating: bool = false

# --- The pinch of the tree ---
# Touch emulation gives the buttons and the one-finger pan their ordinary mouse events.
# The pinch needs the raw touches, and the emulated mouse events it produces must not
# turn into a pan or a click on a technology.
const PINCH_MIN_DISTANCE: float = 32.0
const PINCH_RELEASE_GRACE_MSEC: int = 250
var _touches: Dictionary = {} # index -> position in the viewport
var _pinching: bool = false
var _pinch_start_distance: float = 1.0
var _pinch_start_zoom: float = 1.0
var _pinch_ended_msec: int = - PINCH_RELEASE_GRACE_MSEC
# The size of the tree at the zoom it is built for (without the scale of the animation).
var _layout_size: Vector2 = Vector2.ZERO

const ICON_NEW_RECIPES := "new_recipe.png" # the badge of a technology that opens recipes
const ICON_ARROW_LEFT := "chevron_left.svg"
const ICON_ARROW_RIGHT := "chevron_right.svg"

# --- The sharp text of the tree ---
# The tree is scaled as a picture, and a normal font is a bitmap: it becomes blurry under
# the scale. A multi-channel signed distance field is computed per pixel of the
# destination, therefore the text of the tree stays sharp under any scale.
const MSDF_PIXEL_RANGE := 6
var _msdf_font: Font = null # the face of the interface, drawn as a distance field
var _msdf_source: Font = null # the face the distance field was built from

# --- The separation by eras ---
# Each technology in the JSON contains the field "era" (the id of the era), and the human-readable
# names of the eras lie in data/eras.json (it is loaded into GameData.eras).
# The consecutive columns of one era are visually united: above them
# a heading with the name of the era is drawn, and between the groups of the eras — a thick
# vertical line-separator (see ERA_LABEL_HEIGHT, ERA_LINE_*).
const BASE_ERA_LABEL_HEIGHT: float = 64.0 # the height of the strip above the columns under the headings of the eras
const BASE_ERA_LABEL_WIDTH: float = 320.0 # the fixed width of the heading of the era
const BASE_ERA_LINE_WIDTH: float = 2.0 # the thickness of the vertical separator of the eras
# The height of one line of the requirements of an era. The heading of an era with a transition to
# earn carries the name of the era, the hint and one line per requirement: the strip grows by this
# much for every requirement beyond the first one, so that a long list is not clipped.
const BASE_ERA_REQUIREMENT_LINE: float = 16.0
# The requirements that fit into BASE_ERA_LABEL_HEIGHT: the name of the era, the hint and the first
# requirement line.
const ERA_REQUIREMENT_FREE_ROWS: int = 1
# The band stops short of the frame of the city window, so the frame stays unbroken.
const ERA_STRIP_INSET: float = 4.0
var ERA_LABEL_HEIGHT: float = BASE_ERA_LABEL_HEIGHT # the height of the strip above the columns under the headings of the eras
var ERA_LABEL_WIDTH: float = BASE_ERA_LABEL_WIDTH # the fixed width of the heading of the era
var ERA_LINE_WIDTH: float = BASE_ERA_LINE_WIDTH # the thickness of the vertical separator of the eras

# A press turns into a pan only after this many pixels, so a click on a technology
# is still a click and a drag does not start the research.
const DRAG_THRESHOLD: float = 6.0

# --- The external references (filled in in setup) ---
var current_label: Label # "Researching: ..." (the Label at the top of the panel)
var science_pool_label: Label # "Science: X/sec" (the rate of the research of the city)

# --- The tooltip of the breakdown of the science by sources (a panel in the style of the other tooltips) ---
var science_tooltip_panel: Panel = null
var science_tooltip_vbox: VBoxContainer = null

var tech_tooltip_panel: Panel = null
var tech_tooltip_scroll: ScrollContainer = null
var tech_tooltip_label: RichTextLabel = null
var _entity_refs: EntityRefs = EntityRefs.new()
var _hovered_tooltip_tech_id: String = ""
var _tech_tooltip_id: String = ""
var _tech_tooltip_hover_timer: float = 0.0
var _tech_tooltip_leave_timer: float = 0.0
var _tech_tooltip_locked: bool = false

# The long tap on a small icon of the unlocked content of a technology button.
# A finger has no hover, so the built-in tooltip of the icon is never shown on a
# touch screen; a hold opens the same wrapping tooltip at the finger.
const UNLOCK_LONG_TAP_MOVE_TOLERANCE: float = 12.0
var _unlock_tooltip_panel: Panel = null
var _unlock_tooltip_label: Label = null
var _unlock_long_tap_index: int = -1
var _unlock_long_tap_pos: Vector2 = Vector2.ZERO
var _unlock_long_tap_icon: TextureRect = null
var _unlock_long_tap_elapsed: float = 0.0
var _unlock_long_tap_delay: float = TECH_TOOLTIP_DELAY

var _search_field: LineEdit = null
var _search_popup: PanelContainer = null
var _search_scroll: ScrollContainer = null
var _search_list: VBoxContainer = null
var _search_results: Array = []

# The glide of the scroll to the focused technology and the pulse around its button.
var _focus_scroll_active: bool = false
var _focus_scroll_elapsed: float = 0.0
var _focus_scroll_from: Vector2 = Vector2.ZERO
var _focus_scroll_to: Vector2 = Vector2.ZERO
var _focus_pulse_tech_id: String = ""
var _focus_pulse_elapsed: float = 0.0
var _focus_pulse_style: StyleBoxFlat = null

# --- The internal nodes ---
var _scroll: ScrollContainer
# The LMB pan: the offsets are taken at the press and applied to the scroll as the cursor moves.
var _drag_start_mouse: Vector2 = Vector2.ZERO
var _drag_start_scroll: Vector2 = Vector2.ZERO
var _drag_possible: bool = false # LMB was pressed inside the tree
var _dragging: bool = false # the threshold was passed, so this gesture is a pan
var _suppress_click: bool = false # the release of a pan must not start a research
var _empty_click_pending: bool = false # a press on empty space that may become a deselection click
var _inner: Control # a large Control, the size = the whole area of the tree
var _content: Control # the content of the tree (the columns, the headings of the eras)
var _columns: Array = [] # [Control, Control, ...] by the columns
var _tech_nodes: Dictionary = {} # tech_id -> {button, column, row}
# The Y intervals occupied by the buttons of each column, in the coordinates of _inner.
# The positions are assigned in rebuild() and do not change between rebuilds, so the
# corridor search of an arrow reuses them instead of scanning every technology.
var _occupied_y_by_column: Dictionary = {} # column -> [[y_start, y_end], ...]
var _arrow_lanes_by_column: Dictionary = {} # column -> [[y_start, y_end], ...] of the free gaps
var _arrows_layer: Control # the Control in which _draw draws the arrows
var _fonts_adjusted: bool = false # the deferred automatic selection of the font has already worked
var _selected_tech_id: String = "" # the ID of the technology selected with the LMB
var _last_arrow_view: Vector3 = Vector3(-1.0, -1.0, -1.0) # scroll x/y and scale of the last arrow draw
# --- The cached layout ---
# _compute_layout() is a pure function of the static tech data (ids, prerequisites,
# eras). Completing a research does not change any of it, so the layout stays valid
# until the tech data itself changes (a new mod, a changed dependency, an era change).
var _cached_layout: Dictionary = {}
var _layout_valid: bool = false
# The dependency maps "parent -> [children]" and "child -> [parents]". A pure function
# of GameData.technologies: they are built once and invalidated when the static tech
# data changes (new mods, changed dependencies, an era change, a language reload).
# This avoids rebuilding the maps on every hover and every redraw of the arrows layer.
var _children_map: Dictionary = {} # parent_id -> [child_id, ...]
var _parents_map: Dictionary = {} # child_id -> [parent_id, ...]
var _relations_cache_valid: bool = false
var _related_techs: Dictionary = {} # tech_id -> bool, the related technologies for the highlighting
# The id -> tech / id -> era indexes. A pure function of GameData.technologies /
# GameData.eras: built once and invalidated when the static data changes. They turn
# _get_tech_data(), _get_era_name() and _tech_exists() from linear scans into O(1) lookups.
var _tech_by_id: Dictionary = {} # tech_id -> tech data
var _era_by_id: Dictionary = {} # era_id -> era data
var _tech_index_valid: bool = false

# --- The rebuild of the tree ---
# The tree is built from scratch only when its structure really changes. A research changes
# the state of the buttons, not the tree itself, and building 105 buttons costs more than a
# tenth of a second — therefore the tree is updated in place (see refresh()).
var _rebuild_required: bool = true # the tree has to be built: the first time, or after a change
# The signature of the recipes that the fame of the city has granted, at the time of the last
# build. The row of the small icons at the bottom of a button is built only at the rebuild,
# and the fame is the only thing in it that changes during a game.
var _unlock_signature: String = ""

# --- The separation by eras ---
var _era_labels: Array = [] # the Label-headings of the eras (they are cleared in rebuild)
var _era_groups: Array = [] # [{era_id, era_name, col_start, col_end, x_center, x_boundary}]
# The headings of the eras whose transition has to be earned: [{label, era_index}]. They carry the
# counter of what the era requires (data/eras.json, advance_requirements) and are rewritten on
# every light update of the tree — the counter grows with the production of the city.
var _era_requirement_labels: Array = []
# The headings are pinned to the top of the viewport, so the columns scroll beneath them.
# The opaque band hides the buttons that pass behind the headings.
var _era_strip: ColorRect = null

# The icons of the technologies are taken from the common registry IconRegistry (autoload):
# the index of the file names is built there once per game.

signal research_requested(tech_id: String)
signal selection_changed(tech_id: String)
signal encyclopedia_link_clicked(section: String, id: String)

func setup(parent: Control, current_lbl: Label, science_lbl: Label = null):
    current_label = current_lbl
    science_pool_label = science_lbl
    # A new game / a new UI setup: the static tech data may have changed (a new mod set,
    # a language reload), so the cached layout and the dependency maps are no longer
    # trustworthy.
    _cached_layout = {}
    _layout_valid = false
    _relations_cache_valid = false
    # The tree itself has not been built yet: the first refresh() builds it.
    _rebuild_required = true
    _zoom = 1.0
    _zoom_target = _zoom
    _zoom_visual = _zoom
    _focus_scroll_active = false
    _focus_pulse_tech_id = ""
    _focus_pulse_elapsed = 0.0
    _update_metrics()
    _build_msdf_font()
    _build_ui(parent)
    _setup_science_tooltip()
    _setup_tech_tooltip()
    _setup_unlock_tooltip()

func _init() -> void:
    # The metrics are always consistent with the zoom, even before the setup.
    _update_metrics()

# --- The sharp text of the tree ---

# Builds the distance-field variant of the face of the interface: the same face, but
# drawn as a signed distance field.
func _build_msdf_font() -> void:
    var face: Font = get_theme_font("font", "Label")
    if face == null:
        face = ThemeDB.fallback_font
    _msdf_source = face
    _msdf_font = _as_msdf_font(face)

# The same face as a distance field. A FontVariation (the weight of the face) keeps its
# settings and gets a distance-field base.
func _as_msdf_font(face: Font) -> Font:
    if face is FontVariation:
        var variation: FontVariation = (face as FontVariation).duplicate()
        variation.base_font = _as_msdf_font(variation.base_font)
        return variation
    if face is FontFile:
        var file: FontFile = (face as FontFile).duplicate()
        file.multichannel_signed_distance_field = true
        file.msdf_pixel_range = MSDF_PIXEL_RANGE
        return file
    return face

# The face of the interface has changed (the player has chosen another one): the distance
# field is built from the new face and given to the labels of the tree.
func _on_theme_changed() -> void:
    _hide_unlock_tooltip()
    var face: Font = get_theme_font("font", "Label")
    if face == _msdf_source:
        return
    _build_msdf_font()
    _apply_msdf_font()

# Gives the distance field to every label of the tree.
func _apply_msdf_font() -> void:
    if _msdf_font == null:
        return
    for tech_id in _tech_nodes:
        var entry = _tech_nodes[tech_id]
        if not is_instance_valid(entry):
            continue
        var label: Label = _find_label_in_button(entry["button"])
        if label != null and is_instance_valid(label):
            label.add_theme_font_override("font", _msdf_font)
    for lab in _era_labels:
        if lab is RichTextLabel:
            (lab as RichTextLabel).add_theme_font_override("normal_font", _msdf_font)
        elif lab is Label:
            (lab as Label).add_theme_font_override("font", _msdf_font)

# --- The zoom of the tree ---

# Multiplies the metrics of the layout by the zoom. Only the pixels change: the structure
# of the columns (the layers of the dependencies) does not depend on the zoom.
func _update_metrics() -> void:
    COL_GAP = BASE_COL_GAP * _zoom
    COL_PADDING = BASE_COL_PADDING * _zoom
    BUTTON_HEIGHT = BASE_BUTTON_HEIGHT * _zoom
    BUTTON_VERTICAL_GAP = BASE_BUTTON_VERTICAL_GAP * _zoom
    ICON_SIZE = BASE_ICON_SIZE * _zoom
    UNLOCK_ICON_SIZE = BASE_UNLOCK_ICON_SIZE * _zoom
    UNLOCK_ICONS_MARGIN = BASE_UNLOCK_ICONS_MARGIN * _zoom
    UNLOCK_ICONS_SEPARATION = BASE_UNLOCK_ICONS_SEPARATION * _zoom
    UNLOCK_ARROW_SIZE = BASE_UNLOCK_ARROW_SIZE * _zoom
    UNLOCK_ICONS_LEFT = (BUTTON_PADDING_H + BASE_ICON_SIZE + BUTTON_PADDING_H) * _zoom
    UNLOCK_ROW_SLOT = (BASE_UNLOCK_ICON_SIZE + BASE_UNLOCK_ICONS_SEPARATION) * _zoom
    UNLOCK_ROW_PLAIN_WIDTH = (float(UNLOCK_ICONS_VISIBLE) * BASE_UNLOCK_ICON_SIZE
            + float(UNLOCK_ICONS_VISIBLE - 1) * BASE_UNLOCK_ICONS_SEPARATION) * _zoom
    BUTTON_WIDTH = UNLOCK_ICONS_LEFT + UNLOCK_ROW_PLAIN_WIDTH + BUTTON_PADDING_H * _zoom
    ERA_LABEL_HEIGHT = (BASE_ERA_LABEL_HEIGHT
            + float(_extra_requirement_rows()) * BASE_ERA_REQUIREMENT_LINE) * _zoom
    ERA_LABEL_WIDTH = BASE_ERA_LABEL_WIDTH * _zoom
    ERA_LINE_WIDTH = BASE_ERA_LINE_WIDTH * _zoom

# The lines the strip needs beyond the free ones: the era with the longest list of requirements
# sets the height of the headings for the whole tree.
func _extra_requirement_rows() -> int:
    var rows := 0
    for i in range(GameData.eras.size()):
        rows = maxi(rows, CityData.get_era_requirements(i).size())
    return maxi(0, rows - ERA_REQUIREMENT_FREE_ROWS)

# The wheel: the target of the zoom changes, and the tree approaches it smoothly.
func zoom_by(factor: float, global_pos: Vector2) -> void:
    var target: float = clampf(_zoom_target * factor, ZOOM_MIN, ZOOM_MAX)
    if is_equal_approx(target, _zoom_target):
        return
    _stop_focus_scroll()
    _zoom_target = target
    _capture_zoom_anchor(global_pos)
    _zoom_animating = true

# The point of the tree under the cursor: it stays under the cursor while the tree zooms.
func _capture_zoom_anchor(global_pos: Vector2) -> void:
    _zoom_cursor = global_pos - _scroll.global_position
    # The content of the tree is scaled as a picture: the point of the tree under the
    # cursor is therefore counted in the coordinates of the content (the layout of the
    # tree), and not in the pixels of the screen. Otherwise the anchor would run away
    # from the cursor on the second notch of the wheel.
    var k: float = _zoom_visual / maxf(_zoom, 0.001)
    var offsets := Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical)
    _zoom_anchor = (_zoom_cursor + offsets - _content.position) / k

# The animation of the zoom: the tree is scaled as a picture, and it keeps that scale
# when the gesture settles (see _settle_zoom).
func _process_zoom(delta: float) -> void:
    if not _zoom_animating:
        return
    var diff: float = _zoom_target - _zoom_visual
    if absf(diff) < ZOOM_SETTLED:
        _settle_zoom()
        return
    _zoom_visual += diff * (1.0 - exp(-ZOOM_SMOOTHING * delta))
    _apply_zoom_scale()

# Shows the tree at the current zoom: the tree is scaled as a picture, and the bars of the
# ScrollContainer take their range from the scaled size of the tree.
func _apply_zoom_scale(force_scroll: bool = false) -> void:
    var k: float = _zoom_visual / _zoom
    _content.scale = Vector2(k, k)
    _inner.size = _layout_size * k
    _inner.custom_minimum_size = _layout_size * k
    _update_era_header()
    # A pinch produces an emulated pressed mouse button, but the fingers — not that
    # phantom drag — own the scroll while the tree zooms around them.
    if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and not force_scroll:
        # The player drags the tree — the scroll belongs to him now.
        return
    # The bars carry the range of the previous frame: ScrollContainer refreshes it in
    # its own layout pass, after this method. Use the size just published to find the
    # scroll the tree needs, so the stale range of the bars cannot decide it. Zooming
    # in near the edge of the tree would otherwise clamp the scroll against the old
    # range and pull the point under the cursor away by the whole growth of the tree.
    var hbar := _scroll.get_h_scroll_bar()
    var vbar := _scroll.get_v_scroll_bar()
    var limit_h: float = maxf(0.0, _inner.size.x - hbar.page)
    var limit_v: float = maxf(0.0, _inner.size.y - vbar.page)
    var wanted_h: float = clampf(_zoom_anchor.x * k - _zoom_cursor.x, 0.0, limit_h)
    var wanted_v: float = clampf(_zoom_anchor.y * k - _zoom_cursor.y, 0.0, limit_v)
    _scroll.scroll_horizontal = wanted_h
    _scroll.scroll_vertical = wanted_v
    _compensate_scroll(wanted_h, wanted_v)
    _update_era_header()

# The scroll of the ScrollContainer is kept in whole pixels: the remainder is given to
# the content, so that the point of the tree under the cursor does not drift from the
# cursor (without this the drift grows with every notch of the wheel). The difference
# can also come from the stale range of the bars — the wanted scroll is already clamped
# to the new size, so this only carries the part the container could not apply yet.
# A scroll cut off by the new range is not compensated: the tree cannot be placed under
# the cursor when its edge is already at the edge of the window.
func _compensate_scroll(wanted_h: float, wanted_v: float) -> void:
    var dx: float = _scroll.scroll_horizontal - wanted_h
    var dy: float = _scroll.scroll_vertical - wanted_v
    _content.position = Vector2(dx, dy)
    _update_era_header()

# A pinch sets the zoom directly: the fingers move the picture one-to-one, and an
# animation would only lag behind them. The point of the tree the fingers took at the
# start of the gesture stays their anchor; only the cursor — the midpoint — moves with
# them. Recapturing the anchor on every drag would accumulate the rounding of the
# scroll bars and let the tree drift away from the fingers.
func zoom_to(value: float, global_pos: Vector2) -> void:
    _stop_focus_scroll()
    var target: float = clampf(value, ZOOM_MIN, ZOOM_MAX)
    _zoom_cursor = global_pos - _scroll.global_position
    _zoom_target = target
    _zoom_visual = target
    _zoom_animating = false
    _apply_zoom_scale(true)

# The gesture has settled: the tree keeps the scale it has reached.
#
# The tree stays a scaled picture of its layout: the text stays sharp (the font of the
# tree is a distance field), and the icons too (their pictures are much larger than the
# place they take). A rebuild of the tree of 76 technologies would cost about 0.12 s and
# would freeze the game right after the gesture — and a freeze reads as a jump of the size
# of the elements, which is exactly what the smooth zoom is there to avoid.
func _settle_zoom() -> void:
    _zoom_animating = false
    _zoom_visual = _zoom_target
    _apply_zoom_scale()

# Sets the zoom of the tree at once, without the animation. The middle of the view stays
# on the same point of the tree.
func set_zoom(value: float) -> void:
    var target: float = clampf(value, ZOOM_MIN, ZOOM_MAX)
    if is_equal_approx(target, _zoom_target) and is_equal_approx(target, _zoom_visual):
        return
    if _scroll == null:
        # The interface of the tree is not built yet: the zoom is applied to the tree,
        # when it appears.
        _zoom_target = target
        _zoom_visual = target
        return
    _capture_zoom_anchor(_scroll.global_position + _scroll.size * 0.5)
    _zoom_target = target
    _zoom_visual = target
    _zoom_animating = false
    _apply_zoom_scale()

# Invalidates the cached layout. Call it when the static tech data changes
# (new mods, changed dependencies, a changed era assignment, a language reload),
# so that the next rebuild() recomputes _compute_layout() instead of reusing the cache.
func invalidate_layout_cache() -> void:
    _cached_layout = {}
    _layout_valid = false
    # The static data may have changed (new mods, changed dependencies, an era change,
    # a language reload): the id -> tech / id -> era indexes are stale.
    _tech_index_valid = false
    # The names of the technologies and their pictures are on the buttons, therefore the
    # tree has to be built again.
    _rebuild_required = true

# Asks for the tree to be built again. Call it when the pictures of the technologies or the
# palette of the interface have changed: the buttons carry both as per-node overrides, and
# an update of the values does not bring them back. The request survives a hidden window —
# the next opening of the tab builds the tree.
func request_rebuild() -> void:
    _rebuild_required = true

# Starts loading in the background every picture the buttons of the tree draw: the icons of
# the technologies and the badges of what they open. Called while the loading screen covers
# the world, so the pictures are ready by the time prewarm() builds the tree.
func prefetch_icons() -> void:
    _ensure_tech_index()
    var names: Array = [ICON_ARROW_LEFT, ICON_ARROW_RIGHT]
    for tech in GameData.technologies:
        names.append(str(tech.get("icon", "")))
        for item in _get_unlock_items(str(tech["id"])):
            names.append(str(item.get("icon", "")))
    IconRegistry.start_prefetch(names)

# Builds the tree while the loading screen still covers the world. The first opening of the
# tab then only updates the values of the ready buttons instead of building them in front of
# the player. The font selection waits for the tab to be shown: the labels have no size
# while the panel is hidden (see _adjust_fonts).
func prewarm() -> void:
    IconRegistry.finish_prefetch()
    if _rebuild_required or _unlock_signature != _current_unlock_signature():
        rebuild()

# Builds the dependency maps once from GameData.technologies. Called lazily on the
# first hover / arrows draw after the cache has been invalidated.
func _build_relations_maps() -> void:
    _children_map = {}
    _parents_map = {}
    for tech in GameData.technologies:
        var tid: String = tech["id"]
        var prereqs = tech.get("prerequisites", [])
        for group in prereqs:
            for req in group:
                if not _children_map.has(req):
                    _children_map[req] = []
                _children_map[req].append(tid)
                if not _parents_map.has(tid):
                    _parents_map[tid] = []
                _parents_map[tid].append(req)
    _relations_cache_valid = true

# Ensures the dependency maps are up to date before they are used.
func _ensure_relations_maps() -> void:
    if not _relations_cache_valid:
        _build_relations_maps()

# Ensures the id -> tech / id -> era indexes are built before they are used.
func _ensure_tech_index() -> void:
    if not _tech_index_valid:
        _tech_by_id = {}
        _era_by_id = {}
        for tech in GameData.technologies:
            _tech_by_id[tech["id"]] = tech
        for era in GameData.eras:
            _era_by_id[era.get("id", "")] = era
        _tech_index_valid = true

# Invalidates the cached dependency maps. Call it when the static tech data changes
# (new mods, changed dependencies, a changed era assignment, a language reload), so
# the maps are rebuilt from the current data on the next access.
func invalidate_relations_cache() -> void:
    _relations_cache_valid = false

func _setup_tech_tooltip() -> void:
    tech_tooltip_panel = Panel.new()
    tech_tooltip_panel.name = "TechnologyTooltip"
    tech_tooltip_panel.visible = false
    tech_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_STOP
    tech_tooltip_panel.z_index = 1100
    tech_tooltip_panel.top_level = true
    tech_tooltip_panel.theme_type_variation = &"SurfaceTooltip"
    add_child(tech_tooltip_panel)

    tech_tooltip_scroll = ScrollContainer.new()
    tech_tooltip_scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
    tech_tooltip_scroll.offset_left = 6
    tech_tooltip_scroll.offset_top = 4
    tech_tooltip_scroll.offset_right = -6
    tech_tooltip_scroll.offset_bottom = -4
    tech_tooltip_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    tech_tooltip_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    tech_tooltip_scroll.mouse_filter = Control.MOUSE_FILTER_STOP
    tech_tooltip_panel.add_child(tech_tooltip_scroll)

    tech_tooltip_label = RichTextLabel.new()
    tech_tooltip_label.bbcode_enabled = true
    tech_tooltip_label.fit_content = true
    tech_tooltip_label.scroll_active = false
    tech_tooltip_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    tech_tooltip_label.custom_minimum_size = Vector2(TECH_TOOLTIP_MAX_WIDTH, 0)
    tech_tooltip_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    tech_tooltip_label.mouse_filter = Control.MOUSE_FILTER_STOP
    tech_tooltip_label.meta_underlined = false
    tech_tooltip_label.meta_clicked.connect(_on_tech_tooltip_meta_clicked)
    tech_tooltip_scroll.add_child(tech_tooltip_label)

func _setup_unlock_tooltip() -> void:
    # The panel of the long-tap tooltip of an unlocked-content icon. It repeats the
    # surface of the built-in tooltip (SurfaceTooltip = UI_THEME.tooltip(): a 1 px
    # border and 6/6/4/4 content margins) and wraps the text with the same builder
    # as WrappedTooltip uses for the hover of these icons.
    if _unlock_tooltip_panel != null:
        return
    _unlock_tooltip_panel = Panel.new()
    _unlock_tooltip_panel.name = "UnlockIconTooltip"
    _unlock_tooltip_panel.visible = false
    # IGNORE: the tooltip must not swallow the touch that dismisses it.
    _unlock_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _unlock_tooltip_panel.z_index = 1100
    _unlock_tooltip_panel.top_level = true
    _unlock_tooltip_panel.theme_type_variation = &"SurfaceTooltip"
    add_child(_unlock_tooltip_panel)

    _unlock_tooltip_label = WrappedTooltip.build("")
    _unlock_tooltip_label.set_anchors_preset(Control.PRESET_FULL_RECT)
    # 1 px of border plus the content margins of UI_THEME.tooltip().
    _unlock_tooltip_label.offset_left = 7
    _unlock_tooltip_label.offset_top = 5
    _unlock_tooltip_label.offset_right = -7
    _unlock_tooltip_label.offset_bottom = -5
    _unlock_tooltip_panel.add_child(_unlock_tooltip_label)

# --- The tooltip of the breakdown of the science ("Science: X/sec") ---
# A panel in the style of the other tooltips of the project (mouse_filter IGNORE — it does not interfere with
# the input): it is shown on hover over the label of the rate of the science and displays
# what the final number consists of (the base + the buildings + the schools + the consumables bonus).
func _setup_science_tooltip():
    if science_pool_label == null:
        return
    # The default Label mouse_filter IGNORE — the hover over it is not caught.
    # PASS allows accepting mouse_entered/mouse_exited.
    science_pool_label.mouse_filter = Control.MOUSE_FILTER_PASS
    science_pool_label.mouse_entered.connect(_show_science_tooltip)
    science_pool_label.mouse_exited.connect(_hide_science_tooltip)

    science_tooltip_panel = Panel.new()
    science_tooltip_panel.visible = false
    science_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    # The default Label mouse_filter IGNORE — the hover over it is not caught.
    # PASS allows accepting mouse_entered/mouse_exited.
    science_tooltip_panel.z_index = 1100
    science_tooltip_panel.theme_type_variation = &"SurfaceTooltip"
    add_child(science_tooltip_panel)

    science_tooltip_vbox = VBoxContainer.new()
    science_tooltip_vbox.add_theme_constant_override("separation", 3)
    science_tooltip_vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
    science_tooltip_panel.add_child(science_tooltip_vbox)

# --- The bullet-helpers of the science tooltip (after the pattern of buildings_tab._make_bullet*) ---
# The main item of the list: "• text".
func _make_bullet(symbol: String) -> Label:
    var bullet = Label.new()
    bullet.text = symbol
    bullet.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    bullet.mouse_filter = Control.MOUSE_FILTER_IGNORE
    return bullet

func _make_bullet_row(symbol: String, text: String) -> HBoxContainer:
    var row = HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_child(_make_bullet(symbol))
    var label = Label.new()
    label.text = text
    label.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_child(label)
    return row

# Over the technology tree (z_index as in group_tooltip in ui_helpers).
func _make_bullet_sub_row(text: String) -> HBoxContainer:
    var row = HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.mouse_filter = Control.MOUSE_FILTER_IGNORE
    var indent = Control.new()
    indent.custom_minimum_size = Vector2(18, 0)
    row.add_child(indent)
    row.add_child(_make_bullet("◦"))
    var label = Label.new()
    label.text = text
    label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_child(label)
    return row

# --- The bullet-helpers of the science tooltip (after the pattern of buildings_tab._make_bullet*) ---
# The main item of the list: "• text".
func _rebuild_science_tooltip():
    if science_tooltip_vbox == null:
        return
    for child in science_tooltip_vbox.get_children():
        science_tooltip_vbox.remove_child(child)
        child.queue_free()

    var bd: Dictionary = CityData.get_science_breakdown()
    var base: float = float(bd.get("base", CityData.BASE_SCIENCE_PER_SEC))
    var total: float = CityData.get_science_rate_per_sec()

    science_tooltip_vbox.add_child(_make_bullet_row("•", tr("Base: %.1f/sec") % base))
    for bld_entry in bd.get("buildings", []):
        # name is the source identifier ("@bld:library"), the label is resolved at the drawing.
        var bld_name: String = GameData.get_source_display_name(str(bld_entry.get("name", "")))
        if bld_name.is_empty():
            bld_name = tr("Building")
        var fixed: float = float(bld_entry.get("fixed", 0.0))
        var academy_bonus: float = float(bld_entry.get("academy_bonus", 0.0))
        var mediums: float = float(bld_entry.get("mediums", 0.0))
        var bonus: float = float(bld_entry.get("bonus", 1.0))
        var efficiency: float = float(bld_entry.get("efficiency_bonus", 1.0))
        var training := float(bld_entry.get("education_bonus", 0.0))
        var tech_bonus: float = float(bld_entry.get("tech_bonus", 1.0))
        var bld_total := (fixed + academy_bonus + mediums) * bonus * efficiency * tech_bonus * (1.0 + training)
        science_tooltip_vbox.add_child(_make_bullet_row("•", tr("%s: %.1f/sec") % [bld_name, bld_total]))
        if fixed > 0.0:
            # The sub-item: the indent + "◦ text" (as the cost sub-items in the tooltip of a building).
            science_tooltip_vbox.add_child(_make_bullet_sub_row(tr("Building: %.1f/sec") % fixed))
        if academy_bonus > 0.0:
            science_tooltip_vbox.add_child(_make_bullet_sub_row(
                    tr("%s: %.1f/sec") % [GameData.get_building_display_name(CityData.ACADEMY_BUILDING_ID), academy_bonus]))
        if mediums > 0.0:
            var names_str := _join_unique_names(bld_entry.get("mediums_names", []))
            # The pure weighted average of the special_yield of the mixture, without the bonuses.
            science_tooltip_vbox.add_child(_make_bullet_sub_row(tr("Scholarly materials: %.1f/sec%s") % [mediums, names_str]))
        if abs(bonus - 1.0) > 0.001:
            var bonus_str := "+%d%%" % int(round((bonus - 1.0) * 100.0))
            var bonus_names_str := _join_unique_names(bld_entry.get("bonus_names", []))
            science_tooltip_vbox.add_child(_make_bullet_sub_row(tr("Consumption bonus: %s%s") % [bonus_str, bonus_names_str]))
        if abs(efficiency - 1.0) > 0.001:
            var legendary_name := str(bld_entry.get("legendary_name", ""))
            if legendary_name.is_empty():
                legendary_name = str(bld_entry.get("legendary_person", ""))
            science_tooltip_vbox.add_child(_make_bullet_sub_row(
                    legendary_name + ": " + CityData.format_signed_percent(efficiency - 1.0)))
        if training > 0:
            science_tooltip_vbox.add_child(_make_bullet_sub_row(tr("Education") + ": " + CityData.format_signed_percent(training)))
        if abs(tech_bonus - 1.0) > 0.001:
            # The astronomy bonus is a separate line: folding it into the
            # consumption bonus would name the writing set as its source.
            science_tooltip_vbox.add_child(_make_bullet_sub_row(
                    tr("Technology bonus: %s") % CityData.format_signed_percent(tech_bonus - 1.0)))
    # The specialization of the city multiplies the whole rate, so it stands as a line of its own
    # between the sources and the total.
    var spec_mult: float = float(bd.get("specialization", 1.0))
    if absf(spec_mult - 1.0) > 0.001:
        science_tooltip_vbox.add_child(_make_bullet_row("•",
                tr("Specialization: %s") % CityData.format_signed_percent(spec_mult - 1.0)))
    science_tooltip_vbox.add_child(_make_bullet_row("•", tr("Total: %.1f/sec") % total))

# Reassembles the contents of the tooltip from the cache CityData.science_breakdown:
# a bulleted list of the sources (the sub-items of the buildings — "◦"). Each building applies
# its consumption, legendary-efficiency, technology and education multipliers; the specialization
# is a separate line.
func _join_unique_names(names: Array) -> String:
    if names.is_empty():
        return ""
    var seen := {}
    var uniq: Array = []
    for n in names:
        var s := str(n)
        if s == "" or seen.has(s):
            continue
        seen[s] = true
        uniq.append(s)
    if uniq.is_empty():
        return ""
    return " (" + ", ".join(uniq) + ")"

func _show_science_tooltip():
    if science_tooltip_panel == null or science_pool_label == null:
        return
    _rebuild_science_tooltip()
    science_tooltip_panel.visible = true
    _position_science_tooltip()

            # The pure value of additional_yield.science, without the bonuses.
            # tech_tree, because the panel is a child of tech_tree), with a shift, so as not to go beyond
            # the right edge of the viewport.
func _position_science_tooltip():
    if science_tooltip_panel == null or science_tooltip_vbox == null or science_pool_label == null:
        return
    var label_global := science_pool_label.get_global_rect()
    var local_pos := label_global.position - global_position + Vector2(0, label_global.size.y + 4)
    science_tooltip_panel.position = local_pos
    # The size by the contents of the vbox (as show_built_tooltip in ui_helpers):
    # a reset of the size, the minimum of the contents + the indents 6/6/4/4.
    science_tooltip_vbox.reset_size()
    science_tooltip_vbox.position = Vector2(6, 4)
    science_tooltip_panel.size = science_tooltip_vbox.get_minimum_size() + Vector2(12, 8)
    # Not to go beyond the right/bottom edge of the viewport.
    var vp_size := get_viewport_rect().size
    var panel_global := local_pos + global_position
    if panel_global.x + science_tooltip_panel.size.x > vp_size.x:
        science_tooltip_panel.position.x = vp_size.x - science_tooltip_panel.size.x - global_position.x - 4
    if panel_global.y + science_tooltip_panel.size.y > vp_size.y:
        science_tooltip_panel.position.y = vp_size.y - science_tooltip_panel.size.y - global_position.y - 4

func _hide_science_tooltip():
    if science_tooltip_panel != null:
        science_tooltip_panel.visible = false

func _build_ui(parent: Control):
    _scroll = ScrollContainer.new()
    _scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
    # The two-sided scrolling is needed: with a small number of eras there is no scroll
    # by the height, and with a large number of technologies in an era — there is.
    _scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    _scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    parent.add_child(_scroll)

    _inner = Control.new()
    _inner.mouse_filter = Control.MOUSE_FILTER_PASS
    # custom_minimum_size is set in rebuild() under the actual size of the tree.
    _scroll.add_child(_inner)

    # The content of the tree lies inside _inner and not directly in the ScrollContainer:
    # the container resets the scale of its child, and the scale is how the tree is zoomed
    # while the zoom approaches its target.
    _content = Control.new()
    _content.mouse_filter = Control.MOUSE_FILTER_PASS
    _inner.add_child(_content)

    # The face of the interface can be changed by the player at any moment: the distance
    # field of the text of the tree is built from it again.
    var theme := get_theme()
    if theme != null and not theme.changed.is_connected(_on_theme_changed):
        theme.changed.connect(_on_theme_changed)

# --- The search of technologies ---

# The field lives in the technologies tab next to the research button; the matches open
# in a dropdown under it. A match is a substring of the name in any part of a word, so
# "ompass" finds "Compass" and "glass" finds "Silvered Glass".
func setup_search_field(field: LineEdit) -> void:
    if field == null:
        return
    _search_field = field
    _build_search_popup()
    if not field.text_changed.is_connected(_on_search_text_changed):
        field.text_changed.connect(_on_search_text_changed)
    if not field.gui_input.is_connected(_on_search_field_gui_input):
        field.gui_input.connect(_on_search_field_gui_input)

func _build_search_popup() -> void:
    if _search_popup != null and is_instance_valid(_search_popup):
        return
    _search_popup = PanelContainer.new()
    _search_popup.name = "TechSearchResults"
    _search_popup.theme_type_variation = &"SurfacePanel"
    _search_popup.top_level = true
    _search_popup.z_index = 1050
    _search_popup.visible = false
    _search_popup.mouse_filter = Control.MOUSE_FILTER_STOP
    add_child(_search_popup)

    _search_scroll = ScrollContainer.new()
    _search_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    _search_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
    _search_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _search_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _search_popup.add_child(_search_scroll)

    _search_list = VBoxContainer.new()
    _search_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _search_list.add_theme_constant_override("separation", int(SEARCH_RESULT_SEPARATION))
    _search_scroll.add_child(_search_list)

func _on_search_text_changed(text: String) -> void:
    var needle: String = text.strip_edges().to_lower()
    if needle.is_empty():
        hide_search_results()
        return
    _refresh_search_results(needle)

func _on_search_field_gui_input(event: InputEvent) -> void:
    if not (event is InputEventKey):
        return
    var key := event as InputEventKey
    if not key.pressed or key.echo:
        return
    if key.keycode == KEY_ESCAPE:
        hide_search_results()
        if _search_field != null:
            _search_field.accept_event()
    elif key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
        if not _search_results.is_empty():
            _on_search_result_pressed(str(_search_results[0]))
            if _search_field != null:
                _search_field.accept_event()

# The ids of the technologies whose name contains the query in any part of a word,
# ordered by name. An empty query matches nothing.
func search_technologies(query: String) -> Array:
    var needle: String = query.strip_edges().to_lower()
    if needle.is_empty():
        return []
    var matches: Array = []
    for tech in GameData.technologies:
        if not (tech is Dictionary):
            continue
        var tech_id: String = str(tech.get("id", ""))
        if tech_id.is_empty():
            continue
        var tech_name: String = str(tech.get("name", tech_id))
        if tech_name.to_lower().find(needle) >= 0:
            matches.append({"id": tech_id, "name": tech_name})
    matches.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
        return str(a["name"]).to_lower() < str(b["name"]).to_lower())
    var ids: Array = []
    for match_data in matches:
        ids.append(str(match_data["id"]))
    return ids

func _refresh_search_results(needle: String) -> void:
    if _search_popup == null or not is_instance_valid(_search_popup):
        return
    _clear_search_rows()
    _search_results = search_technologies(needle)
    if _search_results.is_empty():
        var empty_label := Label.new()
        empty_label.text = tr("No matches")
        empty_label.theme_type_variation = &"MutedLabel"
        empty_label.custom_minimum_size = Vector2(0, SEARCH_RESULT_HEIGHT)
        _search_list.add_child(empty_label)
    else:
        for tech_id in _search_results:
            var tech_name: String = str(_get_tech_data(tech_id).get("name", tech_id))
            var row := Button.new()
            row.text = tech_name
            row.alignment = HORIZONTAL_ALIGNMENT_LEFT
            row.clip_text = true
            row.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
            row.focus_mode = Control.FOCUS_NONE
            row.custom_minimum_size = Vector2(0, SEARCH_RESULT_HEIGHT)
            row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
            row.pressed.connect(_on_search_result_pressed.bind(tech_id))
            _search_list.add_child(row)
    _show_search_popup()

func _clear_search_rows() -> void:
    if _search_list == null or not is_instance_valid(_search_list):
        return
    for child in _search_list.get_children():
        _search_list.remove_child(child)
        child.queue_free()

func _show_search_popup() -> void:
    if _search_field == null or not is_instance_valid(_search_field):
        return
    var rows: int = _search_list.get_child_count()
    var content_height: float = 0.0
    if rows > 0:
        content_height = rows * SEARCH_RESULT_HEIGHT + (rows - 1) * SEARCH_RESULT_SEPARATION
    var visible_height: float = minf(content_height, SEARCH_POPUP_MAX_HEIGHT)
    _search_scroll.custom_minimum_size = Vector2(0, visible_height)
    var field_rect: Rect2 = _search_field.get_global_rect()
    var min_size: Vector2 = _search_popup.get_combined_minimum_size()
    _search_popup.size = Vector2(maxf(field_rect.size.x, min_size.x), min_size.y)
    _search_popup.position = Vector2(field_rect.position.x, field_rect.end.y + SEARCH_POPUP_GAP)
    _search_popup.show()

func hide_search_results() -> void:
    if _search_popup != null and is_instance_valid(_search_popup):
        _search_popup.visible = false

func _on_search_result_pressed(tech_id: String) -> void:
    hide_search_results()
    focus_tech(tech_id)

# Brings the technology into the view and selects it: its button gets the highlight frame
# together with its direct predecessors and children. The scroll glides to the technology
# and a pulsing ring marks its button.
func focus_tech(tech_id: String) -> void:
    if tech_id.is_empty():
        return
    if not _tech_nodes.has(tech_id):
        if _rebuild_required or _tech_nodes.is_empty():
            refresh()
        if not _tech_nodes.has(tech_id):
            return
    _hide_tech_tooltip()
    _hide_unlock_tooltip()
    # A zoom still in flight would move the tree while the scroll glides to the technology.
    if _zoom_animating:
        _settle_zoom()
    _set_selected(tech_id)
    _start_focus_pulse(tech_id)
    _scroll_tech_into_view(tech_id)

func _scroll_tech_into_view(tech_id: String) -> void:
    if _scroll == null or _content == null or _inner == null:
        return
    if not _tech_nodes.has(tech_id):
        return
    var entry: Dictionary = _tech_nodes[tech_id]
    var btn: Button = entry["button"]
    var col: int = int(entry["column"])
    if btn == null or not is_instance_valid(btn) or col < 0 or col >= _columns.size():
        return
    var col_container: Control = _columns[col]
    if col_container == null or not is_instance_valid(col_container):
        return
    var k: float = _content.scale.x
    if is_zero_approx(k):
        k = 1.0
    var center_layout: Vector2 = col_container.position + btn.position + btn.size * 0.5
    var center_inner: Vector2 = _content.position + center_layout * k
    var limit_h: float = maxf(0.0, _inner.size.x - _scroll.size.x)
    var limit_v: float = maxf(0.0, _inner.size.y - _scroll.size.y)
    var wanted_h: float = clampf(center_inner.x - _scroll.size.x * 0.5, 0.0, limit_h)
    var wanted_v: float = clampf(center_inner.y - _scroll.size.y * 0.5, 0.0, limit_v)
    var target := Vector2(round(wanted_h), round(wanted_v))
    var from := Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical)
    if not is_visible_in_tree() or from.distance_to(target) < 1.0:
        _stop_focus_scroll()
        _apply_scroll_position(target.x, target.y)
        return
    _focus_scroll_active = true
    _focus_scroll_elapsed = 0.0
    _focus_scroll_from = from
    _focus_scroll_to = target

func _apply_scroll_position(h: float, v: float) -> void:
    _scroll.scroll_horizontal = int(round(h))
    _scroll.scroll_vertical = int(round(v))
    _compensate_scroll(h, v)

# The user has taken the scroll: the glide to the found technology gives way at once.
func _stop_focus_scroll() -> void:
    if not _focus_scroll_active:
        return
    _focus_scroll_active = false
    if _scroll != null and is_instance_valid(_scroll):
        _compensate_scroll(float(_scroll.scroll_horizontal), float(_scroll.scroll_vertical))

func _start_focus_pulse(tech_id: String) -> void:
    _focus_pulse_tech_id = tech_id
    _focus_pulse_elapsed = 0.0
    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_redraw()

func _clear_focus_pulse() -> void:
    if _focus_pulse_tech_id.is_empty():
        return
    _focus_pulse_tech_id = ""
    _focus_pulse_elapsed = 0.0
    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_redraw()

func _process_focus_animation(delta: float) -> void:
    if _focus_scroll_active:
        _focus_scroll_elapsed += delta
        var t: float = clampf(_focus_scroll_elapsed / FOCUS_SCROLL_DURATION, 0.0, 1.0)
        var eased: float = 1.0 - pow(1.0 - t, 3.0)
        var current: Vector2 = _focus_scroll_from.lerp(_focus_scroll_to, eased)
        if t >= 1.0:
            _focus_scroll_active = false
            _apply_scroll_position(_focus_scroll_to.x, _focus_scroll_to.y)
        else:
            _apply_scroll_position(current.x, current.y)
    if _focus_pulse_tech_id.is_empty():
        return
    _focus_pulse_elapsed += delta
    if _focus_pulse_elapsed >= FOCUS_PULSE_DURATION:
        _focus_pulse_tech_id = ""
        _focus_pulse_elapsed = 0.0
    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_redraw()

func _input(event: InputEvent) -> void:
    if _scroll == null:
        return
    # The touches are tracked even when the tab is hidden, so that switching away in the
    # middle of a pinch still ends it and stores the zoom the fingers reached.
    if event is InputEventScreenTouch or event is InputEventScreenDrag:
        _handle_touch(event)
        return
    if not is_visible_in_tree():
        # The tab can be switched while the button is held. Do not let that press
        # turn into a pan when the tree is shown again.
        _drag_possible = false
        _dragging = false
        return
    if _pinching or _pinch_just_ended():
        # The emulated mouse of a pinch must not pan the tree or press a technology.
        return
    if _search_popup != null and _search_popup.visible and event is InputEventMouseButton:
        var search_click := event as InputEventMouseButton
        if search_click.pressed:
            var click_pos: Vector2 = search_click.global_position
            var over_popup: bool = _search_popup.get_global_rect().has_point(click_pos)
            var over_field: bool = _search_field != null and is_instance_valid(_search_field) \
                    and _search_field.get_global_rect().has_point(click_pos)
            if not over_popup and not over_field:
                hide_search_results()
    if tech_tooltip_panel != null and tech_tooltip_panel.visible and tech_tooltip_panel.get_global_rect().has_point(get_viewport().get_mouse_position()):
        _drag_possible = false
        _dragging = false
        _empty_click_pending = false
        return
    if _search_popup != null and _search_popup.visible and _search_popup.get_global_rect().has_point(get_viewport().get_mouse_position()):
        _drag_possible = false
        _dragging = false
        _empty_click_pending = false
        return
    if event is InputEventMouseButton:
        var mb := event as InputEventMouseButton
        if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
            if not mb.pressed:
                return
            _handle_zoom_wheel(mb)
            return
        if mb.button_index != MOUSE_BUTTON_LEFT:
            return
        if mb.pressed:
            # The user takes the scroll: the glide to the found technology stops.
            _stop_focus_scroll()
            # A fresh press lifts the suppression left by the previous pan, so the
            # next click on a technology works normally.
            _suppress_click = false
            # The cursor may be somewhere else now: the point of the tree under it is
            # captured again, so that the zoom keeps it under the cursor.
            _capture_zoom_anchor(mb.global_position)
            # The bars have their own drag gesture. Leave the press to them instead
            # of starting a pan that would fight with the grabber.
            var hovered := get_viewport().gui_get_hovered_control()
            if hovered is ScrollBar or not _scroll.get_global_rect().has_point(mb.global_position):
                _drag_possible = false
                _empty_click_pending = false
                return
            _drag_possible = true
            _dragging = false
            # A press on empty space becomes a deselection click if it does not grow
            # into a pan: clicking the background clears the selection.
            _empty_click_pending = not _is_over_tech_button(mb.global_position)
            _drag_start_mouse = mb.global_position
            _drag_start_scroll = Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical)
        else:
            if _empty_click_pending and not _dragging and not _suppress_click:
                _set_selected("")
            _empty_click_pending = false
            _drag_possible = false
            _dragging = false
            # The tree may have been dragged: the point of the tree under the cursor is
            # captured again, so that the zoom keeps it under the cursor.
            _capture_zoom_anchor(mb.global_position)
        return
    if event is InputEventMouseMotion and _drag_possible:
        var mm := event as InputEventMouseMotion
        var delta := mm.global_position - _drag_start_mouse
        if not _dragging:
            if delta.length() < DRAG_THRESHOLD:
                return
            _dragging = true
            # Panning the tree dismisses the tooltip left by a long tap on an icon.
            _cancel_unlock_long_tap()
            _hide_unlock_tooltip()
            # The button under the cursor receives the release of this gesture. Its
            # pressed signal must not research anything.
            _suppress_click = true
        # The pan follows the cursor one pixel per pixel. ScrollContainer clamps
        # these offsets to the size of _inner, the same as it does for the bars.
        _scroll.scroll_horizontal = _drag_start_scroll.x - delta.x
        _scroll.scroll_vertical = _drag_start_scroll.y - delta.y

# The wheel over the tree zooms it, as the wheel zooms the map. The tree is scrolled by
# the drag of the LMB and by the bars.
func _handle_zoom_wheel(mb: InputEventMouseButton) -> void:
    if not _scroll.get_global_rect().has_point(mb.global_position):
        return
    # The row of the unlocked content, if it overflows, keeps the wheel for itself: the
    # wheel scrolls the row instead of zooming the tree.
    if _wheel_belongs_to_unlock_row(mb.global_position):
        return
    var factor: float = ZOOM_STEP if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / ZOOM_STEP
    zoom_by(factor, mb.global_position)
    # The ScrollContainer would scroll the tree by the same wheel — the zoom replaces it.
    get_viewport().set_input_as_handled()

func _handle_touch(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        var touch := event as InputEventScreenTouch
        if touch.pressed:
            # A new gesture dismisses the tooltip left by the previous long tap.
            _hide_unlock_tooltip()
            # A short tap after a long tap must still select its technology.
            _suppress_click = false
            _touches[touch.index] = touch.position
            if _touches.size() == 2 and not _pinching:
                _begin_pinch()
            else:
                _begin_unlock_long_tap(touch.index, touch.position)
        else:
            _touches.erase(touch.index)
            if touch.index == _unlock_long_tap_index:
                _cancel_unlock_long_tap()
            if _pinching and _touches.size() < 2:
                _end_pinch()
        return
    if event is InputEventScreenDrag:
        var drag := event as InputEventScreenDrag
        if _touches.has(drag.index):
            _touches[drag.index] = drag.position
        if drag.index == _unlock_long_tap_index \
                and drag.position.distance_to(_unlock_long_tap_pos) \
                        > UNLOCK_LONG_TAP_MOVE_TOLERANCE:
            # A moving finger scrolls the tree: it is not inspecting an icon.
            _cancel_unlock_long_tap()
        if not _pinching:
            return
        var pair := _pinch_pair()
        if pair.is_empty():
            return
        var distance: float = maxf(_pinch_distance(pair), PINCH_MIN_DISTANCE)
        var middle: Vector2 = (pair[0] + pair[1]) * 0.5
        zoom_to(_pinch_start_zoom * distance / _pinch_start_distance, middle)
        get_viewport().set_input_as_handled()

# --- The long tap on the icons of the unlocked content ---
# The engine shows tooltip_text only on mouse hover. On a touch screen a hold starts
# the same delay as the hover of the tree, and then opens the same wrapping tooltip
# at the finger. The tooltip stays until the next gesture, so the player has time to
# read a long list of unlocked recipes after lifting the finger.

func _begin_unlock_long_tap(index: int, pos: Vector2) -> void:
    _cancel_unlock_long_tap()
    if _pinching or _touches.size() != 1 or not is_visible_in_tree():
        return
    var icon := _find_unlock_icon_at(pos)
    if icon == null or str(icon.tooltip_text).is_empty():
        return
    _unlock_long_tap_index = index
    _unlock_long_tap_pos = pos
    _unlock_long_tap_elapsed = 0.0
    _unlock_long_tap_delay = _unlock_tooltip_delay()
    _unlock_long_tap_icon = icon

func _cancel_unlock_long_tap() -> void:
    _unlock_long_tap_index = -1
    _unlock_long_tap_icon = null
    _unlock_long_tap_elapsed = 0.0

func _process_unlock_long_tap(delta: float) -> void:
    if _unlock_long_tap_index < 0:
        return
    var icon := _unlock_long_tap_icon
    if not is_visible_in_tree() or _pinching or _touches.size() != 1 \
            or not _touches.has(_unlock_long_tap_index) \
            or icon == null or not is_instance_valid(icon):
        _cancel_unlock_long_tap()
        return
    _unlock_long_tap_elapsed += delta
    if _unlock_long_tap_elapsed < _unlock_long_tap_delay:
        return
    var tip := str(icon.tooltip_text)
    _cancel_unlock_long_tap()
    if tip.is_empty():
        return
    _show_unlock_tooltip(tip, _unlock_long_tap_pos)
    # The emulated release of the finger must not select the technology: a long tap
    # inspects an icon, a short tap presses its button as before.
    _suppress_click = true

func _unlock_tooltip_delay() -> float:
    var main_map = get_tree().root.find_child("MainMap", true, false)
    if main_map != null and main_map.has_method("get_hover_delay"):
        return maxf(0.0, float(main_map.get_hover_delay()))
    return TECH_TOOLTIP_DELAY

# The icon of the unlocked content under a point of the viewport, or null.
func _find_unlock_icon_at(pos: Vector2) -> TextureRect:
    if _scroll == null or not _scroll.get_global_rect().has_point(pos):
        return null
    for entry in _tech_nodes.values():
        var btn: Button = entry.get("button")
        if btn == null or not is_instance_valid(btn) or not btn.get_global_rect().has_point(pos):
            continue
        var strip := btn.get_node_or_null("UnlockIconsScroll") as ScrollContainer
        if strip == null or not strip.get_global_rect().has_point(pos):
            continue
        var row := strip.get_node_or_null("UnlockIconsRow") as HBoxContainer
        if row == null:
            continue
        for child in row.get_children():
            if child is TextureRect and child.get_global_rect().has_point(pos):
                return child as TextureRect
    return null

func _show_unlock_tooltip(tip: String, pos: Vector2) -> void:
    if _unlock_tooltip_panel == null or _unlock_tooltip_label == null or tip.is_empty():
        return
    _unlock_tooltip_label.text = tip
    var wrap_width := minf(WrappedTooltip.natural_width(_unlock_tooltip_label, tip),
            WrappedTooltip.DEFAULT_MAX_WIDTH)
    _unlock_tooltip_label.custom_minimum_size = Vector2(wrap_width, 0.0)
    # The wrapped height is measured at the width the label will actually get:
    # a fresh label reports the height of one unwrapped line until it is laid out.
    var font: Font = _unlock_tooltip_label.get_theme_font("font")
    if font == null:
        font = ThemeDB.fallback_font
    var font_size: int = _unlock_tooltip_label.get_theme_font_size("font_size")
    var text_size: Vector2 = font.get_string_size(
            tip, HORIZONTAL_ALIGNMENT_LEFT, wrap_width, font_size,
            TextServer.BREAK_WORD_BOUND | TextServer.BREAK_MANDATORY)
    var panel_size := Vector2(wrap_width + 14.0, ceilf(text_size.y) + 10.0)
    _unlock_tooltip_panel.size = panel_size
    var viewport_size := get_viewport_rect().size
    var tip_pos := pos + Vector2(15, 15)
    if tip_pos.x + panel_size.x > viewport_size.x:
        tip_pos.x = pos.x - panel_size.x - 15.0
    if tip_pos.y + panel_size.y > viewport_size.y:
        tip_pos.y = pos.y - panel_size.y - 15.0
    tip_pos.x = clampf(tip_pos.x, 0.0, maxf(0.0, viewport_size.x - panel_size.x))
    tip_pos.y = clampf(tip_pos.y, 0.0, maxf(0.0, viewport_size.y - panel_size.y))
    _unlock_tooltip_panel.position = tip_pos
    _unlock_tooltip_panel.show()

func _hide_unlock_tooltip() -> void:
    if _unlock_tooltip_panel != null:
        _unlock_tooltip_panel.hide()

func _begin_pinch() -> void:
    var pair := _pinch_pair()
    if pair.is_empty() or not is_visible_in_tree():
        return
    var middle: Vector2 = (pair[0] + pair[1]) * 0.5
    if not _scroll.get_global_rect().has_point(middle):
        return
    # A wheel animation in flight would keep changing the scale under the fingers.
    if _zoom_animating:
        _settle_zoom()
    _capture_zoom_anchor(middle)
    _pinching = true
    _pinch_start_distance = maxf(_pinch_distance(pair), PINCH_MIN_DISTANCE)
    _pinch_start_zoom = _zoom_visual
    _cancel_unlock_long_tap()
    _hide_unlock_tooltip()
    _drag_possible = false
    _dragging = false

func _end_pinch() -> void:
    if not _pinching:
        return
    _pinching = false
    _pinch_ended_msec = Time.get_ticks_msec()
    _drag_possible = false
    _dragging = false

func _pinch_pair() -> Array:
    var keys := _touches.keys()
    keys.sort()
    if keys.size() < 2:
        return []
    return [_touches[keys[0]], _touches[keys[1]]]

func _pinch_distance(pair: Array) -> float:
    return (pair[0] as Vector2).distance_to(pair[1] as Vector2)

func _pinch_just_ended() -> bool:
    return Time.get_ticks_msec() - _pinch_ended_msec < PINCH_RELEASE_GRACE_MSEC

# Whether the cursor stands over a row of the unlocked content that overflows: such a row
# scrolls itself by the wheel.
func _wheel_belongs_to_unlock_row(global_pos: Vector2) -> bool:
    for tech_id in _tech_nodes:
        var entry = _tech_nodes[tech_id]
        var btn: Button = entry["button"]
        if not is_instance_valid(btn):
            continue
        if not btn.get_global_rect().has_point(global_pos):
            continue
        var strip := btn.get_node_or_null("UnlockIconsScroll") as ScrollContainer
        if strip == null:
            return false
        if not strip.get_global_rect().has_point(global_pos):
            return false
        var row := strip.get_node_or_null("UnlockIconsRow") as HBoxContainer
        return row != null and _unlock_row_overflows(row)
    return false

func _compute_layout() -> Dictionary:
    # It returns:
    #   "columns"  : {col_index : [tech_id, ...]}
    #   "tech_col" : {tech_id   : col_index}
    #   "max_col_count" : int  (the max. number of buttons in one column)
    var techs = GameData.technologies
    var col_for: Dictionary = {}

    # The root (farming) — always the column 0. This is an explicit rule of the spec:
    # "the technology Crop Farming that is unlocked at the start of the game — at the left edge".
    if _tech_exists("farming"):
        col_for["farming"] = 0

    # Iteratively: some prerequisites may refer to the technologies
    # which will be met later in the JSON. We repeat until the layout stabilises.
    for _it in range(20):
        var changed = false
        for tech in techs:
            var tid: String = tech["id"]
            if col_for.has(tid):
                continue
            var prereqs = tech.get("prerequisites", [])
            if prereqs.is_empty():
                col_for[tid] = 1
                changed = true
                continue
            var max_prereq_col := -1
            var all_known := true
            for group in prereqs:
                for req in group:
                    if not col_for.has(req):
                        all_known = false
                        break
                    max_prereq_col = max(max_prereq_col, col_for[req])
                if not all_known:
                    break
            if all_known:
                col_for[tid] = max_prereq_col + 1
                changed = true
        if not changed:
            break

    # The fallback: if something has been left without a column (a broken reference in prerequisites) —
    # we put it into the column 1, so as not to lose the technology from the UI.
    for tech in techs:
        if not col_for.has(tech["id"]):
            col_for[tech["id"]] = 1

    # The normalisation by eras: we shift the technologies of each era to the right, so that
    # the eras follow in order (see _normalize_era_columns). This guarantees
    # that a vertical line-separator will appear between the groups of the eras, even
    # if a later technology by the layout (by the dependencies) has got into a column,
    # where most of the technologies are of an earlier era.
    if not GameData.eras.is_empty():
        col_for = _normalize_era_columns(col_for)

    # We lay out by the columns.
    var columns: Dictionary = {}
    for tid in col_for:
        var c: int = col_for[tid]
        if not columns.has(c):
            columns[c] = []
        columns[c].append(tid)

    # The initial sorting by id — a deterministic input for barycenter,
    # so that the result does not depend on the order in technologies.json.
    for c in columns:
        columns[c].sort()

    # --- The "smart" layout: the barycenter heuristic (Sugiyama 1981) ---
    # We sort the nodes in each column by the **median** of the Y-positions of their neighbours
    # (the children on down-sweep, the parents on up-sweep). This minimises
    # the length and the number of the intersections of the arrows: the parent and the child
    # turn out to be close vertically, and not scattered over the whole column.
    #
    
    #
    # Example: animal_husbandry opens plow, cheese_making, leatherworking.
    # If their Y in column 2 turns out to be on average around the Y of animal_husbandry
    # in column 1 — the arrows become short and do not overlap.
    
    #
    # The median is better than the average: the average is sensitive to one far
    # outlier, and the median is robust. For example, if pottery has 2 children
    # close by and yet 1 far below, the average will pull pottery down, the median — will not.
    var num_cols: int = 0
    for c in columns:
        if c + 1 > num_cols:
            num_cols = c + 1
    if num_cols > 1:
        var parents_map: Dictionary = _build_parents_map(techs)
        # The global dictionary of the Y-positions: y_positions[node_id] = float(y).
        # NECESSARILY global over ALL the columns, otherwise on the down-sweep we
        # will not find the parents from the previous columns, and related.is_empty()
        # for all of them — barycenter = the current index, the sorting changes nothing.
        # (This was also the bug in the first implementation: y_positions was recreated
        # on every call and contained only the current column.)
        var y_positions: Dictionary = {}
        for c in range(num_cols):
            for i in range(columns[c].size()):
                y_positions[columns[c][i]] = float(i)
        # The alternating passes down/up. 8 iterations are enough to converge for 24 nodes;
        # 4 sometimes leaves noticeable intersections.
        for _iter in range(8):
            for c in range(1, num_cols):
                _sort_column_by_barycenter(columns, c, parents_map, false, y_positions)
            for c in range(num_cols - 2, 0, -1):
                _sort_column_by_barycenter(columns, c, parents_map, true, y_positions)
        # The alternating passes down/up. 8 iterations are enough to converge for 24 nodes;
        # 4 sometimes leaves noticeable intersections.

    var max_col_count := 0
    for c in columns:
        if columns[c].size() > max_col_count:
            max_col_count = columns[c].size()

    return {
        "columns": columns,
        "tech_col": col_for,
        "max_col_count": max_col_count,
    }

func _build_parents_map(techs: Array) -> Dictionary:
        # The diagnostic print — it helps to understand whether the algorithm has worked.
        # It is visible in the Output window of the Godot editor.
    var parents_map: Dictionary = {}
    for tech in techs:
        var tid: String = tech["id"]
        var prereqs = tech.get("prerequisites", [])
        for group in prereqs:
            for req in group:
                if not parents_map.has(tid):
                    parents_map[tid] = []
                parents_map[tid].append(req)
    return parents_map

func _sort_column_by_barycenter(columns: Dictionary, col: int, parents_map: Dictionary, look_at_children: bool, y_positions: Dictionary) -> void:
    # Re-sorts the nodes in the column col, minimising the distance to
    # the related nodes in the neighbouring columns.
    #   look_at_children=false: down-sweep — we sort by the median Y of the parents.
    #   look_at_children=true : up-sweep   — we sort by the median Y of the children.
    # y_positions is the GLOBAL dictionary {node_id: y} over all the columns,
    # and is updated after each sorting. Without this the down-sweep does not see
    # the parents in the previous columns and the barycenter degenerates into the index.
    var col_nodes: Array = columns.get(col, [])
    if col_nodes.is_empty():
        return

    # child_id -> [parent_id, ...]  (for each technology — its ancestors)
    # We use it in barycenter: the average Y of the parents gives the "target" Y of the child.
    var barycenters: Dictionary = {}
    for node_id in col_nodes:
        var related: Array = []
        if look_at_children:
    # Re-sorts the nodes in the column col, minimising the distance to
    # the related nodes in the neighbouring columns.
    #   look_at_children=false: down-sweep — we sort by the median Y of the parents.
    #   look_at_children=true : up-sweep   — we sort by the median Y of the children.
    # y_positions is the GLOBAL dictionary {node_id: y} over all the columns,
    # and is updated after each sorting. Without this the down-sweep does not see
    # the parents in the previous columns and the barycenter degenerates into the index.
            for c2 in range(col + 1, columns.size()):
                for other in columns[c2]:
                    var p_list: Array = parents_map.get(other, [])
                    if node_id in p_list:
                        related.append(other)
        else:
            # We look for the parents of node_id in the already sorted columns to the left.
            for p_id in parents_map.get(node_id, []):
                if y_positions.has(p_id):
                    related.append(p_id)
        if related.is_empty():
            # We compute the barycenter (in fact, the median) for each node.
            barycenters[node_id] = y_positions.get(node_id, 0.0)
        else:
            # We look for the nodes to the right of col, for which node_id is a parent.
            var ys: Array = []
            for r in related:
                ys.append(y_positions.get(r, 0.0))
            ys.sort()
            barycenters[node_id] = _median(ys)

            # We look for the parents of node_id in the already sorted columns to the left.
    var pairs: Array = []
    for node_id in col_nodes:
        pairs.append([barycenters.get(node_id, 0.0), node_id])
    pairs.sort()
            # There are no related nodes — we leave it at the current Y.
    var new_order: Array = []
    for i in range(pairs.size()):
        var p: Array = pairs[i]
        var node_id: String = p[1]
        new_order.append(node_id)
            # The median of the Y-positions of the related nodes.
        y_positions[node_id] = float(i)
    columns[col] = new_order

func _median(values: Array) -> float:
    # We sort the column. Without a lambda — through the pairs [bary, id], this is more reliable
    # than sort_custom with a Callable in the strict parser of GDScript.
    # The tie-breaker by id (lexicographically) ensures the stability
    # on the repeated rebuild() and equal barycenters.
    var n: int = values.size()
    if n == 0:
        return 0.0
    if n % 2 == 1:
        return float(values[int(n / 2.0)])
    return (float(values[int(n / 2.0) - 1]) + float(values[int(n / 2.0)])) * 0.5

func _tech_exists(tech_id: String) -> bool:
    _ensure_tech_index()
    return _tech_by_id.has(tech_id)

    # The pairs are sorted by the first element (bary), then by the second (id) —
    # because the Array in GDScript is compared element by element.
    #
    # The layout by the dependencies (see _compute_layout) puts the technology into the column
    # max(col[prereq]) + 1. At that time a technology of a later era may get into the same
    # column as the technologies of an earlier era — then by the majority the column is considered
    # earlier, and the group of the later era does not form (there is no separator).
    #
    # The layout by the dependencies (see _compute_layout) puts the technology into the column
    # max(col[prereq]) + 1. At that time a technology of a later era may get into the same
    # column as the technologies of an earlier era — then by the majority the column is considered
    # earlier, and the group of the later era does not form (there is no separator).
    #
    #
    # Here we RELAY OUT the columns so that all the technologies of each era go
    # in an uninterrupted block from left to right in the order of the eras (from GameData.eras). Inside
    # the block of an era the relative order of the columns from the original layout is preserved.
    # This guarantees the appearance of the vertical line-separator between the eras.
    #
    # It returns a new dictionary tech_id -> column.
func _normalize_era_columns(col_for: Dictionary) -> Dictionary:
    # The ordered list of the ids of the eras (the order from data/eras.json).
    var era_order: Array = []
    for era in GameData.eras:
        era_order.append(era.get("id", ""))

    # era_index for each technology (0 — an unknown/the first era).
    var tech_era: Dictionary = {} # tech_id -> int
    for tid in col_for:
        var era_id: String = _get_tech_data(tid).get("era", "")
        var idx: int = era_order.find(era_id)
        tech_era[tid] = idx if idx >= 0 else 0

    # We collect the unique columns of each era.
    var era_columns: Dictionary = {} # era_index -> [col, ...]
    for tid in col_for:
        var c: int = col_for[tid]
        var ei: int = tech_era[tid]
        if not era_columns.has(ei):
            era_columns[ei] = []
        if not era_columns[ei].has(c):
            era_columns[ei].append(c)

    # The relayout: each era occupies an uninterrupted block of columns.
    var sorted_era: Array = era_columns.keys()
    sorted_era.sort()
    var result: Dictionary = {}
    var global_col: int = 0
    for ei in sorted_era:
        var cols: Array = era_columns[ei]
        cols.sort()
        # old_col -> new_col inside the block of this era.
        var mapping: Dictionary = {}
        var target: int = global_col
        for old in cols:
            mapping[old] = target
            target += 1
        # We apply to all the technologies of this era.
        for tid in col_for:
            if tech_era[tid] == ei:
                result[tid] = mapping[col_for[tid]]
        global_col = target

    return result

# --- The separation by eras: the helpers ---

# Returns the human-readable name of the era by its id.
# The source is data/eras.json, it is loaded into GameData.eras.
# If the era is not found — we return the id itself (fallback).
func _get_era_name(era_id: String) -> String:
    if era_id.is_empty():
        return ""
    _ensure_tech_index()
    return _era_by_id.get(era_id, {}).get("name", era_id)

# Returns the id of the era to which the column column_id belongs.
# A column can contain the technologies of different eras (rare, but it happens —
# for example, an ancient technology opening an antique one). Then we take
# the era which occurs in the column most often. If the column is empty
# or the eras are not specified — we return "" (there is no group).
func _column_era(columns: Dictionary, column_id: int) -> String:
    var techs_in_col: Array = columns.get(column_id, [])
    if techs_in_col.is_empty():
        return ""
    var counts: Dictionary = {} # era_id -> the quantity
    for tid in techs_in_col:
        var era_id: String = _get_tech_data(tid).get("era", "")
        if era_id.is_empty():
            continue
        counts[era_id] = counts.get(era_id, 0) + 1
    if counts.is_empty():
        return ""
    var best: String = ""
    var best_count: int = 0
    for era_id in counts:
        if counts[era_id] > best_count:
            best = era_id
            best_count = counts[era_id]
    return best

#
# Computes the list of the groups of the eras: the consecutive columns of one era.
# It returns an array of dictionaries:
#   {era_id, era_name, col_start, col_end, x_center, x_boundary}
# all the technologies of each era stand in an uninterrupted block from left to right, therefore
# the groups of the eras come out clean, and between them a vertical separator is drawn.
# The layout by the dependencies (barycenter) inside each era is preserved.
func _compute_era_groups(columns: Dictionary, num_cols: int) -> Array:
    var groups: Array = []
    var current_era: String = ""
    var group_start: int = -1

    for c in range(num_cols):
        var era_id: String = _column_era(columns, c)
        if era_id == current_era:
            continue
        # The era has changed — we close the previous group (if there was one).
        if current_era != "" and group_start >= 0:
            groups.append(_make_era_group(current_era, group_start, c - 1))
        current_era = era_id
        group_start = c

    # The last group.
    if current_era != "" and group_start >= 0:
        groups.append(_make_era_group(current_era, group_start, num_cols - 1))

    return groups

# Creates the dictionary of the group of an era by the range of the columns [col_start..col_end].
func _make_era_group(era_id: String, col_start: int, col_end: int) -> Dictionary:
    var first_x: float = _col_x(col_start) # the left edge of the first column of the group
    var last_right: float = _col_x(col_end) + BUTTON_WIDTH + float(COL_GAP) / 2.0 # the middle between the columns
    return {
        "era_id": era_id,
        "era_name": _get_era_name(era_id),
        "col_start": col_start,
        "col_end": col_end,
        "x_center": (first_x + last_right) * 0.5,
        "x_boundary": last_right, # the right edge of the group — there is the line
    }

# The X-coordinate of the left edge of the column c (in the coordinates of _inner).
# It takes into account only the horizontal indent COL_PADDING, without the shift down
# under the headings of the eras (the vertical offset of the columns by the height of the headings
# is done separately in rebuild() through _col_y()).
func _col_x(c: int) -> float:
    return float(COL_PADDING + c * (BUTTON_WIDTH + COL_GAP))

# The Y-coordinate of the top of the columns taking into account the strip of the headings of the eras.
# The columns are shifted down by ERA_LABEL_HEIGHT, so that on the top there is
# a place for the headings of the eras.
func _col_y() -> float:
    return float(ERA_LABEL_HEIGHT + COL_PADDING)

# Creates the Label-headings of the eras above the fresh columns. It is called from rebuild().
# _update_era_header keeps them in view while the columns scroll in both directions.
func _create_era_labels(era_groups: Array) -> void:
    # First we remove the old headings (if there was a rebuild).
    for l in _era_labels:
        if is_instance_valid(l):
            l.queue_free()
    _era_labels.clear()
    _era_requirement_labels.clear()
    if is_instance_valid(_era_strip):
        _era_strip.queue_free()
    _era_strip = null

    _era_groups = era_groups
    if _era_groups.is_empty():
        return

    # The band is sized and placed by _update_era_header, so that it stays inside the window
    # frame at any horizontal scroll. rebuild() adds it after the columns, above them.
    _era_strip = ColorRect.new()
    _era_strip.name = "EraStrip"
    var strip_color := UI_THEME.color("panel_bg")
    strip_color.a = 1.0 # the buttons scrolling under the band must not show through it
    _era_strip.color = strip_color
    _era_strip.mouse_filter = Control.MOUSE_FILTER_STOP
    _era_strip.size = Vector2(1.0, ERA_LABEL_HEIGHT) # the width follows the viewport in _update_era_header
    _content.add_child(_era_strip)

    # The height of the strip on the top — the strip occupies the top (y=0),
    # we place the Label in the middle of the strip.
    for group in _era_groups:
        var era_index := _era_index_of_id(str(group["era_id"]))
        if CityData.get_era_requirements(era_index).is_empty():
            var lab := Label.new()
            lab.name = "EraLabel"
            lab.text = group["era_name"]
            lab.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
            lab.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
            lab.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
            lab.size = Vector2(ERA_LABEL_WIDTH, ERA_LABEL_HEIGHT)
            lab.custom_minimum_size = Vector2(ERA_LABEL_WIDTH, ERA_LABEL_HEIGHT)
            lab.add_theme_font_size_override("font_size", int(round(14.0 * _zoom)))
            lab.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
            if _msdf_font != null:
                lab.add_theme_font_override("font", _msdf_font)
            lab.mouse_filter = Control.MOUSE_FILTER_IGNORE
            lab.position = Vector2(group["x_center"] - ERA_LABEL_WIDTH * 0.5, 0.0)
            _content.add_child(lab)
            _era_labels.append(lab)
        else:
            _create_requirement_era_label(group, era_index)

# The index of an era in GameData.eras by its id; -1 if the data does not declare it.
func _era_index_of_id(era_id: String) -> int:
    for i in range(GameData.eras.size()):
        if str(GameData.eras[i].get("id", "")) == era_id:
            return i
    return -1

# The heading of an era that has to be earned: the name of the era and the counter of the
# transition — what the city has produced against what the era requires (data/eras.json,
# advance_requirements). A met requirement is marked with a green check.
#
# The name is written in the font of a plain heading, so an era reads the same before and after it
# is entered; the counter below it is one step smaller, because it is an annotation of the name.
func _create_requirement_era_label(group: Dictionary, era_index: int) -> void:
    var rtl := RichTextLabel.new()
    rtl.name = "EraLabel"
    rtl.bbcode_enabled = true
    rtl.fit_content = true
    rtl.scroll_active = false
    rtl.mouse_filter = Control.MOUSE_FILTER_IGNORE
    rtl.size = Vector2(ERA_LABEL_WIDTH, ERA_LABEL_HEIGHT)
    rtl.custom_minimum_size = Vector2(ERA_LABEL_WIDTH, ERA_LABEL_HEIGHT)
    rtl.add_theme_font_size_override("normal_font_size", int(round(14.0 * _zoom)))
    if _msdf_font != null:
        rtl.add_theme_font_override("normal_font", _msdf_font)
    rtl.add_theme_color_override("default_color", UI_THEME.color("text_secondary"))
    rtl.position = Vector2(group["x_center"] - ERA_LABEL_WIDTH * 0.5, 0.0)
    rtl.text = _era_requirement_text(era_index)
    _content.add_child(rtl)
    _era_labels.append(rtl)
    _era_requirement_labels.append({"label": rtl, "era_index": era_index})

# The text of the heading of an era with the requirements of the transition. The count of an era
# is what the CURRENT era has produced and earned, therefore only the era that is being entered
# carries a live counter: an era further away shows its goal with the count at zero (its own count
# has not begun), and the goal of an era already entered is behind (its heading is a plain name).
func _era_requirement_text(era_index: int) -> String:
    var era_name := ""
    if era_index >= 0 and era_index < GameData.eras.size():
        era_name = str(GameData.eras[era_index].get("name", ""))
    if era_index <= CityData.current_era_index:
        return "[center]%s[/center]" % era_name
    var measured: bool = era_index == CityData.current_era_index + 1
    var lines: Array = []
    for req in CityData.get_era_requirements(era_index):
        if req is Dictionary:
            lines.append(_era_requirement_line(req, measured))
    if lines.is_empty():
        return "[center]%s[/center]" % era_name
    # The colour of the hint is substituted after the translation, so that the text keeps
    # the translated message as its key. The hint takes a line of its own: the heading is
    # ERA_LABEL_WIDTH wide, and a hint glued to the counter would push the number onto a line
    # of its own at the first long category name.
    var hint: String = tr("[color=#c9c9c9]Advance requirement:[/color]")
    hint = hint.replace("#c9c9c9", "#" + UI_THEME.color("text_muted").to_html(false))
    var body: String = hint
    for line in lines:
        body += "\n" + str(line)
    return "[center]%s[/center]\n[center][font_size=%d]%s[/font_size][/center]" \
            % [era_name, int(round(12.0 * _zoom)), body]

# One requirement of an era: the icon of what it counts, the name of the counted thing with its
# verb, the counter of what has been gained against what is required, and the note that both are
# counted for the era only. For the era being entered the counter is live (and a met requirement
# carries a green check); for a later era it reads 0/amount — its own count has not begun yet, and
# the progress of the CURRENT era must not be shown in its place.
func _era_requirement_line(req: Dictionary, measured: bool) -> String:
    var icon_tag := ""
    var icon_path := IconRegistry.icon_path(CityData.get_era_requirement_icon(req))
    if not icon_path.is_empty():
        icon_tag = "[img=%d]%s[/img] " % [int(round(18.0 * _zoom)), icon_path]
    var name := CityData.get_era_requirement_name(req)
    # A requirement on goods says what was done with them ("Food produced"); a requirement on the
    # coins already reads "Coins earned" and needs no second verb.
    if not CityData.is_money_requirement(req):
        name = tr("%s produced") % name
    var amount := CityData.get_era_requirement_amount(req)
    var per_era: String = tr("per era")
    if not measured:
        return "%s%s %d/%d %s" % [icon_tag, name, 0, amount, per_era]
    var check := ""
    if CityData.is_era_requirement_met(req):
        check = " [color=#%s]✔[/color]" % UI_THEME.color("income").to_html(false)
    return "%s%s %d/%d%s %s" % [icon_tag, name, CityData.get_era_requirement_progress(req),
            amount, check, per_era]

# Rewrites the counters of the headings of the eras. It runs on the light update of the tree,
# which the city window calls on every display tick while the "Technologies" tab is open.
func _refresh_era_requirements() -> void:
    for entry in _era_requirement_labels:
        var rtl: RichTextLabel = entry["label"]
        if not is_instance_valid(rtl):
            continue
        var text := _era_requirement_text(int(entry["era_index"]))
        if rtl.text != text:
            rtl.text = text

# Keeps the band and the headings of the eras at the top of the viewport. Each heading is
# centred in the visible part of its era, so a partially scrolled-off era is still named
# in the middle of its piece of the band. The band stops short of the frame of the city
# window. The tree is a scaled picture, so the scroll and the sub-pixel compensation of
# _content.position are converted with the same factor k.
func _update_era_header() -> void:
    if _scroll == null or _content == null:
        return
    var k: float = maxf(_content.scale.x, 0.001)
    var offset := Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical) - _content.position
    var y: float = offset.y / k
    var page_width: float = _scroll.size.x
    var vbar := _scroll.get_v_scroll_bar()
    if vbar != null and vbar.visible:
        page_width -= vbar.size.x
    # The band follows the horizontal scroll, but its edges stay inside the window frame:
    # the inset is in viewport pixels, while the band lives in the scaled picture.
    var band_x: float = (offset.x + ERA_STRIP_INSET) / k
    var band_width: float = maxf(0.0, page_width - ERA_STRIP_INSET * 2.0) / k
    if is_instance_valid(_era_strip):
        if not is_equal_approx(_era_strip.position.x, band_x):
            _era_strip.position.x = band_x
        if not is_equal_approx(_era_strip.position.y, y):
            _era_strip.position.y = y
        if not is_equal_approx(_era_strip.size.x, band_width):
            _era_strip.size.x = band_width

    # The visible part of the band in the coordinates of _content.
    var viewport_left: float = band_x
    var viewport_right: float = band_x + band_width

    for i in range(mini(_era_labels.size(), _era_groups.size())):
        var lab = _era_labels[i]
        if not is_instance_valid(lab):
            continue
        var group: Dictionary = _era_groups[i]
        var group_left: float = 0.0
        if i > 0:
            group_left = float(_era_groups[i - 1]["x_boundary"])
        var group_right: float = float(group["x_boundary"])
        # The visible piece of the era is the intersection of its span with the viewport.
        # Centring the heading there keeps it on screen even when the piece is narrower
        # than the heading's box, since the text itself is much smaller than the box.
        var lo: float = maxf(viewport_left, group_left)
        var hi: float = minf(viewport_right, group_right)
        var x: float = (lo + hi) * 0.5 - ERA_LABEL_WIDTH * 0.5
        if not is_equal_approx(lab.position.x, x):
            lab.position.x = x
        if not is_equal_approx(lab.position.y, y):
            lab.position.y = y

func rebuild():
    _hide_tech_tooltip()
    _hide_unlock_tooltip()
    _cancel_unlock_long_tap()
    _hovered_tooltip_tech_id = ""
    hide_search_results()
    _stop_focus_scroll()
    _clear_focus_pulse()
    # A full rebuild: we clear and create from scratch.
    # It is called on the structural changes (a new research, a completion and so on).
    for col in _columns:
        col.queue_free()
    _columns.clear()
    _tech_nodes.clear()
    _occupied_y_by_column.clear()
    _arrow_lanes_by_column.clear()

    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_free()
        _arrows_layer = null

    if GameData.technologies.is_empty():
        return

    var layout: Dictionary
    if _layout_valid and not _cached_layout.is_empty():
        layout = _cached_layout
    else:
        layout = _compute_layout()
        _cached_layout = layout.duplicate(true)
        _layout_valid = true
    var columns: Dictionary = layout["columns"]
    var max_col_count: int = layout["max_col_count"]

    # The size of _inner for the whole tree.
    # We specify the types explicitly: max() and .keys().max() return a Variant,
    # and := will not be able to deduce the type from the expression where they take part.
    var num_cols: int = 1
    if not columns.is_empty():
        num_cols = int(columns.keys().max()) + 1
    # The groups of the eras are counted for every build: they hold the pixel positions,
    # which depend on the zoom.
    var era_groups: Array = _compute_era_groups(columns, num_cols)
    var col_height: float = max_col_count * (BUTTON_HEIGHT + BUTTON_VERTICAL_GAP) - BUTTON_VERTICAL_GAP
    var total_width: float = COL_PADDING * 2.0 + num_cols * BUTTON_WIDTH + max(0.0, float(num_cols - 1)) * COL_GAP
    # The height includes the strip of the headings of the eras (ERA_LABEL_HEIGHT) — the columns
    # are shifted down by this value, and on the top there is a place left for the headings.
    var total_height: float = ERA_LABEL_HEIGHT + COL_PADDING * 2.0 + max(col_height, BUTTON_HEIGHT)
    _layout_size = Vector2(total_width, total_height)
    # While the zoom approaches its target, the content of the tree is scaled as a picture:
    # the size of the area of the tree follows the scale, so that the bars of the
    # ScrollContainer cover it.
    var k: float = _zoom_visual / _zoom
    _content.size = _layout_size
    _content.custom_minimum_size = _layout_size
    _content.scale = Vector2(k, k)
    # The shift that compensates the whole pixels of the scroll belongs to the place of the
    # tree on the screen, and the layout of the tree does not change with the rebuild:
    # therefore the shift stays as it is.
    _inner.size = _layout_size * k
    _inner.custom_minimum_size = _layout_size * k
    # A ScrollContainer takes the range of its bars from a minimum-size query, and the anchored
    # TreeRoot above it never makes one. Without this query the bars keep the range of the
    # previous layout (and stay hidden) until something resizes the window.
    _scroll.get_combined_minimum_size()
    _scroll.queue_sort()

    # We place the columns manually inside _inner (and NOT through HBoxContainer),
    # so that the positions are predictable for the drawing of the arrows.
    for c in range(num_cols):
        var col_container := Control.new()
        col_container.position = Vector2(
            _col_x(c),
            _col_y() # the shift down by the height of the strip of the headings of the eras
        )
        col_container.size = Vector2(BUTTON_WIDTH, max(col_height, BUTTON_HEIGHT))
        col_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
        _content.add_child(col_container)
        _columns.append(col_container)

        var techs_in_col: Array = columns.get(c, [])
        var col_count: int = techs_in_col.size()
        var occupied: Array = []
        for i in range(col_count):
            var tech_id: String = techs_in_col[i]
            var tech_data = _get_tech_data(tech_id)
            if tech_data.is_empty():
                continue

            var btn = _create_tech_button(tech_data)
            # An even distribution over the column; if the column is shorter than
            # the tallest one — we centre it vertically.
            var step := BUTTON_HEIGHT + BUTTON_VERTICAL_GAP
            var y_offset := 0.0
            if max_col_count > col_count:
                y_offset = (max_col_count - col_count) * step * 0.5
            btn.position = Vector2(0, y_offset + i * step)
            col_container.add_child(btn)
            _tech_nodes[tech_id] = {
                "button": btn,
                "column": c,
                "row": i,
            }
            var y: float = col_container.position.y + btn.position.y
            occupied.append([y, y + BUTTON_HEIGHT])
        _occupied_y_by_column[c] = occupied
        _arrow_lanes_by_column[c] = _build_free_lanes(occupied)

    # The layer with the arrows — over the columns. z_index here must NOT be set:
    # it would lift the arrows above all the Controls of the canvas layer, including
    # tech_popup (the message window of a learned technology).
    _arrows_layer = Control.new()
    _arrows_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
    _arrows_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _content.add_child(_arrows_layer)
    _arrows_layer.draw.connect(_on_arrows_draw)

    # The headings are created last: the pinned band and the labels must draw over the
    # columns and the arrows that scroll beneath them.
    _create_era_labels(era_groups)
    _update_era_header()

    # The states (the colours, the progress, the tooltips) — over the freshly created buttons.
    _update_states()
    _arrows_layer.queue_redraw()
    _update_status_label()

    # A finished research clears the selection of the technology that just became
    # researched.
    _clear_finished_selection()

    # The automatic selection of the font requires the layout to have already been computed.
    # We do it on the nearest frame.
    _fonts_adjusted = false
    _adjust_fonts.call_deferred()

    # The tree stands as it is now: the next refresh() updates it in place, until the
    # structure changes again.
    _rebuild_required = false
    _unlock_signature = _current_unlock_signature()

func _create_tech_button(tech_data: Dictionary) -> Button:
    var btn := Button.new()
    btn.custom_minimum_size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
    btn.size = Vector2(BUTTON_WIDTH, BUTTON_HEIGHT)
    # The text of the button is NOT used — it is drawn by the built-in Label, and
    # its style depends on the Button, and we need our own layout. Therefore
    # we simply leave text empty and put our own structure inside.
    btn.text = ""
    btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

    # The MarginContainer around the contents — for the indents from the border of the button.
    var margin := MarginContainer.new()
    margin.set_anchors_preset(Control.PRESET_FULL_RECT)
    margin.add_theme_constant_override("margin_left", int(round(BUTTON_PADDING_H * _zoom)))
    margin.add_theme_constant_override("margin_right", int(round(BUTTON_PADDING_H * _zoom)))
    margin.add_theme_constant_override("margin_top", int(round(BUTTON_PADDING_V * _zoom)))
    margin.add_theme_constant_override("margin_bottom", int(round(BUTTON_PADDING_V * _zoom)))
    margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
    btn.add_child(margin)

    # HBox: the icon + the text
    var hbox := HBoxContainer.new()
    hbox.set_anchors_preset(Control.PRESET_FULL_RECT)
    hbox.add_theme_constant_override("separation", int(round(BUTTON_CONTENT_GAP * _zoom)))
    hbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
    margin.add_child(hbox)

    var icon_name: String = tech_data.get("icon", "")
    var icon_tex: Texture2D = _load_tech_icon(icon_name)
    var icon_rect := TextureRect.new()
    icon_rect.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
    icon_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    icon_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
    if icon_tex != null:
        icon_rect.texture = icon_tex
    hbox.add_child(icon_rect)

    var label := Label.new()
    label.name = "TechNameLabel"
    label.text = tech_data.get("name", tech_data["id"])
    label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    # The text is pressed to the top edge: at the bottom of the button there is a place left for
    # the small icons of what the technology opens (_add_unlock_icons).
    label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
    label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    label.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
    # The base size of the font. The final one is selected in _adjust_fonts() on
    # the next frame, when Godot has already computed the layout and knows
    # the actual get_line_count() / get_minimum_size().
    label.add_theme_font_size_override("font_size", int(round(12.0 * _zoom)))
    if _msdf_font != null:
        label.add_theme_font_override("font", _msdf_font)
    label.mouse_filter = Control.MOUSE_FILTER_IGNORE
    hbox.add_child(label)

    # The progress bar (it is visible only when the technology is being researched) — a narrow strip
    # at the bottom of the button. mouse_filter=ignore, so as not to intercept the clicks.
    var progress := ProgressBar.new()
    progress.name = "TechProgress"
    progress.anchor_left = 0.0
    progress.anchor_right = 1.0
    progress.anchor_top = 1.0
    progress.anchor_bottom = 1.0
    progress.offset_top = - round(PROGRESS_HEIGHT * _zoom)
    progress.offset_bottom = 0
    progress.show_percentage = false
    progress.mouse_filter = Control.MOUSE_FILTER_IGNORE
    progress.visible = false
    btn.add_child(progress)

    # The small icons at the bottom of the button: everything that the technology opens.
    _add_unlock_icons(btn, tech_data["id"])

    # Tooltip — the built-in mechanism of Godot, with the wrapping content of the
    # project: the engine draws the text of a tooltip in one line, and a long
    # description of a technology runs off the screen.
    _attach_tech_tooltip(btn, tech_data["id"])

    # The click — upwards, through the signal.
    var tech_id: String = tech_data["id"]
    btn.pressed.connect(_on_tech_pressed.bind(tech_id))

    return btn

func _add_unlock_icons(btn: Button, tech_id: String):
    # A row of the small icons at the bottom edge of the button: everything that the
    # technology opens (the buildings, the improvements, the recipes, the modifier effects).
    # Each icon has its own tooltip_text — on hover over the icon
    # it is shown, and not the common tooltip of the technology.
    var items: Array = _get_unlock_items(tech_id)
    if items.is_empty():
        return

    # The row is a strip: it shows UNLOCK_ICONS_VISIBLE slots and scrolls when there are more.
    # The bar itself is never drawn — the arrows and the mouse wheel do the scrolling,
    # and a bar inside a button would eat the height the icons need.
    var strip := ScrollContainer.new()
    strip.name = "UnlockIconsScroll"
    strip.anchor_left = 0.0
    strip.anchor_right = 1.0
    strip.anchor_top = 1.0
    strip.anchor_bottom = 1.0
    strip.offset_left = UNLOCK_ICONS_LEFT
    strip.offset_right = - round(BUTTON_PADDING_H * _zoom)
    strip.offset_top = - (UNLOCK_ICON_SIZE + UNLOCK_ICONS_MARGIN)
    strip.offset_bottom = - UNLOCK_ICONS_MARGIN
    strip.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
    strip.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    # PASS, so that a click on the row still reaches the button and starts the research.
    strip.mouse_filter = Control.MOUSE_FILTER_PASS
    btn.add_child(strip)

    var row := HBoxContainer.new()
    row.name = "UnlockIconsRow"
    row.add_theme_constant_override("separation", UNLOCK_ICONS_SEPARATION)
    row.alignment = BoxContainer.ALIGNMENT_BEGIN
    row.mouse_filter = Control.MOUSE_FILTER_PASS
    strip.add_child(row)

    for item in items:
        var tex: Texture2D = _load_tech_icon(item.get("icon", ""))
        if tex == null:
            continue
        var icon := TextureRect.new()
        icon.custom_minimum_size = Vector2(UNLOCK_ICON_SIZE, UNLOCK_ICON_SIZE)
        icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon.texture = tex
        var tip: String = str(item.get("tip", ""))
        icon.tooltip_text = tip
        # The same wrapping tooltip as the long tap uses on a touch screen: a long
        # list of unlocked recipes does not run off the edge of the window.
        if not tip.is_empty():
            WrappedTooltip.attach(icon, tip)
        icon.mouse_filter = Control.MOUSE_FILTER_PASS
        row.add_child(icon)

    _add_unlock_arrows(btn, strip, row)

# The wheel over the row scrolls it by one icon. Only a row that actually overflows takes
# the wheel: otherwise the gesture belongs to the tree, which is scrolled by the same wheel.
func _on_unlock_row_input(event: InputEvent, strip: ScrollContainer, row: HBoxContainer) -> void:
    if not (event is InputEventMouseButton):
        return
    var mb := event as InputEventMouseButton
    if not mb.pressed:
        return
    var direction := 0
    match mb.button_index:
        MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT:
            direction = -1
        MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT:
            direction = 1
        _:
            return
    if not _unlock_row_overflows(row):
        return
    _unlock_scroll_by(strip, row, direction)
    strip.accept_event()

func _add_unlock_arrows(btn: Button, strip: ScrollContainer, row: HBoxContainer) -> void:
    # An arrow stands in a whole slot of the row rather than over an icon: while the row needs
    # arrows, the end slots belong to them and nothing of the unlocked content is ever covered.
    # A row that fits is left as plain icons.
    strip.gui_input.connect(_on_unlock_row_input.bind(strip, row))
    # The arrows follow three things: how far the row is scrolled, how wide the row is, and
    # how wide the strip became. The bar of a hidden row still holds the offset, and the row
    # is resized when an icon is added to it, so a change in either side refreshes the arrows.
    var bar := strip.get_h_scroll_bar()
    bar.value_changed.connect(func(_value): _refresh_unlock_arrows(btn, strip, row))
    strip.resized.connect(func(): _refresh_unlock_arrows(btn, strip, row))
    row.resized.connect(func(): _refresh_unlock_arrows(btn, strip, row))

    for direction in [-1, 1]:
        var arrow := Button.new()
        arrow.name = "UnlockArrowLeft" if direction < 0 else "UnlockArrowRight"
        arrow.focus_mode = Control.FOCUS_NONE
        arrow.expand_icon = true
        arrow.icon = IconRegistry.get_texture(ICON_ARROW_LEFT if direction < 0 else ICON_ARROW_RIGHT)
        arrow.custom_minimum_size = Vector2(UNLOCK_ARROW_SIZE, UNLOCK_ARROW_SIZE)
        arrow.anchor_left = 0.0 if direction < 0 else 1.0
        arrow.anchor_right = arrow.anchor_left
        arrow.anchor_top = 1.0
        arrow.anchor_bottom = 1.0
        arrow.offset_top = - ((UNLOCK_ICON_SIZE + UNLOCK_ARROW_SIZE) * 0.5 + UNLOCK_ICONS_MARGIN)
        arrow.offset_bottom = arrow.offset_top + UNLOCK_ARROW_SIZE
        # The arrow is centred in the end slot of the row, where an icon would otherwise stand.
        var slot_padding := int((UNLOCK_ROW_SLOT - UNLOCK_ARROW_SIZE) * 0.5)
        if direction < 0:
            arrow.offset_left = UNLOCK_ICONS_LEFT + slot_padding
            arrow.offset_right = arrow.offset_left + UNLOCK_ARROW_SIZE
        else:
            arrow.offset_right = - (round(BUTTON_PADDING_H * _zoom) + slot_padding)
            arrow.offset_left = arrow.offset_right - UNLOCK_ARROW_SIZE
        # STOP: the arrow scrolls the row, it must not start the research of the technology.
        arrow.mouse_filter = Control.MOUSE_FILTER_STOP
        arrow.pressed.connect(_on_unlock_arrow_pressed.bind(strip, row, direction))
        _style_unlock_arrow(arrow)
        btn.add_child(arrow)

    _refresh_unlock_arrows(btn, strip, row)

# The plate under a scroll arrow: a plain chevron on the button is read as part of the panel,
# so the arrow gets the frame of a control. The frame also keeps it visible on both the dark
# and the lit shade of a technology button.
func _style_unlock_arrow(arrow: Button) -> void:
    var border := UI_THEME.color("control_border")
    arrow.flat = false
    arrow.add_theme_stylebox_override("normal",
            _unlock_arrow_plate(UI_THEME.color("control_bg"), border))
    arrow.add_theme_stylebox_override("hover",
            _unlock_arrow_plate(UI_THEME.color("control_hover"), border))
    arrow.add_theme_stylebox_override("pressed",
            _unlock_arrow_plate(UI_THEME.color("control_pressed"), border))
    arrow.add_theme_stylebox_override("focus",
            _unlock_arrow_plate(UI_THEME.color("control_bg"), border))

func _unlock_arrow_plate(bg: Color, border: Color) -> StyleBoxFlat:
    var style := StyleBoxFlat.new()
    style.bg_color = bg
    style.border_color = border
    style.set_border_width_all(1)
    style.set_corner_radius_all(3)
    # A 1 px frame and 2 px of padding are all the plate can afford: the chevron has to
    # stay readable inside a control that is itself only a little taller than an icon.
    UI_THEME.set_content_margins(style, 2.0)
    return style

func _on_unlock_arrow_pressed(strip: ScrollContainer, row: HBoxContainer, direction: int) -> void:
    if _suppress_click:
        return
    _unlock_scroll_by(strip, row, direction)

func _get_unlock_row_offset(strip: ScrollContainer) -> float:
    return strip.get_h_scroll_bar().value

# The bar is the offset of the row even when it is not drawn: writing its value is what
# makes the container scroll, and the arrows are refreshed from the signal it emits.
func _set_unlock_row_offset(strip: ScrollContainer, value: float) -> void:
    strip.get_h_scroll_bar().value = value

func _unlock_row_content_width(row: HBoxContainer) -> float:
    var width := 0.0
    for child in row.get_children():
        if not (child is Control):
            continue
        width += child.custom_minimum_size.x + float(UNLOCK_ICONS_SEPARATION)
    if row.get_child_count() > 0:
        width -= float(UNLOCK_ICONS_SEPARATION)
    return width

# The row needs arrows as soon as its content is wider than the whole strip; the width of
# the strip itself is not the test, because the arrows take slots out of it.
func _unlock_row_overflows(row: HBoxContainer) -> bool:
    return _unlock_row_content_width(row) > float(UNLOCK_ROW_PLAIN_WIDTH) + 0.5

# Which of the two arrows stand at this position of the row.
func _unlock_arrows_at(content: float, offset: float) -> Array[bool]:
    var needs := content > float(UNLOCK_ROW_PLAIN_WIDTH) + 0.5
    var left := needs and offset > 0.5
    # The right arrow asks whether the end of the content is out of reach even when it does
    # not take a slot itself: giving it one only makes the answer more yes.
    var right := needs and offset + float(UNLOCK_ROW_PLAIN_WIDTH) \
            - (float(UNLOCK_ROW_SLOT) if left else 0.0) < content - 0.5
    return [left, right]

# How much of the row the icons get at this position: the whole strip, minus the slots
# the arrows stand in.
func _unlock_row_window(content: float, offset: float) -> float:
    var arrows := _unlock_arrows_at(content, offset)
    return float(UNLOCK_ROW_PLAIN_WIDTH) \
            - (float(UNLOCK_ROW_SLOT) if arrows[0] else 0.0) \
            - (float(UNLOCK_ROW_SLOT) if arrows[1] else 0.0)

func _unlock_row_max_offset(content: float, offset: float) -> float:
    return maxf(0.0, content - _unlock_row_window(content, offset))

# The positions the row is allowed to rest in. A position that hides less than one slot of
# content behind the left arrow is not worth that slot: the hidden icon fits into it, so the
# row belongs at the beginning of the content instead, where the icon is drawn.
func _unlock_canonical_offset(content: float, offset: float) -> float:
    if offset > 0.5 and offset <= float(UNLOCK_ROW_SLOT) + 0.5:
        return 0.0
    return offset

# One step of the wheel or of an arrow. A step is not always one slot of the bar: the arrow
# that appears on that step takes a slot of its own, so the step goes on until it really
# brings a new icon in.
func _unlock_scroll_by(strip: ScrollContainer, row: HBoxContainer, direction: int) -> void:
    var content := _unlock_row_content_width(row)
    var offset := _unlock_canonical_offset(content, _get_unlock_row_offset(strip))
    var edge := offset + _unlock_row_window(content, offset)
    var target := offset + direction * float(UNLOCK_ROW_SLOT)
    while direction > 0 \
            and target < _unlock_row_max_offset(content, target) - 0.5 \
            and target + _unlock_row_window(content, target) <= edge + 0.5:
        target += float(UNLOCK_ROW_SLOT)
    target = _unlock_canonical_offset(content, target)
    _set_unlock_row_offset(strip, clampf(target, 0.0, _unlock_row_max_offset(content, target)))

func _refresh_unlock_arrows(btn: Button, strip: ScrollContainer, row: HBoxContainer) -> void:
    if btn == null or not is_instance_valid(btn):
        return
    var content := _unlock_row_content_width(row)
    var offset := _get_unlock_row_offset(strip)
    var canonical := _unlock_canonical_offset(content, offset)
    if not is_equal_approx(canonical, offset):
        # The bar clamps the row to its own idea of the end, which can be one of the positions
        # an arrow is not worth; the position decides the arrows, so it is corrected first.
        _set_unlock_row_offset(strip, canonical)
        return
    var arrows := _unlock_arrows_at(content, offset)
    # The strip gives up the slots the arrows stand in, so the icons scroll past a free
    # gutter instead of sliding under a button.
    strip.offset_left = UNLOCK_ICONS_LEFT + (UNLOCK_ROW_SLOT if arrows[0] else 0)
    strip.offset_right = - (round(BUTTON_PADDING_H * _zoom) + (UNLOCK_ROW_SLOT if arrows[1] else 0.0))
    var left_arrow := btn.get_node_or_null("UnlockArrowLeft")
    var right_arrow := btn.get_node_or_null("UnlockArrowRight")
    if left_arrow != null:
        left_arrow.visible = arrows[0]
    if right_arrow != null:
        right_arrow.visible = arrows[1]

func _get_unlock_items(tech_id: String) -> Array:
    # Assembles the list of {"icon", "tip"} — everything that the technology opens.
    # The sources: the buildings (buildings.json), the improvements (improvements.json),
    # the special actions (special_actions.json), the modifier effects
    # (modifiers.json, tech_modifiers with the fields icon/name), an arbitrary
    # list "unlock_effects": [ {"icon", "name"} ] in the technology itself and the
    # production slots the technology grants (tech_modifiers, "building_production_slots").
    var result: Array = []
    var seen := {} # protection from the duplicates (the same icon+tooltip)

    # The buildings.
    for b in GameData.buildings:
        if b.get("unlock_tech", "") == tech_id:
            _add_unlock_item(result, seen, b.get("icon", ""), b.get("name", b.get("id", "")))

    # The improvements (GameData.improvements is a dictionary id -> data).
    for imp_id in GameData.improvements:
        var imp: Dictionary = GameData.improvements[imp_id]
        if imp.get("unlock_tech", "") == tech_id:
            _add_unlock_item(result, seen, imp.get("icon", ""), imp.get("name", imp_id))

    # The special actions (special_actions.json, the field unlock_tech).
    for sa_id in GameData.special_actions:
        var sa: Dictionary = GameData.special_actions[sa_id]
        if sa.get("unlock_tech", "") == tech_id:
            _add_unlock_item(result, seen, sa.get("icon", ""), sa.get("name", sa_id))

    # The road levels (data/roads.json, the field unlock_tech). Without them the tree would not show
    # that the technology opens anything, apart from what has already been added into the technology
    # unlock_effects: the icons of the road levels in the tree are more useful — by them one can immediately
    # see how much more passable the road will become.
    for road in GameData.roads:
        if road is Dictionary and str(road.get("unlock_tech", "")) == tech_id:
            _add_unlock_item(result, seen, "road.png",
                    tr("%s: up to %d units/sec per section") % [str(road.get("name", "")),
                            int(road.get("max_speed", 0))])

    # The recipes (data/crafts/*.json, the field unlock_tech). Unlike the buildings, they are
    # not drawn one by one: one technology opens up to fourteen of them, and the row has room
    # for four icons of content of any kind. One badge stands for the whole set, and the list
    # of what it opens belongs to its tooltip.
    # A premium recipe joins the list only when the rung of the brand has granted the good: before
    # that the research opens the ordinary recipe alone, and the name of the city is not yet earned.
    # The lines speak the names the workshop slots speak (GameData.get_craft_display_name), so the
    # brand good is announced by the city, not by the title written in the data.
    var recipe_names: Array[String] = []
    for craft in GameData.crafts:
        if craft.get("unlock_tech", "") != tech_id:
            continue
        if not CityData.is_craft_fame_granted(craft):
            continue
        recipe_names.append(GameData.get_craft_display_name(craft))
    if not recipe_names.is_empty():
        recipe_names.sort()
        var recipe_tip := tr("Unlocks recipes:")
        for recipe_name in recipe_names:
            recipe_tip += "\n- " + recipe_name
        _add_unlock_item(result, seen, ICON_NEW_RECIPES, recipe_tip)

    # The modifier effects of the technology (modifiers.json -> tech_modifiers).
    var mods: Dictionary = GameData.modifiers
    for m in mods.get("tech_modifiers", []):
        if not (m is Dictionary):
            continue
        if m.get("tech_id", "") != tech_id:
            continue
        if m.has("icon"):
            var tip: String = m.get("name", tr("Technology effect"))
            _add_unlock_item(result, seen, m["icon"], tip)

    # The arbitrary effects, specified directly in the technology (technologies.json):
    # "unlock_effects": [ { "icon": "farm.png", "name": "Farms: +50%" } ].
    var tech_data: Dictionary = _get_tech_data(tech_id)
    for eff in tech_data.get("unlock_effects", []):
        if eff is Dictionary:
            _add_unlock_item(result, seen, eff.get("icon", ""), eff.get("name", tr("Technology effect")))

    var slot_lines: Array[String] = []
    for m in mods.get("tech_modifiers", []):
        if not (m is Dictionary) or m.get("tech_id", "") != tech_id:
            continue
        var grants: Dictionary = m.get("building_production_slots", {})
        for building_id in grants:
            if GameData.get_building_data(str(building_id)).is_empty():
                continue
            slot_lines.append("%s: %s" % [
                    GameData.get_building_display_name(str(building_id)),
                    tr("+%d production slot") % int(grants[building_id])])
    if not slot_lines.is_empty():
        slot_lines.sort()
        var slot_tip := tr("Extra production slots:")
        for line in slot_lines:
            slot_tip += "\n- " + line
        _add_unlock_item(result, seen, CityData.ICON_PRODUCTION_SLOT, slot_tip)

    return result

func _add_unlock_item(result: Array, seen: Dictionary, icon_name: String, tip: String):
    if icon_name.is_empty():
        return
    var key := icon_name + "|" + tip
    if seen.has(key):
        return
    seen[key] = true
    result.append({"icon": icon_name, "tip": tip})

func _adjust_fonts() -> void:
    # We select the largest font_size at which the name fits into 2 lines inside
    # the button. Deferred, so that the layout is ready. The size is measured
    # analytically through TextServer for all labels at once, without changing
    # font_size per iteration — so the whole pass costs a single frame, not
    # (sizes x technologies) frames.
    if _fonts_adjusted:
        return
    if not is_inside_tree():
        return
    await get_tree().process_frame
    if not is_inside_tree():
        return
    # The tree may be built behind the loading screen while its tab is hidden: the labels
    # have no size until the panel is laid out, so the selection waits for the first
    # opening of the tab (refresh -> update_values schedules it again).
    if not is_visible_in_tree():
        return
    var font: Font = _msdf_font
    if font == null:
        font = get_theme_font("font", "Label")
    if font == null:
        font = ThemeDB.fallback_font
    for tech_id in _tech_nodes:
        var entry = _tech_nodes[tech_id]
        if not is_instance_valid(entry):
            continue
        var btn: Button = entry["button"]
        if not is_instance_valid(btn):
            continue
        var label: Label = _find_label_in_button(btn)
        if label == null or not is_instance_valid(label):
            continue
        # The usable text width is the label width minus the autowrap padding.
        var text_width: float = maxf(label.size.x - 2.0, 1.0)
        # The sizes are the sizes at zoom = 1, scaled by the zoom of the tree.
        var picked := int(round(10.0 * _zoom))
        for base_fs in [10, 11, 12, 13, 14]:
            var fs := int(round(float(base_fs) * _zoom))
            var lines: int = _wrapped_line_count(font, fs, label.text, text_width)
            if lines <= 2:
                picked = fs
            else:
                # This size already does not fit — stop: sizes grow from smaller to larger.
                break
        label.add_theme_font_size_override("font_size", picked)
    _fonts_adjusted = true

func _wrapped_line_count(font: Font, font_size: int, text: String, width: float) -> int:
    # Mirrors the word-smart autowrap of the Label. TextParagraph measures the
    # wrap analytically, without touching the label — this is what keeps the
    # whole font-selection pass to a single frame. (Font.get_wrap_width is not
    # available in this Godot version.)
    var paragraph := TextParagraph.new()
    paragraph.add_string(text, font, font_size, "", "")
    paragraph.width = width
    return paragraph.get_line_count()

func _find_label_in_button(btn: Button) -> Label:
    # In Godot 4 the Button has a built-in label (btn.get_label_control() in 4.4+,
    # but we add our own under the name TechNameLabel).
    for child in btn.get_children():
        if child is MarginContainer:
            for c2 in child.get_children():
                if c2 is HBoxContainer:
                    for c3 in c2.get_children():
                        if c3 is Label and c3.name == "TechNameLabel":
                            return c3
    return null

func _load_tech_icon(icon_name: String) -> Texture2D:
    return IconRegistry.get_texture(icon_name)

func _get_tech_data(tech_id: String) -> Dictionary:
    _ensure_tech_index()
    return _tech_by_id.get(tech_id, {})

func _update_states():
    # " (Name1, Name2)" by the unique names in the order of the first appearance; for
    # an empty list — an empty string.
    var unlocked = CityData.unlocked_technologies
    var current_id: String = CityData.current_research_tech_id

    for tech_id in _tech_nodes:
        var entry = _tech_nodes[tech_id]
        var btn: Button = entry["button"]
        var is_unlocked: bool = tech_id in unlocked
        var is_current: bool = tech_id == current_id
        var is_available: bool = CityData.is_tech_available(tech_id)

        _style_button(btn, is_unlocked, is_current, is_available, tech_id)

        # The position: under the label (the global rect of the label minus the global position
        var progress: ProgressBar = _find_progress_in_button(btn)
        if progress != null:
            if is_current:
                progress.visible = true
                progress.value = CityData.research_progress * 100.0
            else:
                # A technology switched away from keeps its banked progress visible.
                var banked: float = CityData.get_banked_research_fraction(tech_id)
                progress.visible = banked > 0.0
                if banked > 0.0:
                    progress.value = banked * 100.0

        # The tooltip with the actual state
        _update_tech_tooltip(btn, tech_id)
    
func _attach_tech_tooltip(btn: Button, tech_id: String) -> void:
    # The hover area stops above the unlock icons, which keep their own tooltips and
    # need the mouse for scrolling.
    var carrier := WrappedTooltip.attach(btn, "")
    carrier.mouse_entered.connect(_on_tech_tooltip_mouse_entered.bind(tech_id))
    carrier.mouse_exited.connect(_on_tech_tooltip_mouse_exited.bind(tech_id))
    if btn.get_node_or_null("UnlockIconsScroll") != null:
        carrier.offset_bottom = - (UNLOCK_ICON_SIZE + UNLOCK_ICONS_MARGIN)

func _update_tech_tooltip(_btn: Button, tech_id: String) -> void:
    if tech_tooltip_panel.visible and _tech_tooltip_id == tech_id:
        _show_tech_tooltip(tech_id, get_viewport().get_mouse_position(), true)

func _tech_tooltip_text(tech_id: String) -> String:
    var tech_data := _get_tech_data(tech_id)
    if tech_data.is_empty():
        return ""
    var desc: String = str(tech_data.get("description", ""))
    if desc.is_empty():
        desc = tr("No description available.")
    var cost: int = CityData.get_tech_research_cost(tech_id)
    return _authored_text_bbcode(desc) + "\n" + _bbcode_escape(
            tr("Science: %d") % cost + _tech_state_text(tech_id))

func _authored_text_bbcode(value: String) -> String:
    var out := ""
    var cursor := 0
    for ref in _entity_refs.parse_refs(value):
        var start: int = ref["start"]
        var end: int = ref["end"]
        out += _bbcode_escape(value.substr(cursor, start - cursor))
        var collection := str(ref["collection"])
        var id := str(ref["id"])
        var resolved := _entity_ref_name(collection, id)
        if resolved.is_empty():
            out += _bbcode_escape(value.substr(start, end - start))
        else:
            var label := str(ref.get("label", ""))
            var link_text := label if not label.is_empty() else resolved
            out += "[url=%s:%s][color=%s][u]%s[/u][/color][/url]" % [
                    collection, id, UI_THEME.color("info").to_html(false),
                    _bbcode_escape(link_text)]
        cursor = end
    out += _bbcode_escape(value.substr(cursor))
    return out

func _entity_ref_name(collection: String, id: String) -> String:
    match collection:
        "resources":
            return GameData.get_product_name(id) if GameData.raw_resources.has(id) else ""
        "products":
            return GameData.get_product_name(id) if GameData.products.has(id) else ""
        "technologies":
            return str(_get_tech_data(id).get("name", ""))
        "buildings":
            return GameData.get_building_display_name(id) if not GameData.get_building_data(id).is_empty() else ""
        "improvements":
            return GameData.get_improvement_display_name(id) if GameData.improvements.has(id) else ""
        "professions":
            return GameData.get_profession_name(id) if GameData.professions.has(id) else ""
    return ""

# A bracket that belongs to the text, not to a tag: RichTextLabel has no backslash
# escape, the literal brackets are written as [lb] and [rb].
func _bbcode_escape(value: String) -> String:
    var out := ""
    for i in value.length():
        var ch := value[i]
        if ch == "[":
            out += "[lb]"
        elif ch == "]":
            out += "[rb]"
        else:
            out += ch
    return out

func _on_tech_tooltip_mouse_entered(tech_id: String) -> void:
    if _tech_tooltip_locked and _tech_tooltip_id != tech_id:
        _hide_tech_tooltip()
    _hovered_tooltip_tech_id = tech_id
    _tech_tooltip_hover_timer = 0.0
    _tech_tooltip_leave_timer = 0.0

func _on_tech_tooltip_mouse_exited(tech_id: String) -> void:
    if _hovered_tooltip_tech_id == tech_id:
        _hovered_tooltip_tech_id = ""

func _show_tech_tooltip(tech_id: String, mouse_pos: Vector2, keep_position: bool = false) -> void:
    if tech_tooltip_panel == null or tech_tooltip_label == null:
        return
    _hide_unlock_tooltip()
    var old_position := tech_tooltip_panel.position
    tech_tooltip_label.text = _tech_tooltip_text(tech_id)
    tech_tooltip_label.reset_size()
    var content_size := tech_tooltip_label.get_combined_minimum_size()
    var viewport_size := get_viewport_rect().size
    var panel_height := minf(content_size.y + 8.0, maxf(0.0, viewport_size.y - 8.0))
    tech_tooltip_panel.size = Vector2(content_size.x + 12.0, panel_height)
    var preserve_position := keep_position and tech_tooltip_panel.visible
    var pos := old_position if preserve_position else mouse_pos + Vector2(15, 15)
    if not preserve_position:
        if pos.x + tech_tooltip_panel.size.x > viewport_size.x:
            pos.x = mouse_pos.x - tech_tooltip_panel.size.x - 15.0
        if pos.y + tech_tooltip_panel.size.y > viewport_size.y:
            pos.y = mouse_pos.y - tech_tooltip_panel.size.y - 15.0
    pos.x = clampf(pos.x, 0.0, maxf(0.0, viewport_size.x - tech_tooltip_panel.size.x))
    pos.y = clampf(pos.y, 0.0, maxf(0.0, viewport_size.y - tech_tooltip_panel.size.y))
    tech_tooltip_panel.position = pos
    tech_tooltip_panel.show()
    _tech_tooltip_id = tech_id

func _hide_tech_tooltip() -> void:
    if tech_tooltip_panel != null:
        tech_tooltip_panel.hide()
    _tech_tooltip_id = ""
    _tech_tooltip_locked = false
    _tech_tooltip_hover_timer = 0.0
    _tech_tooltip_leave_timer = 0.0

func _on_tech_tooltip_meta_clicked(meta: Variant) -> void:
    var parts := str(meta).split(":", false, 1)
    if parts.size() == 2:
        encyclopedia_link_clicked.emit(parts[0], parts[1])

# The state of the technology, as it is shown at the end of the tooltip.
func _tech_state_text(tech_id: String) -> String:
    if tech_id in CityData.unlocked_technologies:
        return tr("\n\n[Researched]")
    if tech_id == CityData.current_research_tech_id:
        return tr("\n\n[Researching]")
    if CityData.get_banked_research_fraction(tech_id) > 0.0:
        return tr("\n\n[Partially researched]")
    if CityData.is_tech_available(tech_id):
        return ""
    if CityData.is_tech_era_allowed(tech_id):
        var prereq: String = CityData.get_tech_prerequisites_text(tech_id)
        if not prereq.is_empty():
            return tr("\n\n[Required: %s]") % prereq
        return ""
    # The prerequisites are met, but the era of the technology is above the current one.
    var era_idx: int = CityData.get_tech_era_index(tech_id)
    var era_name: String = ""
    if era_idx >= 0 and era_idx < GameData.eras.size():
        era_name = GameData.eras[era_idx].get("name", "")
    if era_name.is_empty():
        return tr("\n\n[Unavailable: requires advancing to the next era]")
    return tr("\n\n[Era: %s — advance to it first]") % era_name

func _find_progress_in_button(btn: Button) -> ProgressBar:
    for child in btn.get_children():
        if child is ProgressBar and child.name == "TechProgress":
            return child
    return null

func _style_button(btn: Button, is_unlocked: bool, is_current: bool, is_available: bool, tech_id: String = ""):
    # The styles depend on the state. All the styles inherit the common properties
    # (the border, the rounding), but differ in the background.
    var bg := UI_THEME.color("control_bg")
    var hover := UI_THEME.color("control_hover").darkened(0.15)
    var pressed := UI_THEME.color("control_bg").darkened(0.08)
    var font_col := UI_THEME.color("text_muted")
    # A locked technology fades by the same dim the inert rows of the trade screens use.
    var modulate_col := UI_THEME.color("row_dim")
    modulate_col.a = 0.9

    if is_unlocked:
        bg = UI_THEME.color("income").darkened(0.45)
        hover = UI_THEME.color("income").darkened(0.35)
        pressed = UI_THEME.color("income").darkened(0.5)
        font_col = UI_THEME.color("income").lightened(0.8)
        modulate_col = Color(1, 1, 1, 0.9)
    elif is_current:
        bg = UI_THEME.color("fill").darkened(0.4)
        hover = UI_THEME.color("fill").darkened(0.3)
        pressed = UI_THEME.color("fill").darkened(0.5)
        font_col = UI_THEME.color("fill").lightened(0.75)
        modulate_col = Color.WHITE
    elif is_available:
        bg = UI_THEME.color("control_hover").lightened(0.05)
        hover = UI_THEME.color("control_hover").lightened(0.2)
        pressed = UI_THEME.color("control_pressed").lightened(0.2)
        font_col = UI_THEME.color("text")
        modulate_col = Color.WHITE

    var style_normal := _make_button_stylebox(bg)
    var style_hover := _make_button_stylebox(hover)
    var style_pressed := _make_button_stylebox(pressed)
    var style_disabled := _make_button_stylebox(bg)

    btn.add_theme_stylebox_override("normal", style_normal)
    btn.add_theme_stylebox_override("hover", style_hover)
    btn.add_theme_stylebox_override("pressed", style_pressed)
    btn.add_theme_stylebox_override("disabled", style_disabled)
    btn.add_theme_color_override("font_color", font_col)
    # The caption is a child Label, not the button's own text, so the button's font
    # colour override does not reach it: on light palettes the theme's dark `text`
    # would sit on the darkened `income` surface of a researched technology.
    var label := _find_label_in_button(btn)
    if label != null and not label.get_theme_color("font_color").is_equal_approx(font_col):
        label.add_theme_color_override("font_color", font_col)
    btn.modulate = modulate_col
    
    # The highlighting of the frame for the related technologies on hover.
    if not tech_id.is_empty() and _related_techs.has(tech_id):
        var border_color := UI_THEME.color("info")
        style_normal.border_color = border_color
        style_hover.border_color = border_color
        style_pressed.border_color = border_color
        style_normal.set_border_width_all(3)
        style_hover.set_border_width_all(3)
        style_pressed.set_border_width_all(3)
        btn.add_theme_stylebox_override("normal", style_normal)
        btn.add_theme_stylebox_override("hover", style_hover)
        btn.add_theme_stylebox_override("pressed", style_pressed)
        btn.add_theme_stylebox_override("disabled", style_disabled)
    
    # All the buttons remain clickable — the correctness of the start of the research
    # is checked by CityData.start_research() and it emits research_error in case of
    # a conflict (another one is already going, the requirements are not met, and so on).
    btn.disabled = false

func _make_button_stylebox(bg_color: Color, border_width: int = 1) -> StyleBoxFlat:
    var s := StyleBoxFlat.new()
    s.bg_color = bg_color
    s.set_border_width_all(border_width)
    s.border_color = UI_THEME.color("panel_bg").darkened(0.4)
    s.set_corner_radius_all(int(UI_THEME.metric("panel_radius")))
    return s

func refresh():
    # The tree is updated in place as long as its structure is the same: a research changes
    # the state of the buttons, not the tree itself. A rebuild is needed when the structure
    # changes — the static data of the technologies (invalidate_layout_cache), the pictures
    # or the palette of the interface (request_rebuild), and the fame of the city, which
    # opens the premium recipes and therefore changes the row of the icons on the buttons.
    if _rebuild_required or _unlock_signature != _current_unlock_signature():
        rebuild()
    else:
        update_values()

func update_values():
    # A light update: only the styles/tooltips/progress.
    _update_states()
    _refresh_era_requirements()
    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_redraw()
    _update_status_label()
    _clear_finished_selection()
    if not _fonts_adjusted:
        _adjust_fonts.call_deferred()

# A finished research clears the selection of the technology that just became researched —
# its dependency arrows were only relevant while it was being planned.
func _clear_finished_selection() -> void:
    if _selected_tech_id.is_empty():
        return
    if _selected_tech_id in CityData.unlocked_technologies:
        _set_selected("")

# The signature of the recipes that the fame of the city has granted. The row of the small
# icons at the bottom of a button is built only at the rebuild, and the fame is the only
# thing in it that changes during a game: the rest comes from the static data (a change of
# it invalidates the layout) and from the pictures (a change of them asks for a rebuild).
func _current_unlock_signature() -> String:
    var parts: Array = []
    for craft in GameData.crafts:
        var tech_id: String = craft.get("unlock_tech", "")
        if tech_id.is_empty():
            continue
        if not CityData.is_craft_fame_granted(craft):
            continue
        parts.append("%s:%s" % [tech_id, craft.get("id", "")])
    parts.sort()
    return ",".join(parts)

func update_progress():
    # A light update: only the label of the current research and the counters of the era
    # requirements, which grow with the production of the city.
    _update_status_label()
    _refresh_era_requirements()
    # The science tooltip is alive: while the cursor is on the label, the contents are updated every
    # tick (the breakdown is reassembled from the cache CityData.science_breakdown).
    if science_tooltip_panel != null and science_tooltip_panel.visible:
        _rebuild_science_tooltip()
        _position_science_tooltip()

func _update_status_label():
    if current_label == null:
        return
    # The rate of the science of the city — a direct sum of the sources: the base + the contribution of the working
    # science buildings (it is visible only here, on the "Technologies" tab). There is no pool of science:
    # this same rate is directly credited to the progress of the research
    # (CityData.tick_research_science_continuous).
    if science_pool_label != null and is_instance_valid(science_pool_label):
        science_pool_label.text = tr("Science: %.1f/sec") % CityData.get_science_rate_per_sec()
    if CityData.current_research_tech_id != "":
        var tech_data = _get_tech_data(CityData.current_research_tech_id)
        if not tech_data.is_empty():
            var collected: float = CityData.get_research_science_collected()
            var cost: int = CityData.current_research_science_cost
            current_label.text = tr("Researching: %s (science: %.0f/%d)") % [tech_data["name"], collected, cost]
            return
        current_label.text = tr("Researching: ???")
    else:
        current_label.text = tr("No current research")
func _on_tech_pressed(tech_id: String):
    # A click selects the technology: a repeated click on the same one clears the
    # selection. Selecting does not start the research — a separate button does.
    if _suppress_click:
        return
    _set_selected(tech_id if _selected_tech_id != tech_id else "")

func _set_selected(tech_id: String):
    if _selected_tech_id == tech_id:
        return
    if tech_id != _focus_pulse_tech_id:
        _clear_focus_pulse()
    _selected_tech_id = tech_id
    if tech_id.is_empty():
        _related_techs.clear()
    else:
        _update_related_techs(tech_id)
    _apply_highlight()
    selection_changed.emit(tech_id)

func _update_related_techs(tech_id: String):
    # Only the direct predecessors and the direct children are highlighted and get
    # arrows — the whole chain is not assembled.
    _related_techs.clear()
    _related_techs[tech_id] = true # the technology itself is also highlighted
    _ensure_relations_maps()
    if _parents_map.has(tech_id):
        for parent_id in _parents_map[tech_id]:
            _related_techs[parent_id] = true
    if _children_map.has(tech_id):
        for child_id in _children_map[tech_id]:
            _related_techs[child_id] = true

func _apply_highlight():
    # Updates the styles of the buttons and redraws the arrows.
    _update_states()
    if is_instance_valid(_arrows_layer):
        _arrows_layer.queue_redraw()

func get_selected_tech_id() -> String:
    return _selected_tech_id

func request_research_selected() -> void:
    if _selected_tech_id.is_empty():
        return
    emit_signal("research_requested", _selected_tech_id)

func _is_over_tech_button(pos: Vector2) -> bool:
    for entry in _tech_nodes.values():
        if (entry["button"] as Button).get_global_rect().has_point(pos):
            return true
    return false

func _on_arrows_draw():
    # We draw the vertical line-separators between the eras and the arrows
    # of the dependencies. The coordinates are counted in the system of _arrows_layer (== _inner).
    if _arrows_layer == null:
        return

    # --- The vertical lines between the eras (they are drawn ALWAYS, not only on hover) ---
    # The line is drawn along the right edge of each group of the eras, except for the last one
    # (there is no next era to the right of it). It stretches from the top to the bottom of the tree.
    for i in range(_era_groups.size() - 1):
        var group = _era_groups[i]
        var x: float = group["x_boundary"]
        var y_top: float = 0.0
        var y_bottom: float = _content.size.y
        _arrows_layer.draw_line(
            Vector2(x, y_top),
            Vector2(x, y_bottom),
            UI_THEME.color("hairline"),
            ERA_LINE_WIDTH
        )

    # We show the arrows only while a technology is selected.
    if _selected_tech_id.is_empty():
        return

    var color_hover := UI_THEME.color("info") # a bright accent for the highlighted relations

    # The dependency maps "parent -> [children]" / "child -> [parents]". Built once and
    # reused on every redraw; invalidated when the static tech data changes.
    _ensure_relations_maps()

    var line_width := 2.0 * _zoom
    # All the direct relations are drawn, whether the buttons fit in the window or
    # not — the viewport clips the parts that lie outside it.
    var edges: Array = []
    for parent_id in _children_map:
        if not _tech_nodes.has(parent_id) or not _related_techs.has(parent_id):
            continue
        var parent_entry = _tech_nodes[parent_id]
        var parent_col: Control = _columns[parent_entry["column"]]
        var parent_btn: Button = parent_entry["button"]
        # The right edge of the button of the parent (in the coordinates of _inner)
        var parent_right: Vector2 = parent_col.position + Vector2(
            parent_btn.position.x + parent_btn.size.x,
            parent_btn.position.y + parent_btn.size.y * 0.5
        )
        for child_id in _children_map[parent_id]:
            if not _tech_nodes.has(child_id) or not _related_techs.has(child_id):
                continue
            var child_entry = _tech_nodes[child_id]
            var child_col: Control = _columns[child_entry["column"]]
            var child_btn: Button = child_entry["button"]
            # The left edge of the button of the child
            var child_left: Vector2 = child_col.position + Vector2(
                child_btn.position.x,
                child_btn.position.y + child_btn.size.y * 0.5
            )
            edges.append({
                "child_id": child_id,
                "parent_right": parent_right,
                "child_left": child_left,
                "parent_col": parent_entry["column"],
                "child_col": child_entry["column"],
                "entry_index": 0,
            })

    var plans: Array = []
    var used_lanes: Dictionary = {}
    var drawn_paths: Array = []
    for edge in edges:
        var path: PackedVector2Array = _build_arrow_path(
            edge["parent_right"], edge["child_left"],
            edge["parent_col"], edge["child_col"], used_lanes, drawn_paths
        )
        drawn_paths.append(path)
        plans.append({
            "edge": edge,
            "path": path,
            "full_path": path,
            "approach_y": _approach_y(path, edge["child_col"] - edge["parent_col"]),
            "merged": false,
            "entry_y": edge["child_left"].y,
        })

    _merge_shared_routes(plans)
    _assign_entry_indices(plans)

    for plan in plans:
        var path: PackedVector2Array = plan["path"]
        if path.size() < 2:
            continue
        if not plan["merged"]:
            var entry_y: float = plan["entry_y"]
            path[path.size() - 1] = Vector2(path[path.size() - 1].x, entry_y)
            path[path.size() - 2] = Vector2(path[path.size() - 2].x, entry_y)
        _arrows_layer.draw_polyline(path, color_hover, line_width, true)
        if not plan["merged"]:
            _draw_arrow_head(
                Vector2(plan["edge"]["child_left"].x, plan["entry_y"]),
                Vector2(-1.0, 0.0), color_hover, line_width
            )

    _draw_focus_pulse()

func _draw_focus_pulse() -> void:
    if _focus_pulse_tech_id.is_empty() or _arrows_layer == null:
        return
    if not _tech_nodes.has(_focus_pulse_tech_id):
        return
    var entry: Dictionary = _tech_nodes[_focus_pulse_tech_id]
    var btn: Button = entry["button"]
    var col: int = int(entry["column"])
    if btn == null or not is_instance_valid(btn) or col < 0 or col >= _columns.size():
        return
    var col_container: Control = _columns[col]
    if col_container == null or not is_instance_valid(col_container):
        return
    var base_rect := Rect2(col_container.position + btn.position, btn.size)
    var info: Color = UI_THEME.color("info")
    var base_radius: int = int(UI_THEME.metric("panel_radius"))
    if _focus_pulse_style == null:
        _focus_pulse_style = StyleBoxFlat.new()
        _focus_pulse_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
    # Two rings offset by half a period: a new ring starts as the previous one fades.
    for i in range(2):
        var local_time: float = _focus_pulse_elapsed - float(i) * FOCUS_PULSE_PERIOD * 0.5
        if local_time < 0.0:
            continue
        var phase: float = fposmod(local_time, FOCUS_PULSE_PERIOD) / FOCUS_PULSE_PERIOD
        var grow: float = FOCUS_PULSE_GROW * phase
        var alpha: float = (1.0 - phase) * (1.0 - phase) * 0.9
        if alpha <= 0.01:
            continue
        _focus_pulse_style.border_color = Color(info.r, info.g, info.b, alpha)
        _focus_pulse_style.set_border_width_all(FOCUS_PULSE_WIDTH)
        _focus_pulse_style.set_corner_radius_all(base_radius + int(round(grow)))
        _arrows_layer.draw_style_box(_focus_pulse_style, base_rect.grow(grow))

func _merge_shared_routes(plans: Array) -> void:
    # When an arrow repeats the route of an earlier one to the same button, it stops
    # where they meet; the shared route keeps a single arrowhead at the button.
    for i in range(plans.size()):
        var plan: Dictionary = plans[i]
        var best_len: int = 0
        for j in range(i):
            var earlier: Dictionary = plans[j]
            if earlier["edge"]["child_id"] != plan["edge"]["child_id"]:
                continue
            var same: int = _common_suffix_len(earlier["full_path"], plan["full_path"])
            if same >= 2 and same > best_len:
                best_len = same
        if best_len == 0:
            continue
        plan["merged"] = true
        var trimmed: PackedVector2Array = PackedVector2Array()
        var keep: int = plan["full_path"].size() - best_len + 1
        for k in range(max(0, keep)):
            trimmed.append(plan["full_path"][k])
        plan["path"] = trimmed

func _visible_tree_rect() -> Rect2:
    # The part of the content the player can see, in the coordinates of the arrows.
    # The top of the viewport is covered by the pinned band of the era headings.
    if _scroll == null or _content == null:
        return Rect2()
    var k: float = maxf(_content.scale.x, 0.001)
    var origin: Vector2 = (Vector2(_scroll.scroll_horizontal, _scroll.scroll_vertical) - _content.position) / k
    origin.y += ERA_LABEL_HEIGHT
    var size: Vector2 = _scroll.size / k
    var vbar := _scroll.get_v_scroll_bar()
    if vbar != null and vbar.visible:
        size.x -= vbar.size.x / k
    var hbar := _scroll.get_h_scroll_bar()
    if hbar != null and hbar.visible:
        size.y -= hbar.size.y / k
    return Rect2(origin, Vector2(maxf(0.0, size.x), maxf(0.0, size.y)))

func _tech_is_visible(entry: Dictionary, rect: Rect2) -> bool:
    var col: Control = _columns[entry["column"]]
    var btn: Button = entry["button"]
    return rect.intersects(Rect2(col.position + btn.position, btn.size))

func _common_suffix_len(a: PackedVector2Array, b: PackedVector2Array) -> int:
    # How many trailing points of b coincide with the tail of a. Two or more points
    # mean that the arrows share a whole segment rather than just an endpoint.
    var same: int = 0
    while same < a.size() and same < b.size():
        var pa: Vector2 = a[a.size() - 1 - same]
        var pb: Vector2 = b[b.size() - 1 - same]
        if absf(pa.x - pb.x) > 0.001 or absf(pa.y - pb.y) > 0.001:
            break
        same += 1
    return same

func _approach_y(path: PackedVector2Array, span: int) -> float:
    # The Y of the run before the final turn into the button. A neighbouring-column
    # arrow approaches at the entry itself, so all such arrows share the same Y.
    if span <= 1 or path.size() < 3:
        return path[path.size() - 1].y
    var before_entry: int = path.size() - 2
    var before_turn: int = path.size() - 3
    if absf(path[before_turn].x - path[before_entry].x) < 0.001:
        return path[before_turn].y
    return path[before_entry].y

func _assign_entry_indices(plans: Array) -> void:
    # Gives the upper incoming arrow the upper entry point of its button. Without this
    # the arrows keep the order of the dependency data and swap at the button edge.
    var grouped: Dictionary = {}
    for i in range(plans.size()):
        if plans[i]["merged"]:
            continue
        var child_id: String = plans[i]["edge"]["child_id"]
        if not grouped.has(child_id):
            grouped[child_id] = []
        grouped[child_id].append(i)
    for child_id in grouped:
        var group: Array = grouped[child_id]
        if group.size() <= 1:
            var only: Dictionary = plans[group[0]]
            only["edge"]["entry_index"] = 0
            only["entry_y"] = only["edge"]["child_left"].y
            continue
        for i in range(1, group.size()):
            var value: int = group[i]
            var j: int = i - 1
            while j >= 0 and plans[group[j]]["approach_y"] > plans[value]["approach_y"]:
                group[j + 1] = group[j]
                j -= 1
            group[j + 1] = value
        for i in range(group.size()):
            var plan: Dictionary = plans[group[i]]
            plan["edge"]["entry_index"] = i
            plan["entry_y"] = _arrow_entry_y(plan["edge"]["child_left"].y, i, group.size())

func _arrow_entry_y(center_y: float, index: int, total: int) -> float:
    # Spread the arrows that enter the same button along its edge, keeping the first
    # and the last one inside the button.
    if total <= 1:
        return center_y
    var spacing: float = minf(16.0 * _zoom, (BUTTON_HEIGHT - 16.0 * _zoom) / float(total - 1))
    return center_y + (float(index) - float(total - 1) * 0.5) * spacing

func _draw_arrow_head(pos: Vector2, dir: Vector2, color: Color, _line_width: float):
    # A small triangle-arrow at the end of the line.
    var head_size := 8.0 * _zoom
    var perp := Vector2(-dir.y, dir.x) * head_size * 0.5
    var base: Vector2 = pos + dir * head_size
    var p1: Vector2 = base + perp
    var p2: Vector2 = base - perp
    var points := PackedVector2Array([pos, p1, p2])
    _arrows_layer.draw_colored_polygon(points, color)

func _column_gap_x(c: int) -> float:
    # The X-coordinate of the middle of the gap between the column c and c+1 (in the coordinates of _inner).
    # The gap is empty — the vertical segments of the arrows are drawn exactly here,
    # so as not to intersect the buttons of the neighbouring columns.
    return COL_PADDING + c * (BUTTON_WIDTH + COL_GAP) + BUTTON_WIDTH + COL_GAP * 0.5

func _find_free_y_between(parent_col: int, child_col: int, target_y: float) -> float:
    # The Y closest to target_y that is free of buttons in every intermediate column,
    # or -1 if there is no such level. Used as the fallback when a per-column route
    # cannot be built.
    var occupied: Array = [] # [y_start, y_end] of the occupied intervals
    for c in range(parent_col + 1, child_col):
        occupied.append_array(_occupied_y_by_column.get(c, []))
    if occupied.is_empty():
        # There are no intermediate columns — any Y is free.
        return target_y
    return _nearest_free_y(occupied, target_y)

func _build_free_lanes(occupied: Array) -> Array:
    # The usable Y ranges of the gaps between the buttons of a column (or a set of columns).
    # The era-heading strip and the bottom indent are outside the columns and are not lanes.
    var lanes: Array = []
    var margin: float = 4.0 * _zoom
    var top: float = _col_y()
    var bottom: float = _content.size.y - COL_PADDING
    var sorted: Array = occupied.duplicate() # the cache keeps its own order
    sorted.sort()
    var cursor: float = top
    for interval in sorted:
        if interval[0] - cursor > margin * 2.0:
            lanes.append([cursor + margin, interval[0] - margin])
        cursor = max(cursor, interval[1])
    if bottom - cursor > margin * 2.0:
        lanes.append([cursor + margin, bottom - margin])
    return lanes

func _free_y_in_column(col: int, target_y: float, used_lanes: Dictionary) -> float:
    return _choose_crossing_y(col, target_y, -1.0, used_lanes, [])

func _vertical_crossings(x: float, y1: float, y2: float, drawn_paths: Array) -> int:
    # How many already drawn segments the vertical move from y1 to y2 would cross.
    var low: float = minf(y1, y2)
    var high: float = maxf(y1, y2)
    var hits: int = 0
    for path in drawn_paths:
        for i in range(1, path.size()):
            var a: Vector2 = path[i - 1]
            var b: Vector2 = path[i]
            if absf(a.x - b.x) < 0.001:
                if absf(a.x - x) < 0.001 and maxf(a.y, b.y) >= low and minf(a.y, b.y) <= high:
                    hits += 1
            elif (a.x <= x and x <= b.x) or (b.x <= x and x <= a.x):
                var t: float = (x - a.x) / (b.x - a.x)
                var y: float = a.y + (b.y - a.y) * t
                if y >= low and y <= high:
                    hits += 1
    return hits

func _choose_crossing_y(col: int, current_y: float, gap_x: float, used_lanes: Dictionary, drawn_paths: Array) -> float:
    # Reserves one lane of this column for the arrow. The lane is chosen by the smallest
    # number of crossings with the arrows drawn earlier, then by the shortest vertical
    # move from the current Y. a gap_x of -1 disables the crossing check.
    var lanes: Array = _arrow_lanes_by_column.get(col, [])
    if lanes.is_empty():
        return current_y
    var used: Dictionary = used_lanes.get(col, {})
    if not used_lanes.has(col):
        used_lanes[col] = used

    var best_y: float = -1.0
    var best_hits: int = -1
    var best_dist: float = INF
    var best_count: int = 0
    var best_index: int = -1
    for i in range(lanes.size()):
        var count: int = int(used.get(i, 0))
        var y: float = clampf(current_y, lanes[i][0], lanes[i][1])
        var hits: int = 0
        if gap_x >= 0.0:
            hits = _vertical_crossings(gap_x, current_y, y, drawn_paths)
        var dist: float = absf(y - current_y)
        if best_index < 0 or hits < best_hits or (hits == best_hits and count < best_count) \
                or (hits == best_hits and count == best_count and dist < best_dist):
            best_hits = hits
            best_count = count
            best_dist = dist
            best_y = y
            best_index = i
    if best_index < 0:
        return current_y

    used[best_index] = best_count + 1
    if best_count > 0:
        # Every lane is taken: share the least used one with a small offset. The offset
        # goes towards the side of the lane that still has room.
        var lane: Array = lanes[best_index]
        var step: float = 3.0 * _zoom * ceilf(best_count * 0.5)
        var up: float = minf(best_y + step, lane[1])
        var down: float = maxf(best_y - step, lane[0])
        var can_up: bool = up > best_y + 0.001
        var can_down: bool = down < best_y - 0.001
        if can_up and can_down:
            best_y = up if best_count % 2 == 1 else down
        elif can_up:
            best_y = up
        elif can_down:
            best_y = down
    return best_y

func _lane_for_y(col: int, y: float, used_lanes: Dictionary) -> int:
    # An unused lane of this column that already contains y. Reusing it lets the arrow
    # go straight through the column instead of adding a bend at the column gap.
    var lanes: Array = _arrow_lanes_by_column.get(col, [])
    var used: Dictionary = used_lanes.get(col, {})
    for i in range(lanes.size()):
        if not used.has(i) and y >= lanes[i][0] and y <= lanes[i][1]:
            return i
    return -1

func _nearest_free_y(occupied: Array, target_y: float) -> float:
    # The point closest to target_y inside one of the free gaps. It uses the nearest
    # point of the gap, not its middle, so a tall empty area above the buttons does not
    # pull an arrow far from both of its ends.
    var lanes: Array = _build_free_lanes(occupied)
    var best_y: float = -1.0
    var best_dist: float = INF
    for lane in lanes:
        var y: float = clampf(target_y, lane[0], lane[1])
        var dist: float = absf(y - target_y)
        if dist < best_dist:
            best_dist = dist
            best_y = y
    return best_y

func _simple_arrow_zigzag(parent_right: Vector2, child_left: Vector2) -> PackedVector2Array:
    var mid_x: float = (parent_right.x + child_left.x) * 0.5
    return PackedVector2Array([
        parent_right,
        Vector2(mid_x, parent_right.y),
        Vector2(mid_x, child_left.y),
        child_left,
    ])

func _simplify_arrow_path(points: PackedVector2Array) -> PackedVector2Array:
    # Drops the points that lie on a straight run: only the turns of the polyline remain.
    if points.size() < 3:
        return points
    var result := PackedVector2Array([points[0]])
    for i in range(1, points.size() - 1):
        var prev: Vector2 = result[result.size() - 1]
        var cur: Vector2 = points[i]
        var next: Vector2 = points[i + 1]
        var turn: float = (cur.x - prev.x) * (next.y - cur.y) - (cur.y - prev.y) * (next.x - cur.x)
        if absf(turn) > 0.001:
            result.append(cur)
    result.append(points[points.size() - 1])
    return result

func _build_arrow_path(parent_right: Vector2, child_left: Vector2, parent_col: int, child_col: int, used_lanes: Dictionary, drawn_paths: Array) -> PackedVector2Array:
    # Builds the polyline of the arrow from the right edge of the parent to the left edge of the child.
    #
    # For neighbouring columns — a simple zigzag: its vertical segment lies in the empty
    # gap between the columns.
    #
    # For distant columns the vertical segments lie in the gaps between the columns, and every
    # horizontal segment crosses one intermediate column at a Y free of its buttons. Choosing
    # that Y per column keeps the line near the straight path between the ends instead of
    # lifting it above the whole block of buttons.
    var span: int = child_col - parent_col
    if span <= 1:
        return _simple_arrow_zigzag(parent_right, child_left)

    var points := PackedVector2Array([parent_right])
    for i in range(span):
        var gap_x: float = _column_gap_x(parent_col + i)
        points.append(Vector2(gap_x, points[points.size() - 1].y))
        if i + 1 < span:
            var cross_col: int = parent_col + i + 1
            var current_y: float = points[points.size() - 1].y
            var kept_lane: int = _lane_for_y(cross_col, current_y, used_lanes)
            var free_y: float
            if kept_lane >= 0:
                # The previous lane is free here too: keep it and go straight on.
                var used: Dictionary = used_lanes.get(cross_col, {})
                if not used_lanes.has(cross_col):
                    used_lanes[cross_col] = used
                used[kept_lane] = int(used.get(kept_lane, 0)) + 1
                free_y = current_y
            else:
                # Move to the closest free lane that does not cross an arrow drawn earlier.
                free_y = _choose_crossing_y(cross_col, current_y, gap_x, used_lanes, drawn_paths)
            if free_y < 0.0:
                # No free level in a column — a single corridor across all the columns.
                var target_y: float = (parent_right.y + child_left.y) * 0.5
                var corridor_y: float = _find_free_y_between(parent_col, child_col, target_y)
                if corridor_y < 0.0:
                    return _simple_arrow_zigzag(parent_right, child_left)
                var first_gap_x: float = _column_gap_x(parent_col)
                var last_gap_x: float = _column_gap_x(child_col - 1)
                return PackedVector2Array([
                    parent_right,
                    Vector2(first_gap_x, parent_right.y),
                    Vector2(first_gap_x, corridor_y),
                    Vector2(last_gap_x, corridor_y),
                    Vector2(last_gap_x, child_left.y),
                    child_left,
                ])
            points.append(Vector2(gap_x, free_y))
    points.append(Vector2(points[points.size() - 1].x, child_left.y))
    points.append(child_left)
    return _simplify_arrow_path(points)

func _process_tech_tooltip(delta: float) -> void:
    if not is_visible_in_tree():
        _hide_tech_tooltip()
        _hide_unlock_tooltip()
        _cancel_unlock_long_tap()
        _hovered_tooltip_tech_id = ""
        return
    var mouse_pos := get_viewport().get_mouse_position()
    var over_panel := tech_tooltip_panel.visible and tech_tooltip_panel.get_global_rect().has_point(mouse_pos)
    if not _hovered_tooltip_tech_id.is_empty() or over_panel:
        _tech_tooltip_leave_timer = 0.0
        if not _tech_tooltip_locked and not _hovered_tooltip_tech_id.is_empty():
            _tech_tooltip_hover_timer += delta
            if _tech_tooltip_hover_timer >= TECH_TOOLTIP_DELAY:
                _show_tech_tooltip(_hovered_tooltip_tech_id, mouse_pos)
                _tech_tooltip_locked = true
        return
    if _tech_tooltip_locked:
        _tech_tooltip_leave_timer += delta
        if _tech_tooltip_leave_timer >= TECH_TOOLTIP_LEAVE_GRACE:
            _hide_tech_tooltip()
    else:
        _tech_tooltip_hover_timer = 0.0

func _process(_delta: float) -> void:
    _process_tech_tooltip(_delta)
    _process_unlock_long_tap(_delta)
    _process_focus_animation(_delta)

    # ScrollContainer has no per-pixel scroll signal, so the pinned headings follow the
    # scroll from the frame tick. The city UI keeps processing during the active pause.
    _update_era_header()

    # The arrows depend on the visible part of the tree: scrolling the window changes
    # which relations are drawn, and ScrollContainer has no per-pixel scroll signal.
    if _selected_tech_id != "" and is_instance_valid(_arrows_layer) and _scroll != null:
        var view := Vector3(_scroll.scroll_horizontal, _scroll.scroll_vertical, _content.scale.x)
        if not view.is_equal_approx(_last_arrow_view):
            _last_arrow_view = view
            _arrows_layer.queue_redraw()

    # The zoom of the tree approaches its target smoothly, as the zoom of the map does.
    _process_zoom(_delta)

    # The per-frame update of the progress bar on the button of the current technology:
    # research_progress grows continuously (tick_research_science_continuous),
    # and _update_states is called only on the ticks/events — without this the bar
    # jerked and lagged behind the actual progress.
    if not is_visible_in_tree():
        return
    if CityData.current_research_tech_id == "":
        return
    var entry = _tech_nodes.get(CityData.current_research_tech_id)
    if entry == null:
        return
    var progress: ProgressBar = _find_progress_in_button(entry["button"])
    if progress != null and progress.visible:
        progress.value = CityData.research_progress * 100.0

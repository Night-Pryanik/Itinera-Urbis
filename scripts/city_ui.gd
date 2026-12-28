# city_ui.gd
extends Control

# The shared UI helpers. The static members (the highlight of the active button of a toggle
# group) are used directly; the instance is created in _ready.
const UiHelpers = preload("res://scripts/ui_helpers.gd")

# The tabs (panels)
@onready var resources_panel = $ContentPanel/ResourcesPanel
@onready var buildings_panel = $ContentPanel/BuildingsPanel
@onready var trade_panel = $ContentPanel/TradePanel
@onready var technologies_panel = $ContentPanel/TechnologiesPanel
@onready var effects_panel = $ContentPanel/EffectsPanel
@onready var specialization_panel = $ContentPanel/SpecializationPanel
@onready var challenges_panel = $ContentPanel/ChallengesPanel
@onready var encyclopedia_panel = $ContentPanel/EncyclopediaPanel

# The tab buttons
@onready var resources_tab_button = $TabBarPanel/TabBar/ResourcesTabButton
@onready var management_button = $TabBarPanel/TabBar/ManagementTabButton
var management_panel := preload("res://scripts/management_tab.gd").new()
@onready var buildings_tab_button = $TabBarPanel/TabBar/BuildingsTabButton
@onready var trade_tab_button = $TabBarPanel/TabBar/TradeTabButton
@onready var technologies_tab_button = $TabBarPanel/TabBar/TechnologiesTabButton
@onready var effects_tab_button = $TabBarPanel/TabBar/EffectsTabButton
@onready var specialization_tab_button = $TabBarPanel/TabBar/ReputationSpecializationButton
# The button of a section added before its screen exists reports that in the bottom strip.
# No button uses this path now; the list is kept for the next screens of this kind.
@onready var era_challenges_button = $TabBarPanel/TabBar/EraChallengesButton
@onready var reputation_specialization_button = $TabBarPanel/TabBar/ReputationSpecializationButton
@onready var encyclopedia_button = $TabBarPanel/TabBar/EncyclopediaButton
@onready var close_button_top = $CloseButtonTop
@onready var start_research_button = $ContentPanel/TechnologiesPanel/StartResearchButton
@onready var tech_search_field = $ContentPanel/TechnologiesPanel/TechSearchField

# The top bar
# TopFoodLabel — an HBox container with three icon+value segments (food, population,
# treasury) separated by vertical rules, like the status bar over the map. The icons
# come from IconRegistry so tileset overrides reach them too. The treasury value has
# its own hover: it shows the breakdown by the sources of income/expense.
const TOP_FOOD_ICON := "bread.png"
const TOP_POPULATION_ICON := "population.png"
const TOP_TREASURY_ICON := "coin_stack.png"

@onready var top_food_label = $TabBarPanel/TopFoodLabel
@onready var top_food_icon = $TabBarPanel/TopFoodLabel/FoodIcon
@onready var top_food_value_label = $TabBarPanel/TopFoodLabel/FoodLabel
@onready var top_pop_icon = $TabBarPanel/TopFoodLabel/PopIcon
@onready var top_pop_value_label = $TabBarPanel/TopFoodLabel/PopLabel
@onready var top_treasury_icon = $TabBarPanel/TopFoodLabel/TreasuryIcon
@onready var top_treasury_value_label = $TabBarPanel/TopFoodLabel/TreasuryLabel
@onready var message_label = $BottomPanel/MessageLabel

# The hover state on the treasury segment in the top bar of the city. The snapshot of the sources
# of income/expense is updated once per resource era through _refresh_light, so that
# the "/sec" counter does not flicker every tick.
var _treasury_display_epoch: int = -1
# The cache of the treasury value shown in TopFoodLabel and in the breakdown tooltip.
# Both consumers are REQUIRED to show the same value: CityData.treasury
# changes on every consumption tick, and TopFoodLabel is updated with the interval
# from the settings (see _refresh_light). The cache is updated in _update_food_label
# (next to the write to TopFoodLabel); the tooltip reads the cache, not CityData directly.
var _displayed_treasury: int = 0

var active_tab = "resources"
var tab_buttons = []
var stub_buttons = []

var ui_helpers: Node
var worker_manager: Node # it is passed from main_map (see set_worker_manager)
var resources_tab: Node
var buildings_tab: Node
var tech_tree: Control
var trade_tab: Node
# The right column of the tab "Trade" — trade with map towns and remote partners
# (see external_trade_tab.gd).
var external_trade_tab: Node
# The tab "Effects" — what acts on the city right now (see effects_tab.gd).
var effects_tab: Node
# The tab "Specialization" — the branches of the city and their bonuses (see specialization_tab.gd).
var specialization_tab: Node
# The tab "Challenges" — the fame of a good and the tasks of the era (see challenges_tab.gd).
var challenges_tab: Node
# The tab "Encyclopedia" — the sections of the entities of the game (see encyclopedia_tab.gd).
var encyclopedia_tab: Node
# The map itself: the foreign trade column reads the towns discovered by the player
# from it (see set_map).
var main_map: Node = null

var data_cache: Dictionary = {}

# The last "era" of the resource display (see CityData.resource_display_interval):
# the values of the "Resources" tab and of the top row of the city are updated only when
# the era has changed, and not every tick. The event-driven paths (refresh on opening,
# refresh_light on a change of the assignments, update_food_label on the food toggle)
# are updated instantly and synchronise the era.
var _display_epoch: int = -1

# The tracking of the structural changes for a light refresh (a tick)
var _cached_built_count: int = -1
var _cached_research_id: String = ""

# The tooltips (timers)
var food_hover_timer: float = 0.0
var build_hover_timer: float = 0.0
var building_detail_hover_timer: float = 0.0
var building_detail_leave_timer: float = 0.0
var building_detail_locked: bool = false
var building_detail_locked_id: String = ""
var building_detail_delay: float = 0.5
# The hover timer for the treasury breakdown tooltip (see _process).
var treasury_hover_timer: float = 0.0
# The grace timer on leaving the label/the treasury tooltip — protects against
# the flickering when moving the cursor from the label to the tooltip and back (as in the tooltip
# of the building details, see BUILDING_DETAIL_LEAVE_GRACE).
var treasury_hover_leave_timer: float = 0.0
# The "stuck" treasury breakdown tooltip: the player held the cursor on the label for the delay
# (building_detail_delay) — the panel is fixed in place, and the cursor can be
# moved to the tooltip itself. It is removed by the grace timer of leaving (an analogue
# of building_detail_locked in the tooltip of the building details).
var treasury_locked: bool = false
const TOOLTIP_DELAY: float = 0.5
const BUILDING_DETAIL_LEAVE_GRACE: float = 0.35

signal build_requested(building_id: String)
signal research_requested(tech_id: String)
signal closed()
# The "Local trade partners" section asked to show a town on the map: the city interface is closed,
# the map is centered on the town and the town window is opened (main_map._on_town_focus_requested).
signal town_focus_requested(row: int, col: int)

var building_panel

# The cache of the reference to BuildManager for connecting the signals of the construction completion
var _cached_build_manager = null

func set_building_detail_delay(value: float):
    building_detail_delay = maxf(0.0, value)

# Passes WorkerManager (from main_map) into the city tabs: the
# "Resources" tab needs it to compute the planned consumption (the tooltip of the resources
# and the dynamics with the "≈" marker, see resources_tab.gd).
func set_worker_manager(wm: Node):
    worker_manager = wm
    if resources_tab != null:
        resources_tab.set_worker_manager(wm)
    # The "Trade" tab needs WorkerManager for the cards of the internal
    # trade: it computes who consumes how much (the professions +
    # the pseudo-profession "All citizens").
    if trade_tab != null:
        trade_tab.set_worker_manager(wm)

# The reference to the map, passed from main_map (as worker_manager): the "Trade" tab needs it
# for the external column — the list of the towns discovered by the player, their distance from
# the city and the jump to a town (see external_trade_tab.gd).
func set_map(map_node: Node):
    main_map = map_node
    if external_trade_tab != null:
        external_trade_tab.set_map(map_node)
    if challenges_tab != null:
        challenges_tab.set_map(map_node)

func _ready():
    # We load the modules
    ui_helpers = UiHelpers.new()
    ui_helpers.setup(self, message_label)
    add_child(ui_helpers)

    # The icons of the tab buttons (the top left corner) and the layout of the panels over the whole
    # width of the window. CityUi has anchors_preset=0 and the size 0×0 (as in
    # the original scene), therefore the panels are positioned manually, and when
    # the window size changes the layout is recalculated from scratch.
    _setup_tab_bar_icons()
    _setup_top_bar_icons()
    _setup_buildings_header_icon()
    _layout_ui()
    get_viewport().size_changed.connect(_layout_ui)
    IconRegistry.overrides_changed.connect(_on_icons_changed)

    management_panel.name = "ManagementPanel"
    management_panel.hide()
    $ContentPanel.add_child(management_panel)
    management_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    management_panel.tech_focus_requested.connect(show_technology)
    resources_tab = load("res://scripts/resources_tab.gd").new()
    resources_tab.setup($ContentPanel/ResourcesPanel, ui_helpers)
    add_child(resources_tab)

    buildings_tab = load("res://scripts/buildings_tab.gd").new()
    buildings_tab.setup(
        $ContentPanel/BuildingsPanel/PanelsLayout/AvailableBuildingsPanel/VBoxContainer/AvailableBuildingsScroll/BuildingsList,
        $ContentPanel/BuildingsPanel/BuildButton,
        $RightPanel/VBoxContainer/BuiltBuildingsList,
        $ContentPanel/BuildingsPanel/FoodLabel,
        ui_helpers,
        $ContentPanel/BuildingsPanel/PanelsLayout/AvailableBuildingsPanel/VBoxContainer/Header/LatestVersionsCheckBox
    )
    buildings_tab.build_requested.connect(_on_build_requested)
    buildings_tab.building_detail_requested.connect(_on_building_detail_requested)
    buildings_tab.profession_link_clicked.connect(open_encyclopedia_profession)
    buildings_tab.encyclopedia_link_clicked.connect(open_encyclopedia_page)
    add_child(buildings_tab)

    building_panel = load("res://scripts/building_panel.gd").new()
    add_child(building_panel)
    building_panel.profession_link_clicked.connect(open_encyclopedia_profession)
    building_panel.hide()

    # The technology tree in the Civ style: horizontal scrolling, vertical
    # columns by the "dependency layers", arrows from the ancestor to the descendant.
    # We create a separate Control inside TreeRoot, so that it fills the panel.
    tech_tree = load("res://scripts/tech_tree.gd").new()
    tech_tree.setup(
        $ContentPanel/TechnologiesPanel/TreeRoot,
        $ContentPanel/TechnologiesPanel/CurrentResearch/VBoxContainer/TechCurrentLabel,
        $ContentPanel/TechnologiesPanel/CurrentResearch/VBoxContainer/SciencePoolLabel
    )
    tech_tree.research_requested.connect(_on_research_requested)
    tech_tree.selection_changed.connect(_on_selection_changed)
    tech_tree.encyclopedia_link_clicked.connect(open_encyclopedia_page)
    tech_tree.setup_search_field(tech_search_field)
    $ContentPanel/TechnologiesPanel/TreeRoot.add_child(tech_tree)
    start_research_button.pressed.connect(_on_start_research_pressed)
    _update_start_research_button()
    # The static tech data may be reloaded (new game, language change). Invalidate
    # the cached layout so the next rebuild() recomputes it instead of reusing a stale one.
    GameData.data_reloaded.connect(tech_tree.invalidate_layout_cache)
    GameData.data_reloaded.connect(tech_tree.invalidate_relations_cache)

    trade_tab = load("res://scripts/trade_tab.gd").new()
    trade_tab.setup(
        $ContentPanel/TradePanel/Split/InternalPlate/InternalPanel/InternalScroll/InternalList,
        ui_helpers
    )
    add_child(trade_tab)

    # The right column of the same tab — the foreign trade: the sections "Trade deals", "Local
    # trade partners" and "Distant trade partners" with their own lists.
    external_trade_tab = load("res://scripts/external_trade_tab.gd").new()
    external_trade_tab.setup($ContentPanel/TradePanel/Split/ExternalPlate/ExternalPanel, ui_helpers)
    external_trade_tab.set_map(main_map)
    external_trade_tab.town_focus_requested.connect(_on_town_focus_requested)
    add_child(external_trade_tab)

    # The tab "Effects": the active effects of the city and the bonuses for the diversity.
    effects_tab = load("res://scripts/effects_tab.gd").new()
    effects_tab.setup($ContentPanel/EffectsPanel)
    add_child(effects_tab)

    # The tab "Specialization": the branches the city has taken and what they give.
    specialization_tab = load("res://scripts/specialization_tab.gd").new()
    specialization_tab.setup($ContentPanel/SpecializationPanel)
    add_child(specialization_tab)

    # The tab "Challenges": the fame of a good and the tasks of the era. The counters live on the
    # map (ChallengeManager), so the tab is given the map as the foreign trade column is.
    challenges_tab = load("res://scripts/challenges_tab.gd").new()
    challenges_tab.setup($ContentPanel/ChallengesPanel)
    challenges_tab.set_map(main_map)
    add_child(challenges_tab)

    encyclopedia_tab = load("res://scripts/encyclopedia_tab.gd").new()
    encyclopedia_tab.setup($ContentPanel/EncyclopediaPanel, ui_helpers)
    add_child(encyclopedia_tab)
    encyclopedia_tab.return_to_tab_requested.connect(_on_encyclopedia_return_to_tab)
    encyclopedia_tab.set_return_origin(_next_encyclopedia_return_origin)

    # The signals of the buttons
    for btn in [resources_tab_button, buildings_tab_button, management_button, trade_tab_button, technologies_tab_button, effects_tab_button, era_challenges_button, specialization_tab_button, encyclopedia_button]:
        if not btn.pressed.is_connected(_on_tab_button_pressed):
            btn.pressed.connect(_on_tab_button_pressed.bind(btn))
    stub_buttons = []
    for btn in stub_buttons:
        if not btn.pressed.is_connected(_on_stub_button_pressed):
            btn.pressed.connect(_on_stub_button_pressed.bind(btn))
    if not close_button_top.pressed.is_connected(_on_close_pressed):
        close_button_top.pressed.connect(_on_close_pressed)

    # The transparency of the panels
    $TabBarPanel.self_modulate = Color(1, 1, 1, 0.8)
    $RightPanel.self_modulate = Color(1, 1, 1, 0.8)
    $ContentPanel.self_modulate = Color(1, 1, 1, 0.8)
    $ContentPanel/TradePanel/Split/InternalPlate.self_modulate = Color(1, 1, 1, 0.8)
    $ContentPanel/TradePanel/Split/ExternalPlate.self_modulate = Color(1, 1, 1, 0.8)
    $BottomPanel.self_modulate = Color(1, 1, 1, 0.8)

    tab_buttons = [
        {"button": resources_tab_button, "id": "resources"},
        {"button": buildings_tab_button, "id": "buildings"},
        {"button": management_button, "id": "management"},
        {"button": trade_tab_button, "id": "trade"},
        {"button": technologies_tab_button, "id": "technologies"},
        {"button": effects_tab_button, "id": "effects"},
        {"button": era_challenges_button, "id": "challenges"},
        {"button": specialization_tab_button, "id": "specialization"},
        {"button": encyclopedia_button, "id": "encyclopedia"}
    ]
    _highlight_active_tab_button()

    if not CityData.city_updated.is_connected(_on_city_data_updated):
        CityData.city_updated.connect(_on_city_data_updated)

    # The initial value of the treasury cache — the very first opening of the tooltip should
    # show the current treasury, and not the "0" of the default. Further on the cache is updated
    # in _update_food_label on every resource era.
    _displayed_treasury = CityData.treasury

    # Hovering over the treasury segment in the top bar — showing the tooltip of the breakdown
    # of the treasury by the sources of income/expense. The approach is polling + the grace timer
    # (see building_detail_tooltip below) — it works independently of
    # mouse_filter and correctly "survives" the transition of the cursor from the label to
    # the tooltip.

    # The treasury in the top bar of the city is updated via the tick path
    # (city_updated → _refresh_light) with a check of the resource display era —
    # in sync with the rest of the top row and with the resources of the "Resources" tab.
    # The direct signal treasury_changed is not needed here: the income of the internal market
    # changes the treasury every tick, and without throttling the top bar would
    # be updated every tick (the values would flicker).

    # The population in the top row of the city is updated by
    # the event (growth/death), without waiting for the resource display interval.
    if not CityData.population_changed.is_connected(_on_population_changed_label):
        CityData.population_changed.connect(_on_population_changed_label)

    # A branch was picked in the choice window: an open tab of the specialization is rebuilt at
    # once, so the city window never shows a rank the player has already raised.
    if not CityData.specialization_changed.is_connected(_on_specialization_changed):
        CityData.specialization_changed.connect(_on_specialization_changed)
    # A pick has been earned and is not spent yet: the dot on the tab button says so. The signal is
    # emitted on the growth of the population, which is exactly when the dot may have to appear.
    if not CityData.specialization_choice_offered.is_connected(_refresh_specialization_dot):
        CityData.specialization_choice_offered.connect(_refresh_specialization_dot)

    # We connect the signal of the completion of the building construction to show the message
    # in the bottom panel of CityUI (the build_message signal goes to the map HUD,
    # which is hidden when the city interface is open).
    var bm = _get_build_manager()
    if bm and not bm.build_building_completed.is_connected(_on_building_build_completed):
        bm.build_building_completed.connect(_on_building_build_completed)

    # The rows, the buttons of the sections and the tab buttons carry their colours as per-node
    # overrides, and an override wins over the project theme: a new palette has to be pushed
    # through the whole window by hand. A hidden window is left alone — the next opening of the
    # city runs the same full pass over it.
    ThemeManager.theme_applied.connect(_on_theme_applied)

# Repaints the city from the palette that is current now: the same pass as the one that runs on a
# structural change of the city, plus the highlight of the active tab button.
func _on_theme_applied() -> void:
    # The rows of the lists carry the colours of the palette as per-node overrides, and an
    # override wins over the project theme: the palette has to be pushed through the whole
    # window by hand, which means a rebuild of the rows. A hidden window is left alone —
    # the request stays, and the next opening of the city runs the full pass over it.
    resources_tab.request_rebuild()
    # The tree of the technologies as well: its buttons carry the colours of the palette,
    # and so do the headings of the eras and the plates of the arrows.
    tech_tree.request_rebuild()
    if not visible:
        return
    _highlight_active_tab_button()
    _refresh_all()
    # An open tooltip stands on its own, outside the lists: the panel follows the theme by its
    # type variation, but the coloured lines inside are overrides, so each is brought to the new
    # palette separately.
    buildings_tab.refresh_building_detail_tooltip()
    if ui_helpers and is_instance_valid(ui_helpers) \
            and ui_helpers.treasury_tooltip_panel \
            and ui_helpers.treasury_tooltip_panel.visible:
        _show_treasury_tooltip(get_viewport().get_mouse_position(), true)

func _get_build_manager():
    if _cached_build_manager == null or not is_instance_valid(_cached_build_manager):
        var main_map_node = get_tree().root.find_child("MainMap", true, false)
        _cached_build_manager = main_map_node.get_node("BuildManager") if main_map_node and main_map_node.has_node("BuildManager") else null
    return _cached_build_manager

# A rank is earned in the simulation tick, while this window may be closed. The map calls this
# after it creates the manager, so an open window redraws the effects and the names at once.
func connect_mastery_manager(manager: Node) -> void:
    if manager == null or not manager.has_signal("rank_gained"):
        return
    if not manager.rank_gained.is_connected(_on_mastery_rank_gained):
        manager.rank_gained.connect(_on_mastery_rank_gained)

func _on_mastery_rank_gained(_pid: String, _rank: int) -> void:
    if not visible:
        return
    effects_tab.refresh()
    buildings_tab.refresh_built()

# The handler of the completion of the building construction: shows the message
# "Construction of <building> complete" in the bottom panel of CityUI.
func _on_building_build_completed(building_id: String, _build_key: String):
    if ui_helpers and visible:
        var building_name = CityData.get_building_name(building_id)
        ui_helpers.set_message(tr("Construction of %s complete") % building_name)

func _on_city_data_updated():
    if visible:
        _refresh_light()

func _update_data_cache():
    data_cache = {
        "city_storage": CityData.city_storage,
        "city_quality_detail": CityData.city_quality_detail,
        "production_rates": CityData.production_rates,
        "consumption_rates": CityData.consumption_rates,
        "city_food_pool": CityData.city_food_pool,
        "buildings_data": GameData.buildings,
        "crafts_data": GameData.crafts,
        "built_buildings": CityData.city_built_buildings,
        "products": GameData.products,
        "raw_resources": GameData.raw_resources,
        "categories": GameData.categories,
    }
    resources_tab.update_data(data_cache)
    buildings_tab.update_data(data_cache)

func refresh():
    # A full refresh: we recreate the lists (opening the city, structural changes).
    # This is an event (the player opened the city / a building was built) — we update everything at once
    # and synchronise the era of the resource display.
    _update_data_cache()
    _cached_built_count = CityData.city_built_buildings.size()
    _cached_research_id = CityData.current_research_tech_id
    _refresh_all()
    _display_epoch = CityData.resource_display_epoch

func _refresh_light(force_resources := false):
    # A light refresh: we update the values without recreating the nodes.
    # This does not reset the tooltips (the nodes on which the cursor hangs are preserved).
    #
    # The resource values (the stock, the dynamics, the quality) and the top row "Food: N"
    # are updated with the interval from the settings (CityData.resource_display_interval):
    # the tick path (city_updated) waits for the era to come, the event-driven paths
    # (force_resources=true) are updated instantly.
    if not visible:
        return
    _update_data_cache()

    if _needs_full_refresh():
        # The structural changes (a new building, the start/completion of a research) —
        # an event: we update at once, including the resource values, and synchronise the
        # era of the display.
        _cached_built_count = CityData.city_built_buildings.size()
        _cached_research_id = CityData.current_research_tech_id
        _refresh_all()
        _display_epoch = CityData.resource_display_epoch
        return

    if force_resources or CityData.resource_display_due(_display_epoch):
        _display_epoch = CityData.resource_display_epoch
        resources_tab.update_values()
        _update_food_label()
        # The cards of the internal trade are updated with the same interval from
        # the settings: previously they were recalculated every tick, which made the
        # numbers flicker, and the open tooltip disappeared (the composition of the list
        # did not match the label, and the cards were recreated entirely). A recalculation for the sake of
        # an invisible tab is extra work, therefore only when the tab
        # is active.
        if active_tab == "trade":
            trade_tab.update_values()
            # The external column lives on the same interval: the towns discovered since the last
            # update appear in the list of the partners without a reopening of the tab.
            external_trade_tab.update_values()
        # The diversity bonuses depend on the stocks and the flow ages, so the open effects tab
        # follows the same interval as the resource values.
        if active_tab == "effects":
            effects_tab.update_diversity()
        # On a change of the resource era we update the open tooltip of the treasury breakdown
        # with the fresh data (the planned income is recalculated, the snapshot of the expenses
        # is updated, see CityData.tick_resource_display → rotate_treasury_window).
        # keep_position=true: the "stuck" panel stays in place — otherwise
        # the live-update would drag it out from under the cursor.
        if ui_helpers and is_instance_valid(ui_helpers) \
                and ui_helpers.treasury_tooltip_panel \
                and ui_helpers.treasury_tooltip_panel.visible:
            _show_treasury_tooltip(get_viewport().get_mouse_position(), true)
            _treasury_display_epoch = CityData.resource_display_epoch
        # The quality breakdown tooltip in the "Trade" card — by the same
        # rule: it stays in place, the contents are updated.
        if active_tab == "trade" and trade_tab != null \
                and trade_tab.has_method("refresh_open_tooltip"):
            trade_tab.refresh_open_tooltip()
    buildings_tab.update_built_status()
    # We update the open quality breakdown tooltip of the card with the fresh data
    # on a change of the era (see trade_tab.refresh_open_tooltip): the panel stays
    # under the cursor, but its numbers stop becoming outdated.
    # We update the research progress only when the Technologies tab
    # is active — otherwise it is extra work on every tick. The cost is minimal,
    # but the habit of "not doing anything extra if it is not needed" matters.
    if active_tab == "technologies":
        tech_tree.update_progress()
        _update_start_research_button()
    # The celebration countdown on the Effects tab moves in real time while it is open.
    if active_tab == "effects":
        effects_tab.update_celebration()

func _needs_full_refresh() -> bool:
    # A full refresh is required only on structural changes:
    # the construction of a building or the start/completion of a research.
    if CityData.city_built_buildings.size() != _cached_built_count:
        return true
    if CityData.current_research_tech_id != _cached_research_id:
        return true
    return false

func show_resources_tab(section_id: String = ""):
    _open_tab("resources")
    if section_id != "":
        resources_tab.show_section(section_id)

func show_management_policies():
    # The page is chosen before the tab is shown: the visibility change of the
    # management panel rebuilds it with the page the caller asked for.
    management_panel.select_page("Policies")
    _open_tab("management")

func show_technologies_tab():
    _open_tab("technologies")

# Opens the Trade tab on a section of the external trade column (an empty section keeps the
# current one). The foreign trade window returns the player here when it closes.
func show_trade_tab(section_id: String = ""):
    _open_tab("trade")
    if section_id != "":
        external_trade_tab.show_section(section_id)

# Opens the technology tab on a given technology: the tree brings it into view and selects
# it. The technology is focused after the tab switch, when the tree is already refreshed.
func show_technology(tech_id: String):
    if tech_id.is_empty():
        return
    _open_tab("technologies")
    if tech_tree != null:
        tech_tree.focus_tech(tech_id)

# Starts loading the pictures of the technology tree in the background. Called while the
# loading screen covers the world; prewarm_technologies() builds the tree afterwards.
func prefetch_technologies() -> void:
    if tech_tree != null:
        tech_tree.prefetch_icons()

# Builds the technology tree behind the loading screen, so that the first opening of the
# tab shows the ready tree instead of paying for the build in front of the player.
func prewarm_technologies() -> void:
    if tech_tree != null:
        tech_tree.prewarm()

# The way the player opens a tab himself: the tab bar of the window, the map that jumps to a
# tab (open_city, the status bar). Such a visit is not a link, so it leaves no place for
# "Back" to return to.
func _open_tab(tab_id: String):
    if tab_id != "encyclopedia":
        _return_origins.clear()
    _switch_tab(tab_id)

# The tab the player was looking at before a link of it opened the encyclopedia: "Back"
# in the encyclopedia returns there. It is a stack, since the returned-to tab can itself
# contain a link into the encyclopedia. Carried across a closing of the city interface:
# closing the window is not a step back, and the link into the encyclopedia is still one
# when the player returns to the tab it came from.
var _return_origins: Array[String] = []

# Opens an encyclopedia page from a link of whatever window of the city. This is the single
# entry of such a link: every link of the tabs and panels routes here, and the tab that
# holds it becomes the place "Back" returns to.
#
# A link of the map goes through main_map.open_encyclopedia_from_map, which shows the window
# first and names the page explicitly: active_tab is "encyclopedia" by then, so the page is
# opened as an explicit page of the window and no return origin is set.
func open_encyclopedia_page(section: String, id: String, from_link: bool = true):
    if section == "" or id == "":
        return
    # The details tooltip and the building panel are overlays of the city
    # interface: they must not outlive the navigation to the encyclopedia.
    if ui_helpers:
        ui_helpers.hide_building_detail_tooltip()
    if building_panel:
        building_panel.hide()
    if from_link and active_tab != "encyclopedia":
        _return_origins.append(active_tab)
        if encyclopedia_tab:
            encyclopedia_tab.history.clear()
    _switch_tab("encyclopedia")
    if encyclopedia_tab:
        encyclopedia_tab.show_entry(section, id)

# Opens the encyclopedia on the page of a profession. It serves the profession links of the
# building details tooltip and of the building panel.
func open_encyclopedia_profession(prof_id: String):
    open_encyclopedia_page("professions", prof_id)

# The tab "Back" of the encyclopedia would return to right now. A look, not a take: the
# encyclopedia asks for it while it refreshes, and only "Back" itself consumes an origin.
func _next_encyclopedia_return_origin() -> String:
    if _return_origins.is_empty():
        return ""
    return _return_origins.back()

func _on_encyclopedia_return_to_tab(tab_id: String):
    if not _return_origins.is_empty():
        _return_origins.pop_back()
    _switch_tab(tab_id)

func refresh_light():
    # A public method for a light refresh on a change of the assignments.
    # A change of the assignments is an action of the player: the resource values are updated
    # instantly, without waiting for the display interval (force_resources=true).
    _refresh_light(true)

func _refresh_all():
    resources_tab.refresh()
    buildings_tab.refresh_built()
    external_trade_tab.refresh()
    # The tabs that are not on screen are not rebuilt here: each is refreshed again on
    # opening (see _switch_tab), so skipping them here costs nothing but the time a full
    # pass would spend on panels the player is not looking at.
    if active_tab == "effects":
        effects_tab.refresh()
    elif active_tab == "challenges":
        challenges_tab.refresh()
    elif active_tab == "technologies":
        tech_tree.refresh()
    elif active_tab == "trade":
        trade_tab.update_values()
    elif active_tab == "specialization":
        specialization_tab.refresh()
    elif active_tab == "encyclopedia":
        encyclopedia_tab.refresh()
    _refresh_specialization_dot()
    _update_food_label()

func _switch_tab(tab_id: String):
    active_tab = tab_id
    resources_panel.visible = (tab_id == "resources")
    management_panel.visible = tab_id == "management"
    buildings_panel.visible = (tab_id == "buildings")
    trade_panel.visible = (tab_id == "trade")
    technologies_panel.visible = (tab_id == "technologies")
    effects_panel.visible = (tab_id == "effects")
    challenges_panel.visible = (tab_id == "challenges")
    specialization_panel.visible = (tab_id == "specialization")
    encyclopedia_panel.visible = (tab_id == "encyclopedia")
    if tab_id != "technologies" and tech_tree != null:
        tech_tree.hide_search_results()

    # The right panel "Built buildings" is shown only on the tabs
    # "Resources" and "Buildings" (when the window is divided in half); on "Trade" and
    # "Technologies" the content occupies the whole width of the window. The calculation of the offsets is in
    # the common _layout_ui().
    _layout_ui()
    if ui_helpers:
        ui_helpers.hide_group_tooltip()
        ui_helpers.hide_progress_tooltip()
        ui_helpers.hide_quality_tooltip()
        ui_helpers.hide_built_tooltip()

    if tab_id == "buildings":
        buildings_tab.refresh_list()
    elif tab_id == "technologies":
        tech_tree.refresh()
    elif tab_id == "trade":
        # The cards of the internal market are updated in place: the composition of the list
        # depends on the assignments and the population, and a change of it rebuilds the cards
        # (see trade_tab.update_values), but a mere opening of the tab does not. The external
        # column is rebuilt entirely: the list of the towns discovered by the player changes
        # with the scouting of the map.
        trade_tab.update_values()
        external_trade_tab.refresh()
    elif tab_id == "effects":
        # The effects are derived from the state of the city (the hex, the researched
        # technologies), so the list is rebuilt on every opening — it is short and cheap.
        effects_tab.refresh()
    elif tab_id == "specialization":
        # The branches and the milestones of the population: the list is short and is rebuilt on
        # every opening, so a pick made in the choice window is never shown stale.
        specialization_tab.refresh()
    elif tab_id == "challenges":
        # The counters of the fame grow while the window stands closed, so the list is built on
        # every opening rather than kept in step with the ticks.
        challenges_tab.refresh()
    elif tab_id == "encyclopedia":
        # The ways back are decided by open_encyclopedia_page; a click on the tab itself is a
        # fresh visit with no link behind it.
        if encyclopedia_tab:
            encyclopedia_tab.history.clear()
            encyclopedia_tab.refresh()
    _highlight_active_tab_button()
    ui_helpers.set_message("")
    _update_food_label()

func _on_tab_button_pressed(btn: Button):
    for tab in tab_buttons:
        if tab["button"] == btn:
            _open_tab(tab["id"])
            break

func _on_close_pressed():
    _close_ui()

func _on_town_focus_requested(row: int, col: int):
    # The column asked to show a town on the map. The interface is closed by the owner of the
    # city window (main_map): it is there that the HUD, the panel of the hex and the map itself
    # live, and it is there that the centering and the opening of the town window happen.
    emit_signal("town_focus_requested", row, col)

func _highlight_active_tab_button():
    for tab in tab_buttons:
        UiHelpers.highlight_toggle_button(tab["button"], tab["id"] == active_tab)
    # The section buttons never become active: they keep the inactive look of the group, and
    # this pass repaints them together with the tabs when a palette is applied.
    for btn in stub_buttons:
        UiHelpers.highlight_toggle_button(btn, false)

func _on_stub_button_pressed(btn: Button):
    if ui_helpers:
        ui_helpers.set_message(tr("%s is under development") % tr(btn.tooltip_text))

func _update_food_label():
    var pool = resources_tab.get_food_pool()
    var storage = resources_tab.city_storage
    var prod_rates = resources_tab.get_production_rates()
    var cons_rates = resources_tab.get_consumption_rates()

    var food_sum = 0
    var total_prod = 0
    var total_cons = 0
    for pid in pool:
        if pool[pid]:
            food_sum += storage.get(pid, 0)
            total_prod += prod_rates.get(pid, 0)
            total_cons += cons_rates.get(pid, 0)

    # The cyclic consumptions (the professions with an interval) write off the food in
    # "batches", therefore in a tick without an event the fact equals 0. So that the label
    # does not flicker "+0", with a zero fact we show the average rate from the planned
    # maps (as the "≈" dynamics on the "Resources" tab).
    var prod_mark := ""
    var cons_mark := ""
    if total_prod <= 0:
        total_prod = _planned_food_per_sec(resources_tab.planned_production_map, pool)
        if total_prod > 0:
            prod_mark = "≈"
    if total_cons <= 0:
        total_cons = _planned_food_per_sec(resources_tab.planned_consumption_map, pool)
        if total_cons > 0:
            cons_mark = "≈"

    # Pure numeric format: the leading FoodIcon names the quantity.
    var food_str = "%d [+%d%s / -%d%s]" % [food_sum, total_prod, prod_mark, total_cons, cons_mark]
    var pop_str = tr("%d (free: %d)") % [CityData.total_population, CityData.idle_population]
    # We capture the value of the treasury in the cache — this same cache is read by the breakdown tooltip
    # of the treasury (see _show_treasury_tooltip). The synchronisation is important, otherwise with
    # a display interval > 1 sec the TopFoodLabel label shows the old
    # value, and the tooltip — a fresher one every tick (a visual regression "runs
    # ahead", see developer_diary).
    _displayed_treasury = CityData.treasury
    # The dynamics of the profit/expense of the treasury — by the same window data as the breakdown
    # tooltip (CityData.get_treasury_flow_text), but per second. Assembled like the treasury
    # segment of the map status bar: a value next to the coin icon and the flow text after it.
    var treasury_str := str(_displayed_treasury)
    var treasury_flow := str(CityData.get_treasury_flow_text())
    if not treasury_flow.is_empty():
        treasury_str += "  " + treasury_flow

    if top_food_value_label:
        top_food_value_label.text = food_str
    if top_pop_value_label:
        top_pop_value_label.text = pop_str
    if top_treasury_value_label:
        top_treasury_value_label.text = treasury_str

# The cursor is now over the treasury icon or value — exactly and only this starts
# the hover timer of "sticking" the treasury breakdown tooltip.
func _is_treasury_label_hovered(mouse_pos: Vector2) -> bool:
    if not visible:
        return false
    if is_instance_valid(top_treasury_icon) \
            and top_treasury_icon.get_global_rect().has_point(mouse_pos):
        return true
    return is_instance_valid(top_treasury_value_label) \
        and top_treasury_value_label.get_global_rect().has_point(mouse_pos)

# The cursor is now over the treasury label OR over the active (including "stuck")
# treasury breakdown tooltip. If yes — the tooltip is kept open, and there is no leaving via
# the grace timer (this is needed so that when moving the cursor from the label to
# the tooltip the tooltip does not blink). Analogously to the logic of building_detail_tooltip below.
func _is_treasury_hovered(mouse_pos: Vector2) -> bool:
    if _is_treasury_label_hovered(mouse_pos):
        return true
    if ui_helpers and is_instance_valid(ui_helpers) \
            and ui_helpers.treasury_tooltip_panel \
            and ui_helpers.treasury_tooltip_panel.visible \
            and ui_helpers.treasury_tooltip_panel.get_global_rect().has_point(mouse_pos):
        return true
    return false

# Shows the breakdown tooltip of the treasury under the cursor. The data is from worker_manager
# (the planned income by sources) and CityData (a snapshot of the expenses over the window).
# It is called from _process after building_detail_delay has expired (the sticking) and on
# a change of the resource display era (see _refresh_light) — then with
# keep_position=true: the panel stays in place, only the contents are updated.
# It returns true if the tooltip is visible in the end: an empty breakdown hides
# the panel, and the caller must not consider the tooltip "stuck".
func _show_treasury_tooltip(mouse_pos: Vector2, keep_position: bool = false) -> bool:
    if not (ui_helpers and is_instance_valid(ui_helpers) and worker_manager):
        return false
    var planned_income: Dictionary = {}
    if worker_manager.has_method("get_actual_treasury_income_map"):
        planned_income = worker_manager.get_actual_treasury_income_map()
    # We take _displayed_treasury (the cache of TopFoodLabel), and not CityData.treasury —
    # otherwise the tooltip would show a "fresh" value of the treasury, getting ahead of the
    # TopFoodLabel label by 1+ consumption ticks (see developer_diary).
    ui_helpers.show_treasury_tooltip(
        mouse_pos,
        _displayed_treasury,
        planned_income,
        CityData.treasury_expense_snapshot,
        CityData.treasury_window_length_sec,
        keep_position
    )
    var panel = ui_helpers.treasury_tooltip_panel
    return is_instance_valid(panel) and panel.visible

# The total per-second rate of the entries of the plan (production or consumption)
# by the products from the food pool. The format of the maps — product_id -> { source -> { amount,
# interval, ... } }; interval = 0 — "per tick" (tick = SIMULATION_TICK = 1 sec).
#
# The demand of the population is a SINGLE city-wide expense, but the plan stores it under
# EVERY product of the food pool (see resources_tab._update_planned_consumption_map): the pool
# is shared, so any of its products can satisfy the demand, and each row shows the full amount.
# Summing it per product would therefore multiply the demand by the number of the products
# (32 foods × 10 units = 320 for a two-citizen city). It is counted once.
func _planned_food_per_sec(map: Dictionary, pool: Dictionary) -> int:
    var total := 0.0
    var population_counted := false
    for pid in pool:
        if not pool[pid]:
            continue
        for source_id in map.get(pid, {}):
            var entry: Dictionary = map[pid][source_id]
            if bool(entry.get("is_population", false)):
                if population_counted:
                    continue
                population_counted = true
            var amount = float(entry.get("amount", 0))
            var interval = float(entry.get("interval", 0))
            if interval > 0.0:
                total += amount * CityData.SIMULATION_TICK / interval
            else:
                total += amount
    return int(round(total))

func update_food_label():
    _update_food_label()

# The population has changed (growth/death) — the top row of the city shows it
# next to the food and the treasury; we update it at once, bypassing the resource display interval.
func _on_population_changed_label(_new_pop: int):
    _update_food_label()

func _on_specialization_changed():
    # The dot follows the picks: a spent pick may leave another one unspent, and the tab must say so
    # whether it is open or not.
    _refresh_specialization_dot()
    if visible and active_tab == "specialization":
        specialization_tab.refresh()

# The dot on the tab button of the specialization: the city has earned a pick it has not spent yet.
# The same idiom and the same rule as the dot of the journal button of the HUD
# (scripts/unread_dot.gd): the node is looked up by name, because a test may build the window by
# hand, and a missing dot is not an error.
func _refresh_specialization_dot() -> void:
    var dot := get_node_or_null("TabBarPanel/TabBar/ReputationSpecializationButton/PickDot")
    if dot == null:
        return
    dot.visible = CityData.get_pending_specialization_picks() > 0

func refresh_buildings_tab():
    if buildings_tab and buildings_tab.has_method("refresh_built"):
        buildings_tab.refresh_built()

func _on_build_requested(building_id: String):
    emit_signal("build_requested", building_id)

func _on_building_detail_requested(building_id: String):
    var panel_data = data_cache.duplicate()
    panel_data["ui_helpers"] = ui_helpers
    building_panel.open(building_id, panel_data)

func _on_research_requested(tech_id: String):
    emit_signal("research_requested", tech_id)

func _on_selection_changed(_tech_id: String):
    _update_start_research_button()

func _on_start_research_pressed():
    # The button starts the research of the selected technology; the validation and
    # the error messages live in CityData.start_research.
    tech_tree.request_research_selected()
    _update_start_research_button()

func _update_start_research_button():
    if tech_tree == null or not is_instance_valid(start_research_button):
        return
    var tid: String = tech_tree.get_selected_tech_id()
    var enabled: bool = not tid.is_empty() and CityData.is_tech_available(tid)
    start_research_button.disabled = not enabled

func _process(delta):
    var mouse_pos = get_viewport().get_mouse_position()

    # The tooltip for the food toggles (only on the "Resources" tab).
    # The hovered toggle is tracked via mouse_entered/mouse_exited in resources_tab,
    # so we no longer scan every toggle each frame.
    var hovered_food = resources_tab.get_hovered_food_id() != ""

    if hovered_food:
        food_hover_timer += delta
        if food_hover_timer >= TOOLTIP_DELAY:
            ui_helpers.show_food_tooltip(mouse_pos)
            ui_helpers.tooltip_panel.visible = true
    else:
        food_hover_timer = 0.0
        ui_helpers.tooltip_panel.visible = false

    # The tooltip for the "Build" button
    var hovered_build = false
    if buildings_panel.visible and buildings_tab.build_button:
        if buildings_tab.build_button.get_global_rect().has_point(mouse_pos):
            hovered_build = true

    if hovered_build:
        build_hover_timer += delta
        if build_hover_timer >= TOOLTIP_DELAY:
            var hint = ""
            if buildings_tab.selected_building_id == "":
                hint = tr("No building selected")
            else:
                # The static data of the selected building is cached in buildings_tab
                # on selection, so we do not scan buildings_data every frame.
                var bdata = buildings_tab.get_selected_bdata()
                if not bdata.is_empty():
                    var work_cost = bdata.get("work_cost", 0)
                    if work_cost > 0:
                        work_cost = int(ceil(float(work_cost) * MapHelpers.get_construction_cost_mult()))
                    var builders_built := CityData.is_builder_built(str(bdata.get("id", "")))
                    var labor = CityData.get_building_labor(str(bdata.get("id", "")))
                    if work_cost > 0:
                        var build_time = work_cost / max(1.0, labor)
                        hint = tr("Construction: %d work, %.0f sec.\n") % [work_cost, build_time]
                        if builders_built:
                            hint += tr("Available work: %.0f/sec (%d builders)") % [labor, CityData.get_builder_worker_count()]
                        else:
                            hint += tr("Available work: %.0f/sec (%d citizens)") % [labor, CityData.total_population]
                    else:
                        hint = tr("Build instantly (free)")
                    # The information about the limit of simultaneous builds: one site per
                    # builder for the buildings the builders raise, the number of citizens
                    # (buildings + improvements) for the rest.
                    var construction_count = CityData.building_construction.size()
                    var main_map_node = get_tree().root.find_child("MainMap", true, false)
                    var bm = main_map_node.get_node("BuildManager") if main_map_node and main_map_node.has_node("BuildManager") else null
                    var construction_limit = CityData.total_population
                    if builders_built:
                        construction_limit = CityData.get_builder_worker_count()
                        if bm:
                            construction_count = bm.get_builder_pool_active_count()
                    elif bm:
                        construction_count = bm.get_total_active_builds()
                    if construction_limit > 0 and construction_count >= construction_limit:
                        if builders_built:
                            hint += tr("\nConcurrent construction limit reached (%d/%d, limit = number of builders)") % [construction_count, construction_limit]
                        else:
                            hint += tr("\nConcurrent construction limit reached (%d/%d, limit = number of citizens)") % [construction_count, construction_limit]
                    elif construction_count > 0:
                        if builders_built:
                            hint += tr("\nConstructions: %d/%d (limit = number of builders)") % [construction_count, construction_limit]
                        else:
                            hint += tr("\nConstructions: %d/%d (limit = number of citizens)") % [construction_count, construction_limit]
            if hint != "":
                ui_helpers.build_tooltip_label.text = hint
                ui_helpers.show_build_tooltip(mouse_pos)
                ui_helpers.build_tooltip_panel.visible = true
            else:
                ui_helpers.build_tooltip_panel.visible = false
    else:
        build_hover_timer = 0.0
        ui_helpers.build_tooltip_panel.visible = false

    # The tooltip for the progress bars of the buildings under construction (updated in real time)
    # The hovered bar is tracked via mouse_entered/mouse_exited in buildings_tab.
    var hovered_bar = {}
    if buildings_panel.visible:
        hovered_bar = buildings_tab.get_hovered_construction_bar()
    if not hovered_bar.is_empty():
        var status_text = hovered_bar.get("status_text", tr("Under construction"))
        var percent = hovered_bar.get("percent", 0.0)
        ui_helpers.progress_tooltip_label.text = "%s: %.0f%%" % [status_text, percent]
        ui_helpers.show_progress_tooltip(mouse_pos)
        ui_helpers.progress_tooltip_panel.visible = true
    else:
        ui_helpers.hide_progress_tooltip()

    # The building details tooltip (the "Buildings" tab): we show it on hovering
    # over any building button; the contents are assembled in buildings_tab.
    var hovered_detail = false
    var hovered_detail_button = false
    if buildings_panel.visible and buildings_tab.has_method("get_hovered_button"):
        # get_hovered_button() already tracks hover via mouse_entered/mouse_exited,
        # so no per-frame rect polling is needed here.
        var hov_btn = buildings_tab.get_hovered_button()
        if hov_btn:
            hovered_detail = true
            hovered_detail_button = true
            if building_detail_locked \
                    and buildings_tab.get_hovered_building_id() != building_detail_locked_id:
                building_detail_locked = false
                building_detail_locked_id = ""
                building_detail_hover_timer = 0.0
                ui_helpers.hide_building_detail_tooltip()
    if ui_helpers.detail_tooltip_panel.visible \
            and ui_helpers.detail_tooltip_panel.get_global_rect().has_point(mouse_pos):
        hovered_detail = true
    if hovered_detail:
        building_detail_leave_timer = 0.0
        if hovered_detail_button and not building_detail_locked:
            building_detail_hover_timer += delta
        if hovered_detail_button and not building_detail_locked \
            and building_detail_hover_timer >= building_detail_delay:
            ui_helpers.show_building_detail_tooltip(mouse_pos)
            building_detail_locked = true
            building_detail_locked_id = buildings_tab.get_hovered_building_id()
    else:
        # Keep the stuck tooltip during the leave grace, but do not skip the
        # treasury polling below — _process must finish updating all tooltips.
        var in_building_detail_grace := false
        if building_detail_locked:
            building_detail_leave_timer += delta
            in_building_detail_grace = building_detail_leave_timer < BUILDING_DETAIL_LEAVE_GRACE
        if not in_building_detail_grace:
            building_detail_hover_timer = 0.0
            building_detail_leave_timer = 0.0
            building_detail_locked = false
            building_detail_locked_id = ""
            ui_helpers.hide_building_detail_tooltip()

    # The breakdown tooltip of the treasury by the sources of income/expense: polling + the sticking
    # (the same pattern as the building details tooltip above, and the same delay
    # building_detail_delay). While the cursor is on the label and the tooltip is not yet stuck —
    # we accumulate the delay and show it ONCE; further on the panel stands in place, and
    # the cursor can be moved onto the tooltip itself. An empty breakdown does not show
    # the tooltip — then there is no "sticking" and the polling continues (the income may
    # appear on the next tick, without moving the cursor).
    # The live-update of the contents is in _refresh_light (with keep_position).
    var hovered_treasury := _is_treasury_hovered(mouse_pos)
    var hovered_treasury_label := _is_treasury_label_hovered(mouse_pos)
    if hovered_treasury:
        treasury_hover_leave_timer = 0.0
        if hovered_treasury_label and not treasury_locked:
            treasury_hover_timer += delta
            if treasury_hover_timer >= building_detail_delay:
                treasury_locked = _show_treasury_tooltip(mouse_pos)
    else:
        if treasury_locked:
            treasury_hover_leave_timer += delta
            if treasury_hover_leave_timer < BUILDING_DETAIL_LEAVE_GRACE:
                return
        treasury_hover_timer = 0.0
        treasury_hover_leave_timer = 0.0
        treasury_locked = false
        ui_helpers.hide_treasury_tooltip()

func set_message(text: String):
    if ui_helpers:
        ui_helpers.set_message(text)

func _input(event: InputEvent):
    if not visible:
        return
    if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
        var click_pos = event.global_position

        # If the building panel is open — its handler has already closed it, we exit
        if building_panel and building_panel.visible:
            return

        var hovered_control = get_viewport().gui_get_hovered_control()
        if is_instance_valid(hovered_control) and hovered_control != self:
            if hovered_control.get_global_rect().has_point(click_pos):
                return

        var hit_panel = false
        for panel in [$TabBarPanel, $TabBar, $RightPanel, $ContentPanel, $BottomPanel, $CloseButtonTop]:
            if panel.get_global_rect().has_point(click_pos):
                hit_panel = true
                break
        if not hit_panel and building_panel and building_panel.visible:
            if building_panel.get_global_rect().has_point(click_pos):
                hit_panel = true
        if not hit_panel:
            _close_ui()

func _close_ui():
    ui_helpers.set_message("")
    if ui_helpers:
        ui_helpers.hide_group_tooltip()
        ui_helpers.hide_progress_tooltip()
        ui_helpers.hide_quality_tooltip()
        ui_helpers.hide_building_detail_tooltip()
        ui_helpers.hide_flow_tooltip()
        ui_helpers.hide_built_tooltip()
        ui_helpers.hide_treasury_tooltip()
    # A reset of the state of "sticking" of the treasury: on the next opening of the city the tooltip
    # should appear anew after the delay, and not "pop up" already open
    # (the panel lives together with CityUi and inherits its hiding).
    treasury_hover_timer = 0.0
    treasury_hover_leave_timer = 0.0
    treasury_locked = false
    if building_panel:
        building_panel.hide()
    _return_origins.clear()
    hide()
    emit_signal("closed")

func close_city():
    _close_ui()

func _position_close_button_top() -> void:
    # It pins CloseButtonTop to the top right corner of the viewport. It is done
    # manually, because CityUi has anchors_preset=0 (size 0×0) and
    # anchor_right=1.0 of the button would not give a binding to the edge of the screen.
    if close_button_top == null:
        return
    var w: float = get_viewport_rect().size.x
    close_button_top.anchor_left = 0
    close_button_top.anchor_top = 0
    close_button_top.anchor_right = 0
    close_button_top.anchor_bottom = 0
    close_button_top.size = Vector2(37, 31)
    close_button_top.position = Vector2(w - 37, 0)

func _setup_tab_bar_icons() -> void:
    # The icons for the small tab buttons in the top left corner. They are taken from the
    # common registry, so a tileset replaces them together with the icons of their type.
    var icons = {
        resources_tab_button: "resource.png",
        buildings_tab_button: "buildings_tab.png",
        management_button: "city_management.png",
        trade_tab_button: "trade_tab.png",
        technologies_tab_button: "technologies.png",
        effects_tab_button: "city_effects.png",
        era_challenges_button: "challenges_tab.png",
        reputation_specialization_button: "specialization_tab.png",
        encyclopedia_button: "encyclopedia_tab.png"
    }
    for btn in icons:
        if btn == null:
            continue
        var tex = IconRegistry.get_texture(icons[btn])
        if tex:
            btn.icon = tex
            btn.expand_icon = true
            btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
            btn.add_theme_constant_override("icon_max_width", 56)
            btn.add_theme_constant_override("icon_max_height", 56)

# The icons of the food / population / treasury segments in the top row. Like the tab
# icons they come from IconRegistry, so a tileset replaces them together with the rest.
func _setup_top_bar_icons() -> void:
    var icons = {
        top_food_icon: TOP_FOOD_ICON,
        top_pop_icon: TOP_POPULATION_ICON,
        top_treasury_icon: TOP_TREASURY_ICON,
    }
    for rect in icons:
        if rect == null:
            continue
        var tex = IconRegistry.get_texture(icons[rect])
        if tex:
            rect.texture = tex

# The small upgrade arrow next to the "latest versions" checkbox in the header of the
# buildings column. It comes from IconRegistry, so a tileset replaces it with the rest.
func _setup_buildings_header_icon() -> void:
    var icon_rect := get_node_or_null("ContentPanel/BuildingsPanel/PanelsLayout/AvailableBuildingsPanel/VBoxContainer/Header/LatestVersionsIcon")
    if icon_rect == null:
        return
    var tex = IconRegistry.get_texture("building_upgrade.png")
    if tex:
        icon_rect.texture = tex

# A tileset replaced some icons: the tab buttons and the open tab are built from the old
# pictures, so both are rebuilt.
func _on_icons_changed() -> void:
    _setup_tab_bar_icons()
    _setup_top_bar_icons()
    _setup_buildings_header_icon()
    # The icon of a row of the lists is a texture that was set when the row was built, so
    # a new picture of a tileset needs the rows to be rebuilt.
    resources_tab.request_rebuild()
    # The same for the tree of the technologies: the pictures of the technologies and of
    # what they open stand on their buttons.
    tech_tree.request_rebuild()
    if visible:
        _refresh_all()

func _layout_ui() -> void:
    # The layout of the panels of the city interface over the whole width of the window.
    var w: float = get_viewport_rect().size.x
    var h: float = get_viewport_rect().size.y
    # The tabs — at the top left in the top bar over the whole width of the window.
    var tab_bar_panel = $TabBarPanel
    if tab_bar_panel:
        tab_bar_panel.offset_left = 0
        tab_bar_panel.offset_right = w
        tab_bar_panel.offset_top = 0.0
        tab_bar_panel.offset_bottom = 64.0
    var tab_bar = $TabBarPanel/TabBar
    if tab_bar:
        tab_bar.position = Vector2(8, 4)
        # The top row of the values follows the actual width of the buttons, so a change of
        # their number does not leave a gap or an overlap. A vertical rule stands in the
        # middle of the 20 px gap between the buttons and the row of icons.
        var top_bar_sep = $TabBarPanel/TopBarSeparator
        var top_food = $TabBarPanel/TopFoodLabel
        if top_food:
            var row_left: float = tab_bar.position.x + tab_bar.get_combined_minimum_size().x + 20.0
            top_food.offset_left = row_left
            if top_bar_sep:
                top_bar_sep.position = Vector2(row_left - 10.0, (tab_bar_panel.offset_bottom - top_bar_sep.get_combined_minimum_size().y) * 0.5)

    # The bottom panel of messages — over the whole width of the window.
    $BottomPanel.offset_left = 0
    $BottomPanel.offset_right = w
    $BottomPanel.offset_top = h - 50.0
    $BottomPanel.offset_bottom = h

    # The right panel "Built buildings" — on the tabs "Resources" and "Buildings"
    # (the window is divided into two equal parts), on the other tabs it is hidden.
    var show_right: bool = (active_tab == "resources" or active_tab == "buildings")
    if $RightPanel.visible != show_right:
        $RightPanel.visible = show_right
    $ContentPanel.offset_left = 0
    if show_right:
        var half: float = w / 2.0
        $ContentPanel.offset_right = half
        $ContentPanel.offset_top = 64.0
        $ContentPanel.offset_bottom = h - 50.0
        $RightPanel.offset_left = half
        $RightPanel.offset_right = w
        $RightPanel.offset_top = 64.0
        # The same bottom edge as the content panel: the message strip is a veil over the map,
        # so a surface under it would make its own half of the strip darker.
        $RightPanel.offset_bottom = h - 50.0
    else:
        $ContentPanel.offset_right = w
        $ContentPanel.offset_top = 64.0
        $ContentPanel.offset_bottom = h - 50.0

    # The tab "Trade" takes its plate from its two columns: two surfaces that touch in the
    # middle, like the halves of the tabs "Resources" and "Buildings". Its own plate would
    # show a second frame around them.
    var content_variation := &"SurfaceBlank" if active_tab == "trade" else &"SurfaceInset"
    if $ContentPanel.theme_type_variation != content_variation:
        $ContentPanel.theme_type_variation = content_variation

    # The close button — in the top right corner over everything.
    _position_close_button_top()

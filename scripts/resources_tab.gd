# resources_tab.gd
#
# The tab "Resources" of the city. It is split into six sections, which are
# switched by a row of small icon buttons — the same idiom as the sections of the
# foreign trade (see external_trade_tab.gd):
#   · "storage"      — the warehouse of the city: the goods by the categories;
#   · "tamed"        — the resources the city has domesticated, by the subgroups;
#   · "happiness"    — the mood of the city and the rates that feed it;
#   · "culture"      — the entertainment of the city: its flows by source;
#   · "public_order" — the order of the city: income, expense and crime;
#   · "education" — school output and bonuses by profession.
#
# The bonuses for the variety of the resources live on the tab "Effects" (see effects_tab.gd):
# they act on the city as a whole, like the other effects, and not on its warehouse.
#
# Every section has its own list, and all of them are rebuilt on a full refresh:
# the sections are cheap, and a rebuilt list always matches the data of the city.
extends Node

# The "single source of truth" script for the styling constants shared with the other
# tabs (the tooltip formatting, the toggle highlight, the quality marker).
const UiHelpers = preload("res://scripts/ui_helpers.gd")
const UI_THEME = preload("res://scripts/ui_theme.gd")

# The star marker at the beginning of the quality label (see _update_quality_label) takes
# the accent of the palette from ui_helpers.quality_marker_color(), the same one as the
# "Trade" cards: the marker must not look like a quality level, therefore it does not
# coincide with any of the colours of data/qualities.json.

# The sections of the tab.
const SECTION_STORAGE := "storage"
const SECTION_TAMED := "tamed"
const SECTION_CULTURE := "culture"

# The icons of the section buttons. They are taken from the common registry
# IconRegistry (autoload), the same way the buttons of the foreign trade take theirs.
const ICON_SECTION_STORAGE := "warehouse_crane.png"
const ICON_SECTION_TAMED := "animal_husbandry.png"
const ICON_SECTION_CULTURE := "entertainment.png"

var ui_helpers: Node
var products: Dictionary = {}
var categories: Array = []
var city_storage: Dictionary = {}
var city_quality_detail: Dictionary = {}
var production_rates: Dictionary = {}
var consumption_rates: Dictionary = {}
var city_food_pool: Dictionary = {}
var food_toggles: Dictionary = {}
# The product id of the food toggle under the cursor, tracked via mouse_entered/mouse_exited
# instead of polling every frame in city_ui._process.
var _hovered_food_id: String = ""
var amount_labels: Dictionary = {}
var prod_labels: Dictionary = {}
var cons_labels: Dictionary = {}
var quality_labels: Dictionary = {}
var displayed_products: Dictionary = {}
var row_flow_labels: Dictionary = {}

# The active quality tooltip (product, name) — for the real-time update.
var active_quality_product: String = ""
var active_quality_name: String = ""
# The active tooltip of the sources of income/expense (product, name) — for the real-time update.
var active_flow_product: String = ""
var active_flow_name: String = ""

# A reference to WorkerManager (it is passed from main_map through city_ui.set_worker_manager).
# The planned consumption of the resources is computed by it (see _update_planned_consumption_map).
var worker_manager: Node = null
# The cache of the map of the planned consumption: product_id -> { "Source name" -> {...} }.
# It is recalculated on every update_data() (once per tick with the city open).
var planned_consumption_map: Dictionary = {}
# True when the data of the city has changed since the last calculation of the planned
# consumption — the calculation is expensive, and it is done once per update of the data.
var _planned_consumption_dirty: bool = true
# True when the rows have to be rebuilt from scratch on the next full refresh: their look
# has changed (the palette or the pictures), and the rows carry it as per-node overrides.
var _rebuild_required: bool = true
# The domesticated resources of the city as they were when the rows were built: a new
# animal needs a new row in the section "Tamed resources".
var _tamed_signature: Array = []
# The cache of the map of the planned production (the recipes of the buildings with a citizen + the improvements
# on the map): product_id ->
# { "Source name" -> { "amount": N, "interval": S, "count": M } }.
# It is recalculated in the same place.
var planned_production_map: Dictionary = {}

# The sections of the tab: the panel of the section (it is hidden when the section
# is not the active one) and the list of its rows (filled in setup).
var storage_section: Control = null
var tamed_section: Control = null
var happiness_section: VBoxContainer
var happiness_sources: Label
var entertainment_title: Label
var education_section: VBoxContainer
var education_list: Node
var education_state: Array = []
var order_section: VBoxContainer
var order_list: Node = null
var order_warning: Label
var order_total: Label
var order_income: Label
var order_expense: Label
var health_section: VBoxContainer
var health_list: Node = null
var health_warning: Label
var health_total: Label
var health_income: Label
var health_expense: Label
var health_food_variety: Label
var health_crowding: Label
var culture_section: Control = null
var storage_list: Node = null
var tamed_list: Node = null
var culture_list: Node = null
# The label of the current amount and the rows of the flows of the culture section, kept to
# update their text in place on every value refresh (their composition is stable).
var happiness_label: Label = null
var happiness_bar: ProgressBar = null
var culture_income_row_labels: Dictionary = {}
var culture_expense_row_labels: Dictionary = {}
# The buttons of the section bar: [{ "button": Button, "id": section }].
var section_buttons: Array = []
var active_section: String = SECTION_STORAGE

func setup(panel: Control, helpers: Node):
    ui_helpers = helpers
    if panel == null or not is_instance_valid(panel):
        return
    storage_section = panel.get_node_or_null("StorageSection")
    tamed_section = panel.get_node_or_null("TamedSection")
    happiness_section = panel.get_node_or_null("HappinessSection")
    # The happiness section has no margin node: its rows are placed directly in the
    # section, so the section itself carries the same inset as the flow lists.
    if happiness_section != null:
        happiness_section.offset_left = FLOW_MARGIN_LEFT
    order_section = panel.get_node_or_null("OrderSection")
    culture_section = panel.get_node_or_null("CultureSection")
    storage_list = panel.get_node_or_null("StorageSection/ScrollContainer/StorageList")
    tamed_list = panel.get_node_or_null("TamedSection/ScrollContainer/TamedList")
    culture_list = _flow_list(culture_section)
    order_list = _flow_list(order_section)
    health_section = panel.get_node_or_null("HealthSection")
    health_list = _flow_list(health_section)
    education_section = panel.get_node_or_null("EducationSection")
    education_list = _flow_list(education_section)
    education_state.clear()
    section_buttons = [
        {"button": panel.get_node_or_null("SectionsBar/StorageButton"), "id": SECTION_STORAGE},
        {"button": panel.get_node_or_null("SectionsBar/TamedButton"), "id": SECTION_TAMED},
        {"button": panel.get_node_or_null("SectionsBar/HappinessButton"), "id": "happiness"},
        {"button": panel.get_node_or_null("SectionsBar/CultureButton"), "id": SECTION_CULTURE},
        {"button": panel.get_node_or_null("SectionsBar/OrderButton"), "id": "public_order"},
        {"button": panel.get_node_or_null("SectionsBar/HealthButton"), "id": "health"},
        {"button": panel.get_node_or_null("SectionsBar/EducationButton"), "id": "education"},
    ]
    _setup_section_icons()
    _connect_section_buttons()
    _switch_section(active_section)

# The icons of the section buttons — sized for the larger 54x54 section buttons
# of the resources tab (50 px leaves a small margin inside the button).
func _setup_section_icons() -> void:
    _set_button_icon(_button_of(SECTION_STORAGE), ICON_SECTION_STORAGE, 50)
    _set_button_icon(_button_of(SECTION_TAMED), ICON_SECTION_TAMED, 50)
    _set_button_icon(_button_of("happiness"), CULTURE_HAPPINESS_ICON, 50)
    _set_button_icon(_button_of("public_order"), "public_order.png", 50)
    _set_button_icon(_button_of("health"), "health.png", 50)
    _set_button_icon(_button_of("education"), "open_book.png", 50)
    _set_button_icon(_button_of(SECTION_CULTURE), ICON_SECTION_CULTURE, 50)

func _set_button_icon(button: Button, icon_name: String, max_size: int) -> void:
    if button == null or not is_instance_valid(button):
        return
    var tex := IconRegistry.get_texture(icon_name)
    if tex == null:
        return
    button.icon = tex
    button.expand_icon = true
    button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
    button.add_theme_constant_override("icon_max_width", max_size)
    button.add_theme_constant_override("icon_max_height", max_size)

func _connect_section_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button != null and not button.pressed.is_connected(_on_section_pressed):
            button.pressed.connect(_on_section_pressed.bind(str(entry["id"])))

func _button_of(section_id: String) -> Button:
    for entry in section_buttons:
        if str(entry["id"]) == section_id:
            return entry["button"]
    return null

# The switch of the sections: the sections are ordinary panels with a manual
# visibility — the same approach as with the tabs of the city (city_ui._switch_tab).
func _switch_section(section_id: String) -> void:
    active_section = section_id
    if storage_section != null and is_instance_valid(storage_section):
        storage_section.visible = section_id == SECTION_STORAGE
    if tamed_section != null and is_instance_valid(tamed_section):
        tamed_section.visible = section_id == SECTION_TAMED
    if culture_section != null and is_instance_valid(culture_section):
        culture_section.visible = section_id == SECTION_CULTURE
    if happiness_section != null:
        happiness_section.visible = section_id == "happiness"
    if order_section != null:
        order_section.visible = section_id == "public_order"
    if health_section != null:
        health_section.visible = section_id == "health"
    if education_section != null:
        education_section.visible = section_id == "education"
        _update_education()
    _update_section_buttons()

func _on_section_pressed(section_id: String) -> void:
    _switch_section(section_id)

# Opens a section from outside the tab: the status bar of the map jumps here
# through city_ui when a flow readout is clicked.
func show_section(section_id: String) -> void:
    _switch_section(section_id)

# The active section is highlighted with the same accent as the tab bar of the city.
func _update_section_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button == null or not is_instance_valid(button):
            continue
        UiHelpers.highlight_toggle_button(button, str(entry["id"]) == active_section)

# A reference to WorkerManager is passed from main_map through
# city_ui.set_worker_manager() (it is called in the _ready of main_map — later than the _ready of
# city_ui, where the tab is created). Before it is passed, planned_consumption_map
# is empty: the tab works as before, only on the actual dynamics per tick.
func set_worker_manager(wm: Node):
    worker_manager = wm

func update_data(data: Dictionary):
    products = data.get("products", {})
    categories = data.get("categories", [])
    city_storage = data.get("city_storage", {})
    city_quality_detail = data.get("city_quality_detail", {})
    production_rates = data.get("production_rates", {})
    consumption_rates = data.get("consumption_rates", {})
    city_food_pool = data.get("city_food_pool", {})
    _planned_consumption_dirty = true
    _update_planned_consumption_map()
    planned_production_map = CityData.get_planned_production_map()

# Recalculates the cache of the planned consumption by worker_manager. If the reference has not
# been passed yet (the early calls before the initialization of main_map) — the map is empty, the tab
# works as before (only the actual dynamics per tick).
#
# The calculation is expensive, and the rebuild of the lists that follows the update of the data
# works with the very same data — therefore it is done once: the flag tells that the data of the
# city has changed since the last calculation.
func _update_planned_consumption_map():
    if not _planned_consumption_dirty:
        return
    _planned_consumption_dirty = false
    planned_consumption_map.clear()
    if worker_manager != null and is_instance_valid(worker_manager) \
            and worker_manager.has_method("get_planned_consumption_map"):
        planned_consumption_map = worker_manager.get_planned_consumption_map()
    # The planned consumption of the improvements (the pasture feed per cycle) lies in CityData:
    # worker_manager knows only about the professions, the city "all" and the demand of the buildings.
    var improvement_demand = CityData.get_improvement_planned_consumption()
    for pid in improvement_demand:
        for source_id in improvement_demand[pid]:
            var e: Dictionary = improvement_demand[pid][source_id]
            if not planned_consumption_map.has(pid):
                planned_consumption_map[pid] = {}
            var by_source: Dictionary = planned_consumption_map[pid]
            if not by_source.has(source_id):
                by_source[source_id] = {"amount": 0, "interval": float(e.get("interval", 0.0)), "count": 0, "is_group": false, "group_name": "", "is_population": false}
            var entry: Dictionary = by_source[source_id]
            entry["amount"] = int(entry.get("amount", 0)) + int(e.get("amount", 0))
            entry["count"] = int(entry.get("count", 0)) + int(e.get("count", 1))
            entry["interval"] = minf(float(entry.get("interval", 0.0)), float(e.get("interval", 0.0)))
    # The feeding of the population: it is added as the planned consumption for all the products
    # from city_food_pool. The total expense per second = (total_population - 1) ×
    # food_per_citizen (one citizen is the founder, he does not eat), the interval SIMULATION_TICK.
    # After the commit 5790016 the tooltip shows only the planned consumption —
    # therefore the actual "Feeding the population" is now present here as a
    # plan (consumption_sources is no longer maintained). count = the number of the eating
    # citizens, so that the tooltip of the UI shows "(N people)" next to the source.
    var eaters := int(max(0, CityData.total_population - 1))
    if eaters > 0:
        var pop_food_demand := eaters * int(CityData.food_per_citizen)
        for pid in CityData.city_food_pool:
            if not CityData.city_food_pool.get(pid, false):
                continue
            if not planned_consumption_map.has(pid):
                planned_consumption_map[pid] = {}
            var by_source_pop: Dictionary = planned_consumption_map[pid]
            by_source_pop[GameData.SRC_POP_FOOD] = {
                "amount": pop_food_demand,
                "interval": CityData.SIMULATION_TICK,
                "count": eaters,
                "is_group": false,
                "group_name": "",
                "is_population": true
            }

# The planned consumption of a particular resource: { "Source name" -> {...} }.
func _get_planned_for(prod_id: String) -> Dictionary:
    return planned_consumption_map.get(prod_id, {})

# The general rule of the resource list: the row is visible only when the player has
# a source of income — the stock in the storage, the production per tick or the planned
# production (an existing producer building with a citizen).
# The planned CONSUMPTION of the row does NOT add: the members of an @-group without their own income
# (figs and jujube when only grapes from "Fruits" are produced; millet
# when only wheat from "Grains" is extracted) do not
# appear in the list and do not show the plan label. The import, when it appears, will give
# the row an income through the production/stock and will work by the same rule.
# The single source of truth for the visibility of the row is this method (and refresh(),
# and update_values()).
func _is_displayable(prod_id: String) -> bool:
    var amount = city_storage.get(prod_id, 0)
    if amount > 0:
        return true
    var prod_val = production_rates.get(prod_id, 0)
    if prod_val > 0:
        return true
    return not planned_production_map.get(prod_id, {}).is_empty()

func _get_subgroup_name(subgroup_id: String) -> String:
    for g in GameData.groups:
        if g["id"] == subgroup_id:
            return g["name"]
    return subgroup_id

# Returns the array of the subgroups of the resource. It supports both a string and an array.
func _get_subgroups(data: Dictionary) -> Array:
    var subgroup = data.get("subgroup", "other")
    if subgroup is Array:
        return subgroup
    return [subgroup]

func _get_icon_texture(icon_file: String) -> Texture2D:
    return IconRegistry.get_texture(icon_file)

func refresh():
    # A full refresh: the list shows the goods of the city as they are now.
    #
    # The rows are rebuilt from scratch only when their composition or their look has
    # changed — the goods of the list, the domesticated animals, the palette or the
    # pictures. Otherwise the values of the rows that are already on the screen are
    # updated in place. Every text node of a row costs a shaping of the face of the
    # interface, and the rebuild of the rows is the most expensive part of the opening
    # of the city — the player opens it often, and the goods of a city rarely change
    # between two openings.
    _update_planned_consumption_map()
    if not _rebuild_required and _update_values_in_place():
        _update_education()
        return
    _rebuild_required = false

    _clear_list(storage_list)
    _clear_list(tamed_list)
    _clear_list(culture_list)
    happiness_label = null
    happiness_bar = null
    culture_income_row_labels.clear()
    culture_expense_row_labels.clear()
    food_toggles.clear()
    _hovered_food_id = ""
    amount_labels.clear()
    prod_labels.clear()
    cons_labels.clear()
    quality_labels.clear()
    displayed_products.clear()
    row_flow_labels.clear()
    active_flow_product = ""
    active_flow_name = ""
    if ui_helpers and is_instance_valid(ui_helpers):
        ui_helpers.hide_flow_tooltip()

    _fill_tamed_section()
    _fill_storage_section()
    _fill_culture_section()
    _fill_order_section()
    _fill_health_section()
    education_state.clear()
    _update_education()
    _fill_happiness_section()
    # The highlight of the buttons of the sections is a per-node override, so a rebuild of the
    # column re-asserts it together with the rows; on a change of the palette it is the only
    # thing that has to change there.
    _update_section_buttons()

# Asks for the rows to be rebuilt on the next full refresh: the palette or the pictures of
# the interface have changed, and the rows carry them as per-node overrides — a value
# update does not bring them back.
func request_rebuild() -> void:
    _rebuild_required = true

# Empties the list of a section. The rows are recreated from scratch on every full
# refresh — the sections are cheap, and a rebuilt list always matches the data of the city.
func _clear_list(list: Node) -> void:
    if list == null or not is_instance_valid(list):
        return
    for child in list.get_children():
        child.queue_free()

# --- The section "Tamed resources" ---

# The domesticated resources of the city, grouped by the subgroups.
func _fill_tamed_section() -> void:
    if tamed_list == null or not is_instance_valid(tamed_list):
        return
    _tamed_signature = _current_tamed_signature()
    if CityData.domesticated_resources.size() > 0:
        var title = Label.new()
        title.text = tr("Tamed resources:")
        title.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
        tamed_list.add_child(title)

        var animal_subgroups = {}
        for resource_id in CityData.domesticated_resources:
            var data = GameData.raw_resources.get(resource_id, {})
            for subgroup in _get_subgroups(data):
                if not animal_subgroups.has(subgroup):
                    animal_subgroups[subgroup] = []
                animal_subgroups[subgroup].append({"id": resource_id, "name": GameData.get_product_name(resource_id), "icon": data.get("icon", "")})

        for subgroup in animal_subgroups.keys():
            var subgroup_label = Label.new()
            subgroup_label.text = tr("  Subgroup: ") + _get_subgroup_name(subgroup)
            subgroup_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
            tamed_list.add_child(subgroup_label)

            for animal in animal_subgroups[subgroup]:
                var row = HBoxContainer.new()
                row.add_theme_constant_override("separation", 6) # the distance between the icon and the text
                # Hovering over the icon/name shows the price of the resource
                var animal_flow_labels: Array = []
                if not animal["icon"].is_empty():
                    var tex = _get_icon_texture(animal["icon"])
                    if tex:
                        var icon_rect = TextureRect.new()
                        icon_rect.texture = tex
                        icon_rect.custom_minimum_size = Vector2(40, 40)
                        icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
                        icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
                        # The icon does not stretch along the height of the row: if the row somehow
                        # becomes taller than 40 px (for example, due to a neighbouring label), the icon
                        # stays 40×40 and is simply centred, and not stretched into a
                        # column. By default SIZE_FILL stretches the TextureRect to the whole
                        # height, and STRETCH_SCALE distorts the picture.
                        icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
                        icon_rect.mouse_filter = Control.MOUSE_FILTER_PASS
                        icon_rect.mouse_entered.connect(_on_flow_hover.bind(animal["id"], animal["name"]))
                        icon_rect.mouse_exited.connect(_on_flow_exit.bind(animal["id"]))
                        row.add_child(icon_rect)
                        animal_flow_labels.append(icon_rect)
                var animal_label = Label.new()
                animal_label.text = animal["name"]
                animal_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
                animal_label.mouse_filter = Control.MOUSE_FILTER_PASS
                animal_label.mouse_entered.connect(_on_flow_hover.bind(animal["id"], animal["name"]))
                animal_label.mouse_exited.connect(_on_flow_exit.bind(animal["id"]))
                row.add_child(animal_label)
                animal_flow_labels.append(animal_label)
                tamed_list.add_child(row)
                row_flow_labels[animal["id"]] = animal_flow_labels

# --- The section "Storage" ---

# The goods of the city by the categories — the rows of the list follow this grouping.
func _grouped_displayable() -> Dictionary:
    var grouped := {}
    for prod_id in city_storage:
        # Science is not shown on the "Resources" tab: it is not a stored good,
        # but the research rate (see docs.md).
        if prod_id == "science":
            continue
        # The general rule of the list — see _is_displayable: the resource is visible only when
        # there is a source of income (the stock in the storage, the production per tick
        # or an existing producer building). The planned CONSUMPTION of the row
        # does not add: the members of an @-group without their own income (figs and jujube when
        # only grapes from "Fruits" are produced) do not get into the list and
        # do not show the plan label.
        if not _is_displayable(prod_id):
            continue
        var pdata = products.get(prod_id, {})
        var cat = pdata.get("category", "other")
        if not grouped.has(cat):
            grouped[cat] = []
        grouped[cat].append(prod_id)
    return grouped

# The categories of the grouped goods in the order of the rows: the categories of the data
# first, and the categories that are not in the data after them.
func _ordered_categories(grouped: Dictionary) -> Array:
    var ordered_cats := []
    for cat_entry in categories:
        var cat_id = cat_entry["id"]
        if grouped.has(cat_id):
            ordered_cats.append({"id": cat_id, "name": cat_entry["name"]})
    for cat_id in grouped.keys():
        var already = false
        for entry in ordered_cats:
            if entry["id"] == cat_id:
                already = true
                break
        if not already:
            ordered_cats.append({"id": cat_id, "name": cat_id})
    return ordered_cats

# The goods that the rows of the list show, in the order of the rows. It is the list that
# a rebuild of the rows would produce — the rows that are on the screen have to match it.
func _ordered_displayable() -> Array:
    var grouped := _grouped_displayable()
    var out: Array = []
    for cat_info in _ordered_categories(grouped):
        for prod_id in grouped[cat_info["id"]]:
            out.append(str(prod_id))
    return out

# True when the rows that are on the screen show exactly the goods that a rebuild would
# show: the same goods, in the same order. A good that appeared or disappeared — or the
# domesticated animals of the city — means that the rows have to be rebuilt.
func _composition_matches() -> bool:
    if _tamed_signature != _current_tamed_signature():
        return false
    var expected := _ordered_displayable()
    var shown := displayed_products.keys()
    if expected.size() != shown.size():
        return false
    for i in range(expected.size()):
        if expected[i] != str(shown[i]):
            return false
    return true

# The goods of the city by the categories.
func _fill_storage_section() -> void:
    if storage_list == null or not is_instance_valid(storage_list):
        return
    var grouped = _grouped_displayable()
    var ordered_cats = _ordered_categories(grouped)

    for cat_info in ordered_cats:
        var cat_id = cat_info["id"]
        var items = grouped[cat_id]
        if items.is_empty():
            continue
        storage_list.add_child(UiHelpers.build_category_header(cat_info["name"]))

        for prod_id in items:
            var amount = city_storage[prod_id]
            var pdata = products.get(prod_id, {})
            var product_name = GameData.get_product_name(prod_id)
            # The row shows the compact name ("Wool Clothes (+3)"), while its tooltips spell out
            # every added ingredient of a multi-type good ("Wool Clothes (+Woad, Baleen, Fur)").
            var tooltip_name = GameData.get_full_product_name(prod_id)
            var is_food = pdata.get("category") == "food"
            var row = HBoxContainer.new()
            row.add_theme_constant_override("separation", 6)
            storage_list.add_child(row)

            # The checkbox (only for the food)
            if is_food:
                var toggle := CheckBox.new()
                toggle.button_pressed = city_food_pool.get(prod_id, true)
                # It does not stretch to the height of the row: the row is 40 px tall because of
                # the icon, and a stretched CheckBox would draw its box far from the text.
                toggle.size_flags_vertical = Control.SIZE_SHRINK_CENTER
                toggle.toggled.connect(_on_food_toggle_toggled.bind(prod_id))
                toggle.mouse_entered.connect(_on_food_toggle_entered.bind(prod_id))
                toggle.mouse_exited.connect(_on_food_toggle_exited.bind(prod_id))
                row.add_child(toggle)
                food_toggles[prod_id] = toggle

            # The icon
            var icon_name = ""
            if GameData.raw_resources.has(prod_id):
                icon_name = GameData.raw_resources[prod_id].get("icon", "")
            elif GameData.products.has(prod_id):
                icon_name = GameData.products[prod_id].get("icon", "")
            if not icon_name.is_empty():
                var tex = _get_icon_texture(icon_name)
                if tex:
                    var icon_rect = TextureRect.new()
                    icon_rect.texture = tex
                    icon_rect.custom_minimum_size = Vector2(40, 40)
                    icon_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
                    icon_rect.stretch_mode = TextureRect.STRETCH_SCALE
                    # It does not stretch along the height of the row (see the same icon in the section
                    # of the domesticated resources above): the icon is always 40×40.
                    icon_rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
                    row.add_child(icon_rect)

            var name_label = Label.new()
            name_label.text = "%s: %d  " % [product_name, amount]
            # An explicit MOUSE_FILTER_PASS — otherwise the Label is STOP by default, and on
            # dragging/scrolling of the parent container the mouse events
            # may be "swallowed" by the row, and mouse_entered will not fire.
            name_label.mouse_filter = Control.MOUSE_FILTER_PASS
            row.add_child(name_label)
            amount_labels[prod_id] = name_label

            # The dynamics shows only the planned indicators.
            var green_label = Label.new()
            green_label.text = _format_prod_label(prod_id)
            green_label.add_theme_color_override("font_color", UI_THEME.color("income"))
            green_label.mouse_filter = Control.MOUSE_FILTER_PASS
            row.add_child(green_label)
            prod_labels[prod_id] = green_label

            var slash_label = Label.new()
            slash_label.text = " / "
            slash_label.mouse_filter = Control.MOUSE_FILTER_PASS
            row.add_child(slash_label)

            var red_label = Label.new()
            red_label.text = _format_cons_label(prod_id)
            red_label.add_theme_color_override("font_color", UI_THEME.color("expense"))
            red_label.mouse_filter = Control.MOUSE_FILTER_PASS
            row.add_child(red_label)
            cons_labels[prod_id] = red_label
            # Hovering over the name or the dynamics shows the tooltip of the sources
            var flow_row_labels_arr: Array = []
            for flow_lbl in [name_label, green_label, slash_label, red_label]:
                flow_lbl.mouse_entered.connect(_on_flow_hover.bind(prod_id, tooltip_name))
                flow_lbl.mouse_exited.connect(_on_flow_exit.bind(prod_id))
                flow_row_labels_arr.append(flow_lbl)
            row_flow_labels[prod_id] = flow_row_labels_arr

            # The breakdown by quality for this product
            _add_quality_label(row, prod_id, tooltip_name)

            displayed_products[prod_id] = true

func update_values():
    # A light refresh: we do not recreate the nodes, but update the texts of the existing ones.
    # If the composition of the list has changed (a source of income appeared or the last
    # one disappeared) — we call the full refresh.
    if not _update_values_in_place():
        refresh()
        return
    # The culture section shows the live amounts and flows, so it is refreshed on every value
    # update too; its rows are updated in place (their composition is stable).
    _update_happiness_ui()
    _update_culture_values()
    _update_order_values()
    _update_health_values()
    _update_education()

# Education is a flow, not an inventory. Keep labels alive between ticks for tooltips.
func _education_cell(grid: GridContainer, text: String, hint := "", heading := false) -> Label:
    var cell := Label.new()
    cell.text = text
    if grid.get_child_count() % grid.columns != 0:
        cell.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    if heading:
        cell.add_theme_color_override("font_color", UI_THEME.color("accent"))
    if not hint.is_empty():
        cell.tooltip_text = hint
        cell.mouse_filter = Control.MOUSE_FILTER_PASS
    grid.add_child(cell)
    return cell

func _education_grid(columns: int) -> GridContainer:
    var grid := GridContainer.new()
    grid.columns = columns
    grid.add_theme_constant_override("h_separation", 32)
    grid.add_theme_constant_override("v_separation", 6)
    education_list.add_child(grid)
    return grid

func _education_percent(value: float) -> String:
    return ("+" if value > 0 else "") + _format_flow_rate(value * 100.0) + "%"

func _update_education() -> void:
    if active_section != "education" or not is_instance_valid(education_list):
        return
    var counts := CityData.education_workers
    var state := [CityData.education, CityData.total_population, counts, CityData.enacted_laws.duplicate(), CityData.unlocked_technologies.duplicate(), TranslationServer.get_locale()]
    if education_state == state:
        return
    education_state = state
    _clear_list(education_list)
    education_list.add_child(_culture_group_header(tr("Education"), true))
    if not CityData.is_tech_unlocked("professional_schools"):
        education_list.add_child(_culture_group_header(tr("Research Schools to unlock education.")))
        return
    var budget := CityData.education_budget()
    var laws := _education_grid(2)
    for id in ["education_access", "tuition"]:
        var law: Dictionary = CityData.LAWS[id]
        _education_cell(laws, tr(law.name))
        _education_cell(laws, tr(law.options[CityData.law_value(id)]))
    _education_cell(laws, tr("Maximum reach"))
    _education_cell(laws, _format_flow_rate(budget.reach * 100) + "%")
    _education_cell(laws, tr("Students"))
    _education_cell(laws, _format_flow_rate(budget.students))
    _education_cell(laws, tr("School upkeep per second"))
    _education_cell(laws, _format_flow_rate(budget.upkeep))
    _education_cell(laws, tr("Teaching expenses per second"))
    _education_cell(laws, _format_flow_rate(budget.teaching))
    education_list.add_child(_culture_group_header(tr("Students are counted per course. Passive education has no tuition or scholarships.")))
    var passive := float(GameData.get_building_additional_yield("school").get("general_education", 0))
    var effect := CityData.education_effect("general_education")
    var forecast_general := CityData.education_effect("general_education", passive + CityData.school_yield("general_education"))
    var general: Dictionary = CityData.education.get("general_education", {})
    education_list.add_child(_culture_group_header(tr("General education: %s") % _education_percent(effect.bonus), true))
    education_list.add_child(_culture_group_header(tr("Each point covers one resident, including those without a job.")))
    education_list.add_child(_culture_group_header(tr("Forecast: one new teacher without writing sets. Each new school adds %s general capacity.") % _format_flow_rate(passive)))
    var summary := _education_grid(2)
    _education_cell(summary, tr("Total population"))
    _education_cell(summary, str(CityData.total_population))
    _education_cell(summary, tr("Schools (%d)") % int(general.get("schools", 0)))
    _education_cell(summary, _format_flow_rate(float(general.get("passive", 0))))
    _education_cell(summary, tr("Teachers (%d)") % int(general.get("teachers", 0)))
    _education_cell(summary, _format_flow_rate(float(general.get("taught", 0))))
    _education_cell(summary, tr("Students"))
    _education_cell(summary, _format_flow_rate(effect.students))
    _education_cell(summary, tr("Teaching capacity"))
    _education_cell(summary, _format_flow_rate(effect.capacity))
    _education_cell(summary, tr("Population covered"))
    _education_cell(summary, _format_flow_rate(effect.coverage * 100.0) + "%")
    _education_cell(summary, tr("Maximum bonus"))
    _education_cell(summary, _education_percent(effect.ceiling * budget.reach))
    _education_cell(summary, tr("Current bonus"))
    _education_cell(summary, _education_percent(effect.bonus), "", true)
    _education_cell(summary, tr("With one more general school"))
    _education_cell(summary, _education_percent(forecast_general.bonus))
    education_list.add_child(_culture_group_header(tr("Specialized bonuses (excluding general education)"), true))
    education_list.add_child(_culture_group_header(tr("Only active workplaces count. Vacant or idle workplaces add no professions.")))
    education_list.add_child(_culture_group_header(tr("More professions raise teaching capacity and the ceiling. More workers share that capacity.")))
    var supplies: Dictionary = GameData.get_profession_consumption_summary("teacher", "school").get("writing_set", {})
    var supplied_multiplier := 1.0 + float(supplies.get("production_bonus", 0.0))
    var output := _education_grid(8)
    output.add_theme_constant_override("h_separation", 16)
    for caption in [tr("Curriculum"), tr("Teachers"), tr("Professions"), tr("Workers"), tr("Students"), tr("Ceiling"), tr("Current"), tr("+1 school")]:
        _education_cell(output, caption, "", true)
    for pid in GameData.education_types:
        var targets: Array = GameData.education_types[pid]
        if "all" in targets or not CityData.is_tech_unlocked(GameData.products[pid].unlock_tech):
            continue
        var current := CityData.education_effect(pid)
        var extra := CityData.school_yield(pid)
        var forecast := CityData.education_effect(pid, extra)
        var supplied := CityData.education_effect(pid, extra * supplied_multiplier)
        var lines := PackedStringArray()
        lines.append(tr("Teacher efficiency from diversity: %s%%") % _format_flow_rate(current.efficiency * 100.0))
        lines.append(tr("Teaching capacity: %s → %s") % [_format_flow_rate(current.capacity), _format_flow_rate(forecast.capacity)])
        lines.append(tr("Worker load: %s") % _format_flow_rate(current.load))
        lines.append(tr("Gain: %s percentage points") % _format_flow_rate((forecast.bonus - current.bonus) * 100.0))
        lines.append(tr("If the new teacher uses writing sets: %s") % _education_percent(supplied.bonus))
        if current.workers == 0:
            lines.append(tr("No active workers in this field."))
        var names := PackedStringArray()
        for target in targets:
            names.append("%s: %d" % [GameData.get_profession_name(target), int(counts.get(target, 0))])
        for i in range(0, names.size(), 3):
            lines.append(" · ".join(names.slice(i, mini(i + 3, names.size()))))
        var hint := "\n".join(lines)
        _education_cell(output, GameData.format_resource_name(pid), hint)
        _education_cell(output, str(int(CityData.education.get(pid, {}).get("teachers", 0))), hint)
        _education_cell(output, "%d/%d" % [current.professions, targets.size()], hint)
        _education_cell(output, str(current.workers), hint)
        _education_cell(output, _format_flow_rate(current.students), hint)
        _education_cell(output, _education_percent(current.ceiling * budget.reach), hint)
        _education_cell(output, _education_percent(current.bonus), hint)
        _education_cell(output, _education_percent(forecast.bonus), hint, true)
    education_list.add_child(HSeparator.new())
    education_list.add_child(_culture_group_header(tr("Productivity by profession"), true))
    var table := _education_grid(3)
    for caption in [tr("Profession"), tr("Workers"), tr("Bonus")]:
        _education_cell(table, caption, "", true)
    for prof in counts:
        var sources := PackedStringArray()
        for pid in CityData.education:
            var bonus := CityData.education_bonus(prof, pid)
            if bonus > 0:
                sources.append(GameData.format_resource_name(pid) + ": " + _education_percent(bonus))
        var hint := "\n".join(sources)
        _education_cell(table, GameData.get_profession_name(prof), hint)
        _education_cell(table, str(counts[prof]))
        _education_cell(table, _education_percent(CityData.education_bonus(prof)), hint)


# Updates the values of the rows that are already on the screen. Returns false when the
# composition of the list has changed — the rows have to be rebuilt then.
func _update_values_in_place() -> bool:
    if not _composition_matches():
        return false
    for prod_id in city_storage:
        # Science is stored in city_storage, but hidden in the storage — it is displayed
        # as a separate pool on the "Technologies" tab (see docs.md).
        if prod_id == "science":
            continue
        # The general rule of the visibility of the row — see _is_displayable: the source
        # of income (the stock, the production per tick or the producer building).
        # The planned consumption of the row does not add.
        if not _is_displayable(prod_id):
            continue
        var amount_label = amount_labels.get(prod_id)
        if amount_label != null and is_instance_valid(amount_label):
            var prod_name = GameData.get_product_name(prod_id)
            amount_label.text = "%s: %d  " % [prod_name, city_storage.get(prod_id, 0)]
        var prod_label = prod_labels.get(prod_id)
        if prod_label != null and is_instance_valid(prod_label):
            prod_label.text = _format_prod_label(prod_id)
        var cons_label = cons_labels.get(prod_id)
        if cons_label != null and is_instance_valid(cons_label):
            cons_label.text = _format_cons_label(prod_id)
        var toggle = food_toggles.get(prod_id)
        if toggle != null and is_instance_valid(toggle):
            # Assigned only on a real change: a programmatic button_pressed emits toggled as well.
            var enabled = city_food_pool.get(prod_id, true)
            if toggle.button_pressed != enabled:
                toggle.button_pressed = enabled
        var q_label = quality_labels.get(prod_id)
        if q_label != null and is_instance_valid(q_label):
            _update_quality_label(q_label, prod_id)

    # We update the open quality tooltip with the fresh data (in real time).
    if active_quality_product != "" and ui_helpers and is_instance_valid(ui_helpers):
        if ui_helpers.quality_tooltip_panel.visible:
            var fresh_detail = city_quality_detail.get(active_quality_product, {})
            if fresh_detail.is_empty():
                ui_helpers.hide_quality_tooltip()
            else:
                ui_helpers.show_quality_tooltip(
                    get_viewport().get_mouse_position(),
                    active_quality_name,
                    fresh_detail
                )

    # We update the open tooltip of the sources of income/expense with the fresh data.
    # The planned consumption and production do not depend on the tick — they are taken from the caches
    # planned_consumption_map / planned_production_map. The actual production/
    # consumption in the tooltip is no longer shown (see the commit 5790016).
    if active_flow_product != "" and ui_helpers and is_instance_valid(ui_helpers):
        if ui_helpers.flow_tooltip_panel.visible:
            var special_yield = GameData.get_special_yield(active_flow_product)
            var fresh_planned = _get_planned_for(active_flow_product)
            var fresh_planned_prod = planned_production_map.get(active_flow_product, {})
            if special_yield.is_empty() and fresh_planned.is_empty() \
                    and fresh_planned_prod.is_empty() \
                    and GameData.get_price(active_flow_product) <= 0.0:
                ui_helpers.hide_flow_tooltip()
            else:
                ui_helpers.show_flow_tooltip(
                    get_viewport().get_mouse_position(),
                    active_flow_name,
                    special_yield,
                    active_flow_product,
                    fresh_planned,
                    fresh_planned_prod,
                    # The breakdown by quality — fresh: while the good is being written off,
                    # the levels in the tooltip must disappear together with the stock.
                    CityData.get_quality_breakdown(active_flow_product)
                )

    return true

# The domesticated resources of the city — the rows of the section "Tamed resources"
# follow them, and a new animal means a new row.
func _current_tamed_signature() -> Array:
    var out: Array = []
    for resource_id in CityData.domesticated_resources:
        out.append(str(resource_id))
    return out

# Adds a label with the breakdown by quality to the resource row.
# Only if there is data about the quality for the product (city_quality_detail).
func _add_quality_label(row: HBoxContainer, prod_id: String, product_name: String):
    var detail = city_quality_detail.get(prod_id, {})
    var total = 0
    for qid in detail:
        total += int(detail[qid])
    if total <= 0:
        return

    # RichTextLabel, and not Label: BBCode (the [color=…] tags) exists only on it, and it is
    # needed so that each percentage in the breakdown is painted in the colour of its level.
    var quality_label := RichTextLabel.new()
    quality_label.bbcode_enabled = true
    quality_label.fit_content = true
    quality_label.scroll_active = false
    # The line wrapping inside the label MUST be turned off. While it is on,
    # RichTextLabel cannot report the width of the contents to the container:
    # get_minimum_size() = (1, 0), HBoxContainer gives the label exactly this 1 px,
    # and "★ (33%/67%)" stands in a column letter by letter. Because of this the row
    # sprawled to ~200 px in height, and the resource icon (STRETCH_SCALE +
    # vertical FILL) stretched to 40×200 — "broken" icons, and
    # the blue star marker was 1 pixel wide. With AUTOWRAP_OFF the label
    # reports the real width of the text (≈90 px), the row stays 40 px, the icon
    # 40×40. Verified by a headless probe and by an integration test
    # (tests/test_resource_display_interval.gd, point 3e).
    quality_label.autowrap_mode = TextServer.AUTOWRAP_OFF
    # The text in the middle of the row: RichTextLabel has its own theme, and without this the text
    # is pressed to the top, while the neighbouring Labels stand in the middle.
    quality_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    # We take the font size from the row itself: the theme configures the Label (font_size), while
    # RichTextLabel has its own theme (normal_font_size), and without this the text in the row
    # could differ from the neighbouring labels.
    quality_label.add_theme_font_size_override("normal_font_size", row.get_theme_font_size("font_size"))
    var marker_text_color := UI_THEME.color("warning")
    marker_text_color.a = 0.9
    quality_label.add_theme_color_override("default_color", marker_text_color)
    quality_label.mouse_filter = Control.MOUSE_FILTER_PASS # we pass the clicks to the parent button
    # Showing the stars on hover — the tooltip with the breakdown by quality
    quality_label.mouse_entered.connect(_on_quality_hover.bind(prod_id, product_name))
    quality_label.mouse_exited.connect(_on_quality_exit)
    _update_quality_label(quality_label, prod_id)
    row.add_child(quality_label)
    quality_labels[prod_id] = quality_label

# Updates the text of the quality label: one blue star as the sign that
# the good has a quality, and the breakdown of the storage by levels — "★ (33%/67%)", where each
# percentage is painted in the colour of its level. All the levels are visible at once, and the
# percentages add up to 100%.
func _update_quality_label(label: RichTextLabel, prod_id: String):
    var detail = city_quality_detail.get(prod_id, {})
    var share_text: String = GameData.format_quality_share_text(detail)
    if share_text == "":
        label.hide()
        return
    label.show()
    # The star marker is always one and always blue (the interface accent): it is
    # the sign of "the good has a breakdown by quality", and not a quality level —
    # the levels are shown as the percentages on the right, each in its own colour.
    label.text = "[color=#%s]★[/color] %s" % [
        UiHelpers.quality_marker_color().to_html(false), share_text]

# Shows the tooltip with the breakdown by quality on hover.
func _on_quality_hover(prod_id: String, product_name: String):
    var detail = city_quality_detail.get(prod_id, {})
    if detail.is_empty():
        return
    active_quality_product = prod_id
    active_quality_name = product_name
    if ui_helpers and is_instance_valid(ui_helpers):
        ui_helpers.show_quality_tooltip(
            get_viewport().get_mouse_position(), product_name, detail)

# Hides the quality tooltip.
func _on_quality_exit():
    active_quality_product = ""
    active_quality_name = ""
    if ui_helpers and is_instance_valid(ui_helpers):
        ui_helpers.hide_quality_tooltip()

# The text of the red dynamics label. When there is a write-off per tick — the fact ("-10]")
# (the simulation tick = SIMULATION_TICK = 1 sec, therefore the fact per tick IS the
# expense per second); otherwise, if there is a planned consumption, — the average expense
# recalculated PER SECOND with the "≈" marker ("-1≈]"):
# amount × SIMULATION_TICK / interval for the interval entries and amount as is
# for the "per tick" ones (the recipes of the buildings). The reduction honestly shows the average
# expense: 10 units/100 sec = 0.1 units/sec.
func _format_cons_label(prod_id: String) -> String:
    var planned = _get_planned_for(prod_id)
    if planned.is_empty():
        return "-0]"
    var per_sec := 0.0
    for source_id in planned:
        var entry: Dictionary = planned[source_id]
        var amount = float(entry.get("amount", 0))
        var interval = float(entry.get("interval", 0))
        if interval > 0.0:
            per_sec += amount * CityData.SIMULATION_TICK / interval
        else:
            per_sec += amount
    if per_sec <= 0.0:
        return "-0]"
    var rate_text = str(int(round(per_sec))) if is_equal_approx(per_sec, round(per_sec)) else "%.1f" % per_sec
    return "-%s≈]" % rate_text

# The text of the green dynamics label. When there is a production per tick — the fact
# ("[+10") (the simulation tick = SIMULATION_TICK = 1 sec, the fact per tick IS the
# output per second); otherwise, if there is a planned production, — the average output
# recalculated PER SECOND with the "≈" sign: the recipes of the buildings are executed once per `time`
# seconds (see CityData.get_craft_time), the improvements output a per-second rate,
# therefore amount × SIMULATION_TICK / interval (an entry without an interval — "per
# tick", interval = 0 → amount).
func _format_prod_label(prod_id: String) -> String:
    var planned = planned_production_map.get(prod_id, {})
    if planned.is_empty():
        return "[+0"
    var per_sec := 0.0
    for source_id in planned:
        var entry: Dictionary = planned[source_id]
        var amount = float(entry.get("amount", 0))
        var interval = float(entry.get("interval", 0))
        if interval > 0.0:
            per_sec += amount * CityData.SIMULATION_TICK / interval
        else:
            per_sec += amount
    if per_sec <= 0.0:
        return "[+0"
    var rate_text = str(int(round(per_sec))) if is_equal_approx(per_sec, round(per_sec)) else "%.1f" % per_sec
    return "[+%s≈" % rate_text

# Shows the tooltip of the resource (the price + the sources of income/expense + the planned
# consumption) on hovering over the name or the dynamics on the "Resources" tab.
func _on_flow_hover(prod_id: String, product_name: String):
    var special_yield = GameData.get_special_yield(prod_id)
    var planned = _get_planned_for(prod_id)
    var planned_prod = planned_production_map.get(prod_id, {})
    active_flow_product = prod_id
    active_flow_name = product_name
    if ui_helpers and is_instance_valid(ui_helpers):
        ui_helpers.show_flow_tooltip(
            get_viewport().get_mouse_position(), product_name,
            special_yield, prod_id, planned, planned_prod,
            CityData.get_quality_breakdown(prod_id))

# Hides the tooltip of the sources; when moving to another label of the same row it does not flicker.
func _on_flow_exit(prod_id: String):
    var mouse_pos = get_viewport().get_mouse_position()
    var labels: Array = row_flow_labels.get(prod_id, [])
    for lbl in labels:
        if is_instance_valid(lbl) and lbl.get_global_rect().has_point(mouse_pos):
            return
    active_flow_product = ""
    active_flow_name = ""
    if ui_helpers and is_instance_valid(ui_helpers):
        ui_helpers.hide_flow_tooltip()

# The food checkbox writes the state straight into city_food_pool and asks the city interface
# to recount the food row of the top strip.
func _on_food_toggle_toggled(pressed: bool, prod_id: String):
    # A programmatic button_pressed in update_values() emits toggled too: a state that already
    # matches the pool is not an edit of the player and must not reach the city interface.
    if city_food_pool.get(prod_id, true) == pressed:
        return
    city_food_pool[prod_id] = pressed
    if get_parent().has_method("update_food_label"):
        get_parent().update_food_label()

func get_food_pool() -> Dictionary:
    return city_food_pool

func get_food_toggles() -> Dictionary:
    return food_toggles

# The cursor entered a food toggle: remember which product it is.
func _on_food_toggle_entered(prod_id: String):
    _hovered_food_id = prod_id

# The cursor left a food toggle: clear the hover if it was this one.
func _on_food_toggle_exited(prod_id: String):
    if _hovered_food_id == prod_id:
        _hovered_food_id = ""

# Returns the product id of the food toggle under the cursor, or "" if none.
func get_hovered_food_id() -> String:
    return _hovered_food_id

func get_production_rates() -> Dictionary:
    return production_rates

func get_consumption_rates() -> Dictionary:
    return consumption_rates

func _fill_order_section() -> void:
    if order_list == null or not is_instance_valid(order_list):
        return
    _clear_list(order_list)
    order_total = _culture_group_header("", true)
    order_income = _flow_label(true)
    order_expense = _flow_label(false)
    order_list.add_child(order_total)
    order_warning = Label.new()
    order_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    order_list.add_child(order_warning)
    order_list.add_child(_culture_group_header(tr("Income")))
    order_list.add_child(order_income)
    order_list.add_child(_culture_group_header(tr("Expense")))
    order_list.add_child(order_expense)
    _update_order_values()

func _update_order_values() -> void:
    if not is_instance_valid(order_total):
        return
    order_warning.text = CityData.crime_description()
    order_warning.visible = not order_warning.text.is_empty()
    if CityData.crime_tier() >= 2:
        order_warning.text += " " + tr("Production penalties exclude food and virtual resources.")
    var rate := CityData.get_public_order_balance()
    var sign_prefix := "+" if rate > 0 else ""
    order_total.text = tr("Public Order") + ": " + sign_prefix + _format_flow_rate(rate)
    var income_lines := PackedStringArray()
    income_lines.append(_flow_source_text(tr("City"), CityData.get_public_order_base_income(), true))
    if CityData.public_order_building_income > 0:
        income_lines.append(_flow_source_text(GameData.get_building_display_name("courthouse"),
                CityData.public_order_building_income, true))
    if CityData.lawkeeper_income() > 0:
        income_lines.append(_flow_source_text(GameData.get_profession_name("lawkeeper"),
                CityData.lawkeeper_income(), true))
    order_income.text = "\n".join(income_lines)
    order_expense.text = _flow_source_text(tr("Citizens"),
            CityData.get_public_order_expense(), false)

func _fill_health_section() -> void:
    if health_list == null or not is_instance_valid(health_list):
        return
    _clear_list(health_list)
    health_total = _culture_group_header("", true)
    health_income = _flow_label(true)
    health_expense = _flow_label(false)
    health_food_variety = Label.new()
    health_food_variety.add_theme_color_override("font_color", UI_THEME.color("income"))
    health_food_variety.mouse_filter = Control.MOUSE_FILTER_PASS
    health_crowding = _flow_label(false)
    health_list.add_child(health_total)
    health_warning = Label.new()
    health_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    health_list.add_child(health_warning)
    health_list.add_child(_culture_group_header(tr("Income")))
    health_list.add_child(health_income)
    health_list.add_child(_culture_group_header(tr("Expense")))
    health_list.add_child(health_expense)
    health_list.add_child(health_food_variety)
    health_list.add_child(health_crowding)
    _update_health_values()

func _update_health_values() -> void:
    if not is_instance_valid(health_total):
        return
    health_warning.text = CityData.health_description()
    health_warning.visible = not health_warning.text.is_empty()
    if CityData.health_tier() >= 2:
        health_warning.text += " " + tr("Production penalties exclude food and virtual resources.")
    var rate := CityData.get_health_balance()
    var sign_prefix := "+" if rate > 0 else ""
    health_total.text = tr("Health") + ": " + sign_prefix + _format_flow_rate(rate)
    var income_lines := PackedStringArray()
    income_lines.append(_flow_source_text(tr("City"), CityData.get_health_base_income(), true))
    if CityData.health_building_income > 0:
        income_lines.append(_flow_source_text(GameData.get_building_display_name("healer_house"),
                CityData.health_building_income, true))
    if CityData.health_worker_income > 0:
        income_lines.append(_flow_source_text(GameData.get_profession_name("healer"),
                CityData.health_worker_income, true))
    if CityData.get_health_improvement_income() > 0:
        income_lines.append(_flow_source_text(GameData.get_improvement_display_name("resort"),
                CityData.get_health_improvement_income(), true))
    health_income.text = "\n".join(income_lines)
    health_expense.text = _flow_source_text(tr("Citizens"),
            CityData.get_health_expense(), false)
    var food_relief := CityData.get_food_variety_relief()
    health_food_variety.visible = food_relief > 0.0
    if health_food_variety.visible:
        var food_state := CityData.get_food_variety_state()
        health_food_variety.text = CULTURE_BULLET + tr("Food variety") + ": −%d%%" \
                % roundi(food_relief * 100.0)
        health_food_variety.tooltip_text = tr("Food variety lowers the health drain: breadth of %d categories −%d%% and depth −%d%%.") \
                % [int(food_state.get("category_count", 0)),
                   roundi(float(food_state.get("breadth_value", 0.0)) * 100.0),
                   roundi(float(food_state.get("depth_value", 0.0)) * 100.0)]
    var crowding := CityData.get_health_crowding_multiplier()
    health_crowding.visible = crowding > 1.0
    if health_crowding.visible:
        health_crowding.text = CULTURE_BULLET + tr("Crowding") + ": +%d%%" \
                % roundi((crowding - 1.0) * 100.0)
        health_crowding.tooltip_text = tr("A crowded city needs more care per citizen: above %d residents the crowding raises the health drain.") \
                % int(GameData.game_balance.get("health_crowding_reference", 10.0))

func _fill_happiness_section() -> void:
    if happiness_section == null:
        return
    _clear_list(happiness_section)
    var happiness_row := HBoxContainer.new()
    happiness_row.add_theme_constant_override("separation", 0)
    happiness_row.add_child(_culture_icon(CULTURE_HAPPINESS_ICON, tr("Happiness")))
    happiness_label = Label.new()
    happiness_label.mouse_filter = Control.MOUSE_FILTER_PASS
    happiness_row.add_child(happiness_label)
    happiness_section.add_child(happiness_row)
    happiness_bar = ProgressBar.new()
    happiness_bar.custom_minimum_size = Vector2(0, 14)
    happiness_bar.show_percentage = false
    happiness_section.add_child(happiness_bar)
    happiness_section.add_child(_culture_group_header(tr("Happiness sources"), true))
    happiness_sources = Label.new()
    happiness_section.add_child(happiness_sources)
    # The conversion notes read "<count> <source icon> = 1 <happiness icon>": the icons
    # stand for the resources, and their tooltips name them.
    var ratio := float(GameData.game_balance.get("happiness_entertainment_ratio", 2.0))
    happiness_section.add_child(_culture_conversion_row(
            ratio, CULTURE_ENTERTAINMENT_ICON, tr("Entertainment")))
    var threshold := float(GameData.game_balance.get("public_order_happiness_threshold", 10.0))
    var order_ratio := float(GameData.game_balance.get("happiness_public_order_ratio", 2.0))
    happiness_section.add_child(_culture_conversion_row(
            order_ratio, CULTURE_PUBLIC_ORDER_ICON, tr("Public Order"),
            "%s %s" % [tr("above"), _format_flow_rate(threshold)]))
    var health_threshold := float(GameData.game_balance.get("health_happiness_threshold", 10.0))
    var health_ratio := float(GameData.game_balance.get("happiness_health_ratio", 2.0))
    happiness_section.add_child(_culture_conversion_row(
            health_ratio, CULTURE_HEALTH_ICON, tr("Health"),
            "%s %s" % [tr("above"), _format_flow_rate(health_threshold)]))
    _update_happiness_ui()

func _update_entertainment_title() -> void:
    var balance := CityData.get_entertainment_balance()
    entertainment_title.text = tr("Entertainment") + ": " + ("+" if balance > 0 else "") + _format_flow_rate(balance)

func _fill_culture_section() -> void:
    if not is_instance_valid(culture_list):
        return
    culture_income_row_labels.clear()
    culture_expense_row_labels.clear()
    entertainment_title = _culture_group_header("", true)
    culture_list.add_child(entertainment_title)
    _update_entertainment_title()
    var income_sources := CityData.get_entertainment_income_sources()
    if not income_sources.is_empty():
        culture_list.add_child(_culture_group_header(tr("Income")))
        for source in income_sources:
            _culture_flow_row(str(source), float(income_sources[source]), true)
    var expense_sources := CityData.get_entertainment_expense_sources()
    if not expense_sources.is_empty():
        culture_list.add_child(_culture_group_header(tr("Expense")))
        for source in expense_sources:
            _culture_flow_row(str(source), float(expense_sources[source]), false)

# Updates the texts of the culture rows in place. If the set of the sources has changed (a future
# mechanic adds a source), the rows are rebuilt instead.
func _update_culture_values() -> void:
    if culture_list == null or not is_instance_valid(culture_list):
        return
    var income_sources := CityData.get_entertainment_income_sources()
    var expense_sources := CityData.get_entertainment_expense_sources()
    if not _same_source_keys(culture_income_row_labels, income_sources) \
            or not _same_source_keys(culture_expense_row_labels, expense_sources):
        _clear_list(culture_list)
        _fill_culture_section()
        return
    _update_entertainment_title()
    for source in income_sources:
        var lbl: Label = culture_income_row_labels.get(str(source))
        if lbl != null and is_instance_valid(lbl):
            lbl.text = _flow_source_text(_source_label(str(source)),
                    float(income_sources[source]), true)
    for source in expense_sources:
        var lbl: Label = culture_expense_row_labels.get(str(source))
        if lbl != null and is_instance_valid(lbl):
            lbl.text = _flow_source_text(_source_label(str(source)),
                    float(expense_sources[source]), false)

# A header of the culture section. A block header (the "Entertainment" block) is drawn larger
# and in the accent colour so it reads as a title; the sub-headers ("Income"/"Expense") stay
# muted, like the group headers of the effects tab.
func _culture_group_header(text: String, is_block := false) -> Label:
    var header := Label.new()
    header.text = text
    if is_block:
        header.add_theme_font_size_override("font_size",
                header.get_theme_font_size("font_size") + 3)
        header.add_theme_color_override("font_color", UI_THEME.color("accent"))
    else:
        header.add_theme_color_override("font_color", UI_THEME.color("text_secondary"))
    return header

# Refreshes the happiness label and the progress bar. During a celebration the bar shows the
# frozen pool against the threshold while the label reports the celebration and its countdown.
func _update_happiness_ui() -> void:
    if happiness_label == null or not is_instance_valid(happiness_label):
        return
    var rates := CityData.get_happiness_source_rates()
    var lines := PackedStringArray()
    for source in rates:
        var contribution := float(rates[source])
        var sign_prefix := "+" if contribution > 0 else ""
        lines.append(CULTURE_BULLET + tr(source) + ": " + sign_prefix + _format_flow_rate(contribution))
    happiness_sources.text = "\n".join(lines)
    var amount := CityData.get_happiness_amount()
    var threshold := CityData.get_happiness_next_threshold()
    if CityData.is_celebration_active():
        var left := int(ceil(CityData.get_celebration_timer()))
        happiness_label.text = tr("Celebration! +50%% production — %ds left") % left
    else:
        var rate := CityData.get_happiness_rate_per_sec()
        var rate_text := "+0"
        if rate > 0.0:
            rate_text = "+%s" % _format_flow_rate(rate)
        elif rate < 0.0:
            rate_text = "-%s" % _format_flow_rate(-rate)
        happiness_label.text = tr(": %d / %d (%s/sec)") % [
            int(round(amount)), int(round(threshold)), rate_text]
    if happiness_bar != null and is_instance_valid(happiness_bar):
        happiness_bar.max_value = maxf(1.0, threshold)
        happiness_bar.value = clampf(amount, 0.0, threshold)

# The display label of an entertainment source: the service rows carry a plain English key
# (City, Citizens), while the entities carry a language-independent identifier (@bld:theater)
# that GameData resolves to the localized name.
func _source_label(source: String) -> String:
    if source.begins_with("@"):
        return GameData.get_source_display_name(source)
    return tr(source)

# --- The shared look of the sections that list sources of a flow ---
# Entertainment, public order and health all show their sources in the same column:
# a small indent, green income and red expense. These helpers own that look, so a
# new section only needs an empty container and one call to _flow_list.

const FLOW_MARGIN_LEFT := 8
const FLOW_ROW_SEPARATION := 4

# The scrollable, slightly indented list of a section. The scene may provide the nodes
# (the entertainment and public order sections do); a section with only an empty
# container gets the same nodes here.
func _flow_list(section: Control) -> Node:
    if section == null or not is_instance_valid(section):
        return null
    var scroll: ScrollContainer = null
    for child in section.get_children():
        if child is ScrollContainer:
            scroll = child as ScrollContainer
            break
    if scroll == null:
        scroll = ScrollContainer.new()
        scroll.name = "ScrollContainer"
        section.add_child(scroll)
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

    var margin: MarginContainer = null
    for child in scroll.get_children():
        if child is MarginContainer:
            margin = child as MarginContainer
            break
    if margin == null:
        margin = MarginContainer.new()
        margin.name = "SectionMargin"
        scroll.add_child(margin)
    margin.add_theme_constant_override("margin_left", FLOW_MARGIN_LEFT)

    var list: VBoxContainer = null
    for child in margin.get_children():
        if child is VBoxContainer:
            list = child as VBoxContainer
            break
    if list == null:
        list = VBoxContainer.new()
        list.name = "SectionList"
        margin.add_child(list)
    list.add_theme_constant_override("separation", FLOW_ROW_SEPARATION)
    return list

# The bullet of a source row: the income/expense sources read as a list.
const CULTURE_BULLET := "• "
# The icons that stand for the words "happiness", "entertainment" and "public order"
# in the rows of the resources tab.
const CULTURE_HAPPINESS_ICON := "happiness.png"
const CULTURE_ENTERTAINMENT_ICON := "entertainment_product.png"
const CULTURE_PUBLIC_ORDER_ICON := "public_order.png"
const CULTURE_HEALTH_ICON := "health.png"
# The inline size of these icons in the rows.
const CULTURE_ICON_SIZE := 24

# A small icon for an inline row: which icon, how large, and the hover tooltip.
func _culture_icon(icon_name: String, tooltip_text: String, size := CULTURE_ICON_SIZE) -> TextureRect:
    var tex := IconRegistry.get_texture(icon_name)
    var rect := TextureRect.new()
    if tex != null:
        rect.texture = tex
    rect.custom_minimum_size = Vector2(size, size)
    rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
    rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    if not tooltip_text.is_empty():
        rect.tooltip_text = tooltip_text
    return rect

# A conversion note: "<count> <source icon> [condition] = 1 <happiness icon>".
# The icons carry the names in their tooltips, so the row stays compact without
# repeating the words beside every picture.
func _culture_conversion_row(count: float, icon_name: String, icon_tooltip: String, condition: String = "") -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 0)
    var count_label := Label.new()
    count_label.text = _format_flow_rate(count) + " "
    count_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
    count_label.mouse_filter = Control.MOUSE_FILTER_PASS
    row.add_child(count_label)
    row.add_child(_culture_icon(icon_name, icon_tooltip))
    if not condition.is_empty():
        var condition_label := Label.new()
        condition_label.text = " " + condition + " "
        condition_label.add_theme_color_override("font_color", UI_THEME.color("text_muted"))
        condition_label.mouse_filter = Control.MOUSE_FILTER_PASS
        row.add_child(condition_label)
    var equals_label := Label.new()
    equals_label.text = " = "
    equals_label.mouse_filter = Control.MOUSE_FILTER_PASS
    row.add_child(equals_label)
    var one_label := Label.new()
    one_label.text = "1 "
    one_label.mouse_filter = Control.MOUSE_FILTER_PASS
    row.add_child(one_label)
    row.add_child(_culture_icon(CULTURE_HAPPINESS_ICON, tr("Happiness")))
    return row

# A label of a flow source: green for income, red for expense. Every section that lists
# sources uses it, so a palette change colours them the same way.
func _flow_label(is_income: bool) -> Label:
    var label := Label.new()
    label.add_theme_color_override("font_color",
            UI_THEME.color("income") if is_income else UI_THEME.color("expense"))
    label.mouse_filter = Control.MOUSE_FILTER_PASS
    return label

# One line of a source of a flow: a bulleted "<name>: +<rate>" / "<name>: -<rate>".
func _flow_source_text(source: String, amount: float, is_income: bool) -> String:
    return CULTURE_BULLET + "%s: %s%s" % [source,
            "+" if is_income else "-", _format_flow_rate(absf(amount))]

# A row of one source of the flow: the source name and its signed rate, bulleted as a list
# item. The label is kept in culture_income_row_labels / culture_expense_row_labels for an
# in-place update.
func _culture_flow_row(source: String, amount: float, is_income: bool) -> void:
    var label := _flow_label(is_income)
    label.text = _flow_source_text(_source_label(source), amount, is_income)
    culture_list.add_child(label)
    if is_income:
        culture_income_row_labels[source] = label
    else:
        culture_expense_row_labels[source] = label

# Formats a flow rate as a whole number when it is one, otherwise with one decimal.
func _format_flow_rate(value: float) -> String:
    return str(int(round(value))) if is_equal_approx(value, round(value)) else str(snappedf(value, 0.001))

# True when the stored rows show exactly the given sources (the same keys, regardless of order).
func _same_source_keys(stored: Dictionary, fresh: Dictionary) -> bool:
    if stored.size() != fresh.size():
        return false
    for key in stored:
        if not fresh.has(key):
            return false
    return true

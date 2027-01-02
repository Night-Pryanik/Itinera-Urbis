# external_trade_tab.gd
# The right column of the tab "Trade" — the foreign trade.
#
# The column is split into three sections: "Trade deals" (the deals with the towns), "Local
# trade partners" (the towns the city knows about) and "Distant trade partners" (the routes to
# the partners beyond the map). The sections are switched by small square buttons with icons
# and tooltips — the same look as the tab bar of the city. Every section has its own list; the
# deals and the local partners have their own sorting, and the state of one section does not
# touch the other.
#
# The section "Trade deals" lists both kinds of a deal with the towns (see
# town_trade_manager, which main_map forwards through get_town_contracts and
# get_town_deliveries):
#   · the STANDING CONTRACTS — what the city buys from which town every tick, for how much
#     and how long the goods are on the road;
#   · the ONE-TIME PURCHASES STILL ON THE ROAD — what the player bought and the road has not
#     carried to the city yet. Such a row is not settled, and it can be CANCELLED from here.
#
# A contract can be EDITED from here. A town carries one contract per good (see
# town_trade_manager), so the row carries an edit button: it unfolds an INLINE editor right
# under the row — the amount of the contract and what it costs per second, an "Update"
# action and a "Close the contract" action. The price is NOT editable: it is frozen at the
# signing of the deal, and a different price is a different deal — the way to it is "close
# the contract and sign a new one", which the editor offers as well. The town window is the
# other entry point (town_ui opens the settings of a good that carries a contract as an
# edit of it); both paths reach the same mechanics of town_trade_manager.
#
# A delivery can be CANCELLED from here — but only its UN-SHIPPED part: the goods already on
# the road cannot be recalled (see town_trade_manager.cancel_delivery). The row therefore
# carries a cancel action that unfolds a CONFIRMATION right under it, and the confirmation
# spells the outcome out in full: how much is still on the way, how much of it goes back into
# the warehouse of the town, how many coins go back into the treasury, and how much has
# already shipped and stays with the city. The player must never have to guess what a
# cancellation does.
#
# The two kinds are told apart by the `kind` field of a deal (see town_trade_manager.KIND_*),
# and not by the pair (town, good): a contract and a purchase of the same good from the same
# town can stand at the same time, so the pair is not unique across the list.
#
# The section "Local trade partners" is filled with the towns the player has discovered: a town is
# known when its hex lies in the known territory or has been scouted — the same condition under
# which the town is drawn on the map (town_manager.is_town_discovered). A town without a road
# stays in the list: the road gates the trade itself (town_manager.is_trade_available) and is
# shown by a marker in the row, but a town the player has already found must be visible before
# it is connected as well — that is exactly what the list is for.
#
# The section "Distant trade partners" holds the routes to the partners beyond the map (see
# foreign_trade_manager.get_route_views): the "New foreign route" action, the count of the
# available route slots and the rows of the routes, each with the cargo the carrier moves
# along the route and the progress of the voyage. The section is available only after the
# technology "Foreign Trade" is researched.
#
# The section buttons, sort bars and lists live in the scene CityUI.tscn
# (ContentPanel/TradePanel/Split/ExternalPlate/ExternalPanel). The route action is added here
# because it opens the shared trade window; the script also fills the lists and the tooltips.
extends Node

# The shared helpers: the highlight of the active button of a toggle group is common for the
# tab bar of the city and for the section bar of this column.
const UiHelpers = preload("res://scripts/ui_helpers.gd")
const UI_THEME = preload("res://scripts/ui_theme.gd")

signal town_focus_requested(row: int, col: int)
signal foreign_route_requested()

const SECTION_DEALS := "deals"
const SECTION_PARTNERS := "partners"
const SECTION_DISTANT := "distant"

# The sorting keys. They name the data, and not the buttons: the buttons only point at them, and
# the comparators (_deal_sort_value / _partner_sort_value) switch on them.
const SORT_NAME := "name"
const SORT_PRICE := "price"
const SORT_TYPE := "type"
const SORT_DISTANCE := "distance"

# The type of a deal: the city buys the goods from the town or sells them to it.
const DEAL_TYPE_BUY := "buy"
const DEAL_TYPE_SELL := "sell"

# The kind of a deal (see town_trade_manager.KIND_*): a standing contract, editable from
# here, or a one-time purchase whose goods are still on the road, cancellable from here.
# The pair (town, good) is the identity of a CONTRACT, and a purchase of the same good from
# the same town can stand beside it — so the kind, and not the pair, is what tells the two
# rows apart (see _deal_key).
const KIND_CONTRACT := "contract"
const KIND_DELIVERY := "delivery"

# The icons of the column. The icons are taken from the common registry IconRegistry (autoload):
# the index of the file names and the cache of the textures there are common for the whole
# project, so the column does not need its own walk of res://icons and its own cache.
const ICON_SECTION_DEALS := "market.png"
const ICON_SECTION_PARTNERS := "city.png"
const ICON_SECTION_DISTANT := "long_distance_trade.png"
const ICON_SORT_NAME := "sort_name.svg"
const ICON_SORT_PRICE := "sort_price.svg"
const ICON_SORT_TYPE := "sort_type.svg"
const ICON_SORT_DISTANCE := "sort_distance.svg"
const ICON_GO_TO := "goto.svg"
const ICON_ROAD := "road.png"
# The actions of the inline editor of a deal (see _build_deal_editor) and the pencil that
# unfolds it (see _make_deal_edit_button).
const ICON_EDIT := "contract_edit.svg"
const ICON_CONFIRM := "check.svg"
const ICON_CLOSE_CONTRACT := "contract_off.svg"
# The action that cancels a one-time purchase still on the road. The mark is the same "off"
# mark a closing contract carries — both end a deal — and what tells the two actions apart is
# the confirmation under the row: the contract editor says what the contract becomes, the
# confirmation spells out what a cancellation returns.
const ICON_CANCEL_DELIVERY := "contract_off.svg"

const ROW_HEIGHT := 26
const SWATCH_SIZE := 12
const GOTO_BUTTON_SIZE := 24
const ROAD_MARKER_SIZE := 18

# The step of the "+"/"−" buttons of the inline editor: units by default, tens with Ctrl,
# hundreds with Shift — the same idiom as the amount field of the town window (town_ui).
const STEP_UNITS := 1
const STEP_TENS := 10
const STEP_HUNDREDS := 100
const MAX_AMOUNT_LENGTH := 7
const EDITOR_FIELD_WIDTH := 80
const EDITOR_BUTTON_SIZE := 30
# The width the confirmation of a cancellation wraps at. The sentence it states is long on
# purpose — it names the numbers — so it must not stretch the column of the deals.
const CONFIRMATION_TEXT_WIDTH := 330

# The colours of the rows come from the palette, so that a card of a deal reads the same way
# after the player changes the theme: the caption, the price, and the two directions of money.
static func caption_color() -> Color:
    return UI_THEME.color("text_secondary")

static func price_color() -> Color:
    return UI_THEME.color("price")

# The same language as on the tab "Domestic trade" — what the treasury pays is red, what
# fills it is gold. A purchase spends the treasury, a sale fills it.
static func expense_color() -> Color:
    return UI_THEME.color("expense")

static func income_color() -> Color:
    return UI_THEME.color("warning")

# The scene nodes of the column (filled in setup).
var external_panel: Control = null
var route_capacity_label: Label = null
var carrier_label: Label = null
var deals_section: Control = null
var partners_section: Control = null
var distant_section: Control = null
var deals_list: Node = null
var partners_list: Node = null
var distant_list: Node = null
# The groups of the buttons: [{ "button": Button, "id": section }] and
# [{ "button": Button, "key": sort key }].
var section_buttons: Array = []
var deals_sort_buttons: Array = []
var partners_sort_buttons: Array = []

var ui_helpers: Node = null
# The reference to MainMap (see set_map): the column reads the discovered towns and the distance
# to them from there.
var main_map: Node = null

var active_section: String = SECTION_DEALS

# The sorting of both sections. The keys and the directions are kept separately: the sections
# show different lists, and switching a section must not reshuffle the other one.
var deals_sort_key: String = SORT_NAME
var deals_descending: bool = false
var partners_sort_key: String = SORT_NAME
var partners_descending: bool = false

# The labels of the composition of the lists, used to tell "the rows have not changed" from
# "the rows have to be rebuilt". A rebuild resets the scrolling of the list and drops the
# tooltip under the cursor (an assignment of tooltip_text removes the shown window), therefore
# an unchanged list must cost nothing — exactly as the cards of the domestic trade do it
# (see trade_tab._signature_of).
var _deals_signature: String = ""
var _partners_signature: String = ""
var _routes_signature: String = ""

# The inline editor of the deals section. One editor is open at a time, keyed by the deal
# it edits ("town_id|product_id" — the identity of a standing contract, see
# town_trade_manager). The editor is a part of the list and is rebuilt with it, so the
# controls below are re-created on every refresh; the key is what survives and tells
# _fill_deals which row to unfold the editor under.
var _editing_deal_key: String = ""
# The deal the open editor edits (a copy), and the controls of that editor. They are null
# while no editor is unfolded.
var _deal_editor_deal: Dictionary = {}
var _deal_amount_edit: LineEdit = null
var _deal_total_label: RichTextLabel = null
var _deal_update_button: Button = null
# The guard against a feedback loop while the code writes the amount into the field.
var _suppress_deal_edit: bool = false

# The labels of the delivery rows that tick down while the goods are on the road, keyed by the
# deal ("kind|town|good"). A delivery row is rebuilt only when the list changes structurally
# (see _deals_signature_of): its numbers are rewritten in place (_sync_delivery_rows), so that
# a purchase on its way does not rebuild the list — and therefore does not reset the scroll of
# the deals and does not overwrite the amount the player is typing into the editor of a
# contract — once per second.
var _delivery_amount_labels: Dictionary = {}

# The delivery the unfolded confirmation would cancel (a copy of its row). It is empty while no
# confirmation is unfolded.
var _delivery_confirm_deal: Dictionary = {}

# Opens the shared town-trade window in foreign-partner mode.
var _route_button: Button = null
# The live parts of the route rows, keyed by the route id: the status label, the bar of the
# voyage and the cargo line. A route row is rebuilt only when its structure changes (see
# _routes_signature_of); its remaining time and progress are rewritten in place (see
# _sync_route_rows).
var _route_rows: Dictionary = {}

func setup(panel: Control, helpers: Node) -> void:
    external_panel = panel
    ui_helpers = helpers
    if panel == null or not is_instance_valid(panel):
        return
    deals_section = panel.get_node_or_null("DealsSection")
    partners_section = panel.get_node_or_null("PartnersSection")
    distant_section = panel.get_node_or_null("DistantSection")
    carrier_label = Label.new()
    carrier_label.name = "CarrierLabel"
    carrier_label.visible = false
    carrier_label.add_theme_color_override("font_color", caption_color())
    route_capacity_label = Label.new()
    route_capacity_label.name = "RouteCapacityLabel"
    route_capacity_label.visible = false
    route_capacity_label.add_theme_color_override("font_color", caption_color())
    route_capacity_label.tooltip_text = tr("Free trade route slots out of the staffed market capacity")
    var capacity_parent: Control = distant_section if distant_section != null else panel
    capacity_parent.add_child(carrier_label)
    capacity_parent.add_child(route_capacity_label)
    if distant_section != null:
        distant_section.move_child(carrier_label, 0)
        distant_section.move_child(route_capacity_label, 1)
    deals_list = panel.get_node_or_null("DealsSection/DealsScroll/DealsList")
    partners_list = panel.get_node_or_null("PartnersSection/PartnersScroll/PartnersList")
    distant_list = panel.get_node_or_null("DistantSection/DistantScroll/DistantList")
    section_buttons = [
        {"button": panel.get_node_or_null("SectionsBar/DealsButton"), "id": SECTION_DEALS},
        {"button": panel.get_node_or_null("SectionsBar/PartnersButton"), "id": SECTION_PARTNERS},
        {"button": panel.get_node_or_null("SectionsBar/DistantButton"), "id": SECTION_DISTANT},
    ]
    deals_sort_buttons = [
        {"button": panel.get_node_or_null("DealsSection/SortBar/NameSortButton"), "key": SORT_NAME},
        {"button": panel.get_node_or_null("DealsSection/SortBar/PriceSortButton"), "key": SORT_PRICE},
        {"button": panel.get_node_or_null("DealsSection/SortBar/TypeSortButton"), "key": SORT_TYPE},
    ]
    partners_sort_buttons = [
        {"button": panel.get_node_or_null("PartnersSection/SortBar/NameSortButton"), "key": SORT_NAME},
        {"button": panel.get_node_or_null("PartnersSection/SortBar/DistanceSortButton"), "key": SORT_DISTANCE},
    ]
    _setup_icons()
    _connect_buttons()
    if not LocalizationManager.locale_changed.is_connected(_on_locale_changed):
        LocalizationManager.locale_changed.connect(_on_locale_changed)
    _switch_section(active_section)

# The reference to MainMap. The column reads the towns discovered by the player and the distance
# to them from it; the jump to a town goes the other way — by the signal town_focus_requested,
# so that the column does not close the interface of the city behind the back of its owner.
func set_map(map_node: Node) -> void:
    main_map = map_node
    # The lists of the towns and of the routes are rebuilt from the new map: the signatures of
    # the old one must not pass as "nothing has changed".
    _partners_signature = ""
    _routes_signature = ""
    _update_route_capacity_label()

# A full rebuild of the column: the sections, the sort buttons and all three lists. It is called on
# opening the tab, on the structural changes of the city and on a change of the language (the
# tooltips and the labels of the rows are assembled in the code, and the engine does not
# translate them again).
func refresh() -> void:
    _switch_section(active_section)
    _update_sort_buttons()
    _refresh_deals()
    _refresh_partners()
    _refresh_routes()
    _update_route_capacity_label()

# The light update of the resource display era (see city_ui._refresh_light). Every section
# compares the composition of its list against the signature first, so an unchanged list costs
# nothing and does not lose its scrolling and its tooltips.
func update_values() -> void:
    _refresh_deals()
    _refresh_partners()
    _refresh_routes()
    _update_route_capacity_label()


func _update_route_capacity_label() -> void:
    _ensure_route_button()
    var capacity := 0
    var routes: Array = []
    if main_map != null and is_instance_valid(main_map):
        if main_map.has_method("get_foreign_route_capacity"):
            capacity = int(main_map.get_foreign_route_capacity())
        if main_map.has_method("get_foreign_routes"):
            routes = main_map.get_foreign_routes()
    var available := maxi(0, capacity - routes.size())
    # The distant partners exist only after the technology of the foreign trade is researched:
    # its section button stays hidden until then.
    var unlocked := CityData.is_tech_unlocked("long_distance_trade")
    var distant_button: Button = _button_of(section_buttons, SECTION_DISTANT)
    if distant_button != null and is_instance_valid(distant_button):
        distant_button.visible = unlocked
    if not unlocked and active_section == SECTION_DISTANT:
        _switch_section(SECTION_DEALS)
    if route_capacity_label != null and is_instance_valid(route_capacity_label):
        route_capacity_label.visible = unlocked
        if unlocked:
            route_capacity_label.text = tr("Available trade routes: %d / %d") % [available, capacity]
    if carrier_label != null and is_instance_valid(carrier_label):
        carrier_label.visible = unlocked
        if unlocked:
            _update_carrier_label()
    _update_route_button(available, capacity, routes)


# The label of the section names the carrier of each transport mode now and its cargo, one
# line per mode; the tooltip gives the share of the partner's round trip each carrier takes,
# the carrier good it spends per completed voyage (a carrier that is a good of the city)
# and, when the city has a road level above the trail, the voyage effect of that road.
func _update_carrier_label() -> void:
    var lines: Array = []
    var tooltips: Array = []
    for mode in ["sea", "land"]:
        var carrier := CityData.get_foreign_carrier(mode)
        if carrier.is_empty():
            continue
        var mode_name := tr("Sea") if mode == "sea" else tr("Land")
        var capacity := int(CityData.get_foreign_carrier_capacity(mode)) \
                if CityData.has_method("get_foreign_carrier_capacity") \
                else maxi(0, int(carrier.get("capacity", 100)))
        lines.append(tr("%s: %s — %d units per voyage") % [mode_name,
                str(carrier.get("name", "")), maxi(0, capacity)])
        var tooltip := tr("%s: voyage time %d%% of the partner's round trip") % [mode_name,
                int(round(clampf(float(carrier.get("time_factor", 1.0)), 0.01, 10.0) * 100.0))]
        var wear := int(CityData.get_foreign_carrier_wear_amount(carrier)) \
                if CityData.has_method("get_foreign_carrier_wear_amount") else 0
        if wear > 0:
            tooltip += "\n" + tr("%s: spends %d %s per completed voyage") % [mode_name, wear,
                    GameData.get_product_name(str(carrier.get("item", "")))]
        tooltips.append(tooltip)
    var road_level := int(GameData.get_max_unlocked_road_level())
    var road: Dictionary = GameData.get_road_by_level(road_level)
    var road_time := float(road.get("voyage_time_reduction", 0.0))
    var road_incident := float(road.get("voyage_incident_reduction", 0.0))
    if road_level > 1 and (road_time > 0.0 or road_incident > 0.0):
        tooltips.append(tr("Land roads (%s): -%d%% voyage time, -%.2f delay chance") % [
                GameData.get_road_name(road_level), int(round(road_time * 100.0)), road_incident])
    tooltips.append(tr("Research new technologies to move larger, faster carriers."))
    carrier_label.text = "\n".join(PackedStringArray(lines))
    carrier_label.tooltip_text = "\n".join(PackedStringArray(tooltips))


# The action is available only while a free route slot exists; a disabled button carries the
# reason in its tooltip.
func _update_route_button(available: int, capacity: int, routes: Array) -> void:
    if _route_button == null or not is_instance_valid(_route_button):
        return
    _route_button.disabled = available <= 0
    if available > 0:
        _route_button.tooltip_text = tr("A route to a partner beyond the map. It needs a trader on the foreign trade recipe in the market.")
        return
    for route in routes:
        if bool(route.get("retiring", false)):
            _route_button.tooltip_text = tr("The trader's last route is still at sea: the next one starts after it.")
            return
    if capacity <= 0:
        _route_button.tooltip_text = tr("No trader runs a foreign route: put a trader on the foreign trade recipe.")
        return
    _route_button.tooltip_text = tr("No free trade route slots: recall a route or put another trader on the foreign trade recipe.")

# --- THE SECTIONS ---

# The switch of the sections. The sections are ordinary panels with manual visibility — the same
# approach as with the tabs of the city (city_ui._switch_tab): a TabContainer would bring its own
# styling and would not let the switch buttons sit in the header row of the column.
func _switch_section(section_id: String) -> void:
    active_section = section_id
    if deals_section != null and is_instance_valid(deals_section):
        deals_section.visible = section_id == SECTION_DEALS
    if partners_section != null and is_instance_valid(partners_section):
        partners_section.visible = section_id == SECTION_PARTNERS
    if distant_section != null and is_instance_valid(distant_section):
        distant_section.visible = section_id == SECTION_DISTANT
    _update_section_buttons()

# Shows one of the sections of the column (see SECTION_*). The city interface returns the player
# here through city_ui.show_trade_tab after the foreign trade window closes.
func show_section(section_id: String) -> void:
    if section_id == SECTION_DISTANT and not CityData.is_tech_unlocked("long_distance_trade"):
        return
    _switch_section(section_id)

func _on_section_pressed(section_id: String) -> void:
    _switch_section(section_id)

func _update_section_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button == null or not is_instance_valid(button):
            continue
        UiHelpers.highlight_toggle_button(button, str(entry["id"]) == active_section)

# --- THE SORTING ---

# A click on a sort button. Another key — the section switches to it and sorts in the ascending
# order; the same key — the order reverses. The same idiom as the priority button of the
# consumption (see trade_tab._on_priority_pressed): the pair "key + direction" is reachable with
# a single row of buttons.
func _on_deals_sort_pressed(key: String) -> void:
    if deals_sort_key == key:
        deals_descending = not deals_descending
    else:
        deals_sort_key = key
        deals_descending = false
    _update_sort_buttons()
    _refresh_deals()

func _on_partners_sort_pressed(key: String) -> void:
    if partners_sort_key == key:
        partners_descending = not partners_descending
    else:
        partners_sort_key = key
        partners_descending = false
    _update_sort_buttons()
    _refresh_partners()

# The state of the buttons: the active key is highlighted (the same accent as the tab bar of the
# city), and the tooltip says what the button sorts by, in which direction the list stands now
# and what a click will do.
func _update_sort_buttons() -> void:
    for entry in deals_sort_buttons:
        _apply_sort_button(entry["button"], _deal_sort_label(str(entry["key"])),
                str(entry["key"]) == deals_sort_key, deals_descending)
    for entry in partners_sort_buttons:
        _apply_sort_button(entry["button"], _partner_sort_label(str(entry["key"])),
                str(entry["key"]) == partners_sort_key, partners_descending)

func _apply_sort_button(button: Button, label: String, active: bool, descending: bool) -> void:
    if button == null or not is_instance_valid(button):
        return
    UiHelpers.highlight_toggle_button(button, active)
    var lines: Array = [label]
    if active:
        lines.append(tr("Descending") if descending else tr("Ascending"))
    lines.append(tr("Click: sort the list; a repeated click reverses the order"))
    button.tooltip_text = "\n".join(lines)

func _deal_sort_label(key: String) -> String:
    match key:
        SORT_PRICE:
            return tr("By resource price")
        SORT_TYPE:
            return tr("By deal type")
        _:
            return tr("By resource name")

func _partner_sort_label(key: String) -> String:
    return tr("By distance to the town") if key == SORT_DISTANCE else tr("By town name")

# The comparison of two rows by the key of the section. The tie-breaker is always the name:
# without it the order of the rows with an equal key depended on the order of the source list,
# which is not defined, and the list would reshuffle between the refreshes.
func _row_less(left_value: Variant, right_value: Variant,
        left_name: String, right_name: String, descending: bool) -> bool:
    if left_value == right_value:
        return left_name.to_lower() < right_name.to_lower()
    if descending:
        return left_value > right_value
    return left_value < right_value

func _sorted_deals(deals: Array) -> Array:
    var result: Array = deals.duplicate()
    result.sort_custom(func(a, b): return _row_less(
            _deal_sort_value(a), _deal_sort_value(b),
            str(a.get("name", "")), str(b.get("name", "")), deals_descending))
    return result

func _sorted_partners(partners: Array) -> Array:
    var result: Array = partners.duplicate()
    result.sort_custom(func(a, b): return _row_less(
            _partner_sort_value(a), _partner_sort_value(b),
            str(a.get("name", "")), str(b.get("name", "")), partners_descending))
    return result

# The value a deal is sorted by. The type is sorted by its place in the order "buy → sell" and
# not by its text: the names of the types are translated, and the order of the list must not
# depend on the language.
func _deal_sort_value(deal: Dictionary) -> Variant:
    match deals_sort_key:
        SORT_PRICE:
            return int(deal.get("price", 0))
        SORT_TYPE:
            return 1 if str(deal.get("type", DEAL_TYPE_BUY)) == DEAL_TYPE_SELL else 0
        _:
            return str(deal.get("name", "")).to_lower()

func _partner_sort_value(partner: Dictionary) -> Variant:
    if partners_sort_key == SORT_DISTANCE:
        return int(partner.get("distance", 0))
    return str(partner.get("name", "")).to_lower()

# --- THE SECTION "TRADE DEALS" ---

# Both kinds of a deal with the towns — the source of the section: the standing contracts and
# the one-time purchases whose goods are still on the road (see main_map.get_town_contracts
# and main_map.get_town_deliveries). Every deal is a purchase — the city buys from the town
# (see town_trade_manager) — so the type of every row is "buy" and the row is painted as an
# expense.
#
# The shape of a deal (the contract of _build_deal_row and the delivery of
# _build_delivery_row):
#
#   kind        "contract" or "delivery" (see town_trade_manager.KIND_*) — the two can stand
#               at the same time for one pair (town, good), so the kind is what tells them apart
#   town_id     the id of the town from town_manager (service: it is not shown)
#   town_name   the name of the town the deal is made with
#   product_id  the id of the goods
#   name        the display name of the goods — the row shows it
#   icon        the file name of the icon of the goods (see IconRegistry)
#   type        "buy" — the city buys the goods from the town, "sell" — the city sells them
#   price       coins per unit: frozen at the signing of a contract, the price of the last
#               purchase of a delivery
#   amount      a contract: the units the town owes per second; a delivery: the units still
#               on the way
#   cost        a contract: the coins the treasury pays per second; a delivery: the coins paid
#               for the units still on the way — what a cancellation returns
#   ordered     a delivery only: the units bought in total
#   delivery_time  the transit delay of the route from the town (sec)
func _collect_deals() -> Array:
    if main_map == null or not is_instance_valid(main_map):
        return []
    var deals: Array = []
    if main_map.has_method("get_town_contracts"):
        deals.append_array(main_map.get_town_contracts())
    if main_map.has_method("get_town_deliveries"):
        deals.append_array(main_map.get_town_deliveries())
    return deals

# The signature of the deals list: everything a row shows plus the sorting in force. Any change
# rebuilds the rows — the rows of this section have no in-place update, and a rebuild is exactly
# what shows the fresh prices.
#
# The numbers of a delivery that tick down while its goods are on the road — the units still on
# the way and the coins a cancellation would return — are deliberately NOT in the signature:
# they change every second, and a rebuild for them would reset the scroll of the list and would
# overwrite the amount the player is typing into the editor of a contract. They are rewritten in
# place instead (see _sync_delivery_rows). The units a delivery was ORDERED by, on the other
# hand, are in the signature: they change only when a second purchase adds to the first, and
# that is a change of the row.
func _deals_signature_of(deals: Array) -> String:
    var parts: Array = [deals_sort_key, "1" if deals_descending else "0"]
    for deal in deals:
        var is_delivery := _deal_kind(deal) == KIND_DELIVERY
        parts.append("%s|%s|%s|%s|%s|%d|%d|%d|%.2f" % [
            _deal_kind(deal), str(deal.get("product_id", "")), str(deal.get("town_id", "")),
            str(deal.get("type", "")), str(deal.get("name", "")), int(deal.get("price", 0)),
            int(deal.get("ordered", 0)) if is_delivery else int(deal.get("amount", 0)),
            int(deal.get("cost", 0)) if not is_delivery else 0,
            float(deal.get("delivery_time", 0.0))])
    return ";".join(PackedStringArray(parts))

func _refresh_deals() -> void:
    var deals: Array = _sorted_deals(_collect_deals())
    # The numbers of the delivery rows are brought up to date BEFORE the signature is compared:
    # they are not a part of it (see _deals_signature_of), so a delivery that is simply shipping
    # must not rebuild anything — but it must still be seen to ship.
    _sync_delivery_rows(deals)
    var signature := _deals_signature_of(deals)
    if signature == _deals_signature:
        return
    _deals_signature = signature
    _fill_deals(deals)

func _fill_deals(deals: Array) -> void:
    # The panels are rebuilt together with the rows: the controls of the previous build are
    # freed with them, and the fields must not point at the dead nodes anymore.
    _deal_editor_deal = {}
    _deal_amount_edit = null
    _deal_total_label = null
    _deal_update_button = null
    _delivery_confirm_deal = {}
    _delivery_amount_labels = {}
    var rows: Array = []
    var panel_shown := false
    for deal in deals:
        rows.append(_build_deal_row(deal))
        # The panel of a deal unfolds right under its row — the editor of a contract, the
        # confirmation of a delivery (see _build_deal_panel) — so a refresh shows the fresh
        # numbers of the open panel as well.
        if _is_deal_edited(deal):
            rows.append(_build_deal_panel(deal))
            panel_shown = true
    # A deal can vanish behind the back of the panel: a contract that cannot be paid or
    # fulfilled is torn by the tick (see town_trade_manager), and a delivery whose goods have
    # all been shipped is settled and leaves the list. The key of a deal that is no longer in
    # the list is dropped, so the panel does not unfold by itself later if the good happens to
    # get a new deal.
    if not panel_shown:
        _editing_deal_key = ""
    _fill_list(deals_list, rows, tr("No trade deals yet"))

# The panel of a deal, unfolded right under its row. The kind decides which one it is: a
# contract is EDITED (see _build_deal_editor), a delivery is CANCELLED (see
# _build_delivery_confirmation). The two are keyed apart (see _deal_key), so a contract and a
# purchase of the same good can each have their own panel — though only one is open at a time.
func _build_deal_panel(deal: Dictionary) -> PanelContainer:
    if _deal_kind(deal) == KIND_DELIVERY:
        return _build_delivery_confirmation(deal)
    return _build_deal_editor(deal)

# One row of the section. The kind decides what a row is (see _build_delivery_row for a
# delivery): the row of a CONTRACT is the goods and its volume, the town the deal is made with,
# the type of the deal, the payment of the contract and the delivery time. The type is painted
# in the colours of the interface (a purchase spends the treasury, a sale fills it), and so is
# the payment, so the row is read at a glance.
func _build_deal_row(deal: Dictionary) -> HBoxContainer:
    if _deal_kind(deal) == KIND_DELIVERY:
        return _build_delivery_row(deal)
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.custom_minimum_size = Vector2(0, ROW_HEIGHT)

    var icon_tex := IconRegistry.get_texture(str(deal.get("icon", "")))
    if icon_tex != null:
        var icon := TextureRect.new()
        icon.texture = icon_tex
        icon.custom_minimum_size = Vector2(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
        icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
        row.add_child(icon)

    var name_label := Label.new()
    name_label.text = str(deal.get("name", ""))
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(name_label)

    # The volume of the contract: the units the town owes per second. The row shows
    # the compact "×N", and the word "per second" lives in the tooltip — the rhythm
    # of the payment is stated by the cost label next to it.
    if deal.has("amount"):
        var amount_label := Label.new()
        amount_label.text = tr("×%d") % int(deal.get("amount", 0))
        amount_label.add_theme_color_override("font_color", caption_color())
        amount_label.custom_minimum_size = Vector2(34, 0)
        amount_label.mouse_filter = Control.MOUSE_FILTER_STOP
        amount_label.tooltip_text = tr("%d units per second") % int(deal.get("amount", 0))
        row.add_child(amount_label)

    var town_label := Label.new()
    town_label.text = str(deal.get("town_name", ""))
    town_label.add_theme_color_override("font_color", caption_color())
    town_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(town_label)

    var deal_type := str(deal.get("type", DEAL_TYPE_BUY))
    var type_label := Label.new()
    type_label.text = _deal_type_name(deal_type)
    type_label.add_theme_color_override("font_color", _deal_type_color(deal_type))
    type_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(type_label)

    if deal.has("cost"):
        # The payment of the contract. The type decides the direction of the money: a
        # purchase is what the treasury spends every second, a sale is what it receives.
        var cost_label := UiHelpers.make_money_label()
        var is_sale := deal_type == DEAL_TYPE_SELL
        var cost_text := UiHelpers.money_rate(str(int(deal.get("cost", 0))))
        cost_label.text = (tr("Income: %s") % cost_text) if is_sale \
                else (tr("Cost: %s") % cost_text)
        cost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        cost_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        cost_label.custom_minimum_size = Vector2(92, 0)
        cost_label.add_theme_color_override("default_color",
                income_color() if is_sale else expense_color())
        cost_label.mouse_filter = Control.MOUSE_FILTER_STOP
        row.add_child(cost_label)
    else:
        var price_label := UiHelpers.make_money_label()
        price_label.text = UiHelpers.money(str(int(deal.get("price", 0))))
        price_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
        price_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
        price_label.custom_minimum_size = Vector2(44, 0)
        price_label.add_theme_color_override("default_color", price_color())
        price_label.mouse_filter = Control.MOUSE_FILTER_STOP
        row.add_child(price_label)

    # The delivery time: the transit delay of the route from the town to the city —
    # how long the goods of one tick spend on the road.
    if deal.has("delivery_time"):
        var delivery_label := Label.new()
        delivery_label.text = tr("Delivery: %s") % _format_delay(float(deal.get("delivery_time", 0.0)))
        delivery_label.add_theme_color_override("font_color", caption_color())
        delivery_label.mouse_filter = Control.MOUSE_FILTER_STOP
        delivery_label.tooltip_text = tr("The time the goods spend on the road from the town to the city")
        row.add_child(delivery_label)

    # The edit action of the row: it unfolds the inline editor of the deal (see
    # _build_deal_editor). The identity of a deal is the pair (town, good), so a record
    # without it (a hand-made one) has nothing to edit and carries no button.
    if _is_deal_editable(deal):
        row.add_child(_make_deal_edit_button(deal))
    return row

# The edit button of a deal row: a small square button with a pencil. A press unfolds the
# inline editor of the deal right under the row, and a repeated press folds it back (see
# _on_deal_panel_toggled). The button carries no text: the action is explained by its
# tooltip, which says what the press will do.
func _make_deal_edit_button(deal: Dictionary) -> Button:
    var button := Button.new()
    button.name = "DealEditButton"
    button.custom_minimum_size = Vector2(GOTO_BUTTON_SIZE, GOTO_BUTTON_SIZE)
    button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _set_button_icon(button, ICON_EDIT, ROAD_MARKER_SIZE)
    button.tooltip_text = tr("Hide the editor") if _is_deal_edited(deal) else tr("Edit the contract")
    button.pressed.connect(_on_deal_panel_toggled.bind(
            _deal_kind(deal), str(deal.get("town_id", "")), str(deal.get("product_id", ""))))
    return button

# The kind of a deal: a standing contract or a one-time purchase still on the road (see
# town_trade_manager.KIND_*). A record without the field is read as a contract — the section
# listed only contracts before the deliveries joined them, and a hand-made record is a contract.
func _deal_kind(deal: Dictionary) -> String:
    return str(deal.get("kind", KIND_CONTRACT))

# The key of a deal, which a panel is unfolded by: "kind|town|good". The kind is a part of the
# key because the pair (town, good) is the identity of a CONTRACT only — a one-time purchase of
# the same good from the same town stands beside it, so its row must not be taken for the row of
# the contract, nor must the panel of one unfold under the row of the other.
func _deal_key(deal: Dictionary) -> String:
    return _deal_key_of(_deal_kind(deal), str(deal.get("town_id", "")),
            str(deal.get("product_id", "")))

func _deal_key_of(kind: String, town_id: String, product_id: String) -> String:
    if town_id.is_empty() or product_id.is_empty():
        return ""
    return "%s|%s|%s" % [kind, town_id, product_id]

# Whether a deal can be edited from here: a CONTRACT with a town and a good. A delivery is not
# editable — what the player bought is bought; the only thing left to decide about it is whether
# to cancel it (see _is_deal_cancellable).
func _is_deal_editable(deal: Dictionary) -> bool:
    return _deal_kind(deal) != KIND_DELIVERY and not _deal_key(deal).is_empty()

# Whether a deal can be cancelled from here: a one-time purchase whose goods are still on the
# road. It needs the town and the good as well — they are what the cancellation is asked by
# (main_map.cancel_town_delivery).
func _is_deal_cancellable(deal: Dictionary) -> bool:
    return _deal_kind(deal) == KIND_DELIVERY and not _deal_key(deal).is_empty()

# Whether the panel of this deal is the one unfolded right now.
func _is_deal_edited(deal: Dictionary) -> bool:
    var key := _deal_key(deal)
    return not key.is_empty() and key == _editing_deal_key

# A click on the action of a deal that unfolds its panel: the editor of a contract, the
# confirmation of a delivery. The panel of that deal unfolds and the panel of any other deal
# folds back — one panel at a time, exactly like the trade settings panel of the town window
# (town_ui._toggle_selection). A repeated click on the same deal folds its panel back. The
# column only shows the panel; the mechanics are reached through the map
# (main_map.update_town_contract / close_town_contract / cancel_town_delivery).
func _on_deal_panel_toggled(kind: String, town_id: String, product_id: String) -> void:
    var key := _deal_key_of(kind, town_id, product_id)
    if key.is_empty():
        return
    _editing_deal_key = "" if _editing_deal_key == key else key
    # The panel is a part of the list, while the signature of the list does not know about it:
    # the rebuild is forced, so the panel unfolds (or folds) on the very same click.
    _deals_signature = ""
    _refresh_deals()

# --- The row of a delivery ---

# One row of a one-time purchase whose goods are still on the road. It differs from the row of a
# contract in what it counts and in what it can do: there is no "per second" anywhere, because
# the deal was settled the moment it was confirmed. The row therefore shows how much of what was
# bought is STILL ON THE WAY, and offers to cancel it.
#
# The label of the amount is registered (see _delivery_amount_labels) so that the refresh can
# rewrite it in place instead of rebuilding the row: a purchase on its way must not rebuild the
# list once per second (see _sync_delivery_rows).
func _build_delivery_row(deal: Dictionary) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.custom_minimum_size = Vector2(0, ROW_HEIGHT)

    var icon_tex := IconRegistry.get_texture(str(deal.get("icon", "")))
    if icon_tex != null:
        var icon := TextureRect.new()
        icon.texture = icon_tex
        icon.custom_minimum_size = Vector2(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
        icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
        row.add_child(icon)

    var name_label := Label.new()
    name_label.text = str(deal.get("name", ""))
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(name_label)

    var town_label := Label.new()
    town_label.text = str(deal.get("town_name", ""))
    town_label.add_theme_color_override("font_color", caption_color())
    town_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(town_label)

    var deal_type := str(deal.get("type", DEAL_TYPE_BUY))
    var type_label := Label.new()
    type_label.text = _deal_type_name(deal_type)
    type_label.add_theme_color_override("font_color", _deal_type_color(deal_type))
    type_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(type_label)

    # How much is still on the way, of what was bought. The number is rewritten in place by the
    # refresh, never by a rebuild of the list.
    var amount_label := Label.new()
    amount_label.name = "DeliveryAmountLabel"
    amount_label.text = _delivery_amount_text(deal)
    amount_label.tooltip_text = _delivery_amount_hint(deal)
    amount_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    amount_label.custom_minimum_size = Vector2(104, 0)
    amount_label.add_theme_color_override("font_color", price_color())
    amount_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(amount_label)
    var key := _deal_key(deal)
    if not key.is_empty():
        _delivery_amount_labels[key] = amount_label

    # The delivery time: the transit delay of the route from the town to the city — how long the
    # goods of one tick spend on the road.
    if deal.has("delivery_time"):
        var delivery_label := Label.new()
        delivery_label.text = tr("Delivery: %s") % _format_delay(float(deal.get("delivery_time", 0.0)))
        delivery_label.add_theme_color_override("font_color", caption_color())
        delivery_label.mouse_filter = Control.MOUSE_FILTER_STOP
        delivery_label.tooltip_text = tr("The time the goods spend on the road from the town to the city")
        row.add_child(delivery_label)

    if _is_deal_cancellable(deal):
        row.add_child(_make_delivery_cancel_button(deal))
    return row

# The cancel action of a delivery row. A press unfolds the confirmation of the cancellation right
# under the row, and a repeated press folds it back (see _on_deal_panel_toggled). The action is
# explained by its tooltip; what it will actually DO is explained by the confirmation, and the
# two are not the same sentence on purpose — a cancellation withdraws only the part that has not
# been shipped yet.
func _make_delivery_cancel_button(deal: Dictionary) -> Button:
    var button := Button.new()
    button.name = "DeliveryCancelButton"
    button.custom_minimum_size = Vector2(GOTO_BUTTON_SIZE, GOTO_BUTTON_SIZE)
    button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _set_button_icon(button, ICON_CANCEL_DELIVERY, ROAD_MARKER_SIZE)
    button.tooltip_text = tr("Hide the confirmation") if _is_deal_edited(deal) else tr("Cancel the deal")
    button.pressed.connect(_on_deal_panel_toggled.bind(
            _deal_kind(deal), str(deal.get("town_id", "")), str(deal.get("product_id", ""))))
    return button

# The amount of a delivery as its row shows it: what is still on the way, of what was bought.
func _delivery_amount_text(deal: Dictionary) -> String:
    return tr("%d of %d on the way") % [
            int(deal.get("remaining", deal.get("amount", 0))), int(deal.get("ordered", 0))]

# The tooltip of that number: what it means, and what cancelling the rest would return.
func _delivery_amount_hint(deal: Dictionary) -> String:
    return tr("The goods are on the way from the town. Cancelling the deal returns the un-shipped part to the town and refunds %d coins.") % int(deal.get("spent", deal.get("cost", 0)))

# Rewrites the numbers of the delivery rows in place. A delivery ticks down every second, and the
# signature of the list deliberately ignores those numbers (see _deals_signature_of) — so this is
# what keeps the rows alive: the label built with the row is updated, and the list is not rebuilt.
# A row whose deal has left the list is not touched: the rebuild that drops it is already on its
# way.
func _sync_delivery_rows(deals: Array) -> void:
    for deal in deals:
        if _deal_kind(deal) != KIND_DELIVERY:
            continue
        var key := _deal_key(deal)
        if key.is_empty():
            continue
        var label = _delivery_amount_labels.get(key, null)
        if label == null or not is_instance_valid(label):
            continue
        (label as Label).text = _delivery_amount_text(deal)
        (label as Label).tooltip_text = _delivery_amount_hint(deal)

# --- The confirmation of a cancellation ---

# The confirmation of a cancellation, unfolded right under the row of the delivery it would
# cancel. It is the answer to "what exactly will happen if I press this?", and it is spelled out
# in full on purpose: how much is still on the way, how much of it goes back into the warehouse of
# the town, how many coins go back into the treasury, and how much has already shipped and stays
# with the city (see _delivery_cancel_warning). The player must never have to guess.
#
# Nothing is cancelled until the "Cancel the deal" button is pressed: a click on the row's own
# action only unfolds this panel (see _on_deal_panel_toggled).
func _build_delivery_confirmation(deal: Dictionary) -> PanelContainer:
    _delivery_confirm_deal = deal.duplicate()
    var panel := PanelContainer.new()
    panel.name = "DeliveryCancelPanel"
    panel.add_theme_stylebox_override("panel", _make_editor_style())

    var vbox := VBoxContainer.new()
    vbox.add_theme_constant_override("separation", 4)
    panel.add_child(vbox)

    var warning := Label.new()
    warning.name = "DeliveryCancelWarning"
    warning.text = _delivery_cancel_warning(deal)
    warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    warning.custom_minimum_size = Vector2(CONFIRMATION_TEXT_WIDTH, 0)
    warning.mouse_filter = Control.MOUSE_FILTER_STOP
    vbox.add_child(warning)

    var actions_row := HBoxContainer.new()
    actions_row.add_theme_constant_override("separation", 6)
    var filler := Label.new()
    filler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
    actions_row.add_child(filler)

    var confirm_button := Button.new()
    confirm_button.name = "DeliveryCancelConfirmButton"
    confirm_button.text = tr("Cancel the deal")
    confirm_button.tooltip_text = tr("Withdraw the un-shipped part of the deal")
    confirm_button.pressed.connect(_on_delivery_cancel_confirmed)
    actions_row.add_child(confirm_button)

    var keep_button := Button.new()
    keep_button.name = "DeliveryCancelDismissButton"
    keep_button.text = tr("Keep the deal")
    keep_button.tooltip_text = tr("Close this panel and leave the deal as it is")
    keep_button.pressed.connect(_on_delivery_cancel_dismissed)
    actions_row.add_child(keep_button)

    vbox.add_child(actions_row)
    return panel

# What a cancellation of this delivery will do, spelled out. Every number comes from the ledger of
# the deal (see town_trade_manager.get_deliveries), so the sentence and the outcome cannot
# disagree:
#   remaining — the units still on the way: exactly what is withdrawn;
#   ordered   — the units bought in total (every purchase of the pair, summed);
#   shipped   — ordered − remaining: what is already on the road and stays with the city;
#   spent     — the coins paid for `remaining` units: exactly what the treasury gets back.
func _delivery_cancel_warning(deal: Dictionary) -> String:
    var remaining := int(deal.get("remaining", deal.get("amount", 0)))
    var ordered := int(deal.get("ordered", remaining))
    var shipped := maxi(0, ordered - remaining)
    var refund := int(deal.get("spent", deal.get("cost", 0)))
    var product_name := str(deal.get("name", ""))
    var town := str(deal.get("town_name", ""))
    var lines: Array = [
        tr("Cancel the deal for %s from %s?") % [product_name, town],
        tr("%d of the %d units are still on the way: they go back into the warehouse of %s, and %d coins go back into the treasury.") % [
                remaining, ordered, town, refund],
    ]
    if shipped > 0:
        lines.append(tr("The %d units already shipped stay with the city and are not refunded.") % shipped)
    return "\n".join(lines)

# The cancellation itself. The column asks the map (main_map.cancel_town_delivery), which turns to
# town_trade_manager.cancel_delivery: only the un-shipped part is withdrawn, the goods go back
# into the warehouse of the town and their coins back into the treasury. The answer is reported in
# the message row of the city interface, and the panel folds back — the deal it was about is gone
# (or has shrunk to nothing left to cancel).
func _on_delivery_cancel_confirmed() -> void:
    var town_id := str(_delivery_confirm_deal.get("town_id", ""))
    var product_id := str(_delivery_confirm_deal.get("product_id", ""))
    if town_id.is_empty() or product_id.is_empty():
        return
    if main_map == null or not is_instance_valid(main_map) \
            or not main_map.has_method("cancel_town_delivery"):
        return
    var result = main_map.cancel_town_delivery(town_id, product_id)
    _report_deal_result(result)
    _editing_deal_key = ""
    _deals_signature = ""
    _refresh_deals()

# The way out of the confirmation: the deal stays exactly as it is. The panel folds back, and
# nothing is asked of the map.
func _on_delivery_cancel_dismissed() -> void:
    _editing_deal_key = ""
    _deals_signature = ""
    _refresh_deals()

# --- The inline editor of a deal ---

# The inline editor of a deal, unfolded right under its row. It edits the AMOUNT of the
# standing contract; the price of a unit is shown but not editable — it is frozen at the
# signing of the deal, and a different price is a different deal (see town_trade_manager).
# The editor therefore offers the pair "Update the amount" and "Close the contract": closing
# frees the good for a new deal, with the same terms or with different ones.
#
# The editor drives the mechanics through the map and reports their answer in the message
# row of the city interface (see _report_deal_result) — the HUD is hidden while the city
# interface is open, so a deal edited from here cannot announce itself there.
func _build_deal_editor(deal: Dictionary) -> PanelContainer:
    _deal_editor_deal = deal.duplicate()
    var panel := PanelContainer.new()
    panel.name = "DealEditor"
    panel.add_theme_stylebox_override("panel", _make_editor_style())

    var vbox := VBoxContainer.new()
    vbox.add_theme_constant_override("separation", 4)
    panel.add_child(vbox)

    var amount_row := HBoxContainer.new()
    amount_row.add_theme_constant_override("separation", 6)
    var caption := Label.new()
    caption.text = tr("Amount:")
    caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
    amount_row.add_child(caption)

    var minus_button := Button.new()
    minus_button.name = "DealMinusButton"
    minus_button.text = "−"
    minus_button.custom_minimum_size = Vector2(EDITOR_BUTTON_SIZE, 0)
    minus_button.tooltip_text = tr("−%d (Ctrl: −10, Shift: −100)") % STEP_UNITS
    minus_button.pressed.connect(_on_deal_minus_pressed)
    amount_row.add_child(minus_button)

    _deal_amount_edit = LineEdit.new()
    _deal_amount_edit.name = "DealAmountEdit"
    _deal_amount_edit.custom_minimum_size = Vector2(EDITOR_FIELD_WIDTH, 0)
    _deal_amount_edit.max_length = MAX_AMOUNT_LENGTH
    _deal_amount_edit.alignment = HORIZONTAL_ALIGNMENT_CENTER
    _deal_amount_edit.tooltip_text = tr("Only whole positive numbers are accepted")
    _deal_amount_edit.text_changed.connect(_on_deal_amount_changed)
    amount_row.add_child(_deal_amount_edit)

    var plus_button := Button.new()
    plus_button.name = "DealPlusButton"
    plus_button.text = "+"
    plus_button.custom_minimum_size = Vector2(EDITOR_BUTTON_SIZE, 0)
    plus_button.tooltip_text = tr("+%d (Ctrl: +10, Shift: +100)") % STEP_UNITS
    plus_button.pressed.connect(_on_deal_plus_pressed)
    amount_row.add_child(plus_button)

    vbox.add_child(amount_row)

    # The total of the deal and the two actions. The total takes the free space and pushes
    # the buttons to the right edge — the same idiom as the buttons row of the trade panel
    # of the town window (town_ui._build_trade_panel).
    var actions_row := HBoxContainer.new()
    actions_row.add_theme_constant_override("separation", 6)
    _deal_total_label = UiHelpers.make_money_label()
    _deal_total_label.name = "DealTotalLabel"
    _deal_total_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _deal_total_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    actions_row.add_child(_deal_total_label)

    _deal_update_button = Button.new()
    _deal_update_button.name = "DealUpdateButton"
    _deal_update_button.custom_minimum_size = Vector2(EDITOR_BUTTON_SIZE, EDITOR_BUTTON_SIZE)
    _deal_update_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _set_button_icon(_deal_update_button, ICON_CONFIRM, ROAD_MARKER_SIZE)
    _deal_update_button.tooltip_text = tr("Update the contract")
    _deal_update_button.pressed.connect(_on_deal_update_pressed)
    actions_row.add_child(_deal_update_button)

    var close_button := Button.new()
    close_button.name = "DealCloseButton"
    close_button.custom_minimum_size = Vector2(EDITOR_BUTTON_SIZE, EDITOR_BUTTON_SIZE)
    close_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _set_button_icon(close_button, ICON_CLOSE_CONTRACT, ROAD_MARKER_SIZE)
    close_button.tooltip_text = tr("Close the contract")
    close_button.pressed.connect(_on_deal_close_pressed)
    actions_row.add_child(close_button)

    vbox.add_child(actions_row)

    # The amount the editor starts from is the amount of the contract: an edit opens on what
    # the deal says now, and the "+"/"−" buttons move it from there.
    _set_deal_amount(maxi(int(deal.get("amount", 0)), 1))
    return panel

# The frame of the editor: the panel surface of the palette with a LIGHT border, so that the
# editor reads as a separate block and not as one more row of the list.
func _make_editor_style() -> StyleBoxFlat:
    return UI_THEME.panel()

# --- The amount field of the inline editor ---

# Writes the amount into the field and refreshes the total. The guard keeps the write from
# being taken for a keystroke of the player (see _on_deal_amount_changed).
func _set_deal_amount(amount: int) -> void:
    if _deal_amount_edit == null or not is_instance_valid(_deal_amount_edit):
        return
    _suppress_deal_edit = true
    _deal_amount_edit.text = str(amount)
    _deal_amount_edit.caret_column = _deal_amount_edit.text.length()
    _suppress_deal_edit = false
    _update_deal_feedback()

func _current_deal_amount() -> int:
    if _deal_amount_edit == null or not is_instance_valid(_deal_amount_edit):
        return 0
    var text := _deal_amount_edit.text.strip_edges()
    if text.is_empty() or not text.is_valid_int():
        return 0
    return int(text)

# The amount field accepts whole positive numbers only: everything that is not a digit is
# dropped right in the handler (so a paste is filtered too), and the leading zeros are
# removed so that the field never shows "007" or a lone "0" — the same rule as the amount
# field of the town window (town_ui._on_amount_text_changed).
func _on_deal_amount_changed(new_text: String) -> void:
    if _suppress_deal_edit:
        return
    var clean := _sanitize_amount(new_text)
    if clean != new_text and _deal_amount_edit != null and is_instance_valid(_deal_amount_edit):
        _suppress_deal_edit = true
        _deal_amount_edit.text = clean
        _deal_amount_edit.caret_column = clean.length()
        _suppress_deal_edit = false
    _update_deal_feedback()

func _sanitize_amount(text: String) -> String:
    var digits := ""
    for i in range(text.length()):
        var ch := text[i]
        if ch >= "0" and ch <= "9":
            digits += ch
    return digits.lstrip("0")

func _on_deal_plus_pressed() -> void:
    _add_deal_amount(_deal_step_from_modifiers())

func _on_deal_minus_pressed() -> void:
    _add_deal_amount(-_deal_step_from_modifiers())

# The step of the "+"/"−" buttons by the modifiers held at the moment of the click. Ctrl
# wins when both are held, so a click always has one well-defined step.
func _deal_step_from_modifiers() -> int:
    if Input.is_key_pressed(KEY_CTRL):
        return STEP_TENS
    if Input.is_key_pressed(KEY_SHIFT):
        return STEP_HUNDREDS
    return STEP_UNITS

# The amount never falls below 1 when there is something to decrease: an empty field is
# allowed while typing, but "−" is not meant to produce a zero order.
func _add_deal_amount(delta: int) -> void:
    var current := _current_deal_amount()
    if current <= 0:
        if delta < 0:
            return
        _set_deal_amount(delta)
        return
    _set_deal_amount(maxi(1, current + delta))

# The total of the contract at the price FROZEN at its signing — the number the treasury
# will actually pay per second after the update. The update button is enabled only for a
# valid (positive) amount.
func _update_deal_feedback() -> void:
    var amount := _current_deal_amount()
    if _deal_update_button != null and is_instance_valid(_deal_update_button):
        _deal_update_button.disabled = amount <= 0
    if _deal_total_label == null or not is_instance_valid(_deal_total_label):
        return
    var total := amount * _deal_unit_price(_deal_editor_deal)
    _deal_total_label.text = tr("Cost: %s") % UiHelpers.money_rate(str(total))
    _deal_total_label.add_theme_color_override("default_color", expense_color())

# The price of one unit of a deal: the price frozen at its signing, which
# town_trade_manager.get_contracts hands over as both "unit_price" and "price". A record
# without either falls back to 0 — the total then reads as nothing, which is honest.
func _deal_unit_price(deal: Dictionary) -> int:
    return int(deal.get("unit_price", deal.get("price", 0)))

# --- The actions of the inline editor ---

# The "Update" action: the amount of the contract is rewritten
# (main_map.update_town_contract). The price stays frozen — an order for a pair that already
# carries a contract is an edit of it and never a second deal (see
# town_trade_manager.submit_order). A successful update rebuilds the list at once, so the
# row and the open editor show the fresh amount without waiting for the next tick; a refusal
# (not enough coins, not enough goods) leaves the editor as it is, so the player can fix the
# amount and try again.
func _on_deal_update_pressed() -> void:
    var town_id := str(_deal_editor_deal.get("town_id", ""))
    var product_id := str(_deal_editor_deal.get("product_id", ""))
    var amount := _current_deal_amount()
    if town_id.is_empty() or product_id.is_empty() or amount <= 0:
        return
    if main_map == null or not is_instance_valid(main_map) \
            or not main_map.has_method("update_town_contract"):
        return
    var result = main_map.update_town_contract(town_id, product_id, amount)
    _report_deal_result(result)
    if bool(result.get("ok", false)):
        _deals_signature = ""
        _refresh_deals()

# The "Close the contract" action: the deal is torn deliberately
# (main_map.close_town_contract) and the good becomes free for a new one — with the same
# terms or with different ones. The editor folds back, because it has nothing left to edit.
func _on_deal_close_pressed() -> void:
    var contract_id := str(_deal_editor_deal.get("id", ""))
    if contract_id.is_empty():
        return
    if main_map == null or not is_instance_valid(main_map) \
            or not main_map.has_method("close_town_contract"):
        return
    var result = main_map.close_town_contract(contract_id)
    _report_deal_result(result)
    if bool(result.get("ok", false)):
        _editing_deal_key = ""
        _deals_signature = ""
        _refresh_deals()

# The answer of the mechanics goes to the message row of the city interface: the HUD is
# hidden while the interface is open, and the column cannot announce a deal there. The
# message of a refusal is what the player reads to understand why the amount was rejected.
func _report_deal_result(result) -> void:
    if not (result is Dictionary):
        return
    var message := str((result as Dictionary).get("message", ""))
    if message.is_empty():
        return
    if ui_helpers != null and is_instance_valid(ui_helpers):
        ui_helpers.set_message(message)

# --- THE SECTION "DISTANT TRADE PARTNERS" ---

# The routes to the partners beyond the map (see foreign_trade_manager.get_route_views).
func _collect_routes() -> Array:
    if main_map == null or not is_instance_valid(main_map) \
            or not main_map.has_method("get_foreign_routes"):
        return []
    return main_map.get_foreign_routes()


# The signature of the routes list: everything a route row shows except the progress and the time
# left of the voyage, which change every tick and are rewritten in place (see _sync_route_rows).
# The cargo is in the signature: it changes only when the route or its voyage changes, and that
# is a change of the row.
func _routes_signature_of(routes: Array) -> String:
    var parts: Array = []
    for route in routes:
        parts.append("%s|%s|%s|%s|%s|%s|%s" % [
                str(route.get("id", "")), str(route.get("state", "")),
                "1" if bool(route.get("retiring", false)) else "0",
                "1" if bool(route.get("recalled", false)) else "0",
                str(route.get("phase", "")),
                str(route.get("summary", "")),
                str(route.get("carrier", ""))])
    return ";".join(PackedStringArray(parts))


func _refresh_routes() -> void:
    var routes := _collect_routes()
    _sync_route_rows(routes)
    var signature := _routes_signature_of(routes)
    if signature == _routes_signature:
        return
    _routes_signature = signature
    _fill_routes(routes)


func _fill_routes(routes: Array) -> void:
    _route_rows = {}
    var rows: Array = []
    for route in routes:
        rows.append(_build_route_row(route))
    _fill_list(distant_list, rows, tr("No foreign routes yet"))


# The row of a foreign route: the partner, the state of the voyage with its progress bar, the
# cargo the carrier moves along the route and the recall action. The cargo is a line of its own
# under the partner: the goods of the voyage at sea (see foreign_trade_manager.get_route_views),
# or the planned lines of a route in port. The recall action turns a voyage in its first half
# back before the partner and only closes a voyage already on its way home when it arrives; a
# route in port is removed at once.
func _build_route_row(deal: Dictionary) -> VBoxContainer:
    var block := VBoxContainer.new()
    block.add_theme_constant_override("separation", 2)
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.custom_minimum_size = Vector2(0, ROW_HEIGHT)
    block.add_child(row)
    var name_label := Label.new()
    name_label.text = str(deal.get("name", ""))
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    var carrier_name := str(deal.get("carrier", ""))
    if not carrier_name.is_empty():
        name_label.tooltip_text = tr("Carrier: %s") % carrier_name
    row.add_child(name_label)
    var state := str(deal.get("state", ""))
    var status := Label.new()
    status.text = _route_status_text(deal)
    row.add_child(status)
    var bar: ProgressBar = null
    if state == "sailing":
        bar = ProgressBar.new()
        bar.min_value = 0.0
        bar.max_value = 100.0
        bar.value = float(deal.get("progress", 0.0)) * 100.0
        bar.show_percentage = false
        bar.custom_minimum_size = Vector2(90, 12)
        bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        row.add_child(bar)
    var recall := Button.new()
    recall.text = tr("Recall")
    var recalled := bool(deal.get("recalled", false))
    var retiring := bool(deal.get("retiring", false))
    var phase := str(deal.get("phase", ""))
    if recalled:
        recall.disabled = true
        recall.tooltip_text = tr("The route is already cancelled and the carrier is returning home.")
    elif state == "sailing" and retiring and phase == "homeward":
        recall.disabled = true
        recall.tooltip_text = tr("The route is already closing after this voyage.")
    elif state == "sailing" and phase == "outbound":
        recall.tooltip_text = tr("Turn the carrier around: it returns home in the time it has already sailed, and the route is cancelled.")
    elif state == "sailing":
        recall.tooltip_text = tr("The carrier is already returning home: the route is cancelled when it arrives.")
    else:
        recall.tooltip_text = tr("Remove the route. Its goods go back into the warehouse.")
    recall.pressed.connect(_on_route_recall_pressed.bind(str(deal.get("id", ""))))
    row.add_child(recall)
    var cargo_label := Label.new()
    cargo_label.name = "RouteCargoLabel"
    cargo_label.text = _route_cargo_text(deal)
    cargo_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    cargo_label.add_theme_color_override("font_color", caption_color())
    cargo_label.mouse_filter = Control.MOUSE_FILTER_STOP
    cargo_label.tooltip_text = tr("The goods the carrier carries along the route")
    block.add_child(cargo_label)
    _route_rows[str(deal.get("id", ""))] = {"status": status, "bar": bar, "cargo": cargo_label,
            "recall": recall}
    return block


func _route_status_text(deal: Dictionary) -> String:
    if str(deal.get("state", "")) == "sailing":
        var remaining := maxi(0, ceili(float(deal.get("remaining", 0.0))))
        var time_left := tr("%d sec") % remaining
        var text := ""
        var mode := str(deal.get("mode", "sea"))
        if bool(deal.get("repairing", false)):
            if mode == "sea":
                text = tr("Storm damage: under repair, %s left") % time_left
            else:
                text = tr("Delayed on the way, %s left") % time_left
        elif bool(deal.get("recalled", false)):
            text = tr("Recalled: returning home, %s left") % time_left
        elif bool(deal.get("retiring", false)):
            text = tr("The trader has left: the route closes after the voyage")
        elif str(deal.get("phase", "")) == "homeward":
            text = tr("Homeward, %s left") % time_left
        else:
            text = tr("To partner, %s left") % time_left
        var hits := int(deal.get("incident_hits", 0))
        if hits > 0 and not bool(deal.get("repairing", false)):
            if mode == "sea":
                text += tr(" (storms survived: %d)") % hits
            else:
                text += tr(" (delays on the way: %d)") % hits
        return text
    return tr("Ready to sail")


# The cargo line of a route row: the summary the foreign trade manager hands over with the view.
func _route_cargo_text(deal: Dictionary) -> String:
    var summary := str(deal.get("summary", ""))
    if summary.is_empty():
        return tr("No cargo")
    return summary


# The time left and the progress of the voyages are rewritten in place, so that a voyage on its
# way does not rebuild the list every few seconds (see _routes_signature_of).
func _sync_route_rows(routes: Array) -> void:
    for deal in routes:
        var entry: Dictionary = _route_rows.get(str(deal.get("id", "")), {})
        if entry.is_empty():
            continue
        var status = entry.get("status", null)
        if status != null and is_instance_valid(status):
            (status as Label).text = _route_status_text(deal)
        var bar = entry.get("bar", null)
        if bar != null and is_instance_valid(bar):
            (bar as ProgressBar).value = float(deal.get("progress", 0.0)) * 100.0


func _on_route_recall_pressed(route_id: String) -> void:
    if main_map == null or not main_map.has_method("remove_foreign_route"):
        return
    main_map.remove_foreign_route(route_id)
    _routes_signature = ""
    _refresh_routes()
    _update_route_capacity_label()


# The action sits above the list of the distant partners and opens the common trade window for them.
func _ensure_route_button() -> void:
    if _route_button != null or distant_section == null:
        return
    _route_button = Button.new()
    _route_button.text = tr("New foreign route")
    _route_button.tooltip_text = tr("A route to a partner beyond the map. It needs a trader on the foreign trade recipe in the market.")
    _route_button.pressed.connect(_on_route_button_pressed)
    distant_section.add_child(_route_button)
    distant_section.move_child(_route_button, 2)


func _on_locale_changed(_locale: String) -> void:
    _deals_signature = ""
    _partners_signature = ""
    _routes_signature = ""
    if route_capacity_label != null and is_instance_valid(route_capacity_label):
        route_capacity_label.tooltip_text = tr("Free trade route slots out of the staffed market capacity")
    if _route_button != null and is_instance_valid(_route_button):
        _route_button.text = tr("New foreign route")
        _route_button.tooltip_text = tr("A route to a partner beyond the map. It needs a trader on the foreign trade recipe in the market.")
    refresh()


func _on_route_button_pressed() -> void:
    foreign_route_requested.emit()


# The delivery time of a deal: whole seconds when the delay is a whole number and
# two decimals otherwise (the delay is length × transit_time_per_hex, so fractions
# are the norm). Both formats reuse the msgids the rest of the interface already
# shows times with.
func _format_delay(seconds: float) -> String:
    if seconds <= 0.0:
        return tr("%d sec") % 0
    if is_equal_approx(seconds, roundf(seconds)):
        return tr("%d sec") % int(roundf(seconds))
    return tr("%.2f sec") % seconds

func _deal_type_name(deal_type: String) -> String:
    return tr("Sale") if deal_type == DEAL_TYPE_SELL else tr("Purchase")

func _deal_type_color(deal_type: String) -> Color:
    return income_color() if deal_type == DEAL_TYPE_SELL else expense_color()

# --- THE SECTION "LOCAL TRADE PARTNERS" ---

# The towns discovered by the player, with the distance from the city and the state of the road
# link — see main_map.get_trade_partners.
func _collect_partners() -> Array:
    if main_map == null or not is_instance_valid(main_map) \
            or not main_map.has_method("get_trade_partners"):
        return []
    return main_map.get_trade_partners()

# The signature of the partners list: the towns in the order in which they are shown, with the
# state of their road. The name, the colour and the distance of a town never change, therefore
# they are not in the signature: the list must not be rebuilt because of them.
func _partners_signature_of(partners: Array) -> String:
    var parts: Array = [partners_sort_key, "1" if partners_descending else "0"]
    for partner in partners:
        parts.append("%s:%s" % [str(partner.get("id", "")),
                "1" if bool(partner.get("trade_available", true)) else "0"])
    return ";".join(PackedStringArray(parts))

func _refresh_partners() -> void:
    var partners: Array = _sorted_partners(_collect_partners())
    var signature := _partners_signature_of(partners)
    if signature == _partners_signature:
        return
    _partners_signature = signature
    _fill_partners(partners)

func _fill_partners(partners: Array) -> void:
    var rows: Array = []
    for partner in partners:
        rows.append(_build_partner_row(partner))
    _fill_list(partners_list, rows, tr("No towns discovered yet"))

# One row of the section: the colour of the borders of the town on the map, its name, the
# distance from the city in hexes, the marker of a missing road and the button of the jump to the
# town.
func _build_partner_row(partner: Dictionary) -> HBoxContainer:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 6)
    row.custom_minimum_size = Vector2(0, ROW_HEIGHT)

    # The colour of the borders of the town on the map: it is by this colour that the row and the
    # ring around the town are matched (the colour is written into the record of the town, see
    # town_manager._make_border_color).
    var swatch := ColorRect.new()
    swatch.custom_minimum_size = Vector2(SWATCH_SIZE, SWATCH_SIZE)
    swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    swatch.color = _border_color(partner)
    swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
    row.add_child(swatch)

    var name_label := Label.new()
    name_label.text = str(partner.get("name", ""))
    name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    name_label.mouse_filter = Control.MOUSE_FILTER_STOP
    row.add_child(name_label)

    var distance := int(partner.get("distance", 0))
    var distance_label := Label.new()
    distance_label.text = str(distance)
    distance_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
    distance_label.custom_minimum_size = Vector2(28, 0)
    distance_label.modulate = UI_THEME.color("text_secondary")
    distance_label.mouse_filter = Control.MOUSE_FILTER_STOP
    distance_label.tooltip_text = tr(" Distance to city: %d hex(es)") % distance
    row.add_child(distance_label)

    # A town without a road stays in the list: the road gates the trade, not the knowledge of the
    # town (town_manager.is_trade_available). The marker explains why the town cannot be traded
    # with yet, and the tooltip says how to fix it.
    if not bool(partner.get("trade_available", true)):
        var road_marker := TextureRect.new()
        road_marker.texture = IconRegistry.get_texture(ICON_ROAD)
        road_marker.custom_minimum_size = Vector2(ROAD_MARKER_SIZE, ROAD_MARKER_SIZE)
        road_marker.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
        road_marker.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
        road_marker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
        road_marker.modulate = Color(1, 1, 1, 0.45)
        road_marker.mouse_filter = Control.MOUSE_FILTER_STOP
        if CityData.is_tech_unlocked("compass"):
            road_marker.tooltip_text = tr("Trade unavailable: there is no road or sea harbor route from the city to this town")
        else:
            road_marker.tooltip_text = tr("Trade unavailable: there is no road from the city to this town")
        row.add_child(road_marker)

    var goto_button := Button.new()
    goto_button.custom_minimum_size = Vector2(GOTO_BUTTON_SIZE, GOTO_BUTTON_SIZE)
    goto_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
    _set_button_icon(goto_button, ICON_GO_TO, ROAD_MARKER_SIZE)
    goto_button.tooltip_text = tr("Go to the town")
    goto_button.pressed.connect(_on_goto_pressed.bind(
            int(partner.get("row", -1)), int(partner.get("col", -1))))
    row.add_child(goto_button)
    return row

# The jump to the town: the column only announces the intention, and the interface of the city is
# closed by its owner (city_ui forwards the signal to main_map), so the column does not have to
# know how the city interface is put away.
func _on_goto_pressed(row: int, col: int) -> void:
    if row < 0 or col < 0:
        return
    emit_signal("town_focus_requested", row, col)

# The colour of the borders of a town (town["border_color"], four floats written by town_manager).
# A broken record falls back to a neutral grey: the row must not disappear because of the colour.
func _border_color(partner: Dictionary) -> Color:
    var stored = partner.get("color", [])
    if stored is Array and stored.size() >= 3:
        return Color(float(stored[0]), float(stored[1]), float(stored[2]))
    return caption_color()

# --- THE COMMON ---

# Replaces the contents of a list with the passed rows, or with the empty state when there is
# nothing to show. The rows are built by the caller: the sections differ in what a row is.
func _fill_list(container: Node, rows: Array, empty_text: String) -> void:
    if container == null or not is_instance_valid(container):
        return
    for child in container.get_children():
        container.remove_child(child)
        child.queue_free()
    if rows.is_empty():
        var empty := Label.new()
        empty.text = empty_text
        empty.add_theme_color_override("font_color", caption_color())
        container.add_child(empty)
        return
    for row in rows:
        container.add_child(row)

func _setup_icons() -> void:
    var icons := [
        {"button": _button_of(section_buttons, SECTION_DEALS), "icon": ICON_SECTION_DEALS, "size": 50},
        {"button": _button_of(section_buttons, SECTION_PARTNERS), "icon": ICON_SECTION_PARTNERS, "size": 50},
        {"button": _button_of(section_buttons, SECTION_DISTANT), "icon": ICON_SECTION_DISTANT, "size": 50},
    ]
    for entry in deals_sort_buttons:
        icons.append({"button": entry["button"], "icon": _sort_icon(str(entry["key"])), "size": 22})
    for entry in partners_sort_buttons:
        icons.append({"button": entry["button"], "icon": _sort_icon(str(entry["key"])), "size": 22})
    for entry in icons:
        _set_button_icon(entry["button"], entry["icon"], int(entry["size"]))

func _sort_icon(key: String) -> String:
    match key:
        SORT_PRICE:
            return ICON_SORT_PRICE
        SORT_TYPE:
            return ICON_SORT_TYPE
        SORT_DISTANCE:
            return ICON_SORT_DISTANCE
        _:
            return ICON_SORT_NAME

func _button_of(group: Array, id: String):
    for entry in group:
        if str(entry["id"]) == id:
            return entry["button"]
    return null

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

func _connect_buttons() -> void:
    for entry in section_buttons:
        var button: Button = entry["button"]
        if button != null and not button.pressed.is_connected(_on_section_pressed):
            button.pressed.connect(_on_section_pressed.bind(str(entry["id"])))
    for entry in deals_sort_buttons:
        var button: Button = entry["button"]
        if button != null and not button.pressed.is_connected(_on_deals_sort_pressed):
            button.pressed.connect(_on_deals_sort_pressed.bind(str(entry["key"])))
    for entry in partners_sort_buttons:
        var button: Button = entry["button"]
        if button != null and not button.pressed.is_connected(_on_partners_sort_pressed):
            button.pressed.connect(_on_partners_sort_pressed.bind(str(entry["key"])))

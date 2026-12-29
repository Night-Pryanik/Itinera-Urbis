# Integration test: a game is saved with a working trader and a route on its way, and restored.
#   godot --headless --path . --script res://tests/test_foreign_routes_restore.gd
#
# The whole player path, as in test_save_loading: a new game, the market with the Foreign Trade
# recipe staffed (one route slot), a route to a partner, the save, the menu, "Continue". Checks:
#
#   1. The slot is counted by the city tick (CityData.get_foreign_trade_slots) at a staffed market;
#      the trader is a resident assigned to it, and the save keeps the assignment.
#   2. The route is created with the slot and sails.
#   3. After the restore the route is there with the same id, the partners are the same, and the
#      reputation is the same. The route slot and the "Available trade routes" count are restored
#      before the first city tick, even when the autoload starts with no counted slot.
#   4. The city tick recounts the slot from the staffed market, and the route is NOT retired:
#      it stays, and it is not marked as leaving.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")
const SLOT := "test_foreign_routes_restore"
const FRAME_LIMIT := 600

var _failed := false
var _map: Node = null
var _route_id := ""
var _reputation_before := 0
var _partner_ids_before: Array = []


func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")


func check(condition: bool, message: String) -> void:
    if not condition:
        print("ASSERT FAILED: ", message)
        _failed = true


func _run() -> void:
    var save_manager = get_root().get_node("SaveManager")
    var last_slot_backup := str(save_manager.last_slot_id)
    save_manager.delete_save(SLOT)
    await process_frame
    save_manager.new_game()
    if await _build_and_sail(save_manager):
        await _restore_and_check()
    _done(save_manager, last_slot_backup)


# A new game, a staffed market, a route on its way, the save. Returns false on a failure (and
# the failure is recorded).
func _build_and_sail(save_manager: Node) -> bool:
    var city = get_root().get_node("CityData")
    var menu = load("res://scenes/main_menu.tscn").instantiate()
    get_root().add_child(menu)
    await process_frame
    await process_frame
    menu._start_new_game("Test City")
    if not await _wait_for_overlay_gone():
        return _fail("the new world must be generated")
    _map = get_root().get_node_or_null("MainMap")
    if _map == null:
        return _fail("the game scene must be loaded")

    # 1-2. The city tick counts the staffed market slot; a route is created with it and sails.
    city.unlocked_technologies.append("long_distance_trade")
    city.city_built_buildings.append({"id": "market", "slots": ["foreign_market_trade"]})
    var townsfolk = _map.get_node_or_null("TownsfolkManager")
    city.idle_population = maxi(city.idle_population, 1)
    check(townsfolk != null and townsfolk.assign_townsfolk(city.city_built_buildings.size() - 1),
            "a resident is assigned as the trader of the market")
    _tick_city(_map, city)
    check(city.get_foreign_trade_slots() == 1,
            "the staffed market counts one route slot on the city tick (got %d)"
                    % city.get_foreign_trade_slots())
    var partners: Array = _map.get_foreign_partner_options()
    if partners.is_empty():
        return _fail("the world must have partners")
    var partner: Dictionary = {}
    for candidate in partners:
        if bool((candidate as Dictionary).get("available", true)):
            partner = candidate
            break
    if partner.is_empty():
        return _fail("the world must have a partner open to the city")
    var product := str((partner["buy_pool"] as Array)[0])
    city.add_to_storage(product, 50, "common")
    var created: Dictionary = _map.create_foreign_route(str(partner["id"]), product, "sell", 10)
    check(bool(created.get("ok", false)), "the route is created with the slot: %s" % str(created))
    _route_id = str(created.get("route_id", ""))
    _map.foreign_trade_manager.advance(0.1)
    if not await _wait_for_route_state(_map, _route_id, "sailing"):
        return _fail("the route must sail after the departure")

    _reputation_before = _map.foreign_trade_manager.get_reputation_units()
    _partner_ids_before = _partner_ids(_map)
    check(save_manager.save_game(SLOT, "Foreign routes restore"),
            "the game is written into a slot")
    return not _failed


# Back to the menu and Continue: the restore, then the checks 3-4.
func _restore_and_check() -> void:
    var city = get_root().get_node("CityData")
    # The autoload survives the scene change, while a freshly launched game starts with no
    # counted slot: zero the cache so the restore has to seed it before the first tick.
    city.foreign_trade_slots = 0
    change_scene_to_file("res://scenes/main_menu.tscn")
    await process_frame
    await process_frame
    var menu = current_scene
    if menu == null or menu.continue_button.disabled:
        _fail("the menu must offer the continue")
        return
    menu._on_continue_game()
    if not await _wait_for_overlay_gone():
        _fail("the save restore must finish")
        return
    _map = get_root().get_node_or_null("MainMap")
    if _map == null:
        _fail("the restored game scene must be loaded")
        return

    check(city.get_foreign_trade_slots() == 1,
            "the staffed route slot is restored before the first city tick")
    var route_capacity_label: Label = _map.city_ui.external_trade_tab.route_capacity_label
    check(route_capacity_label.visible and route_capacity_label.text == "Available trade routes: 0 / 1",
            "the available-route count is correct as soon as the restored map opens")

    # 3. The route, the reputation and the partners are back.
    var restored: Dictionary = _route_view(_map, _route_id)
    check(not restored.is_empty(), "the route is restored with its id right after the load")
    check(restored.is_empty() or str(restored["state"]) == "sailing",
            "the restored route is still on its way")
    check(_map.foreign_trade_manager.get_reputation_units() == _reputation_before,
            "the reputation is restored")
    check(_partner_ids(_map) == _partner_ids_before, "the partners are restored in the same order")

    # 4. The city tick recounts the slot from the staffed market, and the route survives it.
    city.foreign_trade_slots = 0
    _tick_city(_map, city)
    check(city.get_foreign_trade_slots() == 1,
            "the restored market counts its route slot again on the city tick (got %d)"
                    % city.get_foreign_trade_slots())
    var after: Dictionary = _route_view(_map, _route_id)
    check(not after.is_empty(), "the route survives the city tick after the restore")
    check(after.is_empty() or not bool(after.get("retiring", false)),
            "the route is not marked as leaving while its trader works")


func _fail(message: String) -> bool:
    check(false, message)
    return false


func _route_view(map: Node, route_id: String) -> Dictionary:
    for view in map.foreign_trade_manager.get_route_views():
        if str(view.get("id", "")) == route_id:
            return view
    return {}


func _partner_ids(map: Node) -> Array:
    var ids: Array = []
    for partner in map.foreign_partner_manager.get_partners():
        ids.append(str(partner.get("id", "")))
    return ids


# Runs one simulation tick deterministically: in headless the frame delta is too small to
# accumulate SIMULATION_TICK on its own.
func _tick_city(map_node: Node, city: Node) -> void:
    map_node._simulation_tick(city.SIMULATION_TICK)


func _wait_for_route_state(map: Node, route_id: String, state: String) -> bool:
    for _i in range(FRAME_LIMIT):
        if str(_route_view(map, route_id).get("state", "")) == state:
            return true
        await process_frame
    return false


func _wait_for_overlay_gone() -> bool:
    for _i in range(FRAME_LIMIT):
        if get_root().get_node_or_null("LoadingOverlay") == null:
            return true
        await process_frame
    return false


func _done(save_manager: Node, last_slot_backup: String) -> void:
    save_manager.delete_save(SLOT)
    save_manager._store_last_slot(last_slot_backup)
    WATCHDOG.report_skipped()
    if _failed:
        print("FOREIGN ROUTES RESTORE TEST FAILED")
        quit(1)
    else:
        print("FOREIGN ROUTES RESTORE TEST OK")
        quit(0)

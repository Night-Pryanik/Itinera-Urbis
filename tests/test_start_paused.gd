# Headless test for the "Start the game paused" setting:
#   godot --headless --path . --script res://tests/test_start_paused.gd
#
# Verifies:
#   1. The checkbox in the settings (the "Game" tab): off by default, the key
#      game/start_paused is saved to user://settings.cfg and read back when the
#      settings are reopened.
#   2. On the live MainMap scene a new game starts running with the default off.
#   3. With the setting on a new game starts under the active pause: the tree is
#      paused, the interface keeps processing, the frame of the active pause is
#      visible, and the pause can be lifted as usual.
#   4. With the setting on a loaded save also starts under the active pause.
#   5. Changing the setting while a game is running does not pause the current game.
extends SceneTree

# Hang watchdog: without it a break in the _run() coroutine looks like eternal
# silence from the outside. Details — in tests/watchdog.gd.
const WATCHDOG = preload("res://tests/watchdog.gd")
const SETTINGS_SCENE := "res://scenes/settings_menu.tscn"
const TEST_SLOT := "test_start_paused_slot"

func _initialize():
    WATCHDOG.arm(self, 180.0)
    _run()

func _run() -> void:
    var state = {"failed": false}
    var save_manager = get_root().get_node("SaveManager")
    var cfg_path := "user://settings.cfg"
    if FileAccess.file_exists(cfg_path):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(cfg_path))

    # --- 1. The settings menu: default off, saved key, reopen ---
    var settings = load(SETTINGS_SCENE).instantiate()
    get_root().add_child(settings)
    await process_frame
    var checkbox = settings.find_child("StartPausedCheckBox", true, false)
    check(checkbox != null, "checkbox StartPausedCheckBox found in the Game tab", state)
    if checkbox != null:
        check(checkbox.get_parent().get_parent().get_parent().name == "Игра",
            "the checkbox lives in the Game tab", state)
        check(not checkbox.button_pressed,
            "without a settings file the game starts running by default", state)
        checkbox.button_pressed = true
        checkbox.toggled.emit(true)
    var cfg := ConfigFile.new()
    var err := cfg.load(cfg_path)
    check(err == OK, "settings.cfg saved", state)
    if err == OK:
        check(bool(cfg.get_value("game", "start_paused", false)),
            "key game/start_paused saved as on", state)

    settings.queue_free()
    await process_frame
    var settings2 = load(SETTINGS_SCENE).instantiate()
    get_root().add_child(settings2)
    await process_frame
    var checkbox2 = settings2.find_child("StartPausedCheckBox", true, false)
    check(checkbox2 != null and checkbox2.button_pressed,
        "the reopened settings read the saved start_paused on", state)
    if checkbox2 != null:
        checkbox2.button_pressed = false
        checkbox2.toggled.emit(false)
    cfg = ConfigFile.new()
    check(cfg.load(cfg_path) == OK and not bool(cfg.get_value("game", "start_paused", true)),
        "switching the checkbox off saves game/start_paused = false", state)
    settings2.queue_free()
    await process_frame

    # --- 2. A new game with the setting off starts running ---
    var seed_cfg := ConfigFile.new()
    seed_cfg.set_value("game", "start_paused", false)
    check(seed_cfg.save(cfg_path) == OK, "start_paused=false fixture saved", state)
    save_manager.new_game()
    var main_map = await _make_map(state)
    check(not main_map.start_paused,
        "main_map._load_settings() read start_paused = false", state)
    check(not main_map.active_pause.is_active(),
        "with the setting off the active pause is not on at start", state)
    check(not paused, "with the setting off the tree is not paused at start", state)

    # Changing the setting while the game runs does not pause the current game.
    seed_cfg = ConfigFile.new()
    seed_cfg.set_value("game", "start_paused", true)
    check(seed_cfg.save(cfg_path) == OK, "start_paused=true fixture saved", state)
    main_map.apply_settings()
    check(main_map.start_paused, "apply_settings() reads the new value", state)
    check(not main_map.active_pause.is_active() and not paused,
        "changing the setting does not pause the running game", state)

    # Save the running game for the load check below.
    check(save_manager.save_game(TEST_SLOT, "start paused test"), "the test save is written", state)
    _free_map(main_map)
    await process_frame

    # --- 3. A new game with the setting on starts paused ---
    save_manager.new_game()
    main_map = await _make_map(state)
    check(main_map.start_paused,
        "main_map._load_settings() read start_paused = true", state)
    _check_paused_at_start(main_map, state)
    main_map.toggle_active_pause()
    check(not main_map.active_pause.is_active() and not paused,
        "the active pause can be lifted as usual", state)
    check(not _border(main_map).visible, "the frame hides after the resume", state)
    _free_map(main_map)
    await process_frame

    # --- 4. A loaded save with the setting on starts paused ---
    check(save_manager.load_game(TEST_SLOT), "the test save is read", state)
    main_map = await _make_map(state)
    check(main_map.start_paused,
        "a loaded save reads start_paused = true", state)
    _check_paused_at_start(main_map, state)
    main_map.toggle_active_pause()
    check(not main_map.active_pause.is_active() and not paused,
        "the loaded game resumes as usual", state)
    _free_map(main_map)
    await process_frame

    save_manager.delete_save(TEST_SLOT)
    _finish(state)

func _make_map(state: Dictionary):
    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    check(not main_map.world_generating, "the map finished loading", state)
    return main_map

func _check_paused_at_start(main_map, state: Dictionary) -> void:
    var ap = main_map.active_pause
    check(ap != null and ap.is_active(), "the active pause is on at start", state)
    check(paused, "the tree is paused at start", state)
    check(main_map.get_node_or_null("HUD").process_mode == Node.PROCESS_MODE_ALWAYS,
        "the HUD keeps processing while the world is stopped", state)
    check(main_map.process_mode != Node.PROCESS_MODE_ALWAYS,
        "MainMap itself stands still while the world is stopped", state)
    var border = _border(main_map)
    check(border != null and border.visible, "the active pause frame is visible", state)

func _border(main_map):
    return main_map.active_pause.find_child("ActivePauseBorder", true, false)

func _free_map(main_map) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()

func _finish(state: Dictionary) -> void:
    if state["failed"]:
        print("START PAUSED TEST FAILED")
        quit(1)
    else:
        print("START PAUSED TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

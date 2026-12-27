# Headless test of the taxation branch (the poll tax to the treasury):
#   godot --headless --path . --script res://tests/test_taxes.gd
#
# The taxes are collected only once the Taxation technology is learned: the technology is
# the gate of the whole branch (data/technologies/ancient.json). Checks:
#
#   1. The rate is read from data/game_balance.json and equals 2;
#      CityData.get_base_tax_per_citizen() returns the same rate.
#   2. Without the technology nothing is collected: get_tax_income_per_tick() is 0,
#      collect_taxes() is a no-op, and the "Taxes" row is absent from the breakdown.
#   3. The data of the branch: the technology, its place in the Ancient era, its
#      prerequisites (farming OR animal_husbandry), the Tax Yard, its profession and
#      the "tax_collection" recipe.
#   4. With the technology: income per tick = rate × population
#      (CityData.get_tax_income_per_tick); a staffed Tax Yard raises it by the virtual
#      yield "coinage" of the recipe (5 units = +5% per yard).
#   5. collect_taxes() puts exactly the amount into the treasury and writes the source
#      into the FLAT accumulator (CityData.TAX_INCOME_SOURCE).
#   6. Nobody to pay (population 0) — no-op: the treasury does not change.
#   7. Live tick: do_tick() increases the treasury by the tax (+ the income of the
#      domestic market, which is measured separately via the product accumulator).
#   8. Treasury breakdown (worker_manager): the "Taxes" type is "flat"
#      (CityData.TREASURY_FLAT_TYPE_KEY) with rate = rate × population and
#      label = "2 × 3 people" (+ the share of the Tax Yards, when there is one).
#   9. Tooltip render (ui_helpers.show_treasury_tooltip): a single row
#      "• Taxes: 2 × 3 people = 6 / sec", the profit section total includes the tax.
#  10. The "Treasury: N [+X≈ / -Y≈]" row in the map HUD and in the city top bar:
#      the dynamics of the actual profit/expenses reached both labels and matched
#      CityData.get_treasury_flow_text().
extends SceneTree

# Watchdog against hangs: without it, an aborted _run() coroutine looks like an endless
# silence from the outside. See tests/watchdog.gd for details.
const WATCHDOG = preload("res://tests/watchdog.gd")
# The shared formatting of the money readouts: the expected texts are assembled by the
# same helper the interface uses, icon included. The script is loaded at RUN time: a
# preloaded copy is compiled before the autoloads are registered, and the GameData
# identifier inside it does not resolve in a --script run.
var _money_fmt = null

func _money(text: String) -> String:
    if _money_fmt == null:
        _money_fmt = load("res://scripts/ui_helpers.gd")
    return _money_fmt.money(text)


func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}

    # We get the autoloads through the scene tree: in --script mode the names
    # GameData/CityData are unavailable at the compile stage of this file.
    var save_manager = get_root().get_node("SaveManager")
    save_manager.new_game()
    var city = get_root().get_node("CityData")
    var gdata = get_root().get_node("GameData")

    var main_map = load("res://scenes/MainMap.tscn").instantiate()
    get_root().add_child(main_map)
    await process_frame
    await process_frame
    var tm = main_map.get_node("TownsfolkManager")
    var wm = main_map.get_node("WorkerManager")
    # A famine death would change the population under the checks. The toggle stops only
    # the write-off: the population dynamics still run, and an empty food pool counts as
    # starvation. A zero ration keeps food_demand at zero, so the population stays as set.
    city.food_consumption_enabled = false
    city.food_per_citizen = 0
    city.city_food_pool.clear()

    check(main_map.tile_data.size() == main_map.map_rows,
            "the map is not initialized (tile_data is empty)", state)

    # --- 1. The rate from data/game_balance.json ---
    var base_tax: int = int(gdata.game_balance.get("base_tax_per_citizen", -1))
    check(base_tax > 0, "base_tax_per_citizen must be > 0 in game_balance.json", state)
    check(base_tax == 2, "base_tax_per_citizen: expected 2, got %d" % base_tax, state)
    check(city.get_base_tax_per_citizen() == base_tax,
            "get_base_tax_per_citizen() must read the rate from game_balance.json", state)

    # --- 2. The technology is the gate: no Taxation — no taxes ---
    check(not city.is_tech_unlocked(city.TAXATION_TECH),
            "a new city must start without the Taxation technology", state)
    check(not city.are_taxes_enabled(),
            "taxes must be disabled until Taxation is learned", state)
    city.total_population = 3
    check(city.get_tax_income_per_tick() == 0,
            "without Taxation the tax per tick must be 0, got %d"
                    % city.get_tax_income_per_tick(), state)
    city.treasury = 0
    city.treasury_income_accum.clear()
    check(city.collect_taxes() == 0, "without Taxation collect_taxes() must collect nothing", state)
    check(city.treasury == 0, "without Taxation the treasury must not change", state)
    check(city.treasury_income_accum.is_empty(),
            "without Taxation nothing may be written into the breakdown", state)
    check(not wm.get_actual_treasury_income_map().has(city.TAX_INCOME_TYPE),
            "the \"Taxes\" row must be absent from the breakdown before Taxation", state)
    check(not wm.get_planned_treasury_income_map().has(city.TAX_INCOME_TYPE),
            "the planned breakdown must not show taxes before Taxation", state)

    # --- 3. The data of the branch ---
    var tech: Dictionary = {}
    for t in gdata.technologies:
        if str(t.get("id", "")) == city.TAXATION_TECH:
            tech = t
            break
    check(not tech.is_empty(), "the technology \"taxation\" must exist", state)
    check(str(tech.get("era", "")) == "ancient", "taxation must belong to the Ancient era", state)
    var effects: Array = tech.get("unlock_effects", [])
    var icons := effects.map(func(effect): return effect.get("icon", ""))
    check("coin_stack.png" in icons, "Taxation must show automatic tax collection", state)
    var prereqs: Array = tech.get("prerequisites", [])
    check(prereqs.size() == 2,
            "taxation must list two prerequisites, got %d" % prereqs.size(), state)
    if prereqs.size() == 2:
        check(prereqs[0] == ["farming"] and prereqs[1] == ["animal_husbandry"],
                "taxation must require farming OR animal husbandry, got %s" % str(prereqs), state)
    var yard: Dictionary = gdata.get_building_data("tax_yard")
    check(not yard.is_empty(), "the building \"tax_yard\" must exist", state)
    check(str(yard.get("unlock_tech", "")) == city.TAXATION_TECH,
            "the Tax Yard must be unlocked by taxation", state)
    check(str(yard.get("profession", "")) == "tax_collector",
            "the Tax Yard must employ the tax collector", state)
    check(gdata.get_building_data("tax_yard").get("default_recipes", []).has("tax_collection"),
            "the Tax Yard must start with the tax collection recipe", state)
    var recipe: Dictionary = gdata.get_craft("tax_collection")
    check(not recipe.is_empty(), "the recipe \"tax_collection\" must exist", state)
    check(int(recipe.get("display_result", {}).get("coinage", 0)) == 5,
            "the tax collection must give 5 units of the virtual yield coinage", state)
    # The display name is already translated by data_loader at load time, so the check is on
    # the record itself and not on its label.
    check(gdata.professions.has("tax_collector"),
            "the profession \"tax_collector\" must exist", state)
    check(gdata.is_virtual_product("coinage"),
            "coinage must be flagged as a virtual product", state)
    check(gdata.get_price("coinage") <= 0.0,
            "coinage must be a virtual yield, not a priced good", state)

    # --- 4. With the technology: the tax = rate × population ---
    city.unlocked_technologies.append(city.TAXATION_TECH)
    check(city.are_taxes_enabled(), "Taxation must enable the tax collection", state)
    city.treasury = 0
    city.treasury_income_accum.clear()
    city.treasury_income_product_accum.clear()

    city.total_population = 1
    check(city.get_tax_income_per_tick() == base_tax,
            "with 1 citizen the tax per tick must be %d" % base_tax, state)
    city.total_population = 3
    check(city.get_tax_income_per_tick() == base_tax * 3,
            "with 3 citizens the tax per tick must be %d" % (base_tax * 3), state)

    # --- 5. collect_taxes(): the treasury grows exactly by the tax + a record in the breakdown ---
    var collected: int = city.collect_taxes()
    check(collected == base_tax * 3,
            "collect_taxes() returned %d, expected %d" % [collected, base_tax * 3], state)
    check(city.treasury == base_tax * 3,
            "treasury after collection: expected %d, got %d" % [base_tax * 3, city.treasury], state)
    check(int(city.treasury_income_accum.get(city.TAX_INCOME_SOURCE, 0)) == base_tax * 3,
            "the flat accumulator must contain the tax under the source \"%s\""
                    % city.TAX_INCOME_SOURCE, state)

    # --- 6. Nobody to pay — no-op ---
    city.treasury = 0
    city.total_population = 0
    check(city.collect_taxes() == 0, "with zero population no tax must be collected", state)
    check(city.treasury == 0, "with zero population the treasury must not change", state)

    # --- 7. Live tick: the tax comes from do_tick() ---
    # Inside do_tick() the tax is collected BEFORE _check_population_change, so
    # we compute it from the population at the start of the tick. The domestic market income (buildings
    # with professions, etc.) is measured separately — via the product accumulator,
    # so that the check does not depend on what exactly was sold in this tick.
    city.total_population = 3
    city.treasury = 0
    city.treasury_income_accum.clear()
    city.treasury_income_product_accum.clear()
    city.do_tick()
    var market_income: int = _sum_accum(city.treasury_income_product_accum)
    check(city.treasury == base_tax * 3 + market_income,
            "per tick the treasury must receive the tax %d + market %d (got %d)"
                    % [base_tax * 3, market_income, city.treasury], state)
    check(int(city.treasury_income_accum.get(city.TAX_INCOME_SOURCE, 0)) == base_tax * 3,
            "per tick the breakdown must include the tax %d" % (base_tax * 3), state)

    # --- 8. Treasury breakdown: the "Taxes" type is a flat row ---
    city.total_population = 3
    var actual: Dictionary = wm.get_actual_treasury_income_map()
    check(actual.has(city.TAX_INCOME_TYPE),
            "the treasury breakdown must contain the type \"%s\"" % city.TAX_INCOME_TYPE, state)
    var flat_row: Dictionary = actual.get(city.TAX_INCOME_TYPE, {}).get(city.TREASURY_FLAT_TYPE_KEY, {})
    check(not flat_row.is_empty(),
            "the type \"%s\" must be \"flat\" (key %s)"
                    % [city.TAX_INCOME_TYPE, city.TREASURY_FLAT_TYPE_KEY], state)
    check(abs(float(flat_row.get("rate", 0.0)) - float(base_tax * 3)) < 0.0001,
            "tax rate in the breakdown: expected %d, got %s"
                    % [base_tax * 3, str(flat_row.get("rate", 0.0))], state)
    check(str(flat_row.get("label", "")) == "%d × 3 people" % base_tax,
            "tax label: expected \"%d × 3 people\", got \"%s\""
                    % [base_tax, str(flat_row.get("label", ""))], state)

    # The tax is visible even when there is no market income yet (start of a new game,
    # the first window after loading, an empty storage).
    city.treasury_income_product_accum.clear()
    city.treasury_income_product_snapshot.clear()
    var taxes_only: Dictionary = wm.get_actual_treasury_income_map()
    check(taxes_only.has(city.TAX_INCOME_TYPE),
            "taxes must be in the breakdown even without market income", state)
    check(not taxes_only.has(city.POPULATION_INCOME_TYPE),
            "without market income the \"Population consumption\" type must not be shown", state)
    check(wm.get_planned_treasury_income_map().has(city.TAX_INCOME_TYPE),
            "the planned breakdown generator must also know about taxes", state)

    # --- 8b. A staffed Tax Yard raises the tax by its virtual yield ---
    # The yield is counted per slot: 5 units of "coinage" = +5% of the tax. A yard without
    # a worker gives nothing — the bonus belongs to the staffed building.
    city.total_population = 20
    # The health dynamics is kept neutral for these samples: the consumption of the
    # health is turned off (a field set here would be overwritten by the publish of
    # the next tick, and the sickness tiers would cut the output and start the epidemic).
    root.get_node("GameData").game_balance["health_per_citizen"] = 0.0
    city.treasury = 0
    city.idle_population = 4
    tm.assigned_buildings.clear()
    city.city_built_buildings = [
        {"id": "tax_yard", "slots": ["tax_collection"], "quality_priority": "best"}
    ]
    city.do_tick()
    check(absf(city.tax_collector_share) < 0.0001,
            "an unstaffed Tax Yard must not add to the tax, got %f" % city.tax_collector_share, state)
    check(city.get_tax_income_per_tick() == base_tax * 20,
            "without a worker the tax must stay at %d, got %d"
                    % [base_tax * 20, city.get_tax_income_per_tick()], state)
    check(tm.assign_townsfolk(0), "a townsfolk must be assignable to the Tax Yard", state)
    city.do_tick()
    check(absf(city.tax_collector_share - 0.05) < 0.0001,
            "one staffed Tax Yard must add 5%%, got %f" % city.tax_collector_share, state)
    check(city.get_tax_income_per_tick() == 42,
            "with 20 citizens and one Tax Yard the tax must be 42, got %d"
                    % city.get_tax_income_per_tick(), state)
    var yard_row: Dictionary = wm.get_planned_treasury_income_map() \
            .get(city.TAX_INCOME_TYPE, {}).get(city.TREASURY_FLAT_TYPE_KEY, {})
    check(str(yard_row.get("label", "")).contains("+ 5%"),
            "the treasury row must name the share of the Tax Yard, got \"%s\""
                    % str(yard_row.get("label", "")), state)
    check(str(yard_row.get("label", "")).contains(tr("Tax Yard")),
            "the treasury row must name the Tax Yard as the source of the share, got \"%s\""
                    % str(yard_row.get("label", "")), state)

    # Two yards add their shares; a removed worker takes his share away.
    city.city_built_buildings.append(
        {"id": "tax_yard", "slots": ["tax_collection"], "quality_priority": "best"}
    )
    city.idle_population = maxi(city.idle_population, 4)
    check(tm.assign_townsfolk(1), "the second Tax Yard must get a worker", state)
    city.do_tick()
    check(absf(city.tax_collector_share - 0.10) < 0.0001,
            "two staffed Tax Yards must add 10%%, got %f" % city.tax_collector_share, state)
    tm.remove_townsfolk(1)
    city.do_tick()
    check(absf(city.tax_collector_share - 0.05) < 0.0001,
            "after the worker leaves the share must drop to 5%%, got %f" % city.tax_collector_share, state)

    # The share is capped at +100% of the poll tax, however large the counted
    # share grows: the collection and the tooltip both read the capped value.
    city.tax_collector_share = 2.5
    check(is_equal_approx(city.get_tax_collector_share(), 1.0),
            "the Tax Yard share must be capped at +100%%", state)
    check(city.get_tax_income_per_tick() == base_tax * 20 * 2,
            "the capped share must be the one the tax carries, got %d"
                    % city.get_tax_income_per_tick(), state)
    var capped_row: Dictionary = wm.get_planned_treasury_income_map() \
            .get(city.TAX_INCOME_TYPE, {}).get(city.TREASURY_FLAT_TYPE_KEY, {})
    check(str(capped_row.get("label", "")).contains("+ 100%"),
            "the treasury row must name the capped share, got \"%s\""
                    % str(capped_row.get("label", "")), state)

    # Back to a plain city for the UI checks.
    tm.remove_townsfolk(0)
    tm.assigned_buildings.clear()
    city.city_built_buildings = []
    city.total_population = 3
    city.do_tick()

    # --- 9. Tooltip render: a single row "• Taxes: 2 × 3 people = 6 / sec" ---
    var holder := Control.new()
    root.add_child(holder)
    var ui = load("res://scripts/ui_helpers.gd").new()
    ui.setup(holder, Label.new())
    holder.add_child(ui)
    await process_frame
    await process_frame

    # The type key in the map is the English CityData.TAX_INCOME_TYPE, but it is drawn
    # AFTER translation (ui_helpers.show_treasury_tooltip wraps it in tr()),
    # so the expected row is assembled from the translated label.
    var tax_line: String = "%s: %d × 3 people = %s / sec" % [
        tr(city.TAX_INCOME_TYPE), base_tax, _fmt_rate(float(base_tax * 3))
    ]
    ui.show_treasury_tooltip(Vector2(80, 80), city.treasury, taxes_only, {}, 3.0)
    await process_frame
    var texts: Array = []
    _collect_label_texts(ui.treasury_tooltip_vbox, texts)
    check(texts.has(tax_line),
            "the tax row \"%s\" was not found among the tooltip rows: %s" % [tax_line, str(texts)], state)
    check(texts.has("Profit (actual, average): %s / sec" % _money(_fmt_rate(float(base_tax * 3)))),
            "the profit section total must include the tax: %s" % str(texts), state)
    check(not texts.has("All Citizens"),
            "a flat type must not expand into sources/products", state)

    # Market + tax: the section total = the sum of the rows, the tax is still a single row.
    var mixed: Dictionary = taxes_only.duplicate(true)
    mixed[city.POPULATION_INCOME_TYPE] = {
        gdata.profession_source_id("all"): {
            "fish": {"coins_per_sec": 2.5, "product_name": "Fish"}
        }
    }
    ui.show_treasury_tooltip(Vector2(80, 80), city.treasury, mixed, {}, 3.0)
    await process_frame
    texts.clear()
    _collect_label_texts(ui.treasury_tooltip_vbox, texts)
    check(texts.has(tax_line), "the tax row must remain next to the market too: %s" % str(texts), state)
    check(texts.has("Fish: 2.5 / sec"), "the market rows must be drawn as before: %s" % str(texts), state)
    var expected_total: float = _sum_map_rates(mixed, city.TREASURY_FLAT_TYPE_KEY)
    check(texts.has("Profit (actual, average): %s / sec" % _money(_fmt_rate(expected_total))),
            "the profit section total: expected \"%s\"" % _fmt_rate(expected_total), state)

    # --- 10. The "Treasury" row in the HUD and the top bar: profit/expense dynamics ---
    # The labels assemble the text from CityData.get_treasury_flow_text() — we check that
    # the dynamics actually reached both rows and matches the calculation (without
    # the autoloads this cannot be checked: a live MainMap is needed).
    # The HUD redraws on the display interval and not on every tick, so it is refreshed here
    # explicitly: the check is about the text the player sees, not about the timing of the timer.
    # The method belongs to MainMap (scripts/main_map/hud.gd in its inheritance chain, next to
    # the panel of the HUD), not to the panel node itself.
    main_map._update_treasury_hud()
    var flow: Dictionary = city.get_treasury_flow_per_sec()
    var flow_text: String = city.get_treasury_flow_text()
    check(flow_text.contains("[+") and flow_text.contains("≈]"),
            "the treasury dynamics must look like [+X≈ / -Y≈], got \"%s\"" % flow_text, state)
    var hud_label = main_map.top_right_panel.get_node_or_null(
            "StatusBarBox/SegmentsBox/SegmentTreasury/Value")
    check(hud_label != null, "the treasury segment in the status bar was not found", state)
    if hud_label != null:
        check(hud_label.text == "%d  %s" % [city.treasury, flow_text],
                "the status bar must show \"N %s\", got \"%s\"" % [flow_text, hud_label.text], state)
    # The city top bar is updated from city_ui._update_food_label — we call it
    # directly (in the test the city interface is not open, the tick path will not fire).
    main_map.city_ui._update_food_label()
    var city_treasury_label = main_map.city_ui.get_node_or_null("TabBarPanel/TopFoodLabel/TreasuryLabel")
    check(city_treasury_label != null, "the treasury label in the city top bar was not found", state)
    if city_treasury_label != null:
        check(city_treasury_label.text == "%d  %s" % [city.treasury, flow_text],
                "the top bar must show \"N %s\" next to the coin icon, got \"%s\""
                        % [flow_text, city_treasury_label.text], state)
    # The treasury segment of the status bar keeps a width of its own; the strip spans
    # the whole top of the screen, so a long row does not spill onto the map.
    var treasury_segment = main_map.top_right_panel.get_node_or_null(
            "StatusBarBox/SegmentsBox/SegmentTreasury")
    check(treasury_segment != null and treasury_segment.get_global_rect().size.x > 0.0,
            "the treasury segment of the status bar lays out", state)
    # The tax income must reach the dynamics: in this tick
    # base_tax × 3 was collected, window 3 sec → base_tax / sec.
    check(float(flow.get("income", 0.0)) > 0.0,
            "the income in the dynamics must be non-zero, got %s" % str(flow.get("income", 0.0)), state)

    _finish(main_map, state)

# Collects the texts of all Labels in the tree (including the _make_bullet_row "bullets", where
# the symbol and the text are separate labels in an HBox).
func _collect_label_texts(node: Node, out: Array) -> void:
    for child in node.get_children():
        if child is Label:
            out.append((child as Label).text)
        elif child is RichTextLabel:
            # The readouts of coins are RichTextLabels (they carry the coin icon).
            out.append((child as RichTextLabel).text)
        _collect_label_texts(child, out)

# Sum of the product accumulator: { source -> { pid -> amount } }.
func _sum_accum(by_source: Dictionary) -> int:
    var total := 0
    for source in by_source:
        for pid in by_source[source]:
            total += int(by_source[source][pid])
    return total

# Total breakdown rate: regular types — by products, the "flat" one — by its
# rate (the same rule as in the tooltip render).
func _sum_map_rates(income: Dictionary, flat_key: String) -> float:
    var total := 0.0
    for income_type in income:
        var type_dict: Dictionary = income[income_type]
        var flat: Dictionary = type_dict.get(flat_key, {})
        if not flat.is_empty():
            total += float(flat.get("rate", 0.0))
            continue
        for source in type_dict:
            for pid in type_dict[source]:
                total += float(type_dict[source][pid].get("coins_per_sec", 0.0))
    return total

# Rate format — like ui_helpers._format_rate (whole numbers without a fractional part).
func _fmt_rate(value: float) -> String:
    if value == floor(value):
        return str(int(value))
    return "%.1f" % value

func _finish(main_map, state: Dictionary) -> void:
    if main_map != null and is_instance_valid(main_map):
        get_root().remove_child(main_map)
        main_map.free()
    if state["failed"]:
        print("TAXES TEST FAILED")
        quit(1)
    else:
        print("TAXES TEST OK")
        quit(0)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true

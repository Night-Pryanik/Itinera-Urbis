extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

const TECH := "screw_press"
const GRANTED := ["winemaker_house", "oilmaker_house", "oil_mill", "dairy", "paper_workshop", "paper_mill", "jeweler_house"]

func _initialize():
    WATCHDOG.arm(self)
    _run()

func _run() -> void:
    var state = {"failed": false}
    get_root().get_node("SaveManager").new_game()
    # In --script mode the autoload names are unavailable at compile time.
    var gdata = get_root().get_node("GameData")
    var cdata = get_root().get_node("CityData")
    cdata.unlocked_technologies.clear()
    await process_frame

    _test_data(gdata, state)
    _test_gate(cdata, state)
    _test_research_grants(cdata, state)
    _test_construction_grants(cdata, state)
    _test_new_build(cdata, state)
    _test_upgrade(cdata, state)
    _test_containers(cdata, state)
    _test_ui_rows(gdata, cdata, state)
    _test_grouped_slot_effects(gdata, cdata, state)
    _test_absent_building_ignored(gdata, cdata, state)
    _test_distillation_slots(gdata, cdata, state)
    _test_chemical_workshop(gdata, cdata, state)
    _test_buttresses(gdata, cdata, state)

    cdata.city_built_buildings.clear()
    cdata.building_construction.clear()
    cdata.unlocked_technologies.clear()

    if state["failed"]:
        print("PRODUCTION SLOTS TEST FAILED")
        quit(1)
    else:
        print("PRODUCTION SLOTS TEST OK")
        quit(0)

func _modifier_record(gdata: Node) -> Dictionary:
    for tm in gdata.modifiers.get("tech_modifiers", []):
        if str(tm.get("tech_id", "")) == TECH:
            return tm
    return {}

func _slot_grants(gdata: Node) -> Dictionary:
    return _modifier_record(gdata).get("building_production_slots", {})

# --- 1. The shape of the data -------------------------------------------------
func _test_data(gdata: Node, state: Dictionary) -> void:
    var tech: Dictionary = {}
    for t in gdata.technologies:
        if str(t.get("id", "")) == TECH:
            tech = t
    check(not tech.is_empty(), "the \"%s\" technology is missing" % TECH, state)
    if tech.is_empty():
        return
    check(str(tech.get("era", "")) == "antiquity",
            "the screw press belongs to the antiquity", state)
    var flat: Array = []
    for group in tech.get("prerequisites", []):
        for req in group:
            flat.append(str(req))
    check(flat.has("wheel") and flat.has("mathematics") and flat.size() == 2,
            "the screw press needs the wheel AND the mathematics, nothing else", state)

    var rec: Dictionary = _modifier_record(gdata)
    check(not rec.is_empty(), "the screw press modifier record is missing", state)
    var grants: Dictionary = _slot_grants(gdata)
    for building_id in GRANTED:
        check(int(grants.get(building_id, 0)) == 1,
                "\"%s\" must gain one slot from the screw press" % building_id, state)
    check(grants.size() == GRANTED.size(),
            "the grant names exactly the expected workshops (got %d)" % grants.size(), state)

# --- 2. The gate ---------------------------------------------------------------
func _base_slots(id: String) -> int:
    return 2 if id in ["oil_mill", "paper_mill"] else 1

func _test_gate(cdata: Node, state: Dictionary) -> void:
    for building_id in GRANTED:
        check(cdata.get_production_slot_count(building_id) == _base_slots(building_id),
                "\"%s\" keeps its base slot before the research" % building_id, state)
    check(cdata.get_production_slot_count("hand_mill") == 1,
            "a building outside the grant table is untouched", state)

# --- 3. The research grants the slot to what already stands --------------------
func _test_research_grants(cdata: Node, state: Dictionary) -> void:
    cdata.city_built_buildings = [
        {"id": "dairy", "slots": ["cheese"]},
        {"id": "winemaker_house", "slots": ["empty"]},
    ]
    cdata.current_research_tech_id = TECH
    cdata.current_research_science_cost = 1
    cdata._complete_research()
    check(cdata.is_tech_unlocked(TECH), "the research completes", state)
    var dairy: Array = cdata.city_built_buildings[0].get("slots", [])
    check(dairy == ["cheese", "empty"],
            "the standing dairy gains an empty slot, its recipe stays (got %s)" % str(dairy),
            state)
    var winemaker: Array = cdata.city_built_buildings[1].get("slots", [])
    check(winemaker == ["empty", "empty"],
            "an idle winemaker's house gains a second empty slot (got %s)" % str(winemaker),
            state)
    for building_id in GRANTED:
        check(cdata.get_production_slot_count(building_id) == _base_slots(building_id) + 1,
                "\"%s\" counts two slots after the research" % building_id, state)

    # The instant debug path grants the same way.
    cdata.unlocked_technologies.erase(TECH)
    cdata.city_built_buildings = [{"id": "paper_workshop", "slots": ["empty"]}]
    check(cdata._complete_tech_instantly(TECH), "the instant research completes", state)
    var paper: Array = cdata.city_built_buildings[0].get("slots", [])
    check(paper == ["empty", "empty"],
            "the instant path grants the slot as well (got %s)" % str(paper), state)

# --- 4. A building under construction gains the slot too -----------------------
func _test_construction_grants(cdata: Node, state: Dictionary) -> void:
    cdata.unlocked_technologies.erase(TECH)
    cdata.building_construction = {
        "key1": {"building_id": "oilmaker_house", "build_key": "key1",
                "slots": ["vegetable_oil"]}
    }
    cdata.unlocked_technologies.append(TECH)
    cdata.sync_production_slots()
    var slots: Array = cdata.building_construction["key1"].get("slots", [])
    check(slots == ["vegetable_oil", "empty"],
            "the unfinished oilmaker's house gains the slot (got %s)" % str(slots), state)
    cdata.building_construction.clear()

# --- 5. A building born after the research -------------------------------------
func _test_new_build(cdata: Node, state: Dictionary) -> void:
    var slots: Array = cdata._auto_assign_slots("oilmaker_house")
    check(slots == ["vegetable_oil", "empty"],
            "a new oilmaker's house is born with two slots (got %s)" % str(slots), state)
    var mill: Array = cdata._auto_assign_slots("hand_mill")
    check(mill == ["grind_grain_hand"],
            "a building outside the grant table is born with its base slots", state)

# --- 6. An upgrade reads the same resolver -------------------------------------
func _test_upgrade(cdata: Node, state: Dictionary) -> void:
    cdata.city_built_buildings = [
        {"id": "hand_mill", "slots": ["grind_grain_hand"], "quality_priority": "best"}
    ]
    check(cdata.complete_building_upgrade(0, "animal_mill"), "the upgrade completes", state)
    var bld: Dictionary = cdata.city_built_buildings[0]
    check(str(bld.get("id", "")) == "animal_mill", "the mill became the animal mill", state)
    var slots: Array = bld.get("slots", [])
    check(slots.size() == 1,
            "the animal mill is outside the grant table: one slot (got %d)" % slots.size(),
            state)
    check(str(bld.get("quality_priority", "")) == "best",
            "the upgrade keeps the quality priority", state)

# --- 7. The containers follow the grown array ----------------------------------
func _test_containers(cdata: Node, state: Dictionary) -> void:
    cdata.city_built_buildings = [{"id": "dairy", "slots": ["cheese", "empty"]}]
    var containers: Array = cdata.get_slot_containers(0)
    check(containers.size() == 2,
            "the container array fits the granted slots (got %d)" % containers.size(), state)
    # The container type is deliberately not named: mentioning CraftContainer
    # would force craft_container.gd to be compiled, and it references the
    # GameData autoload, which is not yet registered in --script mode.
    check(containers[0] != null and str(containers[0].recipe_id) == "cheese",
            "the working slot holds a container of its recipe", state)

    # A save holds flat dicts, not objects: the lazy restore must size itself to
    # the granted slots as well.
    cdata.city_built_buildings = [{
        "id": "dairy",
        "slots": ["cheese", "empty"],
        "slot_containers": [containers[0].serialize(), null],
    }]
    var restored: Array = cdata.get_slot_containers(0)
    check(restored.size() == 2 and restored[0] != null \
            and str(restored[0].recipe_id) == "cheese",
            "the restore from the save rebuilds both slots", state)

# --- 8. The tree and the Effects tab show the grant ----------------------------
func _test_ui_rows(gdata: Node, cdata: Node, state: Dictionary) -> void:
    var tree = load("res://scripts/tech_tree.gd").new()
    var items: Array = tree._get_unlock_items(TECH)
    var grants: Dictionary = _slot_grants(gdata)
    var found := false
    for item in items:
        if str(item.get("icon", "")) != "production_slot.png":
            continue
        found = true
        var tip: String = str(item.get("tip", ""))
        check(tip.begins_with(tr("Extra production slots:")),
                "the unlock icon tooltip names the grant (got \"%s\")" % tip, state)
        for building_id in grants:
            check(tip.contains(gdata.get_building_display_name(str(building_id))),
                    "the tooltip names \"%s\"" % building_id, state)
    check(found, "the technology tree shows the icon of the extra slot", state)
    tree.free()

    var names: Array[String] = []
    for building_id in grants:
        names.append(gdata.get_building_display_name(str(building_id)))
    var caption := "%s: %s" % [", ".join(names), tr("+%d production slot") % 1]
    var rows := 0
    for effect in cdata.get_city_effects():
        if str(effect.get("group", "")) != "technologies" \
                or str(effect.get("icon", "")) != "production_slot.png":
            continue
        rows += 1
        check(str(effect.get("name", "")) == caption,
                "one effect caption names every recipient and the shared slot bonus", state)
        check(str(effect.get("value", "")) == "",
                "the slot bonus is not repeated outside the caption", state)
        check(str(effect.get("source", "")) == str(cdata.get_tech_name(TECH)),
                "the Effects tab names the technology of the grant", state)
    check(rows == 1,
            "the Effects tab groups all slot recipients in one row (got %d)" % rows, state)

func _test_grouped_slot_effects(gdata: Node, cdata: Node, state: Dictionary) -> void:
    var record := _modifier_record(gdata)
    var original_grants: Dictionary = record["building_production_slots"]
    var original_modifiers: Array = gdata.modifiers["tech_modifiers"].duplicate()
    var original_unlocked: Array = cdata.unlocked_technologies.duplicate()
    record["building_production_slots"] = {"winemaker_house": 1, "oilmaker_house": 1, "dairy": 2}
    gdata.modifiers["tech_modifiers"].append({
        "tech_id": "wheel", "building_production_slots": {"paper_workshop": 1},
    })
    cdata.unlocked_technologies = [TECH, "wheel"]
    var rows: Array = []
    for effect in cdata.get_city_effects():
        if str(effect.get("icon", "")) == "production_slot.png":
            rows.append(effect)
    var expected: Array = []
    for group in [
        {"tech": TECH, "slots": 1, "buildings": ["winemaker_house", "oilmaker_house"]},
        {"tech": TECH, "slots": 2, "buildings": ["dairy"]},
        {"tech": "wheel", "slots": 1, "buildings": ["paper_workshop"]},
    ]:
        var names: Array[String] = []
        for building_id in group["buildings"]:
            names.append(gdata.get_building_display_name(building_id))
        expected.append({
            "group": "technologies",
            "icon": "production_slot.png",
            "name": "%s: %s" % [", ".join(names), tr("+%d production slot") % int(group["slots"])],
            "value": "",
            "source": cdata.get_tech_name(group["tech"]),
        })
    check(rows == expected, "slot groups keep different amounts and technologies separate", state)
    record["building_production_slots"] = original_grants
    gdata.modifiers["tech_modifiers"] = original_modifiers
    cdata.unlocked_technologies = original_unlocked

func _test_absent_building_ignored(gdata: Node, cdata: Node, state: Dictionary) -> void:
    var buildings: Array = gdata.buildings
    var grants: Dictionary = _slot_grants(gdata).duplicate()
    var removed_name: String = gdata.get_building_display_name("winemaker_house")
    gdata.buildings = buildings.filter(func(b): return b.get("id", "") != "winemaker_house")
    check(cdata.get_production_slot_count("winemaker_house") == 0,
            "a removed building has no production slots", state)
    for building_id in GRANTED:
        if building_id != "winemaker_house":
            check(cdata.get_production_slot_count(building_id) == _base_slots(building_id) + 1,
                    "the remaining buildings keep their slot bonus", state)

    var rows := 0
    for effect in cdata.get_city_effects():
        if str(effect.get("icon", "")) != "production_slot.png":
            continue
        rows += 1
        var caption := str(effect.get("name", ""))
        check(not caption.contains("winemaker_house") and not caption.contains(removed_name),
                "the Effects tab omits the removed building", state)
        for building_id in GRANTED:
            if building_id != "winemaker_house":
                check(caption.contains(gdata.get_building_display_name(building_id)),
                        "the grouped effect retains each available slot recipient", state)
    check(rows == 1, "available slot recipients remain grouped in one row", state)

    var tree = load("res://scripts/tech_tree.gd").new()
    var badges := 0
    for item in tree._get_unlock_items(TECH):
        if str(item.get("icon", "")) != "production_slot.png":
            continue
        badges += 1
        var tip := str(item.get("tip", ""))
        check(not tip.contains(removed_name) and not tip.contains("winemaker_house"),
                "the unlock tooltip omits the removed building", state)
        for building_id in GRANTED:
            if building_id != "winemaker_house":
                check(tip.contains(gdata.get_building_display_name(building_id)),
                        "the unlock tooltip retains existing recipients", state)
    check(badges == 1, "a partially applicable grant keeps its badge", state)

    gdata.buildings = buildings.filter(func(b): return not GRANTED.has(b.get("id", "")))
    for building_id in GRANTED:
        check(cdata.get_production_slot_count(building_id) == 0,
                "no removed building receives slots", state)
    cdata.unlocked_technologies.append("cogwheel")
    check(cdata.get_tech_production_modifiers("jeweler_house", true, false).is_empty(),
            "production multipliers also ignore removed buildings", state)
    for item in tree._get_unlock_items(TECH):
        check(str(item.get("icon", "")) != "production_slot.png",
                "a grant with no remaining recipients has no unlock badge", state)
    for effect in cdata.get_city_effects():
        check(str(effect.get("icon", "")) != "production_slot.png",
                "a grant with no remaining recipients has no Effects rows", state)
    check(_slot_grants(gdata) == grants, "ignoring absent buildings never rewrites the modifier", state)
    gdata.buildings = buildings
    for building_id in GRANTED:
        check(cdata.get_production_slot_count(building_id) == _base_slots(building_id) + 1,
                "a restored building receives its bonus again", state)
    tree.free()

func _test_distillation_slots(gdata: Node, cdata: Node, state: Dictionary) -> void:
    cdata.unlocked_technologies.clear()
    var grant := 0
    for modifier in gdata.modifiers.get("tech_modifiers", []):
        if str(modifier.get("tech_id", "")) == "distillation":
            grant += int(modifier.get("building_production_slots", {}).get("alchemist_house", 0))
    check(grant == 1, "distillation grants exactly one alchemist slot", state)
    check(cdata.get_production_slot_count("alchemist_house") == 1,
            "the alchemist has one slot before distillation", state)
    cdata.city_built_buildings = [
        {"id": "alchemist_house", "slots": ["green_vitriol"]},
    ]
    cdata.building_construction = {
        "alchemist_site": {"building_id": "alchemist_house", "build_key": "alchemist_site",
                "slots": ["empty"]}
    }
    cdata.current_research_tech_id = "distillation"
    cdata.current_research_science_cost = 1
    cdata._complete_research()
    check(cdata.get_production_slot_count("alchemist_house") == 2,
            "the alchemist has two slots after distillation", state)
    check(cdata.city_built_buildings[0].get("slots", []) == ["green_vitriol", "empty"],
            "distillation preserves the standing alchemist's recipe and adds an empty slot", state)
    check(cdata.building_construction["alchemist_site"].get("slots", []) == ["empty", "empty"],
            "distillation also expands an alchemist under construction", state)
    check(cdata._auto_assign_slots("alchemist_house").size() == 2,
            "a new alchemist starts with two slots after distillation", state)
    cdata.sync_production_slots()
    check(cdata.city_built_buildings[0].get("slots", []).size() == 2,
            "repeated synchronization does not add more alchemist slots", state)
    check(cdata.get_production_slot_count("distillery") == 2,
            "the distillery keeps its two base slots without an extra distillation slot", state)

func _test_chemical_workshop(gdata: Node, cdata: Node, state: Dictionary) -> void:
    var workshop: Dictionary = gdata.get_building_data("chemical_workshop")
    check(not workshop.is_empty(), "the chemical workshop exists", state)
    check(str(workshop.get("unlock_tech", "")) == "chemistry",
            "chemistry unlocks the chemical workshop", state)
    check(int(workshop.get("production_slots", 0)) == 3,
            "the chemical workshop has three base slots", state)
    check(str(workshop.get("profession", "")) == "alchemist",
            "the workshop retains the alchemist profession and its supplies", state)
    check(cdata.get_building_upgrade_targets("alchemist_house") == ["chemical_workshop"],
            "the alchemist's house upgrades to the chemical workshop", state)

    cdata.unlocked_technologies = ["alchemy", "distillation"]
    check(cdata.get_unlocked_building_upgrade_targets("alchemist_house").is_empty(),
            "distillation alone does not unlock the workshop upgrade", state)
    check(cdata.get_production_slot_count("chemical_workshop") == 3,
            "the distillation bonus does not stack onto the workshop's base slots", state)
    cdata.unlocked_technologies.append("chemistry")
    check(cdata.get_unlocked_building_upgrade_targets("alchemist_house") == ["chemical_workshop"],
            "chemistry makes the workshop upgrade available", state)
    for recipe in gdata.crafts:
        var producers: Array = recipe.get("produced_in", [])
        if producers.has("alchemist_house"):
            check(producers.has("chemical_workshop"),
                    "the workshop inherits recipe %s" % str(recipe.get("id", "")), state)

    cdata.city_built_buildings = [{
        "id": "alchemist_house", "slots": ["green_vitriol", "rectified_spirit"],
        "quality_priority": "best"
    }]
    check(cdata.complete_building_upgrade(0, "chemical_workshop"),
            "the workshop upgrade completes", state)
    var upgraded: Dictionary = cdata.city_built_buildings[0]
    check(str(upgraded.get("id", "")) == "chemical_workshop",
            "the upgrade replaces the alchemist's house with the workshop", state)
    check(upgraded.get("slots", []) == ["green_vitriol", "rectified_spirit", "empty"],
            "the workshop preserves both recipes and adds an empty third slot", state)
    check(str(upgraded.get("quality_priority", "")) == "best",
            "the workshop preserves quality priority", state)
    check(cdata._auto_assign_slots("chemical_workshop").size() == 3,
            "a newly built workshop also starts with three slots", state)
    cdata.sync_production_slots()
    check(cdata.city_built_buildings[0].get("slots", []).size() == 3,
            "synchronization keeps the workshop at exactly three slots", state)

func _test_buttresses(gdata: Node, cdata: Node, state: Dictionary) -> void:
    var tech: Dictionary = {}
    for entry in gdata.technologies:
        if str(entry.get("id", "")) == "buttresses":
            tech = entry
    check(str(tech.get("era", "")) == "medieval", "buttresses belong to the medieval era", state)
    check(tech.get("prerequisites", []) == [["masonry", "algebra"]],
            "buttresses require masonry AND algebra", state)
    var grants: Dictionary = {}
    for modifier in gdata.modifiers.get("tech_modifiers", []):
        if str(modifier.get("tech_id", "")) == "buttresses":
            grants = modifier.get("building_production_slots", {})
    check(grants.size() == 2
            and int(grants.get("builders_yard", 0)) == 1
            and int(grants.get("mason_workshop", 0)) == 1,
            "buttresses grant one slot to each of the two buildings only (got %s)" % [grants],
            state)
    cdata.unlocked_technologies.clear()
    cdata.building_construction.clear()
    cdata.city_built_buildings = [
        {"id": "builders_yard", "slots": ["construction_work"]},
        {"id": "mason_workshop", "slots": ["processed_building_stone"]},
    ]
    for id in ["builders_yard", "mason_workshop"]:
        check(cdata.get_production_slot_count(id) == 1, "%s starts with one slot" % id, state)
    check(cdata._complete_tech_instantly("buttresses"), "buttresses research completes", state)
    for building in cdata.city_built_buildings:
        var id: String = building.get("id", "")
        check(cdata.get_production_slot_count(id) == 2, "%s gains a slot" % id, state)
        var slots: Array = building.get("slots", [])
        check(slots.size() == 2 and slots[1] == "empty",
                "%s keeps its recipe and gains an empty slot" % id, state)
    check(cdata.city_built_buildings[0].get("slots", []).slice(0, 1) == ["construction_work"],
            "the builder's recipe is preserved", state)
    check(cdata.city_built_buildings[1].get("slots", []).slice(0, 1) == ["processed_building_stone"],
            "the mason's recipe is preserved", state)
    for id in ["builders_yard", "mason_workshop"]:
        check(cdata._auto_assign_slots(id).size() == 2,
                "%s built after research also has two slots" % id, state)
    check(cdata.get_production_slot_count("hand_mill") == 1,
            "an unrelated building gains no slot", state)

func check(cond: bool, msg: String, state: Dictionary):
    if not cond:
        push_error("ASSERT: " + msg)
        print("ASSERT FAILED: ", msg)
        state["failed"] = true
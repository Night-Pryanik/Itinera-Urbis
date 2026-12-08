# Headless consistency test for every production chain in the data:
#   godot --headless --path . --script res://tests/test_chain_consistency.gd
#
# This replaces the one-per-resource chain tests. It reads the whole data set
# and checks the invariants every chain must satisfy, so a new resource is
# covered automatically without writing a new test and without fixing a list.
#
# Checked:
#   - every product has a name and a positive price, and its category exists;
#   - every recipe produces in existing buildings, yields existing products,
#     and consumes existing products or existing @-groups;
#   - every raw resource yields existing products and is worked by existing
#     improvements;
#   - every product group holds existing products.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false
var _missing_icons := 0


func _initialize() -> void:
    WATCHDOG.arm(self)
    _run()


func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()
    var icons = get_root().get_node("IconRegistry")

    _check_products(gd, icons)
    _check_raw_resources(gd, icons)
    _check_recipes(gd)
    _check_groups(gd)

    print("missing icon references: %d" % _missing_icons)
    WATCHDOG.report_skipped()
    print("CHAIN CONSISTENCY TEST FAILED" if _failed else "CHAIN CONSISTENCY TEST OK")
    quit(1 if _failed else 0)


# --- id sets --------------------------------------------------------------

func _product_ids(gd) -> Dictionary:
    var ids := {}
    for pid in gd.products:
        ids[pid] = true
    return ids


func _category_ids(gd) -> Dictionary:
    var ids := {}
    for c in gd.categories:
        ids[str(c.get("id", ""))] = true
    return ids


func _building_ids(gd) -> Dictionary:
    var ids := {}
    for b in gd.buildings:
        ids[str(b.get("id", ""))] = true
    return ids


# --- checks ---------------------------------------------------------------

func _check_products(gd, icons) -> void:
    var product_ids := _product_ids(gd)
    var category_ids := _category_ids(gd)
    for pid in gd.products:
        var p = gd.products[pid]
        _check(str(p.get("name", "")) != "", "product %s has a name" % pid)
        # Virtual yields (science, coinage, entertainment, ...) are not goods
        # and never trade, so they carry no price.
        if not bool(p.get("virtual", false)):
            _check(float(p.get("price", 0.0)) > 0.0,
                "product %s has a positive price" % pid)
        var cat := str(p.get("category", ""))
        if cat != "":
            _check(category_ids.has(cat),
                "product %s has a known category (%s)" % [pid, cat])
        var icon := str(p.get("icon", ""))
        if icon != "" and icons.get_texture(icon) == null:
            _missing_icons += 1


func _check_raw_resources(gd, icons) -> void:
    var product_ids := _product_ids(gd)
    for rid in gd.raw_resources:
        var rr = gd.raw_resources[rid]
        _check(str(rr.get("name", "")) != "", "resource %s has a name" % rid)
        var produces: Dictionary = rr.get("produces", {})
        for out in produces:
            _check(product_ids.has(out),
                "resource %s yields a known product (%s)" % [rid, out])
        for imp in _as_string_list(rr.get("improved_by", null)):
            _check(gd.improvements.has(imp),
                "resource %s is worked by a known improvement (%s)" % [rid, imp])
        var icon := str(rr.get("icon", ""))
        if icon != "" and icons.get_texture(icon) == null:
            _missing_icons += 1


func _check_recipes(gd) -> void:
    var product_ids := _product_ids(gd)
    var building_ids := _building_ids(gd)
    for r in gd.crafts:
        var rid := str(r.get("id", ""))
        for b in _as_string_list(r.get("produced_in", null)):
            # "*" is the placeholder of the empty recipe slot.
            if b != "*":
                _check(building_ids.has(b),
                    "recipe %s is produced in a known building (%s)" % [rid, b])
        # A pass recipe (science, entertainment, ...) reports its virtual output in
        # display_result instead of result, so both are checked.
        var result: Dictionary = r.get("result", {})
        for out in result:
            _check(product_ids.has(out),
                "recipe %s yields a known product (%s)" % [rid, out])
        var display: Dictionary = r.get("display_result", {})
        for out in display:
            _check(product_ids.has(out),
                "recipe %s displays a known product (%s)" % [rid, out])
        for group in gd.parse_craft_resources(r.get("resources", {})):
            for variant in group:
                var key := str(variant.get("key", ""))
                if key.begins_with("@"):
                    var gname := key.substr(1)
                    _check(gd.product_groups.has(gname),
                        "recipe %s uses a known @-group (%s)" % [rid, gname])
                elif key != "":
                    _check(product_ids.has(key),
                        "recipe %s consumes a known product (%s)" % [rid, key])


func _check_groups(gd) -> void:
    var product_ids := _product_ids(gd)
    for gid in gd.product_groups:
        for m in gd.product_groups[gid]:
            _check(product_ids.has(m),
                "group %s holds a known product (%s)" % [gid, m])


func _as_string_list(value) -> Array:
    if value is String:
        return [value]
    return value as Array if value is Array else []


func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

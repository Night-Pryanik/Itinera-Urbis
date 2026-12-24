# Headless test of the fifth step of the medicine branch — the healing elixir:
#   godot --headless --path . --script res://tests/test_elixir.gd
#
# The elixir is the compounded remedy: healing herbs steeped in rectified spirit.
# Since the apothecary step the remedy has left the alchemist's furnace: it is
# brewed only in the apothecary's shop and waits for the pharmacy technology.
# The healer's supply slot takes either the raw leaf or the elixir — the better
# remedy earns the better bonus, as with the boats.
extends SceneTree

# Without the watchdog a broken coroutine inside _run() looks like a silent hang.
const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    WATCHDOG.arm(self)
    call_deferred("_run")

func _check(ok: bool, message: String) -> void:
    if ok:
        return
    _failed = true
    push_error("ASSERT: " + message)
    print("ASSERT FAILED: ", message)

func _run() -> void:
    var gd = get_root().get_node("GameData")
    gd.load_all_data()

    # --- 1. The product ---
    var product: Dictionary = gd.products.get("elixir", {})
    _check(not product.is_empty(), "the elixir must exist as a product")
    _check(str(product.get("unlock_tech", "")) == "pharmacy",
            "the elixir must wait for the pharmacy")
    _check(str(product.get("icon", "")) == "elixir.png",
            "the elixir must keep its icon")

    # --- 2. The recipe ---
    var recipe: Dictionary = gd.find_craft("elixir")
    _check(not recipe.is_empty(), "the elixir recipe must exist")
    var inputs: Dictionary = recipe.get("resources", {})
    _check(float(inputs.get("healing_herbs", 0)) == 10.0,
            "a batch must steep 10 healing herbs")
    _check(float(inputs.get("rectified_spirit", 0)) == 10.0,
            "a batch must steep 10 rectified spirit")
    _check(float(recipe.get("result", {}).get("elixir", 0)) == 10.0,
            "a batch must draw off 10 elixirs")
    _check(float(recipe.get("time", 0)) == 8.0,
            "a batch must take the standard craft time")
    var places: Array = recipe.get("produced_in", [])
    _check(places == ["apothecary"],
            "the elixir must be compounded only in the apothecary's shop")
    _check(str(recipe.get("unlock_tech", "")) == "pharmacy",
            "the recipe must wait for the pharmacy")

    # --- 3. The supply of the healers (the boat mechanics) ---
    var groups: Dictionary = gd.product_groups
    var members: Array = groups.get("remedies", [])
    _check(members == ["healing_herbs", "elixir"],
            "the remedies group must hold the herbs and the elixir")
    var specs: Dictionary = gd.get_group_member_consumption_specs("@remedies")
    _check(not specs.is_empty(),
            "the remedies supply must define per-member specs")
    var herbs_spec: Dictionary = specs.get("healing_herbs", {})
    var elixir_spec: Dictionary = specs.get("elixir", {})
    _check(float(herbs_spec.get("production_bonus", -1)) == 0.2,
            "the healing herbs must add 20% to the healer output")
    _check(float(elixir_spec.get("production_bonus", -1)) == 0.3,
            "the elixir must add 30% to the healer output")

    # --- 4. The icons ---
    var icons = get_root().get_node("IconRegistry")
    _check(icons.get_texture("elixir.png") != null,
            "the elixir icon must load")

    if _failed:
        print("TEST FAILED")
        quit(1)
        return
    print("TEST OK")
    quit(0)

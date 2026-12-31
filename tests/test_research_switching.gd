extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _done := false
var _failed := false

func _initialize() -> void:
	WATCHDOG.arm(self)

func _process(_delta: float) -> bool:
	if not _done:
		_done = true
		_run()
	return true

func _run() -> void:
	# Pin only the runtime locale; never write the player's language setting.
	TranslationServer.set_locale("en")
	var gd = root.get_node("GameData")
	gd.load_all_data()
	var city = root.get_node("CityData")
	city.setup()
	city.ignore_tech_requirements = false

	# Two technologies without prerequisites, so both can be researched right away.
	var free_techs: Array = []
	for tech in gd.technologies:
		if (tech.get("prerequisites", []) as Array).is_empty() and float(tech.get("science_cost", 0)) > 0.0 \
				and str(tech.get("era", "")) == "ancient":
			free_techs.append(str(tech["id"]))
	_check(free_techs.size() >= 2, "the fixture needs two prerequisite-free technologies")
	if free_techs.size() < 2:
		_finish()
		return
	var tech_a: String = free_techs[0]
	var tech_b: String = free_techs[1]

	var rate: float = city.get_science_rate_per_sec()
	_check(rate > 0.0, "the science rate is positive")
	if rate <= 0.0:
		_finish()
		return

	# Start A and invest roughly half of its price.
	_check(city.start_research(tech_a), "the first research starts")
	var cost_a: int = city.current_research_science_cost
	city.tick_research_science_continuous(float(cost_a) * 0.5 / rate)
	var invested_a: float = city.research_science_accumulated
	_check(invested_a > 0.0 and invested_a < float(cost_a),
			"half of the price is invested but the research is not complete")
	_check(city.get_banked_research_fraction(tech_a) > 0.0,
			"the in-flight progress is banked under its technology")

	# Switching to B is allowed and does not lose A's progress.
	_check(city.start_research(tech_b), "switching the research to another technology works")
	_check(city.current_research_tech_id == tech_b, "the second technology becomes the current research")
	_check(city.research_science_accumulated == 0.0, "the new research starts from zero")
	var fraction_a: float = city.get_banked_research_fraction(tech_a)
	_check(fraction_a > 0.0 and fraction_a < 1.0,
			"the abandoned technology keeps its partial progress")
	_check(is_equal_approx(fraction_a * float(city.get_tech_research_cost(tech_a)), invested_a),
			"the banked science of the abandoned technology is intact")

	# Invest a little into B, then switch back to A: it resumes where it stopped,
	# at the price snapshotted when it first started.
	city.tick_research_science_continuous(1.0)
	_check(city.start_research(tech_a), "switching back works")
	_check(city.current_research_tech_id == tech_a, "the first technology is the current research again")
	_check(is_equal_approx(city.research_science_accumulated, invested_a),
			"the resumed research continues from the banked science")
	_check(city.current_research_science_cost == cost_a,
			"the resumed research keeps its snapshotted price")

	# Completing A spends its banked entry.
	city.tick_research_science_continuous(ceil(float(cost_a) / rate))
	_check(city.is_tech_unlocked(tech_a), "the resumed research completes")
	_check(not city.research_progress_by_tech.has(tech_a),
			"the completed technology leaves no banked progress behind")

	_finish()

func _finish() -> void:
	if _failed:
		print("RESEARCH SWITCHING TEST FAILED")
		quit(1)
	else:
		print("RESEARCH SWITCHING TEST OK")
		quit(0)

func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		printerr("FAIL: ", message)

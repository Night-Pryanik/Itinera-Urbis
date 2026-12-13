# Regression test for the --case filter (tests/watchdog.gd).
#
# A misspelled --case matches no case and runs zero cases; without a check the
# test would still print its verdict and pass — a false green. The matching and
# aggregation logic lives in watchdog.gd as parameterized static helpers so it
# can be exercised here without depending on the command line:
#   * a valid filter matches its case and leaves nothing unmatched;
#   * a filter whose case did not run is reported unmatched;
#   * a misspelled filter matches nothing and is reported unmatched.
extends SceneTree

const WATCHDOG = preload("res://tests/watchdog.gd")

var _failed := false

func _initialize() -> void:
    call_deferred("_run")

func _run() -> void:
    _test_valid_filter_matches_all_requested()
    _test_filter_without_its_case_is_unmatched()
    _test_typo_matches_nothing()
    _test_case_insensitive_substring()

    print("WATCHDOG FILTER TEST FAILED" if _failed else "WATCHDOG FILTER TEST OK")
    quit(1 if _failed else 0)

func _check(condition: bool, message: String) -> void:
    if not condition:
        _failed = true
        push_error("ASSERT: " + message)
        print("ASSERT FAILED: ", message)

func _test_valid_filter_matches_all_requested() -> void:
    var wanted := PackedStringArray(["detector", "real_data"])
    var matched := {}
    _check(WATCHDOG._record_match("detector", wanted, matched),
        "a valid filter matches its case")
    _check(WATCHDOG._record_match("real_data", wanted, matched),
        "the second valid filter matches its case")
    var unmatched := WATCHDOG._unmatched_filters(wanted, matched)
    _check(unmatched.is_empty(),
        "with every requested filter covered, none is unmatched: %s" % str(unmatched))

func _test_filter_without_its_case_is_unmatched() -> void:
    var wanted := PackedStringArray(["detector", "real_data"])
    var matched := {}
    _check(WATCHDOG._record_match("detector", wanted, matched),
        "one case runs under a multi-filter selection")
    var unmatched := WATCHDOG._unmatched_filters(wanted, matched)
    _check(unmatched == PackedStringArray(["real_data"]),
        "a filter whose case did not run is reported unmatched: %s" % str(unmatched))

func _test_typo_matches_nothing() -> void:
    var typo := PackedStringArray(["detectr"])
    var matched := {}
    _check(not WATCHDOG._record_match("detector", typo, matched),
        "a misspelled filter matches no case")
    var unmatched := WATCHDOG._unmatched_filters(typo, matched)
    _check(unmatched == typo,
        "the misspelled filter is reported unmatched: %s" % str(unmatched))

func _test_case_insensitive_substring() -> void:
    var wanted := PackedStringArray(["REAL_DATA"])
    var matched := {}
    _check(WATCHDOG._record_match("real_data_problems", wanted, matched),
        "a filter matches a case-insensitive substring of a case name")
    _check(WATCHDOG._unmatched_filters(wanted, matched).is_empty(),
        "a substring filter that matched is not reported unmatched")

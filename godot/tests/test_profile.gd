extends "res://tests/test_case.gd"
## The profile is the only thing a player keeps between runs. These tests try to lose it, to poison it with a bad
## file or a bad run, and to open a runner that was not earned (or keep one shut that was).
## Written from the contract in the Pit Stop plan. All files go to DIR, never to the player's own profile.

const Profile = preload("res://scripts/meta/profile.gd")
const ProfileStore = preload("res://scripts/ports/profile_store.gd")
const ConfigProfile = preload("res://scripts/adapters/config_profile.gd")
const GLog = preload("res://scripts/log/logger.gd")
const Sinks = preload("res://scripts/log/sinks.gd")
const Loader = preload("res://scripts/data/rules_loader.gd")

const DIR := "user://test-profile"
const PATH := DIR + "/profile.cfg"
## Every key that holds one number.
const NUMBERS := ["runs", "best_distance", "total_kills", "total_bosses", "best_bosses", "total_scrap",
	"best_scrap_held", "total_items", "total_evolutions", "total_towers", "best_gun_level"]


## Counts what the engine complains about while a bad file is read. A script error is never allowed.
class Listener:
	extends Logger
	var complaints := 0
	var script_errors: PackedStringArray = []

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		complaints += 1
		if error_type == ERROR_TYPE_SCRIPT:
			script_errors.append("%s:%d %s %s" % [file, line, code, rationale])

	func _log_message(_message: String, _error: bool) -> void:
		pass


# ---------- helpers ----------

func _run_of(changes := {}) -> Dictionary:
	var run := {"character": "rookie", "distance": 1500.0, "score": 9000, "kills": 40, "bosses": 2, "scrap_collected": 120,
		"scrap_peak": 75, "items_bought": 3, "evolutions": 1, "towers_deployed": 4, "best_gun_level": 5, "near_misses": 6}
	run.merge(changes, true)
	return run


func _runner(id: String, stat: String, amount: float) -> Dictionary:
	return {"id": id, "name": id, "unlock_stat": stat, "unlock_amount": amount}


## Compares numbers whatever their type is: a count may come back from a file as 3.0.
func _is(profile: Dictionary, key: String, want: float, note := "") -> void:
	var got: Variant = profile.get(key)
	if typeof(got) != TYPE_INT and typeof(got) != TYPE_FLOAT:
		fail("%s is %s, want %s %s" % [key, var_to_str(got), want, note])
	elif not is_equal_approx(float(got), want):
		fail("%s is %s, want %s %s" % [key, got, want, note])


## A profile the rest of the game can use: every key there, every number finite and not below zero.
func _sane(profile: Dictionary, note: String) -> void:
	for key: String in NUMBERS:
		var v: Variant = profile.get(key)
		if typeof(v) != TYPE_INT and typeof(v) != TYPE_FLOAT:
			fail("%s: %s is %s" % [note, key, var_to_str(v)])
		elif is_nan(float(v)) or is_inf(float(v)) or float(v) < 0.0:
			fail("%s: %s is %s" % [note, key, v])
	ok(typeof(profile.get("last_runner")) == TYPE_STRING, "%s: last_runner is %s" % [note, var_to_str(profile.get("last_runner"))])
	var opened: Variant = profile.get("opened")
	if typeof(opened) != TYPE_ARRAY:
		fail("%s: opened is %s" % [note, var_to_str(opened)])
	else:
		var seen := {}
		for id: Variant in opened:
			if typeof(id) != TYPE_STRING or id == "" or seen.has(id):
				fail("%s: opened holds %s, a bad id or one twice" % [note, var_to_str(id)])
			seen[id] = true
	var by_runner: Variant = profile.get("best_by_runner")
	if typeof(by_runner) != TYPE_DICTIONARY:
		fail("%s: best_by_runner is %s" % [note, var_to_str(by_runner)])
		return
	for id: Variant in by_runner:
		var metres: Variant = by_runner[id]
		if typeof(id) != TYPE_STRING or (typeof(metres) != TYPE_INT and typeof(metres) != TYPE_FLOAT):
			fail("%s: best_by_runner holds %s: %s" % [note, var_to_str(id), var_to_str(metres)])
		elif is_nan(float(metres)) or is_inf(float(metres)) or float(metres) < 0.0:
			fail("%s: best_by_runner holds %s: %s" % [note, id, metres])


func _store(path := PATH) -> ConfigProfile:
	var logger := GLog.new()
	logger.mirror_errors_to_engine = false
	logger.add_sink(Sinks.Memory.new())
	return ConfigProfile.new(logger, path)


func _empty_dir() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	for file in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR.path_join(file))


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


## Runs `work` while the engine may complain about the bad file, but no script may fail: a script that stops brings
## no profile, so callers read it with get().
func _with_complaints(work: Callable) -> void:
	var listener := Listener.new()
	OS.add_logger(listener)
	Engine.print_error_messages = false  # check.bat fails on every printed "ERROR:" line, also an expected one
	work.call()
	Engine.print_error_messages = true
	OS.remove_logger(listener)
	expected_errors += listener.complaints
	eq(listener.script_errors, PackedStringArray(), "script errors while reading a bad file")


# ---------- a run is added ----------

func test_a_new_profile_has_every_key_and_nothing_in_it() -> void:
	var p: Dictionary = Profile.empty()
	_sane(p, "empty")
	for key: String in NUMBERS:
		_is(p, key, 0.0)
	eq((p["best_by_runner"] as Dictionary).size(), 0, "no runner has a best yet")
	eq(p["opened"], [], "no runner is written down as open yet")


func test_the_first_run_lands_in_every_total_and_every_best() -> void:
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	var want := {"runs": 1, "best_distance": 1500, "total_kills": 40, "total_bosses": 2, "best_bosses": 2, "total_scrap": 120,
		"best_scrap_held": 75, "total_items": 3, "total_evolutions": 1, "total_towers": 4, "best_gun_level": 5}
	for key: String in want:
		_is(p, key, float(want[key]))
	_is(p["best_by_runner"], "rookie", 1500.0)
	eq(p["last_runner"], "rookie")


func test_a_worse_run_adds_to_the_totals_and_lowers_no_best() -> void:
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	p = Profile.apply_run(p, _run_of({"distance": 300.0, "kills": 5, "bosses": 0, "scrap_collected": 7, "scrap_peak": 7,
		"items_bought": 0, "evolutions": 0, "towers_deployed": 1, "best_gun_level": 1}))
	var want := {"runs": 2, "best_distance": 1500, "total_kills": 45, "total_bosses": 2, "best_bosses": 2, "total_scrap": 127,
		"best_scrap_held": 75, "total_items": 3, "total_evolutions": 1, "total_towers": 5, "best_gun_level": 5}
	for key: String in want:
		_is(p, key, float(want[key]))
	_is(p["best_by_runner"], "rookie", 1500.0)


func test_bosses_of_two_runs_do_not_add_up_to_a_best_in_one_run() -> void:
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"bosses": 2}))
	p = Profile.apply_run(p, _run_of({"bosses": 3}))
	_is(p, "best_bosses", 3.0)
	_is(p, "total_bosses", 5.0)


func test_each_runner_keeps_a_best_of_its_own() -> void:
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"character": "rookie", "distance": 1500.0}))
	p = Profile.apply_run(p, _run_of({"character": "other", "distance": 400.0}))
	p = Profile.apply_run(p, _run_of({"character": "other", "distance": 200.0}))
	_is(p["best_by_runner"], "rookie", 1500.0)
	_is(p["best_by_runner"], "other", 400.0)
	eq(p["last_runner"], "other")


## The end screen compares the profile before and after the run, so the one before must not move.
func test_adding_a_run_leaves_the_old_profile_as_it_was() -> void:
	var before: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"distance": 100.0}))
	var copy := before.duplicate(true)
	var after: Dictionary = Profile.apply_run(before, _run_of({"distance": 900.0, "character": "other"}))
	eq(before, copy, "the profile before the run")
	after["best_by_runner"]["rookie"] = 77777.0
	eq(before, copy, "the bests per runner are shared between two profiles")


func test_two_empty_profiles_share_nothing() -> void:
	var a: Dictionary = Profile.empty()
	a["best_by_runner"]["rookie"] = 5.0
	a["opened"].append("rookie")
	a["runs"] = 9
	eq(Profile.empty()["opened"], [], "a new profile starts with another one's open runners")
	eq((Profile.empty()["best_by_runner"] as Dictionary).size(), 0, "a new profile starts with another one's bests")
	_is(Profile.empty(), "runs", 0.0)


# ---------- a bad run ----------

func test_a_run_with_no_keys_at_all_counts_as_a_run_and_breaks_nothing() -> void:
	var before: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	var p: Dictionary = Profile.apply_run(before, {})
	_sane(p, "empty run")
	_is(p, "runs", 2.0)
	_is(p, "best_distance", 1500.0)
	_is(p, "total_kills", 40.0)
	ok(not (p["best_by_runner"] as Dictionary).has(""), "a run without a runner makes a best for nobody")
	eq(p["last_runner"], "rookie", "the runner picked last is still known")


func test_a_run_that_lacks_one_key_still_brings_the_others() -> void:
	for gone: String in ["distance", "kills", "bosses", "scrap_collected", "scrap_peak", "items_bought", "evolutions", "towers_deployed", "best_gun_level"]:
		var run := _run_of()
		run.erase(gone)
		var p: Dictionary = Profile.apply_run(Profile.empty(), run)
		_sane(p, "run without " + gone)
		_is(p, "total_kills", 0.0 if gone == "kills" else 40.0, "without " + gone)
		_is(p, "best_distance", 0.0 if gone == "distance" else 1500.0, "without " + gone)
		_is(p, "total_scrap", 0.0 if gone == "scrap_collected" else 120.0, "without " + gone)


func test_no_bad_number_in_a_run_lowers_or_poisons_the_profile() -> void:
	var before: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	for key: String in ["distance", "kills", "bosses", "scrap_collected", "scrap_peak", "items_bought", "evolutions", "towers_deployed", "best_gun_level"]:
		for bad: Variant in [NAN, INF, -INF, -500, "many", null, [], {}]:
			var note := "%s = %s" % [key, var_to_str(bad)]
			var p: Dictionary = Profile.apply_run(before, _run_of({key: bad}))
			_sane(p, note)
			for number: String in NUMBERS:
				var now: Variant = p.get(number)
				if (typeof(now) == TYPE_INT or typeof(now) == TYPE_FLOAT) and float(now) < float(before[number]):
					fail("%s: %s falls from %s to %s" % [note, number, before[number], now])


# ---------- a bad profile ----------

## A profile of an older version lacks the newer keys.
func test_a_run_added_to_a_profile_without_keys_gives_a_whole_profile() -> void:
	var p: Dictionary = Profile.apply_run({}, _run_of())
	_sane(p, "from nothing")
	_is(p, "runs", 1.0)
	_is(p, "total_kills", 40.0)
	_is(p, "best_distance", 1500.0)


func test_one_bad_number_in_the_profile_does_not_stay_for_ever() -> void:
	for bad: Variant in [NAN, -INF, -3000.0, "far", null, []]:
		var p: Dictionary = Profile.empty()
		p["best_distance"] = bad
		p["total_kills"] = bad
		p["best_by_runner"] = {"rookie": bad}
		p = Profile.apply_run(p, _run_of())
		_sane(p, "profile with %s" % var_to_str(bad))
		_is(p, "best_distance", 1500.0, "after %s" % var_to_str(bad))
		_is(p, "total_kills", 40.0, "after %s" % var_to_str(bad))
		if typeof(p.get("best_by_runner")) == TYPE_DICTIONARY:
			_is(p["best_by_runner"], "rookie", 1500.0, "after %s" % var_to_str(bad))


func test_a_total_at_the_end_of_the_numbers_does_not_turn_negative() -> void:
	var p: Dictionary = Profile.empty()
	p["total_scrap"] = 9223372036854775807
	p = Profile.apply_run(p, _run_of())
	ok(float(p["total_scrap"]) > 0.0, "total_scrap is %s" % p["total_scrap"])


# ---------- runners are earned ----------

func test_a_goal_opens_a_runner_at_exactly_the_amount_and_not_one_below() -> void:
	for stat: String in NUMBERS:
		var row := _runner("x", stat, 10)
		var p: Dictionary = Profile.empty()
		for have: int in [0, 9, 10, 11]:
			p[stat] = have
			eq(Profile.unlocked(p, row), have >= 10, "%s %d of 10" % [stat, have])


## 999.9 m is shown as 1000 when it is rounded: a full bar with a shut runner looks broken.
func test_a_goal_missed_by_a_hair_is_shut_and_does_not_read_as_reached() -> void:
	var row := _runner("x", "best_distance", 1000)
	var p: Dictionary = Profile.empty()
	p["best_distance"] = 999.9
	eq(Profile.unlocked(p, row), false, "999.9 of 1000 m")
	var progress: Dictionary = Profile.progress(p, row)
	ok(float(progress["have"]) < float(progress["need"]), "have %s, need %s" % [progress["have"], progress["need"]])
	ok(not str(progress["text"]).replace(",", "").replace(" ", "").contains("1000/1000"), "the text says '%s'" % progress["text"])


func test_a_runner_without_a_goal_is_always_open() -> void:
	var row := _runner("x", "-", 0)
	eq(Profile.unlocked(Profile.empty(), row), true, "new player")
	eq(Profile.unlocked({}, row), true, "profile without keys")
	ok(Profile.progress(Profile.empty(), row).has_all(["have", "need", "text"]), "progress of an open runner")


func test_junk_in_the_profile_opens_no_runner() -> void:
	var row := _runner("x", "best_distance", 1000)
	for bad: Variant in [NAN, -INF, -1000, "9999999", null, [], {}]:
		var p: Dictionary = Profile.empty()
		p["best_distance"] = bad
		eq(Profile.unlocked(p, row), false, "best_distance = %s" % var_to_str(bad))
		var progress: Dictionary = Profile.progress(p, row)
		ok(float(progress["have"]) >= 0.0 and float(progress["have"]) < 1000.0, "%s: have %s" % [var_to_str(bad), progress["have"]])
	eq(Profile.unlocked({}, row), false, "profile without keys")
	eq(Profile.unlocked(Profile.empty(), _runner("x", "no_such_total", 1)), false, "a goal nobody counts")


func test_progress_says_how_far_and_how_much() -> void:
	var p: Dictionary = Profile.empty()
	p["total_scrap"] = 250
	var progress: Dictionary = Profile.progress(p, _runner("x", "total_scrap", 1000))
	eq(float(progress["have"]), 250.0)
	eq(float(progress["need"]), 1000.0)
	ok(str(progress["text"]).contains("250"), "the text says '%s'" % progress["text"])


func test_only_runners_that_open_now_are_announced_once_and_in_order() -> void:
	var runners: Array[Dictionary] = [_runner("open", "-", 0), _runner("far", "best_distance", 2000), _runner("near", "best_distance", 1000),
		_runner("had", "best_distance", 500), _runner("scrap", "total_scrap", 100)]
	var before: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"distance": 600.0, "scrap_collected": 0}))
	var after: Dictionary = Profile.apply_run(before, _run_of({"distance": 1000.0, "scrap_collected": 100}))
	eq(Profile.newly_unlocked(before, after, runners), PackedStringArray(["near", "scrap"]))
	eq(Profile.newly_unlocked(after, after, runners), PackedStringArray(), "nothing changed, nothing to say")
	var later: Dictionary = Profile.apply_run(after, _run_of({"distance": 1100.0}))
	eq(Profile.newly_unlocked(after, later, runners), PackedStringArray(), "said in the run before already")


# ---------- open once, open for ever ----------

## A later version asks more for a runner the player already has.
func test_a_runner_stays_open_when_its_goal_is_raised() -> void:
	var easy: Array[Dictionary] = [_runner("x", "best_distance", 1000)]
	var hard: Array[Dictionary] = [_runner("x", "best_distance", 2000)]
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"distance": 1000.0}), easy)
	eq(p["opened"], ["x"])
	eq(Profile.unlocked(p, hard[0]), true, "still open")
	eq(Profile.nearest_goal(p, hard), {}, "not a goal any more")
	var later: Dictionary = Profile.apply_run(p, _run_of({"distance": 2500.0}), hard)
	eq(Profile.newly_unlocked(p, later, hard), PackedStringArray(), "not announced a second time")
	eq(later["opened"], ["x"], "written down once")
	# The counter-check: without the list the raised goal shuts it.
	p["opened"] = []
	eq(Profile.unlocked(p, hard[0]), false, "1000 of 2000 m, never opened")


func test_opened_grows_in_table_order_and_only_by_what_is_open() -> void:
	var runners: Array[Dictionary] = [_runner("far", "best_distance", 2000), _runner("free", "-", 0), _runner("near", "best_distance", 1000),
		_runner("scrap", "total_scrap", 200)]
	var first: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"distance": 1000.0, "scrap_collected": 100}), runners)
	eq(first["opened"], ["free", "near"])
	var copy := first.duplicate(true)
	var second: Dictionary = Profile.apply_run(first, _run_of({"distance": 2000.0, "scrap_collected": 100}), runners)
	eq(second["opened"], ["free", "near", "far", "scrap"], "the older ones first, then table order")
	eq(first, copy, "the profile before the run has its own list")
	second["opened"].append("other")
	eq(first, copy, "the list is shared between two profiles")
	eq(Profile.apply_run(first, _run_of({"distance": 9000.0}))["opened"], ["free", "near"], "no table given: the list stays")
	eq(Profile.newly_unlocked(first, second, runners), PackedStringArray(["far", "scrap"]), "announced in table order")


func test_junk_in_opened_opens_nobody() -> void:
	var row := _runner("a", "best_distance", 1000)
	for case: Array in [["a", []], [{"a": true}, []], [null, []], [7, []], [[7, "", null, ["a"], "b", "b"], ["b"]], [["a", "a"], ["a"]],
			["x".repeat(65), []], [["x".repeat(65)], []]]:
		var p: Dictionary = Profile.empty()
		p["opened"] = case[0]
		var want: Array = case[1]
		var note := "opened = %s" % var_to_str(case[0])
		eq(Profile.unlocked(p, row), want.has("a"), note)
		eq(Profile.sanitize(p)["opened"], want, note)
		_sane(Profile.apply_run(p, _run_of({"distance": 10.0}), [row]), note)
	var many: Array = []
	for i in Profile.MOST_RUNNERS + 1:
		many.append("r%d" % i)
	eq((Profile.sanitize({"opened": many})["opened"] as Array).size(), Profile.MOST_RUNNERS, "201 ids")


func test_opened_comes_back_from_the_file_and_bad_lists_do_not() -> void:
	_empty_dir()
	var p: Dictionary = Profile.empty()
	p["opened"] = ["b", "a"]
	_store().save_profile(p)
	eq(_store().load_profile(), p, "whole and in order")
	for case: Array in [["a", []], [{"a": 1}, []], [[7, "", null, "a", "a"], ["a"]]]:
		var cfg := ConfigFile.new()
		cfg.load(PATH)
		cfg.set_value("profile", "opened", case[0])
		var path := DIR.path_join("opened.cfg")
		cfg.save(path)
		var store := _store(path)
		eq(store.load_profile().get("opened"), case[1], "in the file: %s" % var_to_str(case[0]))
		eq(store.refused, false, "one bad list does not cost the whole profile")


func test_every_runner_of_the_game_is_written_down_when_its_goal_is_met() -> void:
	var runners: Array[Dictionary] = Loader.load_rules().characters
	ok(runners.size() > 1, "set-up: %d runners" % runners.size())
	var all: Array = []
	var p: Dictionary = Profile.empty()
	for row in runners:
		all.append(row["id"])
		var stat: String = row["unlock_stat"]
		if stat == "-":
			continue
		var one: Dictionary = Profile.empty()
		one[stat] = int(row["unlock_amount"])
		ok((Profile.apply_run(one, {}, runners)["opened"] as Array).has(row["id"]), "%s at %s = %s" % [row["id"], stat, row["unlock_amount"]])
		p[stat] = maxi(int(p[stat]), int(row["unlock_amount"]))
	p = Profile.apply_run(p, {}, runners)
	eq(p["opened"], all)
	eq(Profile.nearest_goal(p, runners), {}, "nothing left to open")


# ---------- the nearest goal ----------

func test_the_nearest_goal_is_the_largest_share_and_not_the_smallest_rest() -> void:
	var runners: Array[Dictionary] = [_runner("open", "-", 0), _runner("few", "best_bosses", 2), _runner("half", "best_distance", 1000),
		_runner("most", "total_kills", 5000), _runner("tie", "total_scrap", 10)]
	var p: Dictionary = Profile.empty()
	eq(Profile.nearest_goal(p, runners).get("id"), "few", "all at 0: the first locked one")
	p["best_distance"] = 500
	p["total_kills"] = 4500  # 500 short, and still the nearest: 90%
	p["total_scrap"] = 9
	var goal: Dictionary = Profile.nearest_goal(p, runners)
	eq(goal.get("id"), "most", "a tie at 90% goes to the first in the table")
	eq([goal.get("name"), goal.get("have"), goal.get("need")], ["most", 4500, 5000])
	eq(goal.get("text"), Profile.progress(p, runners[3])["text"])
	p["total_kills"] = 5000
	eq(Profile.nearest_goal(p, runners).get("id"), "tie", "a reached goal is no goal")
	eq(Profile.nearest_goal(p, []), {}, "no runners")


func test_the_goal_text_names_one_and_many() -> void:
	var p: Dictionary = Profile.empty()
	p["total_items"] = 3
	eq(Profile.progress(p, _runner("x", "total_items", 15))["text"], "Buy 15 things at pit stops (3 things so far)")
	p["total_items"] = 1
	eq(Profile.progress(p, _runner("x", "total_items", 1500))["text"], "Buy 1,500 things at pit stops (1 thing so far)")


# ---------- the file ----------

func test_no_file_is_a_new_player_and_not_a_fault() -> void:
	_empty_dir()
	var store := _store()
	ok(store is ProfileStore, "the adapter is a ProfileStore")
	eq(store.load_profile(), Profile.empty())
	eq(store.refused, false, "nothing was refused")


func test_a_profile_comes_back_from_its_file_whole() -> void:
	_empty_dir()
	var p: Dictionary = Profile.apply_run(Profile.empty(), _run_of({"distance": 1234.5678}))
	p = Profile.apply_run(p, _run_of({"character": "other", "distance": 77.25}))
	_store().save_profile(p)
	var store := _store()
	var back: Dictionary = store.load_profile()
	eq(store.refused, false, "a good file")
	for key: String in NUMBERS:
		_is(back, key, float(p[key]))
	_is(back["best_by_runner"], "rookie", 1234.0, "whole metres, rounded down")
	_is(back["best_by_runner"], "other", 77.0)
	eq(back["last_runner"], "other")
	_sane(back, "read back")


func test_a_file_that_cannot_be_read_is_kept_aside_and_never_overwritten() -> void:
	for junk: String in ["not a profile at all\n", "[profile]\nruns={ \"\n[file]\n%s\n" % ConfigProfile.LAST_LINE]:
		_empty_dir()
		_write(PATH, junk)
		var store := _store()
		var got := {}
		_with_complaints(func() -> void: got["profile"] = store.load_profile())
		eq(got.get("profile"), Profile.empty(), "a new profile is used")
		eq(store.refused, true, "the menu is told")
		store.save_profile(Profile.apply_run(Profile.empty(), _run_of()))
		var kept := 0
		for file in DirAccess.get_files_at(DIR):
			if FileAccess.get_file_as_string(DIR.path_join(file)) == junk:
				kept += 1
		eq(kept, 1, "copies of the unreadable file after the next save, in %s" % [DirAccess.get_files_at(DIR)])
		var again := _store()
		_is(again.load_profile(), "runs", 1.0, "the new profile is saved")
		eq(again.refused, false, "the next start is clean")


func test_a_second_unreadable_file_does_not_replace_the_first() -> void:
	_empty_dir()
	for junk: String in ["first\n", "second\n"]:
		_write(PATH, junk)
		_store().load_profile()
	var kept := {}
	for file in DirAccess.get_files_at(DIR):
		kept[FileAccess.get_file_as_string(DIR.path_join(file))] = true
	ok(kept.has("first\n") and kept.has("second\n"), "kept: %s" % [kept.keys()])


## Half a profile that loads without a word is worse than none: the totals it lacks are lost at the next save.
func test_a_file_cut_off_anywhere_is_refused_or_whole_but_never_half() -> void:
	_empty_dir()
	var want: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	_store().save_profile(want)
	var text := FileAccess.get_file_as_string(PATH)
	ok(text.length() > 100, "set-up: the file holds %d signs" % text.length())
	for length in range(0, text.length(), 7):
		_empty_dir()
		_write(PATH, text.left(length))
		var store := _store()
		var got := {}
		_with_complaints(func() -> void: got["profile"] = store.load_profile())
		if store.refused:
			eq(got.get("profile"), Profile.empty(), "refused at %d signs" % length)
		else:
			eq(got.get("profile"), want, "accepted at %d signs" % length)


## The game can be killed while it writes: the player then has the old profile or the new one, whole.
func test_a_save_stopped_half_way_keeps_the_old_profile() -> void:
	var old: Dictionary = Profile.apply_run(Profile.empty(), _run_of())
	var newer: Dictionary = Profile.apply_run(old, _run_of({"distance": 2500.0}))
	_empty_dir()
	_store().save_profile(newer)
	var new_text := FileAccess.get_file_as_string(PATH)
	for length in range(0, new_text.length(), 7):
		_empty_dir()
		_store().save_profile(old)
		_write(PATH + ConfigProfile.BESIDE, new_text.left(length))
		var store := _store()
		var got := {}
		_with_complaints(func() -> void: got["profile"] = store.load_profile())
		ok(got.get("profile") == old or got.get("profile") == newer, "stopped at %d signs: %s" % [length, got.get("profile")])
		eq(store.refused, false, "stopped at %d signs" % length)
	# Stopped after writing, before the old file was replaced.
	_empty_dir()
	_store().save_profile(old)
	_write(PATH + ConfigProfile.BESIDE, new_text)
	eq(_store().load_profile(), newer, "the whole new file counts")
	eq(_store().load_profile(), newer, "and is still there at the start after that")
	# Stopped between removing the old file and moving the new one.
	_empty_dir()
	_write(PATH + ConfigProfile.BESIDE, new_text)
	eq(_store().load_profile(), newer, "only the new file is left")
	eq(FileAccess.file_exists(PATH), true, "and it is the profile's own file now")
	eq(FileAccess.file_exists(PATH + ConfigProfile.BESIDE), false, "no second file stays behind")


## A power cut can leave a file of length 0. It holds nothing, and it is still not a new player.
func test_an_empty_file_is_refused_and_every_one_is_kept() -> void:
	_empty_dir()
	for number in range(1, 3):
		_write(PATH, "")
		var store := _store()
		_with_complaints(func() -> void: store.load_profile())
		eq(store.refused, true, "empty file %d" % number)
		eq(FileAccess.file_exists("%s.unreadable-%d" % [PATH, number]), true, "kept: %s" % [DirAccess.get_files_at(DIR)])


## Takes the file the adapter wrote itself and puts junk in one value at a time, so this holds for any layout.
func test_no_bad_value_in_the_file_reaches_the_game() -> void:
	_empty_dir()
	_store().save_profile(Profile.apply_run(Profile.empty(), _run_of()))
	var good := ConfigFile.new()
	eq(good.load(PATH), OK, "set-up: the profile is a ConfigFile")
	var changed := 0
	for section in good.get_sections():
		for key in good.get_section_keys(section):
			for bad: Variant in [NAN, INF, -INF, -40, -0.5, "junk", [1, 2], {"rookie": NAN}, {"rookie": "far"}, {7: 100.0}, Vector2(1, 2), true]:
				var cfg := ConfigFile.new()
				cfg.load(PATH)
				cfg.set_value(section, key, bad)
				var path := DIR.path_join("bad.cfg")
				cfg.save(path)
				var got := {}
				_with_complaints(func() -> void: got["profile"] = _store(path).load_profile())
				var note := "%s/%s = %s" % [section, key, var_to_str(bad)]
				if typeof(got.get("profile")) != TYPE_DICTIONARY:
					fail("%s: no profile" % note)
					continue
				_sane(got.get("profile"), note)
				_sane(Profile.apply_run(got.get("profile"), _run_of()), note + ", and a run")
				changed += 1
	ok(changed >= NUMBERS.size(), "set-up: only %d values were tried" % changed)


func test_a_file_that_lacks_a_value_keeps_the_others() -> void:
	_empty_dir()
	_store().save_profile(Profile.apply_run(Profile.empty(), _run_of()))
	var good := ConfigFile.new()
	good.load(PATH)
	var accepted := 0
	for section in good.get_sections():
		for key in good.get_section_keys(section):
			var cfg := ConfigFile.new()
			cfg.load(PATH)
			cfg.erase_section_key(section, key)
			var path := DIR.path_join("short.cfg")
			cfg.save(path)
			var store := _store(path)
			var p: Dictionary = store.load_profile()
			_sane(p, "without %s" % key)
			if store.refused:
				continue  # the mark that says the file is whole
			accepted += 1
			if key != "total_kills":
				_is(p, "total_kills", 40.0, "without %s" % key)
			if key != "best_distance":
				_is(p, "best_distance", 1500.0, "without %s" % key)
	ok(accepted >= NUMBERS.size(), "set-up: only %d files were accepted" % accepted)

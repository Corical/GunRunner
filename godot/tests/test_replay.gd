extends "res://tests/test_case.gd"
## A recorded run must replay into exactly the same game, including drag steering at arbitrary float
## positions and a spawn-rate change mid-run; a tampered or truncated file must be caught, not glossed over.

const Sim = preload("res://scripts/sim/sim.gd")
const Loader = preload("res://scripts/data/rules_loader.gd")
const GLog = preload("res://scripts/log/logger.gd")
const Sinks = preload("res://scripts/log/sinks.gd")
const RunRecorder = preload("res://scripts/stats/run_recorder.gd")
const RunStats = preload("res://scripts/stats/run_stats.gd")
const Replay = preload("res://scripts/stats/replay.gd")
const Bot = preload("res://scripts/batch/simple_bot.gd")
const Rules = preload("res://scripts/sim/rules.gd")

const DIR := "user://test-runs"


func _quiet_log() -> GLog:
	var l := GLog.new()
	l.mirror_errors_to_engine = false
	l.add_sink(Sinks.Memory.new())
	return l


## Plays `ticks` steps like the game does: bot + keys + drag (odd floats) + a spawn-rate change, recording all.
func _record(path: String, seed_value: int, ticks: int, finish := true) -> Sim:
	# No state hacks here (e.g. huge hp): a replay only has seed + inputs + settings, so anything else diverges.
	var s := Sim.new(Loader.load_rules(), seed_value, _quiet_log())
	var rec := RunRecorder.new(path, seed_value, RunRecorder.data_fingerprint(), 0.0)
	var bot := Bot.new()
	for i in ticks:
		var inp := {}
		if s.waiting() or i % 400 < 150:  # a card or a pit stop is answered at once, or the clock stands still
			inp = bot.input(s)
		elif i % 400 < 300:
			inp = {"target_x": sin(i * 0.0371) * 6.123456789}
		if i == 900:
			s.enemies.set_manual_interval(0.6)
			rec.setting(s.tick, 0.6)
		inp = Sim.quantize_input(inp, s.waiting())  # as play_mode does: record exactly what the sim gets
		rec.input(s.tick, inp)
		s.step(inp)
		rec.after_step(s)
	if finish:
		rec.finish(s)
	else:
		rec.flush()
	return s


func test_replay_reproduces_the_game_exactly() -> void:
	var path := DIR.path_join("roundtrip.jsonl")
	var played := _record(path, 4242, 3000)
	var r := Replay.replay(path, _quiet_log())
	eq(r.errors, PackedStringArray())
	ok(r.ok, "replay verified")
	eq(r.checks, played.tick / 600, "every checkpoint up to tick %d matched" % played.tick)
	ok(played.tick >= 1200, "run lasted long enough to have checkpoints: %d" % played.tick)
	eq(r.sim.tick, played.tick)
	eq(r.sim.state_hash(), played.state_hash(), "identical final state")
	eq(r.sim.kills, played.kills)
	# Fixture sanity, not balance: the run must be a real game. Was > 10; pick-one pairs put twice the ice on the
	# road, which soaks bullets, and this seed now dies at tick 2012 with 8 kills (15 Oct 2026).
	ok(played.kills >= 5, "the recorded run actually played (%d kills, tick %d, over=%s)" % [played.kills, played.tick, played.over])


func test_tampered_seed_is_caught() -> void:
	var path := DIR.path_join("tampered.jsonl")
	_record(path, 99, 1300)
	var text := FileAccess.get_file_as_string(path).replace("\"seed\":99", "\"seed\":98")
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	var r := Replay.replay(path, _quiet_log())
	ok(not r.ok, "a replay of a different game must not verify")
	ok(r.errors.size() == 1 and r.errors[0].begins_with("diverged at tick 600"), "caught at the first checkpoint: %s" % [r.errors])


## Fable review #17: a corrupt line must be an error in the report, never a script crash or a silent 0.
func test_corrupt_lines_are_reported_not_crashed_on() -> void:
	var path := DIR.path_join("corrupt.jsonl")
	_record(path, 5, 700)
	var lines := FileAccess.get_file_as_string(path).strip_edges().split("\n")
	var cases := {
		"{\"type\":\"start_weapon\",\"weapon\":\"bazooka\"}": "unknown start weapon",
		"{\"type\":\"start_tower\",\"tower\":\"lava\"}": "unknown start tower",
		"{\"type\":\"start_boss\",\"boss\":\"dragon\"}": "cannot start boss dragon",
		"{\"type\":\"in\",\"t\":3,\"move\":\"left\"}": "move is not a number",
	}
	for bad in cases:
		var mixed := PackedStringArray([lines[0], bad])
		mixed.append_array(lines.slice(1))
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string("\n".join(mixed))
		f.close()
		var r := Replay.replay(path, _quiet_log())
		ok(not r.ok, "corrupt line accepted: " + bad)
		ok(r.errors.size() == 1 and r.errors[0].contains(cases[bad]), "%s -> %s" % [bad, r.errors])


## --boss=gunner runs start mid-fight; the recording must carry that or every checkpoint after it diverges.
func test_run_started_on_a_boss_replays_exactly() -> void:
	var path := DIR.path_join("boss_start.jsonl")
	var s := Sim.new(Loader.load_rules(), 77, _quiet_log())
	var rec := RunRecorder.new(path, 77, RunRecorder.data_fingerprint(), 0.0)
	ok(s.start_boss_now("gunner"), "gunner fight started")
	rec.start_boss("gunner")
	var bot := Bot.new()
	for i in 1800:
		var inp := Sim.quantize_input(bot.input(s), s.waiting())
		rec.input(s.tick, inp)
		s.step(inp)
		rec.after_step(s)
		if s.over:
			break
	rec.finish(s)
	var r := Replay.replay(path, _quiet_log())
	eq(r.errors, PackedStringArray())
	ok(r.ok, "replay verified")
	eq(r.sim.state_hash(), s.state_hash(), "identical final state")
	var t := Sim.new(Loader.load_rules(), 1, _quiet_log())
	ok(t.start_boss_now("brute"), "first boss starts")
	eq(t.start_boss_now("gunner"), false, "no second boss over a live one")
	eq(t.boss.row["id"], "brute")
	eq(t.start_boss_now("dragon"), false, "unknown id")


func test_truncated_run_replays_to_last_checkpoint_with_a_warning() -> void:
	var path := DIR.path_join("killed.jsonl")
	var played := _record(path, 7, 1500, false)  # app killed: no end line
	var r := Replay.replay(path, _quiet_log())
	ok(r.ok, "partial run still verifies: %s" % [r.errors])
	ok(played.tick >= 1200, "recorded run reached a second checkpoint: %d" % played.tick)
	eq(r.sim.tick, (played.tick / 600) * 600, "replayed up to the last checkpoint")
	ok(r.warnings.size() >= 1 and r.warnings[0].contains("no end line"), "warned: %s" % [r.warnings])


func test_bad_files_fail_loudly() -> void:
	var path := DIR.path_join("garbage.jsonl")
	DirAccess.make_dir_recursive_absolute(DIR)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("not json\n")
	f.close()
	ok(not Replay.replay(path, _quiet_log()).ok, "garbage")
	ok(not Replay.replay(DIR.path_join("missing.jsonl"), _quiet_log()).ok, "missing file")


func test_stats_attribute_kills_hits_and_hurt() -> void:
	var s := Sim.new(Loader.load_rules(), 3, _quiet_log())
	s.enemies.pause_spawning()
	s.player.fire_timer = -1e9
	s.player.set_weapon("laser")
	var stats := RunStats.new()
	var e = s.enemies._inactive()
	s.enemies._activate(e, "basic", 0.0, 3.0)
	var w: Dictionary = s.rules.weapons["laser"].duplicate()
	w["bullet_count"] = 1
	s.bullets.fire(0.0, 0.0, w, 1)
	var hurt = s.enemies._inactive()
	s.enemies._activate(hurt, "armored", s.player.x, s.player.z + 1.4)
	for i in 10:
		s.step({})
		stats.step(s)
	eq(stats.kills_by_weapon.get("laser", 0), 1, "laser kill attributed")
	eq(stats.kills_by_enemy.get("basic", 0), 1)
	eq(stats.hurt_by.get("armored", 0), 1, "hurt by the armored enemy that reached the player")
	ok(stats.timeline.size() >= 1 and stats.timeline[0].contains("HURT -1 by armored"), "timeline: %s" % [stats.timeline])
	eq(stats.ticks_by_weapon.get("laser", 0), 10, "held laser for 10 steps")
	var rows := stats.weapon_rows()
	eq(rows[0]["weapon"], "laser")
	ok(absf(rows[0]["kills_per_min"] - 360.0) < 1e-6, "1 kill in 10 steps = 360/min: %f" % rows[0]["kills_per_min"])


# ---------- cards and pit stops (Pit Stop update) ----------

## The bot plays a miser from a boss fight to its first pit stop, all recorded. Then the test does the shopping.
class Shopping:
	extends RefCounted
	var path := ""
	var sim: Sim
	var rec: RunRecorder
	var arrived := 0  ## the state on arriving at the tick of the stop, before the loot card was picked

	func pick(n: int) -> void:
		var inp := Sim.quantize_input({"pick": n}, sim.waiting())
		rec.input(sim.tick, inp)
		sim.step(inp)
		rec.after_step(sim)


func _to_a_stop(name: String, runner := "miser") -> Shopping:
	var out := Shopping.new()
	out.path = DIR.path_join(name)
	for seed_value in range(1, 13):  # the first seed on which the bot beats the boss
		out.sim = Sim.new(Loader.load_rules(), seed_value, _quiet_log(), {"character": runner})
		out.rec = RunRecorder.new(out.path, seed_value, RunRecorder.data_fingerprint(), 0.0, runner)
		out.sim.player.set_weapon("annihilator")  # as --weapon=annihilator does: the one gun the bot beats this boss with
		out.rec.start_weapon("annihilator")
		out.sim.start_boss_now("brute")
		out.rec.start_boss("brute")
		var bot := Bot.new()
		for i in 7200:
			if out.sim.shop_open:
				return out
			if out.sim.over:
				break
			var inp := Sim.quantize_input(bot.input(out.sim), out.sim.waiting())
			out.rec.input(out.sim.tick, inp)
			var tick := out.sim.tick
			out.sim.step(inp)
			out.rec.after_step(out.sim)
			if out.sim.tick != tick:
				out.arrived = out.sim.state_hash()
		out.rec.finish(out.sim)
	fail("set-up: %s reached no pit stop on 12 seeds" % runner)
	return null


func _drive_on(shop: Shopping, steps: int) -> void:
	var bot := Bot.new()
	for i in steps:
		if shop.sim.over:
			return
		var inp := Sim.quantize_input(bot.input(shop.sim), shop.sim.waiting())
		shop.rec.input(shop.sim.tick, inp)
		shop.sim.step(inp)
		shop.rec.after_step(shop.sim)


## The offers the player can pay for now, cheapest first.
func _affordable(s: Sim) -> Array[int]:
	var out: Array[int] = []
	for i in s.shop_offers.size():
		if s.can_buy(i):
			out.append(i)
	out.sort_custom(func(a: int, b: int) -> bool: return s.shop_offers[a]["price"] < s.shop_offers[b]["price"])
	return out


## Rewrites the recording without some of its lines (drop: Callable(entry) -> bool), or with one line more.
func _edit_lines(path: String, drop: Callable, extra_after := "", extra := "") -> int:
	var kept := PackedStringArray()
	var dropped := 0
	for line in FileAccess.get_file_as_string(path).strip_edges().split("\n"):
		var entry: Dictionary = JSON.parse_string(line)
		if drop.call(entry):
			dropped += 1
			continue
		kept.append(line)
		if extra != "" and line == extra_after:
			kept.append(extra)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string("\n".join(kept) + "\n")
	f.close()
	return dropped


## Runner, a buy, a reroll, a second buy, picks the shop refuses, and the leave: all recorded with one tick.
func test_a_stop_with_buys_a_reroll_and_a_leave_replays_exactly() -> void:
	var most := 0
	var doubled := false
	for runner: String in ["miser", "scavenger", "high_roller"]:
		var shop := _to_a_stop("stop-%s.jsonl" % runner, runner)
		if shop == null:
			return
		var s := shop.sim
		var tick := s.tick
		var bought := 0
		for visit in 2:
			var can := _affordable(s)
			if not can.is_empty():
				shop.pick(can[0])
				shop.pick(can[0])  # the same pick twice: the second one is refused, and both are in the file
				bought += 1
			shop.pick(Sim.PICK_REROLL)
		var rerolls := s.shop_rerolls
		shop.pick(Sim.PICK_REROLL)  # right after another one: two equal picks that both count
		if bought == 2 and s.shop_rerolls == rerolls + 1:
			doubled = true
		shop.pick(7)
		eq(s.tick, tick, "set-up: no time passed in the stop")
		shop.pick(Sim.PICK_LEAVE)
		_drive_on(shop, 700)
		shop.rec.finish(s)
		most = maxi(most, bought)
		var r := Replay.replay(shop.path, _quiet_log())
		eq(r.errors, PackedStringArray(), runner)
		ok(r.ok, "%s verified" % runner)
		if r.sim != null:
			eq([r.sim.character, r.sim.items_bought, r.sim.scrap, r.sim.shop_visits], [runner, s.items_bought, s.scrap, s.shop_visits], runner)
			eq(r.sim.state_hash(), s.state_hash(), runner)
	ok(most == 2, "set-up: no runner could pay for two things")
	ok(doubled, "set-up: no runner could pay for two things and two rerolls in a row")


## The game is closed while the pit stop is open: what was bought there is in the file and must be replayed.
func test_a_run_closed_inside_the_stop_replays_exactly() -> void:
	var shop := _to_a_stop("closed-in-stop.jsonl")
	if shop == null:
		return
	shop.pick(Sim.PICK_REROLL)
	var can := _affordable(shop.sim)
	if not can.is_empty():
		shop.pick(can[0])
	ok(shop.sim.scrap_spent > 0, "set-up: something was paid for")
	shop.rec.finish(shop.sim)
	var r := Replay.replay(shop.path, _quiet_log())
	eq(r.errors, PackedStringArray())
	ok(r.ok, "verified")
	if r.sim != null:
		eq([r.sim.shop_open, r.sim.scrap], [true, shop.sim.scrap], "it ends where the player closed the game")
	# Without its last pick the same file tells of another end.
	var picks := {"all": 0, "seen": 0}
	_edit_lines(shop.path, func(e: Dictionary) -> bool:
		picks["all"] += 1 if e.has("pick") else 0
		return false)
	var dropped := _edit_lines(shop.path, func(e: Dictionary) -> bool:
		picks["seen"] += 1 if e.has("pick") else 0
		return e.has("pick") and picks["seen"] == picks["all"])
	eq(dropped, 1, "set-up: one pick taken out")
	var cut := Replay.replay(shop.path, _quiet_log())
	eq(cut.ok, false, "the last pick is missing")
	ok(cut.errors.size() == 1 and cut.errors[0].begins_with("end hash differs"), "%s" % [cut.errors])


## A stop can open on the tick of a checkpoint, once in 600. The checkpoint is put in by hand here, as the recorder
## writes it (the test after this one): the state on arriving, before the loot card and the shopping.
func test_a_checkpoint_on_the_tick_of_a_stop_with_a_purchase_verifies() -> void:
	var shop := _to_a_stop("chk-at-stop.jsonl")
	if shop == null:
		return
	var tick := shop.sim.tick
	shop.pick(Sim.PICK_REROLL)
	shop.pick(Sim.PICK_LEAVE)
	_drive_on(shop, 60)
	shop.rec.finish(shop.sim)
	var header := FileAccess.get_file_as_string(shop.path).split("\n")[0]
	_edit_lines(shop.path, func(_e: Dictionary) -> bool: return false, header, "{\"type\":\"chk\",\"t\":%d,\"hash\":%d}" % [tick, shop.arrived])
	var r := Replay.replay(shop.path, _quiet_log())
	eq(r.errors, PackedStringArray())
	eq([r.ok, r.checks], [true, shop.sim.tick / 600 + 1], "that checkpoint was compared too")


## A stop that opens on the tick of a checkpoint. The replay compares when it arrives at that tick, before any
## shopping, so the one checkpoint of that tick must hold the state from before the shopping.
func test_a_checkpoint_on_the_tick_of_a_stop_is_written_once() -> void:
	var path := DIR.path_join("stop-on-checkpoint.jsonl")
	var rec := RunRecorder.new(path, 1, RunRecorder.data_fingerprint(), 0.0)
	var s := Sim.new(Loader.load_rules(), 1, _quiet_log())
	s.shop_pending = 1
	s.scrap = 1000
	s.step({})
	s.tick = RunRecorder.CHECK_EVERY
	rec.after_step(s)
	var first := s.state_hash()
	s.step({"pick": Sim.PICK_REROLL})
	rec.after_step(s)
	rec.finish(s)
	var hashes: Array[int] = []
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var entry: Dictionary = JSON.parse_string(line)
		if entry["type"] == "chk":
			hashes.append(int(entry["hash"]))
	ok(first != s.state_hash(), "set-up: the reroll changed the state")
	eq(hashes, [first] as Array[int], "the checkpoints of this tick")


func test_a_recording_without_the_leave_is_reported_as_stuck() -> void:
	var shop := _to_a_stop("no-leave.jsonl")
	if shop == null:
		return
	var tick := shop.sim.tick
	shop.pick(Sim.PICK_REROLL)
	shop.pick(Sim.PICK_LEAVE)
	_drive_on(shop, 60)
	shop.rec.finish(shop.sim)
	eq(_edit_lines(shop.path, func(e: Dictionary) -> bool: return int(e.get("pick", -1)) == Sim.PICK_LEAVE), 1, "set-up: one leave taken out")
	var r := Replay.replay(shop.path, _quiet_log())
	eq(r.ok, false)
	ok(r.errors.size() == 1 and r.errors[0].begins_with("stuck at tick %d" % tick), "%s" % [r.errors])


func test_a_pick_the_game_never_asked_for_is_reported() -> void:
	var path := DIR.path_join("extra-pick.jsonl")
	_record(path, 21, 400)
	var header := FileAccess.get_file_as_string(path).split("\n")[0]
	_edit_lines(path, func(_e: Dictionary) -> bool: return false, header, "{\"type\":\"in\",\"t\":5,\"pick\":0}")
	var r := Replay.replay(path, _quiet_log())
	eq(r.ok, false)
	ok(r.errors.size() == 1 and r.errors[0].begins_with("tick 5"), "%s" % [r.errors])


func test_a_pick_left_over_at_the_end_is_reported() -> void:
	var path := DIR.path_join("extra-at-end.jsonl")
	var s := _record(path, 21, 400)
	ok(not s.over and not s.waiting(), "set-up: the run ends on the open road")
	var header := FileAccess.get_file_as_string(path).split("\n")[0]
	_edit_lines(path, func(_e: Dictionary) -> bool: return false, header, "{\"type\":\"in\",\"t\":%d,\"pick\":0}" % s.tick)
	var r := Replay.replay(path, _quiet_log())
	eq(r.ok, false)
	ok(r.errors.size() == 1 and r.errors[0].contains("ends with 1 input"), "%s" % [r.errors])


func test_a_recording_of_another_runner_does_not_verify() -> void:
	var path := DIR.path_join("other-runner.jsonl")
	for case: Array in [["scavenger", "diverged at tick 600"], ["nobody", "unknown runner 'nobody'"]]:
		_record(path, 4242, 1300)
		var text := FileAccess.get_file_as_string(path)
		ok(text.contains("\"runner\":\"rookie\""), "set-up: the header names the runner")
		var f := FileAccess.open(path, FileAccess.WRITE)
		f.store_string(text.replace("\"runner\":\"rookie\"", "\"runner\":\"%s\"" % case[0]))
		f.close()
		var r := Replay.replay(path, _quiet_log())
		eq(r.ok, false, case[0])
		ok(r.errors.size() == 1 and r.errors[0].begins_with(case[1]), "%s: %s" % [case[0], r.errors])


func test_the_recorder_and_the_rules_agree_on_the_default_runner() -> void:
	eq(RunRecorder.DEFAULT_RUNNER, Rules.DEFAULT_CHARACTER)

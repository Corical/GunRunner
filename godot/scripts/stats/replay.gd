extends RefCounted
## Replays a recorded run (see run_recorder.gd) headless and reports what happened:
##   godot --headless --path godot -- --replay=C:/path/run-123.jsonl
## Verifies every checkpoint hash: a mismatch means the replay is NOT the game that was played (different
## data, different code, or a corrupt file) and is reported as an error, never glossed over.

const GLog = preload("res://scripts/log/logger.gd")
const RulesLoader = preload("res://scripts/data/rules_loader.gd")
const Sim = preload("res://scripts/sim/sim.gd")
const RunStats = preload("res://scripts/stats/run_stats.gd")
const RunRecorder = preload("res://scripts/stats/run_recorder.gd")


class Result:
	extends RefCounted
	var ok := false
	var errors: PackedStringArray = []
	var warnings: PackedStringArray = []
	var checks := 0
	var sim: Object
	var stats: RunStats


## `probe` (optional) is called around every step: probe.call(sim, false) just before it and probe.call(sim, true)
## just after. tools/replay_cost.gd times the steps of a real run with it; the replay itself keeps no clock.
static func replay(path: String, sim_logger: GLog, probe: Callable = Callable()) -> Result:
	var r := Result.new()
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		r.errors.append("cannot read %s" % path)
		return r
	# A JSON instance reports bad lines through its return code (JSON.parse_string would raise engine errors).
	var lines := Array(text.split("\n", false)).map(func(l: String):
		var json := JSON.new()
		return json.data if json.parse(l) == OK else null)
	if lines.is_empty() or typeof(lines[0]) != TYPE_DICTIONARY or lines[0].get("type") != "header":
		r.errors.append("%s: first line is not a header" % path)
		return r
	var header: Dictionary = lines[0]
	if int(header.get("schema", -1)) != RunRecorder.SCHEMA:
		r.errors.append("schema %s, expected %d" % [header.get("schema"), RunRecorder.SCHEMA])
		return r
	if int(header.get("data", 0)) != RunRecorder.data_fingerprint():
		r.warnings.append("game data differs from the run's (balance changed since): the replay will diverge")
	var rules := RulesLoader.load_rules()
	if not rules.ok():
		r.errors.append("data invalid: %s" % "; ".join(rules.errors))
		return r
	var runner := str(header.get("runner", RunRecorder.DEFAULT_RUNNER))
	if not rules.character_by_id.has(runner):
		r.errors.append("unknown runner '%s' in the header" % runner)
		return r
	var sim := Sim.new(rules, int(header["seed"]), sim_logger, {"character": runner})
	if float(header.get("spawn_interval", 0.0)) > 0.0:
		sim.enemies.set_manual_interval(float(header["spawn_interval"]))
	var stats := RunStats.new()
	r.sim = sim
	r.stats = stats

	var by_tick := {}  # tick -> entries applied before step tick+1
	var checks := {}
	var end := {}
	for i in range(1, lines.size()):
		var e = lines[i]
		if typeof(e) != TYPE_DICTIONARY:
			r.errors.append("line %d is not JSON" % (i + 1))
			return r
		match e.get("type"):
			"in", "set":
				var bad := _bad_numbers(e, ["t", "move", "target_x", "pick", "spawn_interval"])
				if bad != "":
					r.errors.append("line %d: %s is not a number" % [i + 1, bad])
					return r
				var t := int(e["t"])
				if not by_tick.has(t):
					by_tick[t] = []
				by_tick[t].append(e)
			"chk":
				checks[int(e["t"])] = int(e["hash"])
			"start_weapon":
				if not sim.rules.weapons.has(str(e.get("weapon", ""))):
					r.errors.append("line %d: unknown start weapon %s" % [i + 1, e.get("weapon")])
					return r
				sim.player.set_weapon(str(e["weapon"]))
			"start_tower":
				if not sim.rules.towers.has(str(e.get("tower", ""))):
					r.errors.append("line %d: unknown start tower %s" % [i + 1, e.get("tower")])
					return r
				sim.towers.deploy(str(e["tower"]), 0.0, func(_k, _f): pass)
			"start_boss":
				if not sim.start_boss_now(str(e.get("boss", ""))):
					r.errors.append("line %d: cannot start boss %s" % [i + 1, e.get("boss")])
					return r
			"end":
				end = e
	var last_tick: int = int(end["t"]) if not end.is_empty() else (int(checks.keys().max()) if not checks.is_empty() else 0)
	if end.is_empty():
		r.warnings.append("no end line (app closed or killed mid-run): replaying to the last checkpoint, tick %d" % last_tick)

	var inp := {}
	var idle := 0
	var cursor_tick := -1
	var cursor := 0  # entries of the current tick already applied
	while not sim.over:
		if sim.tick != cursor_tick:
			cursor_tick = sim.tick
			cursor = 0
		# The end line is the state after EVERY recorded input: a run that was quit inside the pit stop has
		# picks at its last tick, and they are applied before the end is compared.
		if sim.tick >= last_tick and (cursor >= (by_tick.get(sim.tick, []) as Array).size() or not sim.waiting()):
			break
		# Entries of this tick in file order, up to and including the next pick. A pick is an action: it gets
		# one step of its own and is never applied twice (cards and the pit stop take several picks while no
		# time passes, all recorded with the same tick).
		var entries: Array = by_tick.get(sim.tick, [])
		var pick := -1
		while cursor < entries.size() and pick < 0:
			var e: Dictionary = entries[cursor]
			if e.has("pick") and not sim.waiting():
				break  # picks are recorded only while the game waits for one: keep it until it does
			cursor += 1
			if e["type"] == "set":
				sim.enemies.set_manual_interval(float(e["spawn_interval"]))
				continue
			inp = {}
			for k in ["move", "target_x"]:
				if e.has(k):
					inp[k] = float(e[k])
			if e.has("pick"):
				pick = int(e["pick"])
		var step_inp := inp.duplicate()
		if pick >= 0:
			step_inp["pick"] = pick
		var before := sim.tick
		if probe.is_valid():
			probe.call(sim, false)
		sim.step(step_inp)
		if probe.is_valid():
			probe.call(sim, true)
		if sim.tick == before and not sim.over:
			# No time passed: a card or the pit stop is open. That is fine while picks are still to come; with
			# none left the recording cannot go on.
			if pick < 0:
				idle += 1  # a step that took no pick and passed no time
				if idle > 2:
					r.errors.append("stuck at tick %d: the game waits for a pick the recording does not have" % sim.tick)
					return r
			else:
				idle = 0
			continue
		if cursor < entries.size():
			r.errors.append("tick %d: the recording has %d more inputs for this tick than the game took (a pick it never asked for)" % [before, entries.size() - cursor])
			return r
		idle = 0
		stats.step(sim)
		if checks.has(sim.tick):
			r.checks += 1
			if checks[sim.tick] != sim.state_hash():
				r.errors.append("diverged at tick %d: recorded hash %d, replay %d" % [sim.tick, checks[sim.tick], sim.state_hash()])
				return r
	# Only a file with an end line can have "too many" inputs: without one (app killed, or a copy taken while
	# the game ran) the replay stops at the last checkpoint and whatever follows it was simply played later.
	if not end.is_empty() and not sim.over and sim.tick == cursor_tick and cursor < (by_tick.get(sim.tick, []) as Array).size():
		r.errors.append("tick %d: the recording ends with %d inputs the game never took (a pick it never asked for)" % [
			sim.tick, (by_tick.get(sim.tick, []) as Array).size() - cursor])
		return r
	if not end.is_empty() and int(end["hash"]) != sim.state_hash():
		r.errors.append("end hash differs: recorded %d, replay %d (tick %d)" % [int(end["hash"]), sim.state_hash(), sim.tick])
		return r
	r.ok = true
	return r


## Prints the report through `logger` and returns the process exit code.
## First field among `keys` that is present but not a number, or "" (Fable review #17: float("x") was silently 0).
static func _bad_numbers(e: Dictionary, keys: Array) -> String:
	for k in keys:
		if e.has(k) and typeof(e[k]) != TYPE_FLOAT and typeof(e[k]) != TYPE_INT:
			return k
	return ""


static func run(path: String, logger: GLog) -> int:
	var sim_log := GLog.new()
	sim_log.min_level = GLog.Level.ERROR
	var r := replay(path, sim_log)
	for w in r.warnings:
		logger.warn("replay", "warning", {"what": w})
	for e in r.errors:
		logger.error("replay", "failed", {"what": e})
	if r.sim == null:
		return 1
	var s: Object = r.sim
	logger.info("replay", "result", {"file": path, "verified": r.ok, "checkpoints": r.checks, "ticks": s.tick,
		"seconds": s.tick / 60.0, "distance": s.distance, "score": s.score, "kills": s.kills, "over": s.over})
	for row in r.stats.weapon_rows():
		logger.info("replay", "weapon", row)
	for by in r.stats.hurt_by:
		logger.info("replay", "hurt_by", {"by": by, "damage": r.stats.hurt_by[by], "hits": r.stats.hits_taken_by[by]})
	for enemy in r.stats.kills_by_enemy:
		logger.info("replay", "kills_of", {"enemy": enemy, "kills": r.stats.kills_by_enemy[enemy]})
	for line in r.stats.timeline:
		logger.info("timeline", line)
	return 0 if r.ok and r.errors.is_empty() else 1

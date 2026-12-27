extends RefCounted
## Headless batch: the bot plays seeds first_seed..first_seed+runs-1, each until game over or tick_cap,
## with invariants checked after every step. One run_end line per run and a summary line.
## Returns the process exit code: 1 if any run broke an invariant or anything logged an ERROR.

const GLog = preload("res://scripts/log/logger.gd")
const RulesLoader = preload("res://scripts/data/rules_loader.gd")
const Sim = preload("res://scripts/sim/sim.gd")
const Bot = preload("res://scripts/batch/simple_bot.gd")
const Invariants = preload("res://scripts/batch/invariants.gd")
const RunStats = preload("res://scripts/stats/run_stats.gd")
const Rules = preload("res://scripts/sim/rules.gd")
const Events = preload("res://scripts/sim/events.gd")

const DEFAULT_TICK_CAP := 72000
## Steps in a row without time passing before a run is given up (a card or the pit stop nobody answers).
const STALL_LIMIT := 1000


static func _median(values: Array[float]) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	var n := sorted.size()
	return 0.0 if n == 0 else (sorted[n / 2] if n % 2 == 1 else (sorted[n / 2 - 1] + sorted[n / 2]) / 2.0)


## options: {"runner": characters.tsv id, "shop": one of Bot.SHOP_POLICIES (what the bot does in the pit stop),
## "no-scrap": true (the bot does not steer for scrap)}.
static func run(logger: GLog, sim_sink: Object, first_seed: int, runs: int, tick_cap: int, options := {}) -> int:
	var rules := RulesLoader.load_rules()
	if not rules.ok():
		logger.error("data", "invalid", {"errors": "; ".join(rules.errors)})
		return 1
	var runner := str(options.get("runner", Rules.DEFAULT_CHARACTER))
	if not rules.character_by_id.has(runner):
		logger.error("batch", "unknown_runner", {"runner": runner})
		return 1
	var policy := str(options.get("shop", Bot.new().shop_policy))
	if not Bot.SHOP_POLICIES.has(policy):
		logger.error("batch", "unknown_shop_policy", {"shop": policy, "known": ",".join(Bot.SHOP_POLICIES)})
		return 1
	if runs < 1:
		logger.error("batch", "no_runs", {"runs": runs})
		return 1
	var total_scrap := 0
	var total_spent := 0
	var total_dropped := 0
	var total_picked := 0
	var total_items := 0
	var started := Time.get_ticks_msec()
	var failed_runs := 0
	var total_distance := 0.0
	var distances: Array[float] = []
	var max_distance := 0.0
	var total_kills := 0
	var total_ticks := 0
	var bosses_beaten := 0
	var deaths := 0
	var totals := RunStats.new()
	for i in runs:
		var run_seed := first_seed + i
		var sim_log := GLog.new()
		sim_log.min_level = GLog.Level.WARN
		sim_log.add_sink(sim_sink)
		var s := Sim.new(rules, run_seed, sim_log, {"character": runner})
		var bot := Bot.new()
		bot.shop_policy = policy
		bot.collect_scrap = not options.has("no-scrap")
		var inv := Invariants.new()
		var stats := RunStats.new()
		var stops: Array[String] = []  # per pit stop: distance : scrap held on arrival : scrap held on leaving
		while not s.over and s.tick < tick_cap:
			var before := s.tick
			s.step(bot.input(s))
			inv.check_step(s)
			if s.tick != before:
				stats.step(s)  # a step in a card or the pit stop passes no time: nothing to count
			for ev in s.events:
				if ev["kind"] == Events.Kind.SHOP_OPENED:
					stops.append("%d:%d" % [int(s.distance), int(ev["scrap"])])
				elif ev["kind"] == Events.Kind.SHOP_CLOSED:
					stops[-1] += ":%d" % int(s.scrap)
			if inv.stalled > STALL_LIMIT:
				break  # the bot is not answering a card or the pit stop: stop, the invariant has already failed
		totals.merge(stats)
		inv.check_end(s, tick_cap)
		var beaten := s.boss.wave - (1 if s.boss.active else 0)
		logger.tick = s.tick
		logger.info("run", "run_end", {
			"seed": run_seed, "ticks": s.tick, "end": "died" if s.over else "cap", "distance": s.distance,
			"score": s.score, "kills": s.kills, "bosses_beaten": beaten, "weapon": "+".join(s.player.guns.map(func(g): return "%s:%d" % [g.id, g.level])),
			"hash": s.state_hash(), "warnings": sim_log.counts[GLog.Level.WARN],
			"invariant_failures": inv.failures.size(),
			"runner": s.character, "scrap_collected": s.scrap_collected, "scrap_spent": s.scrap_spent, "scrap_left": s.scrap,
			"scrap_dropped": s.scrap_dropped, "scrap_picked": s.scrap_picked, "scrap_missed": s.scrap_missed,
			"bought": s.items_bought, "items": ",".join(s.player.items.keys().map(func(k): return "%s:%d" % [k, s.player.items[k]])),
			"stops": " ".join(stops), "near_misses": s.near_misses, "hp": "%d/%d" % [s.player.hp, s.player.max_hp],
		})
		total_scrap += s.scrap_collected
		total_spent += s.scrap_spent
		total_dropped += s.scrap_dropped
		total_picked += s.scrap_picked
		total_items += s.items_bought
		for f in inv.failures:
			logger.error("invariant", "failed", {"seed": run_seed, "what": f})
		if not inv.failures.is_empty() or sim_log.counts[GLog.Level.ERROR] > 0:
			failed_runs += 1
		total_distance += s.distance
		distances.append(s.distance)
		max_distance = maxf(max_distance, s.distance)
		total_kills += s.kills
		total_ticks += s.tick
		bosses_beaten += beaten
		deaths += 1 if s.over else 0
	logger.tick = -1
	# Which weapons carry the bot: kills per minute while held, across every run.
	for row in totals.weapon_rows():
		logger.info("batch", "weapon", row)
	for by in totals.hurt_by:
		logger.info("batch", "hurt_by", {"by": by, "damage": totals.hurt_by[by], "hits": totals.hits_taken_by[by]})
	logger.info("batch", "summary", {
		"first_seed": first_seed, "runs": runs, "failed_runs": failed_runs, "deaths": deaths,
		"avg_distance": total_distance / maxi(1, runs), "max_distance": max_distance,
		"avg_kills": float(total_kills) / maxi(1, runs), "bosses_beaten": bosses_beaten,
		"capped": runs - deaths, "median_distance": _median(distances), "min_distance": distances.min(), "shop": policy,
		"sim_minutes": total_ticks / 3600.0, "wall_seconds": (Time.get_ticks_msec() - started) / 1000.0,
		"runner": runner, "avg_scrap": float(total_scrap) / maxi(1, runs), "avg_spent": float(total_spent) / maxi(1, runs),
		"picked_share": float(total_picked) / maxi(1, total_dropped), "avg_bought": float(total_items) / maxi(1, runs),
	})
	return 1 if failed_runs > 0 or logger.counts[GLog.Level.ERROR] > 0 else 0

extends SceneTree
## Replays a recorded run and prints what one sim step cost along the way, so a slow stretch of a real game can be
## found without guessing:
##   godot --headless --path godot --script res://tools/replay_cost.gd -- --replay=C:/path/run-N.jsonl [--bucket=2500]
## One line per `bucket` ticks: average and worst step in microseconds, and how much was on the road (bullets,
## enemies, scrap drops, events a step). The frame budget for one step at 60 Hz is 16,667 us; the game runs up to
## 2.2 steps a frame at the top road speed. Only meaningful on the code and data the run was recorded on.

var _bucket := 2500
var _t0 := 0
var _sum := 0
var _worst := 0
var _worst_tick := 0
var _n := 0
var _bullets := 0
var _enemies := 0
var _drops := 0
var _events := 0
var _total := 0
var _steps := 0
var _over_budget := 0
var _tick_before := 0


func _init() -> void:
	var GLog = load("res://scripts/log/logger.gd")
	var Replay = load("res://scripts/stats/replay.gd")
	var log = GLog.new()
	log.mirror_errors_to_engine = false
	log.min_level = GLog.Level.ERROR
	var path := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--replay="):
			path = a.trim_prefix("--replay=")
		elif a.begins_with("--bucket="):
			_bucket = maxi(1, int(a.trim_prefix("--bucket=")))
	var r = Replay.replay(path, log, _probe)
	_flush(r.sim.tick if r.sim != null else 0)
	print("COST total: steps=%d avg_us=%.0f steps_over_16667us=%d" % [_steps, float(_total) / maxi(1, _steps), _over_budget])
	print("COST verified=%s checkpoints=%d warnings=%s errors=%s" % [r.ok, r.checks, r.warnings, r.errors])
	if r.sim != null:
		print("COST end: tick=%d distance=%.0f kills=%d score=%d over=%s" % [r.sim.tick, r.sim.distance, r.sim.kills, r.sim.score, r.sim.over])
	quit(0 if r.ok else 1)


func _probe(sim: Object, after: bool) -> void:
	if not after:
		_tick_before = sim.tick
		_t0 = Time.get_ticks_usec()
		return
	var us := Time.get_ticks_usec() - _t0
	if sim.tick == _tick_before:
		return  # a pick: no time passed
	_n += 1
	_steps += 1
	_sum += us
	_total += us
	if us > 16667:
		_over_budget += 1
	if us > _worst:
		_worst = us
		_worst_tick = sim.tick
	_bullets += sim.bullets.active_count()
	_enemies += sim.enemies.active_count()
	_drops += sim.drops.active_count()
	_events += sim.events.size()
	if sim.tick % _bucket == 0:
		_flush(sim.tick)


func _flush(tick: int) -> void:
	if _n == 0:
		return
	print("COST tick=%d avg_us=%.0f worst_us=%d at=%d bullets=%.1f enemies=%.1f drops=%.1f events=%.1f" % [
		tick, float(_sum) / _n, _worst, _worst_tick, float(_bullets) / _n, float(_enemies) / _n,
		float(_drops) / _n, float(_events) / _n])
	_n = 0
	_sum = 0
	_worst = 0
	_bullets = 0
	_enemies = 0
	_drops = 0
	_events = 0

extends RefCounted
## Scrap on the road (Pit Stop update, 27 Dec 2026). A kill leaves a drop where the enemy died. It lies on the
## road, so it comes toward the player at road speed; close by it slides toward them. The sim banks it when the
## player is over it (sim.gd _collect_scrap) and counts it as missed when it leaves the road behind them.
## No randomness here: where scrap lies is decided by where enemies die.
## Nothing is lost when the pool is full: the new drop's value joins the nearest drop already on the road.

const GLog = preload("res://scripts/log/logger.gd")
const Rules = preload("res://scripts/sim/rules.gd")


class Drop:
	extends RefCounted
	var serial := 0
	var active := false
	var x := 0.0
	var z := 0.0
	var prev_x := 0.0
	var prev_z := 0.0
	var value := 0


var pool: Array[Drop] = []
var merged_count := 0  ## drops that joined another because every slot was busy

var _rules: Rules
var _log: GLog
var _next_serial := 1
var _live := 0


func _init(rules: Rules, logger: GLog) -> void:
	_rules = rules
	_log = logger
	for i in int(rules.t("scrap_pool")):
		pool.append(Drop.new())


## Puts `value` scrap on the road at (x, z). Returns the drop that holds it now.
func spawn(x: float, z: float, value: int) -> Drop:
	var d: Drop = null
	for o in pool:
		if not o.active:
			d = o
			break
	if d == null:
		# Every slot busy: join the nearest drop (serial breaks ties, so replays match).
		var best_d2 := INF
		for o in pool:
			var d2 := (o.x - x) * (o.x - x) + (o.z - z) * (o.z - z)
			if d2 < best_d2 or (d2 == best_d2 and o.serial < d.serial):
				d = o
				best_d2 = d2
		d.value += value
		merged_count += 1
		if merged_count == 1:
			_log.info("scrap", "pool_full", {"pool": pool.size()})
		return d
	d.serial = _next_serial
	_next_serial += 1
	d.active = true
	d.x = x
	d.z = z
	d.prev_x = x
	d.prev_z = z
	d.value = value
	_live += 1
	return d


## Moves every drop one step. reach_mult: 1 + the player's pickup_mult (Magnet widens the pull).
## Returns the value that left the road behind the player this step.
func update(dt: float, player_x: float, player_z: float, reach_mult: float) -> int:
	if _live == 0:
		return 0  # most steps early in a run: nothing on the road
	var missed := 0
	var move := _rules.t("game_speed") * dt
	var pull_range := _rules.t("scrap_pull_range") * reach_mult
	var pull_ahead := _rules.t("scrap_pull_ahead")
	var pull := _rules.t("scrap_pull_speed") * dt
	var gone_z := _rules.t("upgrade_despawn_z")
	for d in pool:
		if not d.active:
			continue
		d.prev_x = d.x
		d.prev_z = d.z
		d.z -= move
		var dx := player_x - d.x
		if d.z - player_z < pull_ahead and absf(dx) < pull_range and absf(dx) > 0.0:
			d.x += signf(dx) * minf(absf(dx), pull)
		if d.z < gone_z:
			d.active = false
			_live -= 1
			missed += d.value
	return missed


## The sim banked this drop.
func take(d: Drop) -> void:
	d.active = false
	_live -= 1


func active_count() -> int:
	return _live


## Scrap lying on the road now.
func value_on_road() -> int:
	var total := 0
	for d in pool:
		if d.active:
			total += d.value
	return total

extends RefCounted
## The whole game rules, with no rendering, no clock and no global randomness.
## step() advances exactly 1/60 s and fills `events`. Same seed + same inputs = same game, on any frame rate.
##
## Tick order (Babylon GameManager.update order, so same-tick outcomes match):
##   1 player moves            2 player timers          3 auto-fire
##   4 bullets move            5 enemies spawn + move (burn/poison applied here, set by towers LAST step)
##   6 towers count down and mark enemies in range (read next step)
##   7 bullets hit enemies (swept, pool order, splash, penetration)
##   8 boss moves, bullets hit boss, boss touches player
##   9 maybe spawn an upgrade (not during a boss), upgrades move
##  10 bullets hit ice; maybe spawn a trap (not during a boss), traps move, bullets hit traps, traps touched
##  11 thawed rewards picked up
##  12 enemies reaching the player hurt them and break the combo
##  13 boss trigger             14 distance grows          15 game over
## Pit Stop update (27 Dec 2026): 2b regen; 11b scrap moves, then is banked; 12 also near misses and thorns;
## 15 a second wind catches a killing blow. A dead boss owes a pit stop: after its loot card (and any level-up
## cards) the sim waits in the shop, like a card, until a pick of PICK_LEAVE. No time passes in the shop.
## Consequences, each tested in test_sim.gd:
## - an enemy killed by a bullet in the step it reaches the player does NOT hurt the player (7 before 12);
## - a heal picked up in the step an enemy reaches the player is applied first (11 before 12);
## - death is decided once, at the end of the step (15), so nothing after it in the same step is undone.

const GLog = preload("res://scripts/log/logger.gd")
const Rules = preload("res://scripts/sim/rules.gd")
const Rng = preload("res://scripts/sim/rng.gd")
const Events = preload("res://scripts/sim/events.gd")
const Collision = preload("res://scripts/sim/collision.gd")
const Player = preload("res://scripts/sim/player.gd")
const Bullets = preload("res://scripts/sim/bullets.gd")
const Enemies = preload("res://scripts/sim/enemies.gd")
const Towers = preload("res://scripts/sim/towers.gd")
const Upgrades = preload("res://scripts/sim/upgrades.gd")
const Traps = preload("res://scripts/sim/traps.gd")
const ExactMath = preload("res://scripts/sim/exact_math.gd")
const Boss = preload("res://scripts/sim/boss.gd")
const Drops = preload("res://scripts/sim/drops.gd")

const STEP := 1.0 / 60.0
## Pit stop picks (the step input "pick" while the shop is open): 0..shop_slots-1 buys that offer.
const PICK_REROLL := 8
const PICK_LEAVE := 9
## The shop rolls from its own stream (seed xor this), so a reroll never changes what the road brings.
const SHOP_SEED_SALT := 0x5C4A9E3D
## The seed of the stream that the item rolls use (dodge, heal on a kill, volatile kills).
const LUCK_SEED_SALT := 0x2B7E1516
## "No enemy" where a serial is expected (serials start at 1).
const NO_ENEMY := -1

var tick := 0
var distance := 0.0
var score := 0
var kills := 0
var combo := 0
var over := false
var first_weapon_given := false  ## the guaranteed early weapon pair is on the road (_give_first_weapons)
## Level-ups: kills give xp (enemy base score). While `choices` is not empty the game waits for a pick:
## step() does nothing until its input carries {"pick": index}.
var xp := 0
var level := 1
var choices: PackedStringArray = []
var pending_levels := 0
## "level" = the cards are perks; "loot" = boss loot (evolve:/level:/gun:/perk:/heal). pending_loot waits its turn.
var choice_kind := "level"
var pending_loot := 0
var events: Array[Dictionary] = []

## The runner (characters.tsv id) this run is played with.
var character := Rules.DEFAULT_CHARACTER
## Scrap: the run's money. `scrap` is what the player holds. Kills put scrap_dropped on the road; of that
## scrap_picked was driven over and scrap_missed left the road (dropped = picked + missed + on the road, always).
## scrap_collected is everything banked this run (drops after salvage, boss pay, interest, near misses), so
## scrap = the runner's starting scrap + scrap_collected - scrap_spent, always.
var scrap := 0
var scrap_start := 0
var scrap_collected := 0
var scrap_dropped := 0
var scrap_picked := 0
var scrap_missed := 0
var scrap_spent := 0
var scrap_peak := 0
## The pit stop. While shop_open the game waits like a card: step() does nothing until its input carries
## {"pick": n}: 0.. buys shop_offers[n], PICK_REROLL rolls new offers, PICK_LEAVE goes back on the road.
## Each offer: {kind: "item"|"gun", id, base (price before growth and discount), price, sold}.
var shop_open := false
var shop_pending := 0   ## pit stops owed (a boss died); opened when no card is waiting
var shop_visits := 0    ## pit stops opened so far; the open one is number shop_visits
var shop_offers: Array[Dictionary] = []
var shop_rerolls := 0       ## rerolls at this stop, free ones included
var shop_paid_rerolls := 0  ## of those, the ones paid for (each makes the next dearer)
var shop_free_rerolls := 0  ## free rerolls left at this stop
var shop_interest := 0      ## scrap the interest stat paid when this stop opened
var shop_healed := 0        ## HP this stop gave back when it opened
## Run counters for the end screen and the saved profile (run_summary).
var bosses_beaten := 0
var items_bought := 0
var evolutions := 0
var towers_deployed := 0
var near_misses := 0
var best_gun_level := 1

var rules: Rules
var rng: Rng
var shop_rng: Rng
var luck_rng: Rng  ## dodge, heal on a kill, volatile kills: the rolls that items add
var player: Player
var bullets: Bullets
var enemies: Enemies
var towers: Towers
var upgrades: Upgrades
var traps: Traps
var boss: Boss
var drops: Drops

var _log: GLog
var _emit: Callable
var _damage: Callable
var _scrap_carry := 0.0  ## fraction of a scrap owed by the salvage stat
var _xp_carry := 0.0     ## fraction of an xp point owed by the xp stat


## config: {"character": characters.tsv id}; missing or unknown = the default runner.
func _init(game_rules: Rules, seed_value: int, logger: GLog, config := {}) -> void:
	assert(game_rules.ok(), "sim given rules with errors")
	rules = game_rules
	_log = logger
	rng = Rng.new(seed_value)
	shop_rng = Rng.new(seed_value ^ SHOP_SEED_SALT)
	luck_rng = Rng.new(seed_value ^ LUCK_SEED_SALT)
	player = Player.new(rules, logger)
	bullets = Bullets.new(rules, logger)
	enemies = Enemies.new(rules, rng, logger)
	towers = Towers.new(rules, logger)
	upgrades = Upgrades.new(rules, rng, logger)
	traps = Traps.new(rules, rng, logger)
	boss = Boss.new(rules, logger)
	drops = Drops.new(rules, logger)
	_emit = _push_event
	_damage = damage_enemy
	_set_runner(String(config.get("character", Rules.DEFAULT_CHARACTER)))
	_log.info("sim", "start", {"seed": seed_value, "runner": character})


## The runner bends the run from its first step: a starting gun, starting scrap and lasting stat changes.
func _set_runner(id: String) -> void:
	if not rules.character_by_id.has(id):
		_log.error("sim", "unknown_runner", {"runner": id, "used": Rules.DEFAULT_CHARACTER})
		id = Rules.DEFAULT_CHARACTER
	character = id
	var row: Dictionary = rules.character_by_id[id]
	if row["start_gun"] != Rules.DEFAULT_WEAPON:
		player.set_weapon(row["start_gun"])
	for pair in Rules.stat_pairs(row):
		player.add_stat(pair[0], pair[1])
	scrap_start = int(row["scrap"])
	scrap = scrap_start
	scrap_peak = scrap


## True while the game waits for a pick: a card is open, or the pit stop is.
func waiting() -> bool:
	return not choices.is_empty() or shop_open


## input: {"move": float in [-1, 1]} for keys/bot, or {"target_x": float} while dragging (wins over move).
## Missing, NaN, infinite or non-number values count as "no input".
func step(input: Dictionary) -> void:
	events.clear()
	if over:
		return
	if not choices.is_empty():
		var pick = input.get("pick", null)
		if typeof(pick) != TYPE_INT and typeof(pick) != TYPE_FLOAT:
			return  # waiting for the player to choose; no time passes
		var i := int(pick)
		if i < 0 or i >= choices.size():
			_log.warn("levels", "bad_pick", {"pick": i, "choices": choices.size()})
			return
		if choice_kind == "loot":
			_take_loot(choices[i])
		else:
			_take_perk(choices[i])
		choices.clear()
		choice_kind = "level"
		if pending_loot > 0:
			pending_loot -= 1
			_offer_loot()
			if not choices.is_empty():
				return
		if pending_levels > 0:
			pending_levels -= 1
			_offer_perks()
			if choices.is_empty() and shop_pending > 0:
				_open_shop()  # every perk is maxed, so no card came up: straight to the pit stop
			return
	if shop_open:
		_shop_input(input)
		if shop_open:
			return  # still in the pit stop; no time passes
	elif shop_pending > 0:
		# The last card was just picked (above): the pit stop the boss owes opens in this same step, so there
		# is never a step that does nothing but open it (a recorded pick could not tell it from a waiting one).
		_open_shop()
		return
	tick += 1
	_log.tick = tick
	var dt := STEP

	player.prev_x = player.x
	player.move(_axis(input.get("move", 0.0)), _target(input.get("target_x", NAN)), dt)
	player.update_timers(dt)
	_regen(dt)
	var bonus := damage_bonus()
	for slot in player.guns.size():
		if not player.try_fire(slot):
			continue
		var w: Dictionary = rules.weapons[player.guns[slot].id]
		if int(w["chain_arcs"]) > 0 and player.guns[slot].level > 1:  # levels add arcs
			w = w.duplicate()
			w["chain_arcs"] = int(w["chain_arcs"]) + int(rules.t("chain_arcs_per_level")) * (player.guns[slot].level - 1)
		var mx := player.x + gun_offset(slot)
		var fired := bullets.fire(mx, player.z + rules.t("muzzle_z_offset"), w, player.shot_damage(slot, bonus), player.mods)
		if fired > 0:
			_push_event(Events.Kind.FIRED, {"weapon": w["id"], "x": mx, "z": player.z, "bullets": fired, "slot": slot})
		if fired < int(w["bullet_count"]):
			_push_event(Events.Kind.POOL_EXHAUSTED, {"pool": "bullet", "wanted": w["bullet_count"]})
	bullets.update(dt)
	enemies.wave_add = int(player.mods["wave_add"])
	enemies.update(dt, distance, _damage, _emit)
	_healers(dt)
	towers.update(dt, enemies.pool, _emit)
	_bullets_vs_enemies()
	for b in bullets.detonations:
		_splash(b, b.x, b.z, NO_ENEMY)  # grenade/rocket reached the end of its range: it explodes there
	if boss.active:
		_boss_step(dt)
	if not first_weapon_given and not boss.active and tick * STEP >= rules.t("first_weapon_seconds") and _drop_lane_clear():
		_give_first_weapons()
	if first_weapon_given and not boss.active and rng.next_float() < rules.t("upgrade_spawn_per_second") * dt and _drop_lane_clear():
		if rng.next_float() < rules.t("upgrade_pair_chance"):
			upgrades.spawn_pair(_emit)
		else:
			upgrades.spawn("", _emit)
	upgrades.update(dt, _emit)
	_bullets_vs_ice()
	if first_weapon_given and not boss.active and rng.next_float() < rules.t("trap_spawn_per_second") * dt and _drop_lane_clear():
		traps.spawn("", _emit)
	traps.update(dt, _emit)
	_bullets_vs_traps()
	_trap_contact()
	_pickups()
	scrap_missed += drops.update(dt, player.x, player.z, 1.0 + player.mods["pickup_mult"])
	_collect_scrap()
	_enemies_vs_player()
	if not boss.active and distance >= (boss.wave + 1) * rules.t("boss_interval"):
		_start_boss()
	distance += dt * rules.t("game_speed")
	_check_level_up()
	if not player.alive():
		if player.revives_left() > 0:
			player.revive(rules.t("revive_seconds"))
			_log.info("player", "revived", {"hp": player.hp, "left": player.revives_left()})
			_push_event(Events.Kind.REVIVED, {"x": player.x, "z": player.z, "hp": player.hp})
		else:
			_game_over()
	if shop_pending > 0 and choices.is_empty() and not over:
		_open_shop()  # the boss died this step and left no card to pick first


## Damage multiplier the sim decides each step, on top of the player's own: Road Rage (per 10 combo) and the
## Miser's Ledger (per 100 scrap held), each counted up to its cap. 1.0 without those stats.
func damage_bonus() -> float:
	var b := 1.0
	if player.mods["combo_damage"] != 0.0:
		b += player.mods["combo_damage"] * minf(combo, rules.t("combo_damage_cap")) / 10.0
	if player.mods["scrap_damage"] != 0.0:
		b += player.mods["scrap_damage"] * minf(scrap, rules.t("scrap_damage_cap")) / 100.0
	return maxf(Player.MIN_FACTOR, b)


## The regen stat: so many HP a minute while hurt. The fraction is kept between steps and is not built up at
## full health (a full bar banks nothing).
func _regen(dt: float) -> void:
	if player.mods["regen"] <= 0.0 or player.hp >= player.max_hp or player.hp <= 0:
		return
	player.regen_carry += player.mods["regen"] * dt / 60.0
	if player.regen_carry >= 1.0:
		player.regen_carry -= 1.0
		_heal_player(1, "regen")


func _heal_player(amount: int, source: String) -> int:
	var before := player.hp
	player.heal(amount)
	var healed := player.hp - before
	if healed > 0:
		_push_event(Events.Kind.PLAYER_HEALED, {"amount": healed, "source": source, "hp": player.hp})
	return healed


## Puts scrap in the pocket (from any source) and keeps the run's totals.
func _bank(amount: int) -> void:
	if amount <= 0:
		return
	scrap += amount
	scrap_collected += amount
	scrap_peak = maxi(scrap_peak, scrap)


## Scrap the player is over is banked: one event a step, however many drops. Salvage adds its share, with the
## fraction carried so +15% is worth 15% over time, not nothing on a drop of 1.
func _collect_scrap() -> void:
	if drops.active_count() == 0:
		return
	var reach: float = 1.0 + player.mods["pickup_mult"]
	var dx := rules.t("scrap_dx") * reach
	var dz := rules.t("scrap_dz") * reach
	var got := 0
	for d in drops.pool:
		if not d.active or absf(d.x - player.x) >= dx or absf(d.z - player.z) >= dz:
			continue
		drops.take(d)
		got += d.value
	if got == 0:
		return
	scrap_picked += got
	var total := got * maxf(0.0, 1.0 + player.mods["salvage_mult"]) + _scrap_carry
	var banked := int(floor(total + 1e-9))
	_scrap_carry = total - banked
	_bank(banked)
	_push_event(Events.Kind.SCRAP_COLLECTED, {"x": player.x, "z": player.z, "amount": banked, "total": scrap})


## The only way an enemy loses health. Applies scoring on a kill. Returns true if the enemy died.
## weapon: the weapon id for bullet/splash damage, "fire"/"poison" tower ids for burn/poison (stats attribution).
func damage_enemy(e: Enemies.Enemy, amount: int, source: String, weapon := "") -> bool:
	if not e.active:
		return false
	if weapon == "":
		weapon = "fire" if source == "burn" else ("poison" if source == "poison" else source)
	if e.shield_hp > 0 and source == "bullet":  # the shield soaks bullets; splash, chain and burns go round it
		var soaked := mini(e.shield_hp, amount)
		e.shield_hp -= soaked
		amount -= soaked
		_push_event(Events.Kind.SHIELD_HIT, {"serial": e.serial, "x": e.x, "z": e.z, "shield_hp": e.shield_hp, "broken": e.shield_hp == 0})
		if amount <= 0:
			return false
	e.hp -= amount
	if e.hp > 0:
		_push_event(Events.Kind.ENEMY_HIT, {"serial": e.serial, "enemy": e.type_id, "x": e.x, "z": e.z, "amount": amount, "source": source, "weapon": weapon})
		return false
	e.active = false
	var base_score := int(e.row["score"]) * (int(rules.t("elite_score_mult")) if e.elite else 1)
	var gain: int = base_score * maxi(1, combo)
	score += gain
	kills += 1
	if player.mods["xp_mult"] != 0.0:
		var owed := base_score * maxf(0.0, 1.0 + player.mods["xp_mult"]) + _xp_carry
		var whole := int(floor(owed + 1e-9))
		_xp_carry = owed - whole
		xp += whole
	else:
		xp += base_score
	combo += 1
	_log.debug("score", "kill", {"enemy": e.type_id, "source": source, "gain": gain, "combo": combo})
	_push_event(Events.Kind.ENEMY_KILLED, {
		"serial": e.serial, "enemy": e.type_id, "x": e.x, "z": e.z, "amount": amount, "source": source,
		"weapon": weapon, "score_gain": gain, "combo": combo,
	})
	# Where and how big it was, read now: a splitter's runners may reuse this pool slot a line further down.
	var kx := e.x
	var kz := e.z
	var kmax := e.max_hp
	var worth := ceili(base_score * rules.t("scrap_per_score") - 1e-9)
	if worth > 0:
		drops.spawn(kx, kz, worth)
		scrap_dropped += worth
	match e.row["behaviour"]:
		"splitter":
			var n := enemies.summon("basic", int(rules.t("split_count")), e.x, e.z, rules.t("split_spacing"), distance, _emit)
			_push_event(Events.Kind.ENEMY_SPLIT, {"x": kx, "z": kz, "count": n})
		"bomber":
			_bomber_blast(e, false)
	# Item rolls have a stream of their own (luck_rng): buying one never changes which enemies and drops the
	# road sends next, so two builds on one seed meet the same road until their kills differ.
	if player.mods["lifesteal"] > 0.0 and player.hp < player.max_hp and player.hp > 0 and luck_rng.next_float() < player.mods["lifesteal"]:
		_heal_player(1, "lifesteal")
	if player.mods["volatile"] > 0.0 and luck_rng.next_float() < player.mods["volatile"]:
		_volatile_blast(kx, kz, kmax)
	return true


## Volatile Mix: the dead enemy goes off. Everything within volatile_radius takes volatile_share of its full
## hp (rounded up), nearest first. A kill made here can go off too; every blast removes an enemy first, so a
## chain always ends. The player is never hurt by it.
func _volatile_blast(x: float, z: float, dead_max_hp: int) -> void:
	var r := rules.t("volatile_radius")
	var dmg := maxi(1, ceili(dead_max_hp * rules.t("volatile_share") - 1e-9))
	_push_event(Events.Kind.EXPLOSION, {"x": x, "z": z, "radius": r, "weapon": "volatile", "impact": true})
	var near: Array = []
	for o in enemies.pool:
		if o.active and Collision.dist_sq(x, z, o.x, o.z) < r * r:
			near.append([Collision.dist_sq(x, z, o.x, o.z), o.serial, o])
	near.sort_custom(_nearer)
	for n in near:
		if n[2].serial == n[1]:  # else a death in this blast put a new enemy in the slot: it was not in the blast
			damage_enemy(n[2], dmg, "volatile", "volatile")


## Spiked Vest: an enemy touched the player, so every enemy within thorns_radius of them takes the thorns stat.
func _thorns() -> void:
	var r := rules.t("thorns_radius")
	var near: Array = []
	for o in enemies.pool:
		if o.active and Collision.dist_sq(player.x, player.z, o.x, o.z) < r * r:
			near.append([Collision.dist_sq(player.x, player.z, o.x, o.z), o.serial, o])
	near.sort_custom(_nearer)
	for n in near:
		if n[2].serial == n[1]:
			damage_enemy(n[2], int(player.mods["thorns"]), "thorns", "thorns")


## A bomber goes off: every enemy inside bomber_blast_radius takes bomber_enemy_damage (bombers set each other off);
## near_player: it blew up at you (fuse), so you take bomber_blast_damage if you are inside the blast too.
## Returns true when the blast hurt the player (false: out of reach, dodged, or protected).
func _bomber_blast(e: Enemies.Enemy, near_player: bool) -> bool:
	var r := rules.t("bomber_blast_radius")
	var bx := e.x
	var bz := e.z
	_push_event(Events.Kind.EXPLOSION, {"x": bx, "z": bz, "radius": r, "weapon": "bomber", "impact": true})
	var hurt := false
	if near_player and Collision.dist_sq(bx, bz, player.x, player.z) < r * r:
		hurt = _hurt_player(enemies.hit_damage(int(rules.t("bomber_blast_damage")), distance), "enemy", "bomber", bx)
	var near: Array = []
	for o in enemies.pool:
		if o.active and o != e and Collision.dist_sq(bx, bz, o.x, o.z) < r * r:
			near.append([Collision.dist_sq(bx, bz, o.x, o.z), o.serial, o])
	near.sort_custom(_nearer)
	for n in near:
		if n[2].serial == n[1]:
			damage_enemy(n[2], int(rules.t("bomber_enemy_damage")), "splash", "bomber")
	return hurt


## Healers heal every enemy within healer_radius by healer_amount every healer_every seconds.
func _healers(dt: float) -> void:
	for h in enemies.pool:
		if not h.active or h.row["behaviour"] != "healer":
			continue
		h.heal_timer -= dt
		if h.heal_timer > 0.0:
			continue
		h.heal_timer += rules.t("healer_every")
		var r := rules.t("healer_radius")
		var healed := 0
		for o in enemies.pool:
			if o.active and o.hp < o.max_hp and Collision.dist_sq(h.x, h.z, o.x, o.z) < r * r:
				o.hp = mini(o.max_hp, o.hp + int(rules.t("healer_amount")))
				healed += 1
		if healed > 0:
			_push_event(Events.Kind.ENEMY_HEALED, {"serial": h.serial, "x": h.x, "z": h.z, "radius": r, "count": healed})


## xp needed to go from `lvl` to lvl+1.
func xp_needed(lvl: int) -> int:
	return maxi(1, int(round(rules.t("xp_base") * ExactMath.int_power(rules.t("xp_growth"), lvl - 1))))  # never 0: that loops forever


func _check_level_up() -> void:
	while xp >= xp_needed(level):
		xp -= xp_needed(level)
		level += 1
		if choices.is_empty():
			_offer_perks()
		else:
			pending_levels += 1


## Rolls up to 3 different perks that still have stacks left (weighted, seeded). None left = no pause.
func _offer_perks() -> void:
	var pool: Array[Dictionary] = []
	for row in rules.perks:
		if player.perk_stacks.get(row["id"], 0) < int(row["max_stacks"]):
			pool.append(row)
	choices.clear()
	while choices.size() < 3 and not pool.is_empty():
		var total := 0
		for row in pool:
			total += int(row["weight"])
		var roll := rng.range_int(0, total - 1)
		for j in pool.size():
			roll -= int(pool[j]["weight"])
			if roll < 0:
				choices.append(pool[j]["id"])
				pool.remove_at(j)
				break
	_log.info("levels", "level_up", {"level": level, "choices": ",".join(choices)})
	_push_event(Events.Kind.LEVEL_UP, {"level": level, "choices": choices.duplicate()})


## Boss loot, pick one of three: evolve (always offered when a gun can), +1 level to a gun you hold, a gun you do
## not hold, a double perk, a full heal. Rolled with the sim rng; offers nothing it cannot give.
func _offer_loot() -> void:
	var must: Array[String] = []
	var maybe: Array[String] = []
	var can := player.evolvable()
	if not can.is_empty():
		must.append("evolve:" + player.guns[can[0]].id)
	var climbable: Array[String] = []
	for g in player.guns:
		if g.level < int(rules.t("gun_max_level")):
			climbable.append(g.id)
	if not climbable.is_empty():
		maybe.append("level:" + climbable[rng.range_int(0, climbable.size() - 1)])
	var new_guns: Array[String] = []
	for row in rules.rewards:
		if row["kind"] == "weapon" and not _holds_gun(row["id"]):
			new_guns.append(row["id"])
	if not new_guns.is_empty():
		maybe.append("gun:" + new_guns[rng.range_int(0, new_guns.size() - 1)])
	var perks: Array[String] = []
	for row in rules.perks:
		if player.perk_stacks.get(row["id"], 0) < int(row["max_stacks"]):
			perks.append(row["id"])
	if not perks.is_empty():
		maybe.append("perk:" + perks[rng.range_int(0, perks.size() - 1)])
	if player.hp < player.max_hp:
		maybe.append("heal")
	if player.max_hp > int(rules.t("curse_max_hp")) and not climbable.is_empty():
		maybe.append("curse")  # risk: every gun +1 level, for max HP
	choices.clear()
	for id in must:
		choices.append(id)
	while choices.size() < 3 and not maybe.is_empty():
		choices.append(maybe.pop_at(rng.range_int(0, maybe.size() - 1)))
	if choices.is_empty():
		return
	choice_kind = "loot"
	_log.info("loot", "offered", {"wave": boss.wave, "choices": ",".join(choices)})
	_push_event(Events.Kind.LOOT_OFFERED, {"wave": boss.wave, "choices": choices.duplicate()})


func _holds_gun(id: String) -> bool:
	for g in player.guns:
		if g.id == id or rules.base_of.get(g.id, "") == id:
			return true
	return false


func _take_loot(id: String) -> void:
	var what := id.get_slice(":", 0)
	var arg := id.get_slice(":", 1)
	var change := {}
	match what:
		"evolve":
			for i in player.guns.size():
				if player.guns[i].id == arg:
					change = player.evolve(i)
		"level", "gun":
			change = player.add_gun(arg)
		"perk":
			for row in rules.perks:
				if row["id"] == arg:
					for n in mini(2, int(row["max_stacks"]) - player.perk_stacks.get(arg, 0)):
						player.apply_perk(row)
					_push_event(Events.Kind.PERK_TAKEN, {"perk": arg, "stacks": player.perk_stacks[arg], "level": level})
		"heal":
			player.hp = player.max_hp
		"curse":
			for g in player.guns.duplicate():
				if g.level < int(rules.t("gun_max_level")):
					_gun_changed(player.add_gun(g.id))
			player.max_hp = maxi(1, player.max_hp - int(rules.t("curse_max_hp")))
			player.hp = mini(player.hp, player.max_hp)
	if not change.is_empty():
		_gun_changed(change)
	_log.info("loot", "taken", {"loot": id})
	_push_event(Events.Kind.LOOT_TAKEN, {"loot": id, "x": player.x, "z": player.z})


## Every gun change goes through here: the event, and the run's counters (best gun level, evolutions).
func _gun_changed(change: Dictionary) -> void:
	change.merge({"x": player.x, "z": player.z})
	best_gun_level = maxi(best_gun_level, int(change["level"]))
	if change["action"] == "evolved":
		evolutions += 1
	_push_event(Events.Kind.GUN_CHANGED, change)


## What a choice card says: {name, desc, footer}. Perk ids for level-ups; loot ids for boss loot.
func choice_card(id: String) -> Dictionary:
	var what := id.get_slice(":", 0)
	var arg := id.get_slice(":", 1)
	match what:
		"evolve":
			var into: String = rules.evolution_of[arg]["id"]
			return {"name": "EVOLVE: " + String(rules.weapons[into]["name"]),
				"desc": "%s becomes %s" % [rules.weapons[arg]["name"], rules.weapons[into]["name"]], "footer": "BOSS LOOT"}
		"level":
			var lv := 1
			for g in player.guns:
				if g.id == arg:
					lv = g.level
			return {"name": "%s LV %d" % [rules.weapons[arg]["name"], lv + 1], "desc": _level_text(arg, lv + 1), "footer": "BOSS LOOT"}
		"gun":
			var says := "Carry it alongside your guns"
			if player.guns.size() >= player.gun_slots():
				says = "Replaces your %s" % rules.weapons[player.guns[player.weakest_gun()].id]["name"]
			return {"name": "NEW: " + String(rules.weapons[arg]["name"]), "desc": says, "footer": "BOSS LOOT"}
		"perk":
			var row := _perk_row(arg)
			return {"name": "DOUBLE " + String(row["name"]), "desc": "%s, twice" % row["desc"], "footer": "BOSS LOOT"}
		"heal":
			return {"name": "FULL HEAL", "desc": "Back to %d HP" % player.max_hp, "footer": "BOSS LOOT"}
		"curse":
			return {"name": "CURSED POWER", "desc": "Every gun +1 level, but -%d max HP" % int(rules.t("curse_max_hp")), "footer": "BOSS LOOT - RISK"}
	var row := _perk_row(id)
	var footer := "%d / %d" % [player.perk_stacks.get(id, 0), row.get("max_stacks", 1)]
	for g in player.guns:  # say which held gun this perk would evolve
		var evo: Dictionary = rules.evolution_of.get(g.id, {})
		if not evo.is_empty() and evo["perk"] == id:
			footer += "  -  EVOLVES %s AT LV %d" % [String(rules.weapons[g.id]["name"]).to_upper(), int(rules.t("gun_max_level"))]
	return {"name": row.get("name", id), "desc": row.get("desc", ""), "footer": footer}


## What one more level of a gun gives, from tuning (the card said +25% while the number was 15%).
func _level_text(gun: String, new_level: int) -> String:
	return "+%d%% damage%s" % [int(round(rules.t("gun_level_damage") * 100.0)), _evolve_hint(gun, new_level)]


func _evolve_hint(gun: String, new_level: int) -> String:
	var evo: Dictionary = rules.evolution_of.get(gun, {})
	if evo.is_empty() or new_level < int(rules.t("gun_max_level")):
		return ""
	return " - evolves with %s" % _perk_row(evo["perk"]).get("name", evo["perk"])


func _perk_row(id: String) -> Dictionary:
	for row in rules.perks:
		if row["id"] == id:
			return row
	return {}


func _take_perk(id: String) -> void:
	for row in rules.perks:
		if row["id"] == id:
			player.apply_perk(row)
			_push_event(Events.Kind.PERK_TAKEN, {"perk": id, "stacks": player.perk_stacks[id], "level": level})
			return
	_log.error("levels", "unknown_perk", {"perk": id})


## Damage after the weapon-vs-enemy table: max(1, round(base * multiplier)).
## Sideways offset of gun `slot`'s muzzle: 0, then left, right, further left... (the view draws guns there too).
func gun_offset(slot: int) -> float:
	if slot == 0:
		return 0.0
	var step: float = rules.t("gun_slot_spacing") * ((slot + 1) / 2)
	return -step if slot % 2 == 1 else step


func effective_damage(base: int, weapon_id: String, enemy_id: String) -> int:
	return maxi(1, int(round(base * rules.multiplier(weapon_id, enemy_id))))


var _candidates: Array = []  ## [entry t, serial, enemy] for one bullet; reused to avoid per-bullet allocation
var _live: Array[Enemies.Enemy] = []  ## active enemies this step (reused)


static func _nearer(a: Array, b: Array) -> bool:
	return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1])


func _bullets_vs_enemies() -> void:
	var hit_r := rules.t("bullet_hit_radius")
	# Live enemies once per step, with each one's z/x extent this step (bench: this loop was 85% of the sim).
	_live.clear()
	for e in enemies.pool:
		if e.active:
			_live.append(e)
	for b in bullets.pool:
		if not b.active:
			continue
		_candidates.clear()
		var bz0 := minf(b.prev_z, b.z)
		var bz1 := maxf(b.prev_z, b.z)
		var bx0 := minf(b.prev_x, b.x)
		var bx1 := maxf(b.prev_x, b.x)
		for e in _live:
			# Exact reject: if this step's z (or x) ranges are further apart than the reach, the swept test is
			# false too (both move in straight lines over the step), so skipping changes no result.
			var reach: float = hit_r + e.radius
			if minf(e.prev_z, e.z) - reach > bz1 or maxf(e.prev_z, e.z) + reach < bz0:
				continue
			if minf(e.prev_x, e.x) - reach > bx1 or maxf(e.prev_x, e.x) + reach < bx0:
				continue
			if not e.active or b.hit.has(e.serial):
				continue
			var at := Collision.swept_entry(b.prev_x, b.prev_z, b.x, b.z, e.prev_x, e.prev_z, e.x, e.z, hit_r + e.radius)
			if at >= 0.0:
				_candidates.append([at, e.serial, e])
		if _candidates.size() > 1:
			_candidates.sort_custom(_nearer)  # path order; serial breaks ties so replays match
		for cand in _candidates:
			var e: Enemies.Enemy = cand[2]
			if not e.active:
				continue  # killed by this bullet's own splash a moment ago
			b.hit[e.serial] = true
			# Read before the hit: if it dies as a splitter, one of its runners may take over this pool slot.
			var hx := e.x
			var hz := e.z
			var hit_serial := e.serial
			var dmg := _crit(effective_damage(b.damage, b.weapon_id, e.type_id), e.x, e.z, e.type_id)
			damage_enemy(e, dmg, "bullet", b.weapon_id)
			if b.chain_arcs > 0:
				_chain(b, hit_serial, hx, hz)
			if b.splash_radius > 0.0:
				_splash(b, hx, hz, hit_serial)
			if bullets.spend(b):
				break


## One bullet hit, enemy or boss: rolls the crit chance and returns the damage to deal. The only place a crit
## is decided. It draws from the road's stream only when there is a crit chance.
func _crit(dmg: int, x: float, z: float, target: String) -> int:
	var chance := player.crit_chance()
	if chance <= 0.0 or rng.next_float() >= chance:
		return dmg
	var out := dmg * 2 if player.mods["crit_mult_add"] == 0.0 else int(round(dmg * (2.0 + player.mods["crit_mult_add"])))
	_push_event(Events.Kind.CRIT, {"x": x, "z": z, "amount": out, "enemy": target})
	return out


## Lightning: from the enemy just hit, arc to the nearest enemy not yet struck within chain_range, up to
## b.chain_arcs times. Jump n does max(chain_min, 1 - chain_falloff x n) of the shot's damage (16 Oct, Corne:
## 100% -> 60% -> 20%). first: the enemy hit directly (it may already be dead); hx/hz: where it was.
func _chain(b: Bullets.Bullet, first_serial: int, hx: float, hz: float) -> void:
	var struck := {first_serial: true}
	var fx := hx
	var fz := hz
	var r2 := rules.t("chain_range") * rules.t("chain_range")
	for jump in range(1, b.chain_arcs + 1):
		var best: Enemies.Enemy = null
		var best_d2 := INF
		for o in enemies.pool:
			if not o.active or struck.has(o.serial):
				continue
			var d2 := Collision.dist_sq(fx, fz, o.x, o.z)
			if d2 < r2 and (d2 < best_d2 or (d2 == best_d2 and o.serial < best.serial)):
				best = o
				best_d2 = d2
		if best == null:
			return
		struck[best.serial] = true
		var share := maxf(rules.t("chain_min"), 1.0 - rules.t("chain_falloff") * jump)
		var dmg := effective_damage(maxi(1, int(round(b.damage * share))), b.weapon_id, best.type_id)
		_push_event(Events.Kind.CHAIN_ARC, {"x": fx, "z": fz, "x2": best.x, "z2": best.z, "jump": jump, "amount": dmg})
		fx = best.x
		fz = best.z
		damage_enemy(best, dmg, "chain", b.weapon_id)


## Splash centred on the enemy that was hit: up to splash_max_victims others, half damage (min 1),
## weapon-vs-enemy table applied (plan D4; Babylon ignored it for splash).
## centre: the enemy that was hit directly (excluded, it already took the full hit); null for a detonation.
func _splash(b: Bullets.Bullet, cx: float, cz: float, centre_serial: int) -> void:
	_push_event(Events.Kind.EXPLOSION, {"x": cx, "z": cz, "radius": b.splash_radius, "weapon": b.weapon_id, "impact": centre_serial != NO_ENEMY})
	var r2 := b.splash_radius * b.splash_radius
	var base := maxi(1, b.damage / 2)
	# Nearest victims first (Fable review #3: pool-slot order picked who got splashed).
	var near: Array = []
	for other in enemies.pool:
		if not other.active or other.serial == centre_serial:
			continue
		var d2 := Collision.dist_sq(cx, cz, other.x, other.z)
		if d2 < r2:
			near.append([d2, other.serial, other])
	near.sort_custom(_nearer)
	var cap := int(rules.t("splash_max_victims"))
	for i in mini(cap, near.size()):
		var other: Enemies.Enemy = near[i][2]
		if other.serial != near[i][1]:
			continue  # an earlier victim's death put a new enemy in this pool slot: it was not in the blast
		damage_enemy(other, effective_damage(base, b.weapon_id, other.type_id), "splash", b.weapon_id)


func _boss_step(dt: float) -> void:
	boss.update(dt, player.x, player.z)
	var calls := boss.summons_due(dt, player.z)
	if calls > 0:
		var z := boss.z - rules.t("boss_radius") - 1.0
		var placed := enemies.summon(boss.row["summon_enemy"], calls, boss.x, z, 2.5, distance, _emit)
		_push_event(Events.Kind.BOSS_SUMMONED, {"boss": boss.row["id"], "x": boss.x, "z": z, "count": placed})
	if boss.shoot_due(dt, player.x, player.z):
		_push_event(Events.Kind.BOSS_SHOT, {"boss": boss.row["id"], "x": boss.x, "z": boss.z})
	for dmg in boss.update_shots(dt, player.prev_x, player.x, player.z):
		_hurt_player(dmg, "boss", boss.row["id"] + "_shot", boss.x)
	var reach := rules.t("bullet_hit_radius") + rules.t("boss_radius")
	for b in bullets.pool:
		if not b.active or b.hit.has(boss.serial):
			continue
		if not Collision.swept_hit(b.prev_x, b.prev_z, b.x, b.z, boss.prev_x, boss.prev_z, boss.x, boss.z, reach):
			continue
		b.hit[boss.serial] = true
		var dealt := _crit(b.damage, b.x, b.z, boss.row["id"])
		var defeated := boss.take_damage(dealt)
		_push_event(Events.Kind.BOSS_HIT, {"x": b.x, "z": b.z, "amount": dealt, "hp": boss.hp, "max_hp": boss.max_hp})
		bullets.spend(b)
		if defeated:
			_boss_defeated()
			return
	match boss.contact(player.x, player.z):
		1:
			var hit: int = boss.row["contact_damage"]
			if _hurt_player(hit, "boss", boss.row["id"], boss.x):
				_push_event(Events.Kind.BOSS_CONTACT, {"damage": hit})  # a dodged touch shows no hit
			boss.push_back()
		2:
			boss.wrap_around()
			_push_event(Events.Kind.BOSS_WRAPPED, {"wave": boss.wave})


## Every run gets an early pick-one pair of two different weapons (rolled with the sim rng, so replays match):
## with weapons at 33% of drops, 3 of Corne's 5 PC runs on 15 Oct ended still holding the pistol.
func _give_first_weapons() -> void:
	var guns: Array = []
	for row in rules.rewards:
		if row["kind"] == "weapon":
			guns.append(row["id"])
	if guns.size() < 2:
		first_weapon_given = true
		return
	var a: String = guns[rng.range_int(0, guns.size() - 1)]
	var b := a
	while b == a:
		b = guns[rng.range_int(0, guns.size() - 1)]
	if upgrades.spawn_pair(_emit, [a, b], int(rules.t("first_weapon_ice_hp"))):
		first_weapon_given = true


## True when the newest pickup or trap has moved at least drop_min_gap metres down the road, so a new one cannot
## land on top of it (Corne, 15 Oct: "they spawn all over, they on top of each other").
func _drop_lane_clear() -> bool:
	var limit := rules.t("enemy_spawn_distance") + rules.t("enemy_spawn_jitter") - rules.t("drop_min_gap")
	for u in upgrades.pool:
		if u.active and u.z > limit:
			return false
	for t in traps.pool:
		if t.active and t.z > limit:
			return false
	return true


## Debug and replay: fight the boss with bosses.tsv id `id` right now (as its first appearance). Returns false
## for an unknown id or when a boss is already on.
func start_boss_now(id: String) -> bool:
	if boss.active:
		return false
	for i in rules.bosses.size():
		if rules.bosses[i]["id"] == id:
			boss.wave = i  # _start_boss fights wave + 1, which is this row
			_start_boss()
			return true
	return false


func _start_boss() -> void:
	boss.activate(boss.wave + 1, enemies.growth(distance))
	_log.info("player", "power", {"wave": boss.wave, "distance": snappedf(distance, 0.1), "dps": snappedf(player.dps(damage_bonus()), 0.01),
		"enemy_hp": enemies.hp_at(1, distance), "boss_hp": boss.hp})
	enemies.pause_spawning()
	_push_event(Events.Kind.BOSS_STARTED, {"wave": boss.wave, "hp": boss.hp, "boss": boss.row["id"], "name": boss.row["name"]})


func _boss_defeated() -> void:
	var gain := int(rules.t("boss_score_per_wave")) * boss.wave
	score += gain
	enemies.resume_spawning(distance)
	_log.info("boss", "defeated", {"wave": boss.wave, "score_gain": gain, "distance": distance})
	_push_event(Events.Kind.BOSS_DEFEATED, {"wave": boss.wave, "x": boss.x, "z": boss.z, "score_gain": gain})
	bosses_beaten += 1
	var pay := int(rules.t("boss_scrap_base")) + int(rules.t("boss_scrap_per_wave")) * boss.wave
	if pay > 0:
		_bank(pay)
		_push_event(Events.Kind.SCRAP_COLLECTED, {"x": boss.x, "z": boss.z, "amount": pay, "total": scrap})
	shop_pending += 1  # opened when no card is waiting (step)
	if choices.is_empty():  # the boss's reward: pick one of three (was one random drop)
		_offer_loot()
	else:
		pending_loot += 1


## Ice stops any bullet, whatever its penetration (Babylon parity, plan D6).
func _bullets_vs_ice() -> void:
	var reach := rules.t("bullet_hit_radius") + rules.t("upgrade_radius")
	if upgrades.active_count() == 0:
		return  # most steps: no ice on the road, nothing to test
	for b in bullets.pool:
		if not b.active:
			continue
		for u in upgrades.pool:
			if not u.active or u.thawed:
				continue
			if not Collision.extents_overlap(b.prev_x, b.prev_z, b.x, b.z, u.prev_x, u.prev_z, u.x, u.z, reach):
				continue
			if not Collision.swept_hit(b.prev_x, b.prev_z, b.x, b.z, u.prev_x, u.prev_z, u.x, u.z, reach):
				continue
			var shattered := upgrades.hit_ice(u, b.damage)
			b.active = false
			if shattered:
				_log.info("upgrades", "shattered", {"serial": u.serial, "reward": u.reward_id})
				_push_event(Events.Kind.ICE_SHATTERED, {"serial": u.serial, "reward": u.reward_id, "x": u.x, "z": u.z})
				var other = upgrades.frozen_partner(u)
				if other != null:
					upgrades.lose(other, _emit)
			else:
				_push_event(Events.Kind.ICE_HIT, {"serial": u.serial, "x": u.x, "z": u.z, "amount": b.damage, "ice_hp": u.ice_hp})
			break


## A trap stops the bullet that hits it (like ice). Shot to 0 hp it is gone, harmlessly.
func _bullets_vs_traps() -> void:
	var reach := rules.t("bullet_hit_radius") + rules.t("upgrade_radius")
	var any := false
	for t in traps.pool:
		any = any or t.active
	if not any:
		return  # most steps: no trap on the road
	for b in bullets.pool:
		if not b.active:
			continue
		for t in traps.pool:
			if not t.active:
				continue
			if not Collision.extents_overlap(b.prev_x, b.prev_z, b.x, b.z, t.prev_x, t.prev_z, t.x, t.z, reach):
				continue
			if not Collision.swept_hit(b.prev_x, b.prev_z, b.x, b.z, t.prev_x, t.prev_z, t.x, t.z, reach):
				continue
			b.active = false
			if traps.hit(t, b.damage):
				_log.info("traps", "destroyed", {"serial": t.serial, "trap": t.trap_id})
				_push_event(Events.Kind.TRAP_DESTROYED, {"serial": t.serial, "trap": t.trap_id, "x": t.x, "z": t.z})
			else:
				_push_event(Events.Kind.TRAP_HIT, {"serial": t.serial, "x": t.x, "z": t.z, "amount": b.damage, "hp": t.hp})
			break


## Touching a trap sets off its debuff. Same reach as a pickup, but Magnet does not widen it: Magnet pulls
## rewards toward you, it should never pull traps into you.
func _trap_contact() -> void:
	for t in traps.pool:
		if not t.active:
			continue
		if absf(t.x - player.x) >= rules.t("pickup_dx") or absf(t.z - player.z) >= rules.t("pickup_dz"):
			continue
		t.active = false
		var row := traps.row_for(t.trap_id)
		player.apply_trap(row)
		_log.info("traps", "triggered", {"serial": t.serial, "trap": t.trap_id, "effect": row["effect"], "seconds": row["seconds"]})
		_push_event(Events.Kind.TRAP_TRIGGERED, {"serial": t.serial, "trap": t.trap_id, "effect": row["effect"],
			"seconds": row["seconds"], "x": t.x, "z": t.z})


func _pickups() -> void:
	for u in upgrades.pool:
		if not u.active or not u.thawed:
			continue
		var reach: float = 1.0 + player.mods["pickup_mult"]
		if absf(u.x - player.x) >= rules.t("pickup_dx") * reach or absf(u.z - player.z) >= rules.t("pickup_dz") * reach:
			continue
		u.active = false
		_apply_reward(u)
		_log.info("upgrades", "picked_up", {"serial": u.serial, "reward": u.reward_id})
		_push_event(Events.Kind.PICKUP, {"serial": u.serial, "reward": u.reward_id, "reward_kind": u.kind, "x": u.x, "z": u.z})


func _apply_reward(u: Upgrades.Upgrade) -> void:
	match u.kind:
		"weapon":
			_gun_changed(player.add_gun(u.reward_id))
		"tower":
			_deploy_tower(u.reward_id, player.x)
		"heal":
			player.heal(int(rules.t("heal_amount")))
		"armor":
			player.add_armor(int(rules.t("armor_amount")))
		"maxhp":
			player.add_max_hp(int(rules.t("maxhp_amount")))
		"frenzy":
			player.start_frenzy(rules.t("frenzy_seconds"))
		"speed":
			player.start_speed_buff(rules.t("speed_buff_seconds"))
		_:
			_log.error("upgrades", "unknown_kind", {"reward_kind": u.kind, "reward": u.reward_id})


## A tower for the player (a pickup, or the free one after a boss), with their tower-time stat.
func _deploy_tower(id: String, x: float) -> void:
	if towers.deploy(id, x, _emit, maxf(Player.MIN_FACTOR, 1.0 + player.mods["tower_duration_mult"])):
		towers_deployed += 1


func _enemies_vs_player() -> void:
	var reach_z := player.z + rules.t("enemy_hit_player_radius")
	var hits := 0
	var touched := 0
	var fuse := rules.t("bomber_fuse")
	var near_w := rules.t("near_miss_width")
	for e in enemies.pool:
		if e.active and e.row["behaviour"] == "bomber" and Collision.dist_sq(e.x, e.z, player.x, player.z) < fuse * fuse:
			e.active = false  # it blows up beside you: step out of the blast
			if _bomber_blast(e, true):
				hits += 1  # a blast that was dodged, or that missed, keeps the combo
			continue
		if not e.active or e.z > reach_z + e.radius:  # same reach + body as sideways (it was the bare reach)
			continue
		if e.z < player.z - rules.t("enemy_hit_player_radius") - e.radius:
			continue  # it has passed: an enemy behind the player cannot touch them any more
		var beside: float = absf(e.x - player.x) - (rules.t("enemy_hit_player_radius") + e.radius)
		if beside >= 0.0:
			# It is not touching. The step it crosses the player's line it either was a near miss or was not:
			# z only falls, so each enemy crosses once.
			if beside < near_w and e.prev_z >= player.z and e.z < player.z:
				_near_miss(e)
			continue
		e.active = false
		touched += 1
		if _hurt_player(enemies.hit_damage(1, distance), "enemy", e.type_id, e.x):
			hits += 1  # a dodged touch keeps the combo
	if hits > 0 and combo > 0:
		_push_event(Events.Kind.COMBO_BROKEN, {"combo": combo})
	if hits > 0:
		combo = 0
	if touched > 0 and player.mods["thorns"] > 0.0:
		_thorns()


## An enemy passed close beside the player without touching: score (times the combo, like a kill), and scrap
## with the graze stat.
func _near_miss(e: Enemies.Enemy) -> void:
	near_misses += 1
	var gain := int(rules.t("near_miss_score")) * maxi(1, combo)
	score += gain
	var banked := maxi(0, int(player.mods["graze_scrap"]))
	_bank(banked)
	_push_event(Events.Kind.NEAR_MISS, {"x": e.x, "z": e.z, "enemy": e.type_id, "score_gain": gain, "scrap": banked})


## by: the enemy type ("boss" for the boss); by_x: where it hit from; player_x: where the player stood.
## Returns false when nothing landed: the second wind's protection is running, or the hit was dodged.
func _hurt_player(amount: int, source: String, by: String, by_x: float) -> bool:
	if player.invuln_timer > 0.0:
		return false
	var dodge := minf(player.mods["dodge"], rules.t("dodge_max"))
	if dodge > 0.0 and luck_rng.next_float() < dodge:
		_push_event(Events.Kind.DODGED, {"x": player.x, "z": player.z, "by": by})
		return false
	var r := player.take_damage(amount)
	var fields := {"amount": amount, "absorbed": r["absorbed"], "hp": player.hp, "armor": player.armor, "source": source,
		"by": by, "by_x": by_x, "player_x": player.x, "weapon": player.weapon_id, "distance": distance}
	_log.info("player", "hurt", fields)
	_push_event(Events.Kind.PLAYER_HURT, fields.duplicate())
	return true


## ---- The pit stop ------------------------------------------------------------------------------------

## Opens the stop the last boss owes: interest on the scrap held, the stop's heal, then fresh offers.
func _open_shop() -> void:
	shop_pending -= 1
	shop_visits += 1
	shop_open = true
	shop_rerolls = 0
	shop_paid_rerolls = 0
	shop_free_rerolls = maxi(0, int(player.mods["reroll_free"]))
	var interest := 0
	if player.mods["interest"] > 0.0:
		interest = mini(int(rules.t("interest_max")), int(floor(scrap * player.mods["interest"] + 1e-9)))
		_bank(interest)
	var healed := 0
	if player.mods["heal_on_stop"] > 0.0:
		healed = _heal_player(int(player.mods["heal_on_stop"]), "stop")
	shop_interest = interest
	shop_healed = healed
	_roll_offers()
	_log.info("shop", "opened", {"stop": shop_visits, "scrap": scrap, "interest": interest, "healed": healed, "offers": _offer_ids()})
	_push_event(Events.Kind.SHOP_OPENED, {"wave": shop_visits, "scrap": scrap, "interest": interest, "healed": healed})


func _shop_input(input: Dictionary) -> void:
	var pick = input.get("pick", null)
	if typeof(pick) != TYPE_INT and typeof(pick) != TYPE_FLOAT:
		return  # waiting for the player; no time passes
	if typeof(pick) == TYPE_FLOAT and (is_nan(pick) or is_inf(pick)):
		return
	var i := int(pick)
	if i == PICK_LEAVE:
		_close_shop()
	elif i == PICK_REROLL:
		_reroll()
	elif i >= 0 and i < shop_offers.size():
		_buy(i)
	else:
		_log.warn("shop", "bad_pick", {"pick": i, "offers": shop_offers.size()})


## Back on the road. The free towers of the Engineer and the Service Contract go up here, one kind after the
## other in towers.tsv order (no roll), so they are standing when the next enemies arrive.
func _close_shop() -> void:
	shop_open = false
	shop_offers.clear()
	var free := maxi(0, int(player.mods["tower_per_boss"]))
	var ids: Array = rules.towers.keys()
	var half: float = rules.t("road_width") / 2.0 - rules.t("player_road_margin")
	for k in free:
		var id: String = ids[(shop_visits - 1 + k) % ids.size()]
		# The whole row is moved onto the road, not each tower clamped: at the edge two would share one spot.
		var gap := minf(FREE_TOWER_SPACING, 2.0 * half / maxf(1.0, free - 1.0))
		var span := gap * (free - 1)
		var centre := clampf(player.x, -half + span / 2.0, half - span / 2.0)
		_deploy_tower(id, centre + (k - (free - 1) / 2.0) * gap)
	_log.info("shop", "closed", {"stop": shop_visits, "scrap": scrap, "items": player.items})
	_push_event(Events.Kind.SHOP_CLOSED, {"wave": shop_visits, "scrap": scrap})


## Metres between two free towers placed at one stop.
const FREE_TOWER_SPACING := 3.0


## What the next reroll costs: nothing while a free one is left, else dearer with every paid one at this stop.
func reroll_cost() -> int:
	if shop_free_rerolls > 0:
		return 0
	return maxi(1, ceili((rules.t("shop_reroll_base") + rules.t("shop_reroll_step") * shop_paid_rerolls) * _price_growth() - 1e-9))


func can_reroll() -> bool:
	return shop_open and scrap >= reroll_cost()


func _reroll() -> void:
	if not can_reroll():
		return
	var cost := reroll_cost()
	if shop_free_rerolls > 0:
		shop_free_rerolls -= 1
	else:
		shop_paid_rerolls += 1
	_spend(cost)
	shop_rerolls += 1
	_roll_offers()
	_log.info("shop", "rerolled", {"stop": shop_visits, "cost": cost, "offers": _offer_ids()})
	_push_event(Events.Kind.SHOP_REROLLED, {"cost": cost, "rerolls": shop_rerolls})


func _spend(amount: int) -> void:
	scrap -= amount
	scrap_spent += amount


## True when offer i can be bought now: not sold, the scrap is there, and it still fits (an item below its max
## count; a gun that can still level, or a free slot for a new one).
func can_buy(i: int) -> bool:
	if not shop_open or i < 0 or i >= shop_offers.size():
		return false
	var o: Dictionary = shop_offers[i]
	if bool(o["sold"]) or int(o["price"]) > scrap:
		return false
	return why_not(i) == ""


## Why offer i cannot be bought whatever scrap is held ("" = nothing stands in the way). The card shows it, so
## no purchase is ever a surprise: the item would do nothing, or would cost more than its card says.
func why_not(i: int) -> String:
	var o: Dictionary = shop_offers[i]
	if o["kind"] == "gun":
		if _gun_offer_fits(o["id"]):
			return ""
		return "Already at its top level" if _holds_gun(o["id"]) else "No gun slot free"
	var row: Dictionary = rules.item_by_id[o["id"]]
	if int(player.items.get(row["id"], 0)) >= int(row["max"]):
		return "You hold the most there is"
	var only_armour := true
	for pair in Rules.stat_pairs(row):
		if pair[0] == "max_hp_add" and player.max_hp + int(pair[1]) < 1:
			return "Needs more max HP than you have"
		if pair[0] == "gun_slots_add" and player.gun_slots() + int(pair[1]) < 1:
			return "You have no gun slot to give up"
		if pair[0] != "armor_add":
			only_armour = false
	if only_armour and player.armor >= int(rules.t("armor_max")):
		return "Armour is full"
	return ""


## True while the stat an item is bought for has something to act on. An item that fails this is not put on
## the shelf (bigger crits with no crit chance, bigger blasts with nothing that blasts).
func _item_useful(row: Dictionary) -> bool:
	match str(row["stat1"]):
		"crit_mult_add":
			return player.crit_chance() > 0.0
		"splash_mult":
			if player.mods["volatile"] > 0.0:
				return true
			for g in player.guns:
				if float(rules.weapons[g.id]["splash_radius"]) > 0.0:
					return true
			return false
	return true


func _gun_offer_fits(id: String) -> bool:
	for g in player.guns:
		if g.id == id or rules.base_of.get(g.id, "") == id:
			return g.level < int(rules.t("gun_max_level"))
	return player.guns.size() < player.gun_slots()


func _buy(i: int) -> void:
	if not can_buy(i):
		return
	var o: Dictionary = shop_offers[i]
	var price := int(o["price"])
	_spend(price)
	o["sold"] = true
	items_bought += 1
	var bought_name := ""
	var rarity := ""
	if o["kind"] == "gun":
		bought_name = rules.weapons[o["id"]]["name"]
		_gun_changed(player.add_gun(o["id"]))
	else:
		var row: Dictionary = rules.item_by_id[o["id"]]
		bought_name = row["name"]
		rarity = row["rarity"]
		player.add_item(row)
	_reprice()  # a discount just bought lowers what is still on the shelf
	_log.info("shop", "bought", {"stop": shop_visits, "kind": o["kind"], "id": o["id"], "price": price, "scrap": scrap})
	_push_event(Events.Kind.ITEM_BOUGHT, {"item_kind": o["kind"], "id": o["id"], "name": bought_name, "price": price, "rarity": rarity})


## Prices rise with every stop (income rises with the waves) and fall with the discount stat (capped; a
## negative discount is a surcharge). Never below 1.
func _price_growth() -> float:
	return 1.0 + rules.t("shop_price_growth") * maxi(0, shop_visits - 1)


func _price(base: float) -> int:
	var discount := minf(player.mods["shop_discount"], rules.t("shop_discount_max"))
	return maxi(1, ceili(base * _price_growth() * (1.0 - discount) - 1e-9))


func _reprice() -> void:
	for o in shop_offers:
		o["price"] = _price(float(o["base"]))


func _offer_ids() -> String:
	var ids := PackedStringArray()
	for o in shop_offers:
		ids.append(String(o["id"]))
	return ",".join(ids)


## Fills the shelf: shop_slots offers, no id twice. Each is a gun with shop_gun_chance (when a gun offer is
## possible), else an item. Everything here draws from shop_rng, never from the road's stream.
func _roll_offers() -> void:
	shop_offers.clear()
	var taken := {}
	for slot in int(rules.t("shop_slots")):
		var offer := {}
		if shop_rng.next_float() < rules.t("shop_gun_chance"):
			offer = _roll_gun(taken)
		if offer.is_empty():
			offer = _roll_item(taken)
		if offer.is_empty():
			continue  # nothing left to sell in this slot
		taken[offer["id"]] = true
		shop_offers.append(offer)
	_reprice()


## A gun offer: one more level for a gun held below max, or (with a slot free) a gun not held.
func _roll_gun(taken: Dictionary) -> Dictionary:
	var ids: Array[String] = []
	for g in player.guns:
		var base: String = rules.base_of.get(g.id, g.id)
		if g.level < int(rules.t("gun_max_level")) and not taken.has(base):
			ids.append(base)
	if player.guns.size() < player.gun_slots():
		for row in rules.rewards:
			if row["kind"] == "weapon" and not _holds_gun(row["id"]) and not taken.has(row["id"]):
				ids.append(row["id"])
	if ids.is_empty():
		return {}
	var id: String = ids[shop_rng.range_int(0, ids.size() - 1)]
	# A level for a gun held is worth less than a whole new gun, and is priced so.
	var base := rules.t("shop_gun_level_price") if _holds_gun(id) else rules.t("shop_gun_price")
	return {"kind": "gun", "id": id, "base": base, "price": 0, "sold": false}


## How likely each tier of rarities.tsv is at this stop (0 = not on offer yet). Luck multiplies every tier but
## the first.
func rarity_weights() -> Array[float]:
	var out: Array[float] = []
	var luck := maxf(0.0, 1.0 + player.mods["luck"])
	for i in rules.rarities.size():
		var r: Dictionary = rules.rarities[i]
		var w := 0.0
		if shop_visits >= int(r["first_wave"]):
			w = minf(float(r["weight_max"]), float(r["weight"]) + float(r["weight_per_wave"]) * (shop_visits - int(r["first_wave"])))
			if i > 0:
				w *= luck
		out.append(w)
	return out


## An item offer: roll a tier, then an item of it the player can still hold. A tier with nothing left hands
## the slot to the nearest tier that is on offer at this stop (lower first); none left = no offer.
func _roll_item(taken: Dictionary) -> Dictionary:
	var weights := rarity_weights()
	var total := 0.0
	var tier := 0
	for i in weights.size():
		total += weights[i]
		if weights[i] > 0.0:
			tier = i  # if the roll lands exactly on the total, the last tier on offer takes it
	var roll := shop_rng.next_float() * total
	for i in weights.size():
		roll -= weights[i]
		if roll < 0.0:
			tier = i
			break
	var order: Array[int] = [tier]
	for d in range(1, weights.size()):
		if tier - d >= 0:
			order.append(tier - d)
	for d in range(1, weights.size()):
		if tier + d < weights.size():
			order.append(tier + d)
	for t in order:
		if weights[t] <= 0.0:
			continue
		var tier_id: String = rules.rarities[t]["id"]
		var pool: Array[Dictionary] = []
		for row in rules.items:
			if row["rarity"] == tier_id and int(player.items.get(row["id"], 0)) < int(row["max"]) and not taken.has(row["id"]) \
					and _item_useful(row):
				pool.append(row)
		if pool.is_empty():
			continue
		var item: Dictionary = pool[shop_rng.range_int(0, pool.size() - 1)]
		return {"kind": "item", "id": item["id"], "base": float(rules.rarities[t]["price"]) * float(item["price_mult"]), "price": 0, "sold": false}
	return {}


## What offer i shows: {kind, id, name, lines, lines_good (one bool per line: true = it helps, false = it is the
## price), price, sold, affordable (the scrap is there), can_buy, why_not ("" or the reason it cannot be bought
## at any price, see why_not()), owned, max, rarity (index in rarities.tsv; -1 for a gun), rarity_id,
## rarity_name, color ("" for a gun: the screen has its own gun colour)}.
## For a gun, owned and max are its level and the top level.
func offer_card(i: int) -> Dictionary:
	var o: Dictionary = shop_offers[i]
	var card := {"kind": o["kind"], "id": o["id"], "name": "", "lines": PackedStringArray(), "lines_good": [true],
		"price": int(o["price"]), "sold": bool(o["sold"]), "affordable": int(o["price"]) <= scrap, "can_buy": can_buy(i),
		"why_not": "" if bool(o["sold"]) else why_not(i),
		"owned": 0, "max": 0, "rarity": -1, "rarity_id": "", "rarity_name": "Gun", "color": ""}
	if o["kind"] == "gun":
		var id: String = o["id"]
		var gun_name := String(rules.weapons[id]["name"])
		var lv := 0
		for g in player.guns:
			if g.id == id or rules.base_of.get(g.id, "") == id:
				lv = g.level
		card["owned"] = lv
		card["max"] = int(rules.t("gun_max_level"))
		if lv > 0 and lv < int(rules.t("gun_max_level")):
			card["name"] = "%s LV %d" % [gun_name, lv + 1]
			card["lines"] = PackedStringArray([_level_text(id, lv + 1)])
		elif lv > 0:
			card["name"] = gun_name
			card["lines"] = PackedStringArray(["A level 5 gun can only evolve"])
		else:
			card["name"] = "NEW: " + gun_name
			card["lines"] = PackedStringArray(["Carry it alongside your guns"])
		return card
	var row: Dictionary = rules.item_by_id[o["id"]]
	var tier: Dictionary = rules.rarity_by_id[row["rarity"]]
	card["name"] = row["name"]
	card["lines"] = Rules.item_lines(row)
	card["lines_good"] = Rules.item_lines_good(row)
	card["owned"] = int(player.items.get(row["id"], 0))
	card["max"] = int(row["max"])
	card["rarity"] = rules.rarities.find(tier)
	card["rarity_id"] = tier["id"]
	card["rarity_name"] = tier["name"]
	card["color"] = tier["color"]
	return card


## The build as the player reads it: one row {stat, text, good} for every modifier that is not zero, in
## Rules.PERK_STATS order. good = it helps the player (green), else it is a price paid (red).
func stat_sheet() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for stat in Rules.PERK_STATS:
		var v: float = player.mods[stat]
		match stat:
			"armor_add":
				continue  # armour is spent as it is hit: the HUD shows what is left, a total bought would mislead
			"revive":
				v = player.revives_left()  # a second wind that was used is gone
		if absf(v) < 1e-9:
			continue
		out.append({"stat": stat, "text": Rules.stat_text(stat, v), "good": Rules.stat_good(stat, v)})
	return out


## What the run came to, for the end screen and the saved profile (scripts/meta/profile.gd).
func run_summary() -> Dictionary:
	return {"character": character, "distance": distance, "score": score, "kills": kills, "bosses": bosses_beaten,
		"scrap_collected": scrap_collected, "scrap_peak": scrap_peak, "items_bought": items_bought,
		"evolutions": evolutions, "towers_deployed": towers_deployed, "best_gun_level": best_gun_level,
		"near_misses": near_misses}


func _game_over() -> void:
	over = true
	_log.info("sim", "game_over", {
		"score": score, "distance": distance, "kills": kills, "ticks": tick,
		"bullet_pool_full": bullets.exhausted_count, "enemy_pool_full": enemies.exhausted_count,
		"tower_pool_full": towers.exhausted_count, "upgrade_pool_full": upgrades.exhausted_count, "trap_pool_full": traps.exhausted_count,
	})
	_push_event(Events.Kind.GAME_OVER, {"score": score, "distance": distance, "kills": kills})


func _push_event(kind: int, fields: Dictionary) -> void:
	assert(not fields.has("kind"), "event field kind is reserved for the event type")  # constant message: no per-event string
	fields["kind"] = kind
	events.append(fields)


static func _axis(v: Variant) -> float:
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		return 0.0
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return 0.0
	return snappedf(clampf(f, -1.0, 1.0), INPUT_GRID)


## Drag target: a finite number, else NaN (= not dragging). Rounded like every input (see INPUT_GRID).
static func _target(v: Variant) -> float:
	if typeof(v) != TYPE_FLOAT and typeof(v) != TYPE_INT:
		return NAN
	var f := float(v)
	return NAN if is_inf(f) or is_nan(f) else snappedf(f, INPUT_GRID)


## Inputs are rounded to 1/4096: such values have short exact decimal forms, so a recorded run survives JSON
## exactly. Unrounded, -0.19641278469132342 came back as ...345 and a replay diverged at tick 96.
const INPUT_GRID := 1.0 / 4096.0


## The input exactly as the sim will use it; record this, not the raw controller value.
## "pick" is kept only while the sim waits for one (choosing = sim.waiting(): a card or the pit stop is open).
## A pick is an action, not a held state: the recorder writes every input that carries one, and a replay
## applies each exactly once, in order.
static func quantize_input(inp: Dictionary, choosing := false) -> Dictionary:
	var out := {}
	if choosing and (typeof(inp.get("pick")) == TYPE_INT or typeof(inp.get("pick")) == TYPE_FLOAT):
		out["pick"] = int(inp["pick"])
	if inp.has("move"):
		out["move"] = _axis(inp["move"])
	if inp.has("target_x") and not is_nan(_target(inp["target_x"])):
		out["target_x"] = _target(inp["target_x"])
	return out


## Everything that affects future steps, hashed. Equal hashes = equal games.
func state_hash() -> int:
	var parts: Array = [tick, distance, score, kills, combo, over, first_weapon_given, rng.state(),
		player.x, player.vx, player.hp, player.max_hp, player.armor, player.weapon_id,
		player.frenzy_timer, player.speed_timer, player.trap_left,
		enemies.spawn_timer, enemies.spawn_interval, enemies.spawning_paused]
	for g in player.guns:
		parts.append_array([g.id, g.level, g.fire_timer, g.damage_carry])
	for e in enemies.pool:
		if e.active:
			parts.append_array([e.serial, e.type_id, e.elite, e.x, e.z, e.hp, e.shield_hp, e.heal_timer, e.target_x, e.lane_timer, e.slow_mult, e.burning, e.burn_timer, e.poison_timer, e.poison_tick_timer, e.burn_damage, e.poison_damage])
	for b in bullets.pool:
		if b.active:
			parts.append_array([b.serial, b.x, b.z, b.vx, b.vz, b.start_z, b.damage, b.penetration, b.splash_radius,
				b.max_range, b.weapon_id, b.detonates, b.hit.keys()])
	for u in upgrades.pool:
		if u.active:
			parts.append_array([u.serial, u.reward_id, u.x, u.z, u.ice_hp, u.thawed, u.phase, u.centre_x, u.partner])
	for t in traps.pool:
		if t.active:
			parts.append_array([t.serial, t.trap_id, t.x, t.z, t.hp, t.phase, t.centre_x])
	for t in towers.pool:
		if t.active:
			parts.append_array([t.serial, t.type_id, t.x, t.time_left])
	parts.append_array([boss.active, boss.wave, boss.hp, boss.max_hp, boss.x, boss.z, boss.speed, enemies.manual_interval,
		boss.row.get("id", ""), boss.phase, boss.summon_timer, boss.shoot_timer, boss.hold_left, boss.strafe_centre])
	for sh in boss.shots:
		if sh.active:
			parts.append_array([sh.x, sh.z, sh.vx, sh.vz, sh.damage])
	parts.append_array([xp, level, choices, pending_levels, choice_kind, pending_loot, player.perk_stacks, player.mods])
	# Pit Stop update: the runner, the money, the shop, the items, and the counters the profile is fed from.
	parts.append_array([character, scrap, scrap_start, scrap_collected, scrap_dropped, scrap_picked, scrap_missed,
		scrap_spent, scrap_peak, _scrap_carry, _xp_carry, shop_open, shop_pending, shop_visits, shop_rerolls,
		shop_paid_rerolls, shop_free_rerolls, shop_interest, shop_healed, shop_rng.state(), luck_rng.state(), bosses_beaten, items_bought, evolutions,
		towers_deployed, near_misses, best_gun_level, player.items, player.revives_used, player.invuln_timer,
		player.regen_carry, enemies.wave_add])
	for o in shop_offers:
		parts.append_array([o["kind"], o["id"], o["base"], o["price"], o["sold"]])
	for d in drops.pool:
		if d.active:
			parts.append_array([d.serial, d.x, d.z, d.value])
	return hash(parts)

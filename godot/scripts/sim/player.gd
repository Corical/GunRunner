extends RefCounted
## The player: lateral position, health, armour, guns and timed buffs. Source: src/entities/Player.ts.
## Guns (16 Oct, plan 2026-10-16-gun-loadout): up to gun_slots guns, all firing on their own timers; a gun you
## already hold levels up instead of replacing anything; a new gun with every slot full replaces the weakest.

const GLog = preload("res://scripts/log/logger.gd")
const Rules = preload("res://scripts/sim/rules.gd")

var x := 0.0
## x at the start of the current step, so the view can draw smoothly between steps.
var prev_x := 0.0
## Sideways speed (units/s); the view leans the player by it.
var vx := 0.0
var z := 0.0
var hp := 0
var max_hp := 0
var armor := 0


class Gun:
	extends RefCounted
	var id := ""
	var level := 1
	var fire_timer := 0.0
	var damage_carry := 0.0  ## fraction of a damage point owed to its next shot (shot_damage)


var guns: Array[Gun] = []
## The gun in your hand: the one last added or levelled (the view draws it; the others float at the shoulders).
var weapon_id := Rules.DEFAULT_WEAPON
## Over every gun: reading gives the first gun's, writing sets all (tests switch firing off with -1e9).
var fire_timer: float:
	get:
		return guns[0].fire_timer if not guns.is_empty() else 0.0
	set(v):
		for g in guns:
			g.fire_timer = v
var damage_carry: float:
	get:
		return guns[0].damage_carry if not guns.is_empty() else 0.0
	set(v):
		for g in guns:
			g.damage_carry = v
var frenzy_timer := 0.0
var speed_timer := 0.0
var trap_left := {}  ## trap id -> seconds its effect still runs (traps.tsv); insertion-ordered, so deterministic
## Level-up perk modifiers, all start at 0 (Rules.PERK_STATS); perk id -> stacks taken.
var mods := {}
var perk_stacks := {}
## Pit stop items held: item id -> copies, in the order first bought (items.tsv; the sim's shop adds them).
var items := {}
## Second winds already spent this run; mods["revive"] counts the ones bought.
var revives_used := 0
## Seconds nothing can hurt the player (after a second wind).
var invuln_timer := 0.0
## Fraction of a healed HP the regen stat has built up.
var regen_carry := 0.0

var _rules: Rules
var _log: GLog
var _half_road := 0.0


func _init(rules: Rules, logger: GLog) -> void:
	_rules = rules
	_log = logger
	_half_road = rules.t("road_width") / 2.0 - rules.t("player_road_margin")
	for stat in Rules.PERK_STATS:
		mods[stat] = 0.0
	x = 0.0
	z = rules.t("player_z")
	hp = int(rules.t("initial_hp"))
	max_hp = hp
	guns.append(_new_gun(Rules.DEFAULT_WEAPON))


## Steering, with acceleration so movement eases in and out (Babylon went 0 -> full speed in one frame).
## Keys: axis in [-1, 1] sets the wanted speed. Drag: target_x (NaN = not dragging) sets a point to move to;
## wanted speed is proportional to the distance, so it slows as it arrives and does not overshoot.
func move(axis: float, target_x: float, dt: float) -> void:
	var wanted := 0.0
	if not is_nan(target_x):
		var max_drag: float = _rules.t("player_drag_max_speed") * (1.0 + mods["move_speed_mult"])
		wanted = clampf((clampf(target_x, -_half_road, _half_road) - x) * _rules.t("player_drag_gain"), -max_drag, max_drag)
	else:
		wanted = axis * _rules.t("player_move_speed") * (1.0 + mods["move_speed_mult"])
	var dragging := not is_nan(target_x)
	if dragging and signf(wanted) == signf(vx) and absf(wanted) < absf(vx):
		# Dragging: speeding up is limited by acceleration, slowing down is not. Wanted speed shrinks with the
		# distance, so the player closes in exponentially and can never overshoot the finger.
		vx = wanted
	elif dragging and wanted == 0.0:
		vx = 0.0
	else:
		vx = move_toward(vx, wanted, _rules.t("player_accel") * dt)
	if dragging:
		# Never step past the target in one step; when within 0.0001 just sit on it (an exponential approach
		# otherwise never quite arrives and leaves a tiny speed forever).
		var to_target := clampf(target_x, -_half_road, _half_road) - x
		if absf(to_target) < 1e-4:
			x += to_target
			vx = 0.0
			return
		if absf(vx * dt) > absf(to_target) and signf(vx) == signf(to_target):
			vx = to_target / dt
	x += vx * dt
	if x <= -_half_road or x >= _half_road:
		x = clampf(x, -_half_road, _half_road)
		vx = 0.0


func update_timers(dt: float) -> void:
	for g in guns:
		g.fire_timer += dt
	if frenzy_timer > 0.0:
		frenzy_timer -= dt
	if speed_timer > 0.0:
		speed_timer -= dt
	if invuln_timer > 0.0:
		invuln_timer -= dt
	if not trap_left.is_empty():
		for id in trap_left.keys():
			trap_left[id] -= dt
			if trap_left[id] <= 0.0:
				trap_left.erase(id)


func weapon() -> Dictionary:
	return _rules.weapons[weapon_id]


## Fires gun number slot when its timer has reached the interval. What the timer ran past the interval is kept
## for the next shot (at most one step of it), so over time a gun fires at exactly its rate and every percent
## of fire rate counts. (Until 27 Dec 2026 the timer went back to 0: rates were rounded to whole steps, and +6%
## fire rate did nothing at all for four guns.)
func try_fire(slot := 0) -> bool:
	var g := guns[slot]
	var rate: float = _rules.weapons[g.id]["fire_rate"]
	if speed_timer > 0.0:
		rate *= _rules.t("speed_buff_rate_mult")
	rate *= fire_rate_factor()
	for id in trap_left:
		var row: Dictionary = _rules.trap_by_id[id]
		if row["effect"] == "fire_rate_mult":
			rate *= row["amount"]
	var interval := 1.0 / rate
	if g.fire_timer >= interval - FIRE_EPSILON:
		g.fire_timer = clampf(g.fire_timer - interval, 0.0, FIRE_CARRY_MAX)
		return true
	return false


## Sixty steps of 1/60 add up to a hair under one second: without this a 2-a-second gun fired every 31 steps.
const FIRE_EPSILON := 1e-9
## The most time a shot may hand on to the next one: one step. More would let a gun that was held back (a
## jammer trap wearing off) fire a burst to catch up.
const FIRE_CARRY_MAX := 1.0 / 60.0


## Lasting fire-rate multiplier: perks and items, plus the Adrenal Pump's bonus for every HP missing.
## Never below MIN_FACTOR, however many items with a price in fire rate are stacked.
func fire_rate_factor() -> float:
	var f: float = 1.0 + mods["fire_rate_mult"]
	if mods["low_hp_fire_rate"] != 0.0 and hp < max_hp:
		f += mods["low_hp_fire_rate"] * (max_hp - hp)
	return maxf(MIN_FACTOR, f)


## Lasting damage multiplier from perks and items (bonus: the sim's combo and scrap bonuses, see sim.damage_bonus).
func damage_factor(bonus := 1.0) -> float:
	return maxf(MIN_FACTOR, 1.0 + mods["damage_mult"]) * bonus


## Lowest a stacked multiplier may fall to (items trade one stat for another; none may reach zero).
const MIN_FACTOR := 0.2


## bonus: a multiplier decided by the sim this step (combo and scrap bonuses); 1.0 = none.
func shot_damage(slot := 0, bonus := 1.0) -> int:
	var g := guns[slot]
	var dmg: float = float(_rules.weapons[g.id]["damage"]) * damage_factor(bonus) * level_mult(g.level)
	if frenzy_timer > 0.0:
		dmg *= _rules.t("frenzy_damage_mult")
	# Was ceil: one +8% pick made every 1-damage gun do 2 (2x) and stacks 2-5 did nothing (16 Oct critique).
	# Whole points per shot, the fraction carried: +8% on a pistol = a 2 every ~12th shot, 1.08 on average.
	var total := dmg + g.damage_carry
	var out := int(floor(total + 1e-9))
	g.damage_carry = total - out
	return out


func level_mult(level: int) -> float:
	return 1.0 + _rules.t("gun_level_damage") * (level - 1)


## How strong a gun is, for choosing which one a new gun replaces: single-target damage per second x level.
func gun_power(g: Gun) -> float:
	var w: Dictionary = _rules.weapons[g.id]
	return float(w["damage"]) * float(w["bullet_count"]) * float(w["fire_rate"]) * level_mult(g.level)


## Single-target damage per second of the whole loadout with every lasting modifier (perks, levels, crit), timed
## buffs (frenzy, speed) left out. A yardstick for enemy hp, logged at each boss; splash and chains not counted.
## bonus: the sim's combo and scrap bonuses at this moment (sim.damage_bonus()); 1.0 = none.
func dps(bonus := 1.0) -> float:
	var total := 0.0
	var rate_mult := fire_rate_factor()
	for g in guns:
		var w: Dictionary = _rules.weapons[g.id]
		var bullets := float(w["bullet_count"]) + int(mods["extra_bullets"])
		total += float(w["damage"]) * damage_factor(bonus) * level_mult(g.level) * bullets \
			* float(w["fire_rate"]) * rate_mult
	return total * (1.0 + crit_chance() * (1.0 + mods["crit_mult_add"]))


## Picks up the gun with this id. Returns {action: levelled|maxed|added|replaced, slot, gun, level, replaced}.
## (evolve() returns action evolved, replaced = the base gun.)
func add_gun(id: String) -> Dictionary:
	for i in guns.size():
		if guns[i].id == id or _rules.base_of.get(guns[i].id, "") == id:  # its evolved form counts as holding it
			weapon_id = id
			if guns[i].level >= int(_rules.t("gun_max_level")):
				return _gun_result("maxed", i, "")
			guns[i].level += 1
			return _gun_result("levelled", i, "")
	if guns.size() < gun_slots():
		guns.append(_new_gun(id))
		weapon_id = id
		return _gun_result("added", guns.size() - 1, "")
	var weakest := weakest_gun()
	var old := guns[weakest].id
	guns[weakest] = _new_gun(id)
	weapon_id = id
	return _gun_result("replaced", weakest, old)


## Slot of the gun a new gun would replace when every slot is taken: the one with the least gun_power.
func weakest_gun() -> int:
	var weakest := 0
	for i in range(1, guns.size()):
		if gun_power(guns[i]) < gun_power(guns[weakest]):
			weakest = i
	return weakest


## Guns that may evolve now: at gun_max_level, with a stack of their perk. Slot order.
func evolvable() -> Array[int]:
	var out: Array[int] = []
	for i in guns.size():
		var row: Dictionary = _rules.evolution_of.get(guns[i].id, {})
		if not row.is_empty() and guns[i].level >= int(_rules.t("gun_max_level")) and perk_stacks.get(row["perk"], 0) > 0:
			out.append(i)
	return out


func evolve(slot: int) -> Dictionary:
	var row: Dictionary = _rules.evolution_of[guns[slot].id]
	var old := guns[slot].id
	guns[slot].id = row["id"]
	weapon_id = row["id"]
	return _gun_result("evolved", slot, old)


func _gun_result(action: String, slot: int, replaced: String) -> Dictionary:
	var r := {"action": action, "slot": slot, "gun": guns[slot].id, "level": guns[slot].level, "replaced": replaced}
	_log.info("player", "gun", r)
	return r


func _new_gun(id: String) -> Gun:
	var g := Gun.new()
	g.id = id
	return g


## Armour absorbs first. Returns {"absorbed": int, "taken": int}.
func take_damage(amount: int) -> Dictionary:
	var absorbed := mini(armor, amount)
	armor -= absorbed
	var taken := amount - absorbed
	hp = maxi(0, hp - taken)
	return {"absorbed": absorbed, "taken": taken}


func heal(amount: int) -> void:
	hp = mini(max_hp, hp + amount)


## Armour is capped at armor_max (the 18 km run of 16 Oct banked 61 free hits).
func add_armor(amount: int) -> void:
	armor = clampi(armor + amount, 0, int(_rules.t("armor_max")))


## Takes one stack of a perk (row from perks.tsv). Immediate effects (hp, armour) happen here.
func apply_perk(row: Dictionary) -> void:
	var stat: String = row["stat"]
	perk_stacks[row["id"]] = perk_stacks.get(row["id"], 0) + 1
	add_stat(stat, float(row["amount"]))
	if row.get("cost_stat", "-") != "-":  # the price of a risk perk (Glass Cannon: -2 max HP)
		add_stat(row["cost_stat"], float(row["cost_amount"]))
	_log.info("player", "perk", {"perk": row["id"], "stacks": perk_stacks[row["id"]], "stat": stat, "total": mods[stat]})


## Adds to one modifier (Rules.PERK_STATS): a perk, an item or the runner's own. Max HP and armour act at once.
func add_stat(stat: String, amount: float) -> void:
	mods[stat] += amount
	match stat:
		"max_hp_add":
			max_hp = maxi(1, max_hp + int(amount))
			hp = clampi(hp + maxi(0, int(amount)), 1 if hp > 0 else 0, max_hp)
		"armor_add":
			add_armor(int(amount))


## Takes one copy of a pit stop item (items.tsv row): every stat column is added once.
func add_item(row: Dictionary) -> void:
	items[row["id"]] = int(items.get(row["id"], 0)) + 1
	for pair in Rules.stat_pairs(row):
		add_stat(pair[0], pair[1])
	_log.info("player", "item", {"item": row["id"], "copies": items[row["id"]]})


## Guns the player can carry: tuning gun_slots plus what items and the runner add; never fewer than 1.
func gun_slots() -> int:
	return maxi(1, int(_rules.t("gun_slots")) + int(mods["gun_slots_add"]))


## Second winds still unspent.
func revives_left() -> int:
	return maxi(0, int(mods["revive"]) - revives_used)


## A second wind catches a killing blow: back on half HP, and nothing can hurt for `seconds`.
func revive(seconds: float) -> void:
	revives_used += 1
	hp = maxi(1, int(ceil(max_hp / 2.0)))
	invuln_timer = seconds


## The max-HP pickup's cap; Vitality perks raise it, items with a price in max HP lower it. Never below 1.
func max_hp_cap() -> int:
	return maxi(1, int(_rules.t("max_hp")) + int(mods["max_hp_add"]))


## The +MAX HP pickup. It can only help: a player already above the cap keeps what they have.
func add_max_hp(amount: int) -> void:
	max_hp = maxi(max_hp, mini(max_hp_cap(), max_hp + amount))
	hp = clampi(hp + amount, hp, max_hp)


## Holds only this gun, at level 1 (debug --weapon, replays, bench, tests).
func set_weapon(id: String) -> void:
	guns.clear()
	guns.append(_new_gun(id))
	weapon_id = id
	_log.info("player", "weapon", {"weapon": id})


## A trap's effect (traps.tsv row). Touching the same trap kind again restarts its timer, it does not stack.
func apply_trap(row: Dictionary) -> void:
	trap_left[row["id"]] = row["seconds"]


## Crit chance after debuffs (Jinx trap = 0).
func crit_chance() -> float:
	for id in trap_left:
		if _rules.trap_by_id[id]["effect"] == "no_crit":
			return 0.0
	return mods["crit_chance"]


func start_frenzy(seconds: float) -> void:
	frenzy_timer = seconds


func start_speed_buff(seconds: float) -> void:
	speed_timer = seconds


func alive() -> bool:
	return hp > 0

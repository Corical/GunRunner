extends "res://tests/pit_case.gd"
## What the stats of items do on the road, each pushed past its limit: dodge, regen, lifesteal, second wind, thorns,
## volatile kills, more enemies, near misses, and the bonuses that read the combo and the scrap.

const Bot = preload("res://scripts/batch/simple_bot.gd")
const Invariants = preload("res://scripts/batch/invariants.gd")


# ---------- helpers ----------

## An enemy that touches the player in the next step.
func _toucher(s: Sim, type_id := "basic") -> Variant:
	return _place(s, type_id, s.player.x, s.player.z + 0.5)


## A player with exactly this health and no armour.
func _health(s: Sim, hp: int, max_hp: int) -> void:
	s.player.max_hp = max_hp
	s.player.hp = hp
	s.player.armor = 0


# ---------- dodge ----------

func test_dodge_stops_at_its_limit_and_keeps_the_combo() -> void:
	var s := _quiet({"dodge_max": 0.6})
	_immortal(s)
	s.player.add_stat("dodge", 99.0)
	var dodged := 0
	for i in 2000:
		_toucher(s)
		s.combo = 10
		var hp := s.player.hp
		s.step({})
		var missed: bool = _of(s.events, K.DODGED).size() == 1
		dodged += 1 if missed else 0
		eq(_of(s.events, K.PLAYER_HURT).size(), 0 if missed else 1, "touch %d: dodged or hurt, never both or neither" % i)
		eq(s.combo, 10 if missed else 0, "touch %d: the combo" % i)
		eq(hp - s.player.hp, 0 if missed else 1, "touch %d: the health" % i)
	var share := dodged / 2000.0
	ok(absf(share - 0.6) < 0.05, "dodged %.3f of the touches, the limit is 0.6" % share)


func test_no_dodge_draws_nothing_from_the_road() -> void:
	var s := _quiet()
	var e = _toucher(s)
	var dice := s.rng.state()
	s.step({})
	ok(not e.active, "set-up: it touched")
	# The step itself rolls for drops and traps, so compare with a step that has no touch.
	var t := _quiet()
	_place(t, "basic", 6.0, 60.0)
	eq(t.rng.state(), dice, "set-up: same dice before")
	t.step({})
	eq(s.rng.state(), t.rng.state(), "a touch without the dodge stat rolled the road's dice")


## Buying one of these must not change which enemies and drops the road sends.
func test_the_dice_of_items_are_not_the_dice_of_the_road() -> void:
	var with := _quiet({"xp_base": 1000000})  # no level card in between
	var without := _quiet({"xp_base": 1000000})
	for stat: String in ["dodge", "lifesteal", "volatile"]:
		with.player.add_stat(stat, 0.5)
	var luck := with.luck_rng.state()
	for i in 50:
		for s: Sim in [with, without]:
			s.player.max_hp = 1000
			s.player.hp = 500
			_toucher(s)
			s.damage_enemy(_place(s, "basic", 5.0, 60.0), 999, "bullet", "pistol")
			s.step({})
		if with.rng.state() != without.rng.state():
			fail("step %d: the road's dice moved" % i)
			return
	ok(with.luck_rng.state() != luck, "set-up: the items did roll")


# ---------- crits and bosses ----------

func test_a_crit_hurts_a_boss_too() -> void:
	for case: Array in [[0.0, 0.0, 10], [1.0, 0.0, 20], [1.0, 0.5, 25]]:
		var s := _quiet()
		s.boss.activate(1)
		s.boss.z = 30.0
		s.player.add_stat("crit_chance", case[0])
		s.player.add_stat("crit_mult_add", case[1])
		var hp := s.boss.hp
		s.bullets.fire(0.0, 26.5, s.rules.weapons["pistol"], 10)
		s.step({})
		eq(hp - s.boss.hp, int(case[2]), "crit chance %s, +%sx" % [case[0], case[1]])
		eq(_of(s.events, K.CRIT).size(), 1 if case[0] > 0.0 else 0)


func test_a_boss_that_cannot_hurt_is_pushed_back_without_a_blow() -> void:
	for safe: bool in [false, true]:
		var s := _quiet()
		_immortal(s)
		s.boss.activate(1)
		s.boss.x = 0.0
		s.boss.z = s.player.z + 1.0
		if safe:
			s.player.invuln_timer = 5.0
		var hp := s.player.hp
		s.step({})
		eq(_of(s.events, K.BOSS_CONTACT).size(), 0 if safe else 1, "protected %s" % safe)
		eq(s.player.hp < hp, not safe, "protected %s" % safe)
		ok(s.boss.z > s.player.z + 4.0, "protected %s: the boss is still on top of the player" % safe)


# ---------- the combo and what is behind ----------

func test_a_bomber_breaks_the_combo_only_when_it_hurts() -> void:
	for case: Array in [["hurts", 0], ["protected", 30], ["dodged", 30], ["too far", 30]]:
		var how: String = case[0]
		var s := _quiet({"dodge_max": 1, "bomber_blast_radius": 1.0 if how == "too far" else 3.5})
		_immortal(s)
		if how == "protected":
			s.player.invuln_timer = 5.0
		if how == "dodged":
			s.player.add_stat("dodge", 1.0)
		var bomber = _place(s, "bomber", 0.0, s.player.z + 3.0)
		s.combo = 30
		s.step({})
		eq(bomber.active, false, "%s: set-up, it went off" % how)
		eq([s.combo, _of(s.events, K.COMBO_BROKEN).size()], [int(case[1]), 1 if how == "hurts" else 0], how)


func test_an_enemy_that_has_passed_cannot_touch() -> void:
	var rules := _rules()
	var reach: float = rules.t("enemy_hit_player_radius") + rules.t("enemy_radius_per_size") * float(rules.enemies["basic"]["size"])
	var moved: float = rules.t("enemy_speed") * float(rules.enemies["basic"]["speed"]) / 60.0
	for case: Array in [[0.01, 1], [-0.01, 0]]:
		var s := _quiet()
		_immortal(s)
		var over: float = case[0]
		_place(s, "basic", s.player.x, s.player.z - reach + over + moved)
		eq(_of(_run(s, 1), K.PLAYER_HURT).size(), int(case[1]), "%.2f m behind the player" % (reach - over))


# ---------- a pool place that changes hands ----------

## A bomber and a splitter stand in one blast. The bomber dies first and kills the splitter, whose runners take both
## pool places. The first blast still has those places on its list, and the runners were not in it.
func test_no_blast_hits_an_enemy_that_was_not_there_when_it_began() -> void:
	for blast: String in ["volatile", "thorns", "bomber", "splash"]:
		var s := _quiet({"split_count": 2, "bomber_enemy_damage": 5, "bomber_blast_radius": 3.5, "volatile_radius": 3, "thorns_radius": 4})
		_immortal(s)
		var z := s.player.z + 1.0
		_place(s, "bomber", 0.0, z)
		_place(s, "splitter", 1.0, z)
		var third = _place(s, "bomber", -0.1, z)
		third.active = false
		match blast:
			"volatile": s._volatile_blast(0.0, z, 100)
			"thorns":
				s.player.add_stat("thorns", 50.0)
				s._thorns()
			"bomber": s._bomber_blast(third, false)
			"splash":
				s.bullets.fire(0.0, z, s.rules.weapons["rocket"], 100)
				s._splash(s.bullets.pool[0], 0.0, z, Sim.NO_ENEMY)
		eq([s.kills, s.enemies.active_count()], [2, 2], "%s: the bomber and the splitter die, both runners live" % blast)


# ---------- guns ----------

func test_a_price_in_range_stops_at_the_floor() -> void:
	var s := _quiet({"range_floor": 16})
	for case: Array in [["pistol", -5.0, 16.0], ["shotgun", -0.25, 18.0], ["shotgun", -0.5, 16.0], ["flamethrower", -0.5, 16.0], ["pistol", 0.5, 82.5]]:
		_clear_bullets(s)
		s.rules.weapons["pistol"]["max_range"] = 55.0
		s.rules.weapons["shotgun"]["max_range"] = 24.0
		s.rules.weapons["flamethrower"]["max_range"] = 16.0
		s.bullets.fire(0.0, 0.0, s.rules.weapons[case[0]], 1, {"range_mult": case[1]})
		ok(is_equal_approx(s.bullets.pool[0].max_range, case[2]), "%s at %s: %.1f m" % [case[0], case[1], s.bullets.pool[0].max_range])
	s.rules.weapons["flamethrower"]["max_range"] = 12.0
	_clear_bullets(s)
	s.bullets.fire(0.0, 0.0, s.rules.weapons["flamethrower"], 1, {"range_mult": -0.5})
	ok(is_equal_approx(s.bullets.pool[0].max_range, 12.0), "a shorter gun keeps its own range, it is not given 16 m")


func test_a_second_bullet_still_hits_what_is_dead_ahead() -> void:
	var s := _quiet()
	var e = _place(s, "basic", 0.0, 42.0)
	e.hp = 100
	e.slow_mult = 0.0
	s.bullets.fire(0.0, 0.0, s.rules.weapons["pistol"], 1, {"extra_bullets": 1.0})
	eq(s.bullets.active_count(), 2)
	for i in 75:
		e.slow_mult = 0.0
		s.step({})
	eq(e.hp, 98, "both bullets, 42 m out")
	var three := _quiet()
	three.bullets.fire(0.0, 0.0, three.rules.weapons["pistol"], 1, {"extra_bullets": 2.0})
	ok(absf(three.bullets.pool[0].vx) > absf(s.bullets.pool[0].vx) * 2.0, "three bullets fan out wide")


func _clear_bullets(s: Sim) -> void:
	for b in s.bullets.pool:
		b.active = false


# ---------- regen, lifesteal ----------

func test_regen_pays_its_rate_and_keeps_the_fraction() -> void:
	var s := _quiet()
	_health(s, 1, 100)
	s.player.add_stat("regen", 7.0)
	_run(s, 60 * 60 * 2 + 2)
	eq(s.player.hp, 15, "7 a minute for 2 minutes")
	_health(s, 99, 100)
	_run(s, 60 * 60)
	eq(s.player.hp, 100, "never above full")


func test_regen_saves_nothing_up_while_the_player_is_whole() -> void:
	var s := _quiet()
	_health(s, 5, 5)
	s.player.add_stat("regen", 60.0)
	_run(s, 600)
	s.player.hp = 4
	_run(s, 30)
	eq(s.player.hp, 4, "half a second at one a second gives nothing yet")
	_run(s, 32)
	eq(s.player.hp, 5)


func test_lifesteal_heals_a_kill_up_to_full_and_never_a_dead_player() -> void:
	var s := _quiet()
	s.player.add_stat("lifesteal", 1.0)
	for case: Array in [[3, 4], [4, 5], [5, 5], [0, 0]]:
		_health(s, case[0], 5)
		s.damage_enemy(_place(s, "basic", 3.0, 50.0), 999, "bullet", "pistol")
		eq(s.player.hp, int(case[1]), "a kill at %d of 5" % case[0])


# ---------- second wind ----------

func test_a_second_wind_works_once_for_each_one_held() -> void:
	for charges: int in [0, 1, 2]:
		var s := _quiet({"revive_seconds": 0.5})
		s.player.add_stat("revive", float(charges))
		var woke := 0
		for blow in charges + 1:
			eq(s.over, false, "%d held: alive before blow %d" % [charges, blow + 1])
			_health(s, 1, 5)
			_toucher(s)
			_toucher(s)  # two blows in one step use one second wind
			s.step({})
			woke += _of(s.events, K.REVIVED).size()
			if blow < charges:
				eq([s.over, s.player.hp, s.player.revives_left()], [false, 3, charges - blow - 1], "%d held, blow %d" % [charges, blow + 1])
			_run(s, 40)  # out of the protected time
		eq([s.over, woke, s.player.hp], [true, charges, 0], "%d held" % charges)


func test_nothing_hurts_inside_the_protected_time() -> void:
	var s := _quiet({"revive_seconds": 1.5})
	s.player.add_stat("revive", 1.0)
	_health(s, 1, 9)
	_toucher(s)
	s.step({})
	eq(s.player.hp, 5, "half of 9, rounded up")
	for i in 85:
		_toucher(s, "bomber" if i % 2 == 0 else "basic")
		s.combo = 4
		s.step({})
		eq([s.player.hp, _of(s.events, K.PLAYER_HURT).size()], [5, 0], "step %d after the second wind" % (i + 1))
	_run(s, 10)
	_toucher(s)
	s.step({})
	eq(s.player.hp, 4, "after it the road hurts again")


# ---------- thorns ----------

func test_thorns_hit_all_close_by_once_a_step() -> void:
	for touches: int in [1, 3]:
		var s := _quiet({"thorns_radius": 4})
		_immortal(s)
		s.player.add_stat("thorns", 2.0)
		s.combo = 9
		for i in touches:
			_toucher(s)
		var near = _place(s, "armored", 3.0, s.player.z + 1.0)
		var far = _place(s, "armored", 4.5, s.player.z + 1.0)
		var hp: int = near.hp
		s.step({})
		eq([hp - near.hp, hp - far.hp], [2, 0], "%d touches: near and far" % touches)
	var t := _quiet({"thorns_radius": 4})
	t.player.add_stat("thorns", 2.0)
	var alone = _place(t, "armored", 3.0, t.player.z + 1.0)
	var before: int = alone.hp
	t.step({})
	eq(alone.hp, before, "no touch, no thorns")


func test_thorns_kills_start_a_new_combo() -> void:
	var s := _quiet({"thorns_radius": 4})
	_immortal(s)
	s.player.add_stat("thorns", 50.0)
	s.combo = 9
	_toucher(s)
	_place(s, "basic", 3.0, s.player.z + 1.0)
	s.step({})
	eq([s.combo, s.kills], [1, 1], "the touch broke the combo of 9, the thorns kill is number 1")


# ---------- volatile ----------

func test_a_volatile_kill_sets_off_the_whole_row_and_ends() -> void:
	var s := _quiet({"volatile_radius": 3, "volatile_share": 0.5})
	s.player.add_stat("volatile", 1.0)
	var first = null
	for i in 20:
		var e = _place(s, "basic", 0.0, s.player.z + 1.0 + i * 2.0)
		first = e if i == 0 else first
	var apart = _place(s, "basic", 6.0, s.player.z + 10.0)
	var hp := s.player.hp
	s.damage_enemy(first, 999, "bullet", "pistol")
	eq(s.kills, 20, "each one once")
	ok(apart.active, "6 m beside the row is outside the blast")
	eq(s.player.hp, hp, "the player stands in it and is not hurt")


func test_a_volatile_blast_does_its_share_of_the_dead_ones_health() -> void:
	var s := _quiet({"volatile_radius": 3, "volatile_share": 0.5})
	s.player.add_stat("volatile", 1.0)
	var big = _place(s, "basic", 0.0, 40.0)
	big.max_hp = 7
	var inside = _place(s, "basic", 2.9, 40.0)
	var outside = _place(s, "basic", -3.1, 40.0)
	for e in [inside, outside]:
		e.hp = 100
		e.max_hp = 100
	s.damage_enemy(big, 999, "bullet", "pistol")
	eq([inside.hp, outside.hp], [96, 100], "half of 7, rounded up")


## The first runner of a splitter gets the pool place of the splitter itself. The blast is still the splitter's.
func test_a_volatile_splitter_blasts_where_it_died_and_with_its_own_health() -> void:
	var s := _quiet({"volatile_radius": 3, "volatile_share": 0.5, "split_count": 2, "split_spacing": 1.6})
	s.player.add_stat("volatile", 1.0)
	var splitter = _place(s, "splitter", 0.0, 40.0)
	splitter.max_hp = 10
	var beside = _place(s, "basic", 2.9, 40.0)
	beside.hp = 100
	beside.max_hp = 100
	s.damage_enemy(splitter, 999, "bullet", "pistol")
	eq([s.kills, beside.hp], [3, 94], "5 from the splitter, 1 from the runner on that side")


## A splitter's runners take pool places while the blasts are still going round. Worst case: the pool is full.
func test_volatile_splitters_in_a_full_pool_end_and_die_once_each() -> void:
	var s := _quiet({"volatile_radius": 3, "volatile_share": 0.5})
	s.player.add_stat("volatile", 1.0)
	_health(s, 5, 5)
	for i in s.enemies.pool.size():
		_place(s, "splitter", 0.0, s.player.z + 2.0)
	s.damage_enemy(s.enemies.pool[0], 999, "bullet", "pistol")
	var dead := {}
	for ev in _of(s.events, K.ENEMY_KILLED):
		ok(not dead.has(ev["serial"]), "enemy %d died twice" % ev["serial"])
		dead[ev["serial"]] = true
	eq(dead.size(), s.kills)
	ok(s.kills >= s.enemies.pool.size(), "only %d died" % s.kills)
	eq(s.player.hp, 5, "the player")
	eq(s.scrap_dropped, s.drops.value_on_road(), "every scrap of it is on the road")


# ---------- more enemies ----------

func test_more_enemies_a_wave_stop_at_the_pool_and_never_below_one() -> void:
	for case: Array in [[0, 1], [2, 3], [1000, -1], [-1000, 1]]:
		var s := _quiet()
		s.player.add_stat("wave_add", float(case[0]))
		s.step({})
		s.enemies._spawn_wave(0.0, func(_k: int, _f: Dictionary) -> void: pass)
		var want: int = case[1] if int(case[1]) > 0 else s.enemies.pool.size()
		eq(s.enemies.active_count(), want, "wave_add %d" % case[0])


# ---------- near misses ----------

## The step an enemy crosses the player's line: touching, close beside, or too far.
func test_a_near_miss_is_close_beside_and_not_touching() -> void:
	var rules := _rules()
	var touch: float = rules.t("enemy_hit_player_radius") + rules.t("enemy_radius_per_size") * float(rules.enemies["basic"]["size"])
	var width: float = 1.3
	for side: float in [-1.0, 1.0]:
		for case: Array in [[touch - 0.01, 0, 1], [touch + 0.01, 1, 0], [touch + width - 0.01, 1, 0], [touch + width + 0.01, 0, 0]]:
			var s := _quiet({"near_miss_width": width})
			_immortal(s)
			var beside: float = case[0]
			_place(s, "basic", s.player.x + side * beside, s.player.z + 0.05)
			s.step({})
			eq([_of(s.events, K.NEAR_MISS).size(), _of(s.events, K.PLAYER_HURT).size()], [int(case[1]), int(case[2])], "%.2f m beside" % (side * beside))


func test_a_near_miss_counts_once_and_pays_score_and_scrap() -> void:
	var s := _quiet({"near_miss_width": 1.3, "near_miss_score": 25})
	s.player.add_stat("graze_scrap", 3.0)
	s.combo = 4
	_place(s, "basic", 2.0, s.player.z + 4.0)
	var ev := _run(s, 90)
	eq([_of(ev, K.NEAR_MISS).size(), s.near_misses], [1, 1], "from 4 m ahead until it is gone")
	eq([s.score, s.scrap, s.scrap_collected], [100, 3, 3], "25 x the combo of 4, and 3 scrap")
	eq(s.combo, 4, "a near miss keeps the combo")


func test_an_enemy_shot_before_it_passes_is_no_near_miss() -> void:
	var s := _quiet()
	var e = _place(s, "basic", 2.0, s.player.z + 2.0)
	s.damage_enemy(e, 999, "bullet", "pistol")
	eq(_of(_run(s, 60), K.NEAR_MISS).size(), 0)


# ---------- bonuses that grow ----------

func test_combo_and_scrap_bonuses_stop_at_their_limits() -> void:
	var s := _quiet({"combo_damage_cap": 50, "scrap_damage_cap": 500})
	s.player.add_stat("combo_damage", 0.1)
	for case: Array in [[0, 1.0], [25, 1.25], [50, 1.5], [100000, 1.5]]:
		s.combo = case[0]
		ok(is_equal_approx(s.damage_bonus(), case[1]), "combo %d: %.3f" % [case[0], s.damage_bonus()])
	s.combo = 0
	s.player.add_stat("scrap_damage", 0.1)
	for case: Array in [[0, 1.0], [250, 1.25], [500, 1.5], [1000000, 1.5]]:
		s.scrap = case[0]
		ok(is_equal_approx(s.damage_bonus(), case[1]), "scrap %d: %.3f" % [case[0], s.damage_bonus()])


func test_no_pile_of_penalties_stops_the_guns() -> void:
	var s := _quiet()
	for stat: String in ["damage_mult", "fire_rate_mult", "combo_damage", "scrap_damage", "low_hp_fire_rate"]:
		s.player.add_stat(stat, -50.0)
	_health(s, 1, 9)
	s.combo = 50
	s.scrap = 500
	ok(s.player.damage_factor() > 0.0 and s.player.fire_rate_factor() > 0.0 and s.damage_bonus() > 0.0,
		"damage %.2f, rate %.2f, bonus %.2f" % [s.player.damage_factor(), s.player.fire_rate_factor(), s.damage_bonus()])


func test_adrenaline_counts_every_missing_health_point() -> void:
	var s := _quiet()
	s.player.add_stat("low_hp_fire_rate", 0.1)
	for case: Array in [[9, 1.0], [8, 1.1], [1, 1.8]]:
		_health(s, case[0], 9)
		ok(is_equal_approx(s.player.fire_rate_factor(), case[1]), "%d of 9: %.3f" % [case[0], s.player.fire_rate_factor()])


func test_extra_xp_keeps_its_fraction() -> void:
	var s := _quiet({"xp_base": 100000})
	s.player.add_stat("xp_mult", 0.25)
	var score := int(s.rules.enemies["basic"]["score"])
	for i in 40:
		s.damage_enemy(_place(s, "basic", 3.0, 50.0), 999, "bullet", "pistol")
	eq(s.xp, score * 50, "40 kills at +25%")
	eq(s.score > s.xp, true, "set-up: the score has the combo in it, the xp has not")


# ---------- health ----------

## Every item and perk that costs max HP, then a max HP pickup: a reward may not take health away.
func test_a_max_hp_pickup_never_harms_a_player_with_a_lowered_limit() -> void:
	for taken: int in [0, 4, 12, 30]:
		var s := _quiet()
		s.player.add_stat("max_hp_add", -float(taken))
		var before := s.player.max_hp
		var hp := s.player.hp
		ok(hp >= 1, "-%d max HP killed the player" % taken)
		s.player.add_max_hp(1)
		ok(s.player.max_hp >= before and s.player.hp >= hp, "-%d, then the pickup: from %d/%d to %d/%d" % [taken, hp, before, s.player.hp, s.player.max_hp])


# ---------- the item table ----------

func test_an_item_adds_each_of_its_stats_once_a_copy() -> void:
	var s := _quiet()
	for row in s.rules.items:
		var p := _quiet().player
		var want := {}
		for copy in int(row["max"]):
			p.add_item(row)
			for n in range(1, 4):
				var stat: String = row["stat%d" % n]
				if stat != "-":
					want[stat] = float(want.get(stat, 0.0)) + float(row["amount%d" % n])
		eq(p.items, {row["id"]: int(row["max"])})
		for stat: String in p.mods:
			ok(is_equal_approx(p.mods[stat], float(want.get(stat, 0.0))), "%s x%d: %s is %s" % [row["id"], row["max"], stat, p.mods[stat]])
		ok(p.hp >= 1 and p.hp <= p.max_hp and p.gun_slots() >= 1, "%s x%d: %d of %d HP, %d gun slots" % [row["id"], row["max"], p.hp, p.max_hp, p.gun_slots()])


func test_the_card_says_what_the_item_does() -> void:
	for case: Array in [["damage_mult", 0.08, "+8% damage", true], ["fire_rate_mult", -0.15, "-15% fire rate", false],
			["max_hp_add", -2.0, "-2 max HP", false], ["shop_discount", 0.05, "-5% shop prices", true],
			["shop_discount", -0.25, "+25% shop prices", false], ["wave_add", 1.0, "+1 enemy per wave", false],
			["wave_add", 2.0, "+2 enemies per wave", false], ["gun_slots_add", 1.0, "+1 gun slot", true], ["gun_slots_add", -2.0, "-2 gun slots", false],
			["crit_mult_add", 0.5, "+0.5x crit damage (a crit is 2x)", true]]:
		eq(Rules.stat_text(case[0], case[1]), String(case[2]))
		eq(Rules.stat_good(case[0], case[1]), bool(case[3]), "%s is %s" % [case[2], "good" if case[3] else "a price"])
	for stat: String in Rules.PERK_STATS:
		ok(Rules.STAT_INFO.has(stat), "%s has no text" % stat)


## Everything at once: each item at its most, on each runner, on the real road.
func test_every_runner_survives_holding_everything() -> void:
	for id: String in _rules().character_by_id:
		var s := _sim({"boss_interval": 60}, 3, id)
		for row in s.rules.items:
			for copy in int(row["max"]):
				s.player.add_item(row)
		var bot := Bot.new()
		var inv := Invariants.new()
		for i in 900:
			if s.over:
				break
			s.step(bot.input(s))
			inv.check_step(s)
		eq(inv.failures, PackedStringArray(), id)

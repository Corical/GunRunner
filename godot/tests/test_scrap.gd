extends "res://tests/pit_case.gd"
## Scrap is money, so none may appear or vanish: what a kill leaves, what a full road does with it, who can reach it,
## what salvage makes of it. Written from the Pit Stop plan.

const Bot = preload("res://scripts/batch/simple_bot.gd")

const EDGE := 0.01


## How far the road moves in one step.
func _road_step(s: Sim) -> float:
	return s.rules.t("game_speed") / 60.0


## One drop at this offset from the player AFTER the next step has moved the road. Returns what that step banks.
func _banked_from(s: Sim, dx: float, dz: float) -> int:
	var before := s.scrap
	s.drops.spawn(s.player.x + dx, s.player.z + dz + _road_step(s), 7)
	s.step({})
	return s.scrap - before


# ---------- what a kill leaves ----------

func test_a_kill_leaves_its_share_of_the_score_rounded_up() -> void:
	for percent: int in [7, 10]:
		for elite: bool in [false, true]:
			var s := _quiet({"scrap_per_score": percent / 100.0, "elite_score_mult": 2})
			for id: String in s.rules.enemies:
				for left in s.enemies.pool:
					left.active = false  # a splitter's children would die in the next bomber's blast
				var e = _place(s, id, 3.0, 40.0)
				e.elite = elite
				var before := s.drops.value_on_road()
				s.damage_enemy(e, 99999, "splash", "pistol")
				var hundredths: int = int(s.rules.enemies[id]["score"]) * (2 if elite else 1) * percent
				var want := floori((hundredths + 99) / 100.0)
				eq(s.drops.value_on_road() - before, want, "%s, elite %s, %d%% of the score" % [id, elite, percent])


func test_a_kill_leaves_its_scrap_where_the_enemy_died() -> void:
	var s := _quiet()
	for id: String in ["basic", "splitter"]:  # a splitter's children may take its place in the pool
		s.damage_enemy(_place(s, id, -4.0, 33.0), 99999, "splash", "pistol")
	for d in s.drops.pool:
		if d.active:
			ok(is_equal_approx(d.x, -4.0) and is_equal_approx(d.z, 33.0), "scrap lies at %.2f, %.2f" % [d.x, d.z])
	eq(s.drops.active_count(), 2)


func test_hitting_an_enemy_without_killing_it_leaves_nothing() -> void:
	var s := _quiet()
	var e = _place(s, "armored", 0.0, 40.0)
	s.damage_enemy(e, 1, "bullet", "pistol")
	eq(s.drops.active_count(), 0)
	s.damage_enemy(e, 99999, "bullet", "pistol")
	s.damage_enemy(e, 99999, "bullet", "pistol")
	eq(s.drops.active_count(), 1, "a dead enemy hit again pays once")


func test_a_boss_pays_more_the_later_it_comes() -> void:
	var s := _quiet({"boss_scrap_base": 11, "boss_scrap_per_wave": 7})
	s._start_boss()
	s._boss_defeated()
	eq(s.scrap, 18, "boss 1")
	s._start_boss()
	s._boss_defeated()
	eq(s.scrap, 18 + 25, "boss 2")
	eq(s.scrap_dropped, 0, "boss pay never lies on the road")


# ---------- a full road ----------

func test_a_full_road_adds_the_scrap_to_the_nearest_drop() -> void:
	var s := _quiet({"scrap_pool": 2})
	var near = s.drops.spawn(-5.0, 30.0, 3)
	var far = s.drops.spawn(5.0, 60.0, 4)
	s.drops.spawn(4.0, 50.0, 10)
	eq([near.value, far.value], [3, 14], "the third joins the drop beside it")
	eq(s.drops.active_count(), 2)
	eq(s.drops.value_on_road(), 17, "nothing lost")
	near.x = 0.0
	near.z = 40.0
	far.x = 0.0
	far.z = 50.0
	s.drops.spawn(0.0, 45.0, 1)
	eq([near.value, far.value], [4, 14], "at the same distance the older drop takes it")


## The long one: a bot plays with a road that holds two drops, a runner with salvage, and the shop.
func test_no_scrap_appears_or_vanishes_in_a_long_game() -> void:
	var s := _sim({"scrap_pool": 2, "boss_interval": 150, "boss_base_hp": 40}, 5, "scavenger")
	_immortal(s)
	s.player.add_stat("damage_mult", 4.0)
	s.player.add_stat("graze_scrap", 1.0)
	s.player.add_stat("interest", 0.1)
	ok(s.player.mods["salvage_mult"] > 0.0, "set-up: this runner has salvage")
	var bot := Bot.new()
	var got := 0
	var spent := 0
	for i in 3000:
		s.step(bot.input(s))
		for ev in s.events:
			match ev["kind"]:
				K.SCRAP_COLLECTED: got += int(ev["amount"])
				K.NEAR_MISS: got += int(ev["scrap"])
				K.SHOP_OPENED: got += int(ev["interest"])
				K.ITEM_BOUGHT: spent += int(ev["price"])
				K.SHOP_REROLLED: spent += int(ev["cost"])
		var on_road := 0
		for d in s.drops.pool:
			on_road += d.value if d.active else 0
		if s.scrap_dropped != s.scrap_picked + s.scrap_missed + on_road:
			fail("tick %d: dropped %d, picked %d, missed %d, on the road %d" % [s.tick, s.scrap_dropped, s.scrap_picked, s.scrap_missed, on_road])
			return
		if s.scrap != s.scrap_start + got - spent or got != s.scrap_collected or spent != s.scrap_spent:
			fail("tick %d: %d in the pocket; the events say %d got and %d spent, the counters %d and %d" % [s.tick, s.scrap, got, spent, s.scrap_collected, s.scrap_spent])
			return
	ok(s.drops.merged_count > 0, "set-up: the road was never full")
	ok(s.scrap_picked > 0 and s.scrap_missed > 0, "set-up: picked %d, missed %d" % [s.scrap_picked, s.scrap_missed])
	ok(s.shop_visits > 0 and spent > 0, "set-up: %d stops, %d spent" % [s.shop_visits, spent])


func test_scrap_that_passes_the_player_is_missed_once() -> void:
	var s := _quiet()
	s.player.x = -6.0
	s.drops.spawn(6.0, 10.0, 9)
	s.drops.spawn(5.0, 14.0, 4)
	_run(s, 60 * 10)
	eq([s.scrap_missed, s.scrap, s.drops.active_count()], [13, 0, 0])


# ---------- who can reach it ----------

func test_scrap_is_banked_inside_the_reach_and_not_outside() -> void:
	for magnet: float in [0.0, 1.0]:
		var s := _quiet({"scrap_dx": 1.5, "scrap_dz": 2.0, "scrap_pull_speed": 0})
		s.player.add_stat("pickup_mult", magnet)
		var dx := 1.5 * (1.0 + magnet)
		var dz := 2.0 * (1.0 + magnet)
		for side: float in [-1.0, 1.0]:
			eq(_banked_from(s, side * (dx - EDGE), 0.0), 7, "magnet %s, beside, inside" % magnet)
			eq(_banked_from(s, 0.0, side * (dz - EDGE)), 7, "magnet %s, along the road %s, inside" % [magnet, side])
			eq(_banked_from(s, side * (dx + EDGE), 0.0), 0, "magnet %s, beside, outside" % magnet)
		# Outside along the road only behind: a drop ahead still comes closer.
		eq(_banked_from(s, 0.0, -(dz + EDGE)), 0, "magnet %s, behind, outside" % magnet)


func test_scrap_slides_only_inside_the_pull_and_magnet_widens_it() -> void:
	for magnet: float in [0.0, 1.0]:
		for at: float in [3.9, 4.1, 7.9, 8.1]:
			var s := _quiet({"scrap_pull_range": 4, "scrap_pull_ahead": 14, "scrap_pull_speed": 6})
			s.player.x = -2.0
			s.player.add_stat("pickup_mult", magnet)
			var d = s.drops.spawn(-2.0 + at, s.player.z + 12.0, 1)
			s.step({})
			var slid: bool = d.x < -2.0 + at - 0.001
			eq(slid, at < 4.0 * (1.0 + magnet), "magnet %s, %.1f m beside the player" % [magnet, at])
	var t := _quiet({"scrap_pull_range": 4, "scrap_pull_ahead": 14, "scrap_pull_speed": 6})
	var early = t.drops.spawn(2.0, t.player.z + 30.0, 1)
	t.step({})
	ok(is_equal_approx(early.x, 2.0), "scrap 30 m ahead already slides")


func test_scrap_never_slides_past_the_player() -> void:
	var s := _quiet({"scrap_pull_range": 4, "scrap_pull_ahead": 14, "scrap_pull_speed": 6})
	var d = s.drops.spawn(0.25, s.player.z + 12.0, 1)
	var last := 0.25
	for i in 20:
		s.step({})
		ok(d.x >= -1e-9 and d.x <= last + 1e-9, "step %d: from %.4f to %.4f, the player is at 0" % [i, last, d.x])
		last = d.x
	ok(absf(last) < 1e-6, "it arrives: %.4f" % last)


## Magnet pulls rewards. A trap in reach of the magnet, but not of the body, must stay where it is.
func test_no_magnet_pulls_a_trap() -> void:
	var s := _quiet({"trap_sway_amplitude": 0})
	s.player.add_stat("pickup_mult", 5.0)
	s.traps.spawn("jinx", s._emit)
	var trap = null
	for t in s.traps.pool:
		if t.active:
			trap = t
	var beside: float = s.rules.t("pickup_dx") + 0.5
	trap.x = beside
	trap.centre_x = beside
	trap.z = s.player.z + 6.0
	for i in 90:
		s.step({})
		eq(_of(s.events, K.TRAP_TRIGGERED).size(), 0, "step %d" % i)
		if trap.active and not is_equal_approx(trap.x, beside):
			fail("step %d: the trap slid to %.3f" % [i, trap.x])
			return
	eq(s.player.trap_left.size(), 0)


# ---------- salvage ----------

func test_salvage_pays_its_share_over_many_small_drops() -> void:
	for case: Array in [[0.25, 125], [-0.5, 50], [0.0, 100], [-3.0, 0]]:
		var salvage: float = case[0]
		var want: int = case[1]
		var s := _quiet()
		s.player.add_stat("salvage_mult", salvage)
		for i in 100:
			s.drops.spawn(s.player.x, s.player.z, 1)
			s.step({})
		eq([s.scrap, s.scrap_picked], [want, 100], "100 drops of 1 with %+.2f salvage" % salvage)


func test_the_peak_stays_after_the_scrap_is_spent() -> void:
	var s := _quiet()
	s._bank(500)
	_open_stop(s)
	_pick(s, Sim.PICK_REROLL)
	ok(s.scrap < 500 and s.scrap_peak == 500, "holds %d, peak %d" % [s.scrap, s.scrap_peak])
	s._bank(0)
	s._bank(-50)
	ok(s.scrap_peak == 500 and s.scrap >= 0, "a negative payment took scrap: %d" % s.scrap)
	eq(s.scrap, 500 - s.scrap_spent)

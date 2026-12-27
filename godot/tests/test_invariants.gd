extends "res://tests/test_case.gd"
## The batch gate trusts these checks, so each one is proven to fire on a deliberately broken state.

const Sim = preload("res://scripts/sim/sim.gd")
const Loader = preload("res://scripts/data/rules_loader.gd")
const GLog = preload("res://scripts/log/logger.gd")
const Sinks = preload("res://scripts/log/sinks.gd")
const Invariants = preload("res://scripts/batch/invariants.gd")
const Bot = preload("res://scripts/batch/simple_bot.gd")


func _sim() -> Sim:
	var logger := GLog.new()
	logger.mirror_errors_to_engine = false
	logger.add_sink(Sinks.Memory.new())
	return Sim.new(Loader.load_rules(), 5, logger)


## Runs 30 clean steps, one more step, then applies `breakage` just before the check (applying it before the
## step let the sim heal some breakages, e.g. it clamps the player back onto the road), returns the failures.
func _failures_after(breakage: Callable) -> PackedStringArray:
	var s := _sim()
	var inv := Invariants.new()
	for i in 30:
		s.step({})
		inv.check_step(s)
	ok(inv.failures.is_empty(), "clean steps produced failures: %s" % [inv.failures])
	s.step({})
	breakage.call(s)
	inv.check_step(s)
	return inv.failures


func _expect(breakage: Callable, fragment: String) -> void:
	var f := _failures_after(breakage)
	for line in f:
		if line.contains(fragment):
			return
	fail("expected a failure containing '%s', got %s" % [fragment, f])


func test_score_going_down_is_caught() -> void:
	_expect(func(s): s.score -= 1000, "score fell")


func test_skipped_tick_is_caught() -> void:
	_expect(func(s): s.tick += 5, "tick jumped")


func test_player_off_the_road_is_caught() -> void:
	_expect(func(s): s.player.x = 40.0, "player off road")


func test_player_hp_over_max_is_caught() -> void:
	_expect(func(s): s.player.hp = s.player.max_hp + 3, "player hp")


func test_spent_bullet_left_active_is_caught() -> void:
	_expect(func(s):
		s.bullets.fire(0.0, 0.0, s.rules.weapons["pistol"], 5)
		for b in s.bullets.pool:
			if b.active:
				b.penetration = 0, "penetration 0")


func test_trap_off_road_or_dead_is_caught() -> void:
	_expect(func(s):
		s.traps.spawn("jammer", s._emit)
		for t in s.traps.pool:
			if t.active:
				t.x = 50.0, "trap")
	_expect(func(s):
		s.traps.spawn("jinx", s._emit)
		for t in s.traps.pool:
			if t.active:
				t.hp = 0, "trap")


func test_both_halves_of_a_pair_freed_is_caught() -> void:
	_expect(func(s):
		s.upgrades.spawn_pair(s._emit)
		for u in s.upgrades.pool:
			if u.active and u.partner != 0:
				u.thawed = true, "both freed")


func test_bad_trap_effect_is_caught() -> void:
	_expect(func(s): s.player.trap_left["nonsense"] = 3.0, "trap effect nonsense")


func test_bad_level_state_is_caught() -> void:
	_expect(func(s): s.xp = -5, "xp=-5")
	_expect(func(s): s.choices = PackedStringArray(["a", "b", "c", "d"]), "choices=4")


func test_dead_enemy_left_active_is_caught() -> void:
	_expect(func(s):
		var e = s.enemies._inactive()
		s.enemies._activate(e, "basic", 0.0, 100.0)
		e.hp = 0, "enemy")


func test_run_without_kills_or_proper_end_is_caught() -> void:
	var s := _sim()
	var inv := Invariants.new()
	for i in 10:
		s.step({})
		inv.check_step(s)
	inv.check_end(s, 72000)
	ok(inv.failures.size() == 2, "no kills + stopped early: %s" % [inv.failures])


func test_bot_run_is_clean_and_plays() -> void:
	var s := _sim()
	var inv := Invariants.new()
	var bot := Bot.new()
	while not s.over and s.tick < 6000:
		s.step(bot.input(s))
		inv.check_step(s)
	inv.check_end(s, 6000)
	eq(inv.failures, PackedStringArray())
	ok(s.kills > 20 and s.distance > 300.0, "bot actually plays: kills=%d distance=%.0f" % [s.kills, s.distance])


# ---------- Pit Stop update ----------

func test_scrap_from_nowhere_is_caught() -> void:
	_expect(func(s): s.scrap += 1, "scrap 1 is not start 0")
	_expect(func(s): s.scrap = -1, "scrap is -1")
	_expect(func(s): s.scrap_dropped += 5, "scrap dropped 5 is not picked 0")
	_expect(func(s): s.drops.spawn(0.0, 40.0, 3), "scrap dropped 0 is not picked 0")
	_expect(func(s):
		s._bank(9)
		s.scrap_peak = 2, "scrap peak 2 below scrap 9")


func test_a_broken_shop_is_caught() -> void:
	var offer := {"kind": "item", "id": "tin_plate", "base": 1.0, "price": 1, "sold": false}
	_expect(func(s): s.shop_offers.append(offer), "offers on the shelf with the pit stop shut")
	_expect(func(s): s.shop_pending = -1, "shop pending=-1")
	_expect(func(s): s.bosses_beaten += 1, "0 pit stops opened + 0 owed, but 1 bosses beaten")
	_expect(func(s): s.shop_visits += 1, "1 pit stops opened + 0 owed, but 0 bosses beaten")
	_expect(func(s):
		s.shop_open = true
		s.shop_offers.append(offer)
		s.shop_offers.append(offer), "on the shelf twice")
	_expect(func(s):
		s.shop_open = true
		s.choices = PackedStringArray(["damage"]), "open at once")


func test_too_many_items_or_second_winds_are_caught() -> void:
	_expect(func(s): s.player.items["tin_plate"] = 100000, "item tin_plate held 100000 times")
	_expect(func(s): s.player.items["no_such_item"] = 1, "item no_such_item held")
	_expect(func(s): s.player.revives_used = 1, "second winds used 1 of 0")


func test_a_stop_nobody_answers_is_caught_and_a_slow_shopper_is_not() -> void:
	var s := _sim()
	var inv := Invariants.new()
	s.step({})
	inv.check_step(s)
	s.bosses_beaten = 1
	s.shop_pending = 1
	for i in Invariants.MAX_WAITING_STEPS:
		s.step({})
		inv.check_step(s)
	eq(inv.failures, PackedStringArray(), "as many waiting steps as allowed")
	s.step({})
	inv.check_step(s)
	ok(inv.failures.size() == 1 and inv.failures[0].contains("not being answered"), "%s" % [inv.failures])
	s.step({"pick": Sim.PICK_LEAVE})
	inv.check_step(s)
	eq([inv.failures.size(), inv.stalled], [1, 0], "leaving starts the count again")

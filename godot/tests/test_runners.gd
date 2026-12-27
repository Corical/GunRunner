extends "res://tests/pit_case.gd"
## The runners and what a run leaves behind: how each one starts, how many guns it carries, that every new number is
## in the state hash (or a replay could go wrong unseen), and that the profile asks only for what a run reports.

const Bot = preload("res://scripts/batch/simple_bot.gd")
const Invariants = preload("res://scripts/batch/invariants.gd")
const Profile = preload("res://scripts/meta/profile.gd")


func _rules_with(edit: Callable) -> Rules:
	var errors := PackedStringArray()
	var tables := Loader.load_tables(errors)
	edit.call(tables)
	return Rules.from_tables(tables)


## The rules with the bruiser's first stat set to this.
func _rules_with_stat(stat: String, amount: float) -> Rules:
	return _rules_with(func(tables: Dictionary) -> void:
		for row: Dictionary in tables["characters"]:
			if row["id"] == "bruiser":
				for n in range(1, 5):
					row["stat%d" % n] = "-"
					row["amount%d" % n] = 0.0
				row["stat1"] = stat
				row["amount1"] = amount)


# ---------- the start ----------

func test_every_runner_starts_alive_with_what_its_row_says() -> void:
	for row in _rules().characters:
		var id: String = row["id"]
		var s := _sim({}, 1, id)
		eq(s.character, id)
		eq([s.scrap, s.scrap_start, s.scrap_peak], [int(row["scrap"]), int(row["scrap"]), int(row["scrap"])], id + ": scrap")
		eq([s.player.guns.size(), s.player.guns[0].id], [1, row["start_gun"]], id + ": gun")
		ok(s.player.hp >= 1 and s.player.hp == s.player.max_hp, "%s starts at %d of %d" % [id, s.player.hp, s.player.max_hp])
		var want := {}
		for n in range(1, 5):
			if row["stat%d" % n] != "-":
				want[row["stat%d" % n]] = float(row["amount%d" % n])
		for stat: String in s.player.mods:
			ok(is_equal_approx(s.player.mods[stat], float(want.get(stat, 0.0))), "%s: %s is %s" % [id, stat, s.player.mods[stat]])


func test_an_unknown_runner_plays_as_the_default_one() -> void:
	var s := _sim({}, 4, "nobody")
	eq(s.character, Rules.DEFAULT_CHARACTER)
	eq(s.state_hash(), _sim({}, 4, Rules.DEFAULT_CHARACTER).state_hash())
	eq(Sim.new(_rules(), 4, _logger()).character, Rules.DEFAULT_CHARACTER, "no runner given")


func test_a_runner_that_would_start_dead_or_unarmed_is_refused() -> void:
	var hp := int(_rules().t("initial_hp"))
	var slots := int(_rules().t("gun_slots"))
	for case: Array in [["max_hp_add", 1 - hp, true], ["max_hp_add", -hp, false], ["gun_slots_add", 1 - slots, true], ["gun_slots_add", -slots, false]]:
		var rules := _rules_with_stat(case[0], float(case[1]))
		eq(rules.ok(), bool(case[2]), "%s %d: %s" % [case[0], case[1], rules.errors])
		if rules.ok():
			var s := Sim.new(rules, 1, _logger(), {"character": "bruiser"})
			ok(s.player.hp >= 1 and s.player.gun_slots() >= 1, "%s %d: %d HP, %d slots" % [case[0], case[1], s.player.hp, s.player.gun_slots()])


# ---------- gun slots ----------

func test_one_slot_and_four_slots_hold_that_many_guns() -> void:
	for case: Array in [["lone_barrel", 1], ["rookie", 3], ["gunsmith", 4]]:
		var s := _quiet({}, 1, case[0])
		var slots: int = case[1]
		eq(s.player.gun_slots(), slots, case[0])
		for id: String in ["smg", "shotgun", "laser", "minigun", "rocket", "railgun"]:
			s.player.add_gun(id)
			ok(s.player.guns.size() <= slots, "%s holds %d guns" % [case[0], s.player.guns.size()])
		eq(s.player.guns.size(), slots, case[0])
		var places := {}
		for i in slots:
			places[snappedf(s.gun_offset(i), 0.001)] = true
		eq(places.size(), slots, "%s: two guns fire from one place" % case[0])
		s.player.fire_timer = 1e9
		s.step({})
		var fired := {}
		for ev in _of(s.events, K.FIRED):
			fired[ev["slot"]] = true
		eq(fired.size(), slots, "%s: every gun fires" % case[0])


func test_a_runner_with_one_slot_is_offered_only_its_own_gun() -> void:
	var s := _quiet({"shop_gun_chance": 1}, 1, "lone_barrel")
	s._bank(100000000)
	_open_stop(s)
	var own := 0
	for i in 60:
		for o in s.shop_offers:
			if o["kind"] == "gun":
				eq(o["id"], "pistol", "roll %d" % i)
				own += 1
		_pick(s, Sim.PICK_REROLL)
	eq(own, 60, "one offer of it on every shelf")


func test_a_new_gun_card_says_which_gun_it_replaces() -> void:
	var one := _quiet({}, 1, "lone_barrel")
	eq(one.choice_card("gun:laser")["desc"], "Replaces your %s" % one.rules.weapons["pistol"]["name"])
	var three := _quiet()
	eq(three.choice_card("gun:laser")["desc"], "Carry it alongside your guns")
	three.player.add_gun("railgun")
	three.player.add_gun("rocket")
	var says: String = three.choice_card("gun:laser")["desc"]
	var change := three.player.add_gun("laser")
	eq(change["action"], "replaced")
	eq(says, "Replaces your %s" % three.rules.weapons[change["replaced"]]["name"], "the card and the game mean the same gun")


# ---------- whole games ----------

func test_every_runner_plays_a_clean_game_with_stops() -> void:
	for id: String in _rules().character_by_id:
		var s := _sim({"boss_interval": 60, "boss_base_hp": 20, "boss_hp_per_wave": 0}, 11, id)
		s.player.mods["damage_mult"] += 3.0
		s.player.max_hp = s.player.max_hp_cap()
		s.player.hp = s.player.max_hp
		s.player.mods["revive"] = 1000.0
		var bot := Bot.new()
		var inv := Invariants.new()
		for i in 1000:
			s.step(bot.input(s))
			inv.check_step(s)
		eq(inv.failures, PackedStringArray(), id)
		ok(s.shop_visits >= 1, "set-up: %s never reached a stop" % id)


# ---------- the hash ----------

func test_every_new_number_changes_the_hash_alone() -> void:
	var s := _quiet()
	s._bank(1000)
	_open_stop(s)
	var base := s.state_hash()
	var fields := ["character", "scrap", "scrap_start", "scrap_collected", "scrap_dropped", "scrap_picked", "scrap_missed", "scrap_spent",
		"scrap_peak", "_scrap_carry", "_xp_carry", "shop_open", "shop_pending", "shop_visits", "shop_rerolls", "shop_paid_rerolls",
		"shop_free_rerolls", "shop_interest", "shop_healed", "bosses_beaten", "items_bought", "evolutions", "towers_deployed",
		"near_misses", "best_gun_level"]
	for field: String in fields:
		_changes(s, s, field, base)
	for field: String in ["revives_used", "invuln_timer", "regen_carry"]:
		_changes(s, s.player, field, base)
	_changes(s, s.enemies, "wave_add", base)
	s.player.items["tin_plate"] = 1
	ok(s.state_hash() != base, "an item held is not in the hash")
	s.player.items.erase("tin_plate")
	for key: String in ["kind", "id", "base", "price", "sold"]:
		var offer: Dictionary = s.shop_offers[1]
		var old: Variant = offer[key]
		offer[key] = _other(old)
		ok(s.state_hash() != base, "the %s of an offer is not in the hash" % key)
		offer[key] = old
	eq(s.state_hash(), base, "set-up: everything was put back")
	s.shop_rng.next_float()
	ok(s.state_hash() != base, "the shop's dice are not in the hash")
	base = s.state_hash()
	s.luck_rng.next_float()
	ok(s.state_hash() != base, "the dice of the items are not in the hash")


func test_every_number_of_a_drop_changes_the_hash_alone() -> void:
	var s := _quiet()
	var none := s.state_hash()
	var d = s.drops.spawn(1.0, 30.0, 5)
	var base := s.state_hash()
	ok(base != none, "a drop on the road is not in the hash")
	for field: String in ["serial", "x", "z", "value"]:
		_changes(s, d, field, base)


func _changes(s: Sim, owner: Object, field: String, base: int) -> void:
	var old: Variant = owner.get(field)
	if old == null:
		fail("set-up: no field %s" % field)
		return
	owner.set(field, _other(old))
	ok(s.state_hash() != base, "%s is not in the hash" % field)
	owner.set(field, old)


func _other(value: Variant) -> Variant:
	match typeof(value):
		TYPE_BOOL: return not value
		TYPE_INT: return value + 1
		TYPE_FLOAT: return value + 0.25
	return str(value) + "x"


# ---------- what a run reports ----------

func test_the_profile_asks_only_for_what_a_run_reports() -> void:
	var summary := _sim().run_summary()
	for table: Dictionary in [Profile.TOTALS, Profile.BESTS]:
		for key: String in table:
			ok(summary.has(table[key]), "%s reads %s, which a run does not report" % [key, table[key]])
	eq(summary.get("character"), Rules.DEFAULT_CHARACTER)


func test_every_goal_of_a_runner_is_one_the_profile_keeps() -> void:
	for row in _rules().characters:
		ok(row["unlock_stat"] == "-" or Profile.GOALS.has(row["unlock_stat"]), "%s waits for %s" % [row["id"], row["unlock_stat"]])
	var rules_keys: Array = Rules.UNLOCK_KEYS.duplicate()
	var goal_keys: Array = Profile.GOALS.keys()
	rules_keys.sort()
	goal_keys.sort()
	eq(rules_keys, goal_keys)


func test_the_report_of_a_run_counts_what_happened() -> void:
	var s := _quiet({"shop_gun_chance": 0}, 1, "engineer")
	var towers := 0
	for boss in 2:
		s._start_boss()
		s.boss.active = false
		s._boss_defeated()
		for i in 5:
			if not s.shop_open:
				_pick(s, 0)
		eq(s.shop_open, true, "set-up: stop %d" % (boss + 1))
		s._bank(5000)
		_pick(s, 0)
		_pick(s, 1)
		_pick(s, Sim.PICK_LEAVE)
		towers += _of(s.events, K.TOWER_DEPLOYED).size()
	var report := s.run_summary()
	eq([report["character"], report["bosses"], report["items_bought"]], ["engineer", 2, 4])
	eq(report["scrap_collected"], s.scrap_collected)
	ok(towers >= 2 and int(report["towers_deployed"]) >= towers, "%d towers seen, %d reported" % [towers, report["towers_deployed"]])
	ok(int(report["scrap_peak"]) >= 5000, "peak %d" % report["scrap_peak"])

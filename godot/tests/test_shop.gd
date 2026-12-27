extends "res://tests/pit_case.gd"
## The pit stop: when it opens, what a wrong tap does, what is on the shelf, what it costs, and that nothing done in
## it reaches the road. Exact prices use a small table made here (items.tsv is still being balanced).


# ---------- helpers ----------

func _ids(s: Sim) -> Array[String]:
	var out: Array[String] = []
	for o in s.shop_offers:
		out.append(str(o["id"]))
	return out


## Buys everything on the shelf that is not `keep`: used to fill a player up.
func _hold_all_but(s: Sim, keep: Array[String]) -> void:
	for row in s.rules.items:
		if not keep.has(str(row["id"])):
			s.player.items[row["id"]] = int(row["max"])


## Three guns at the top level: no gun can be sold any more.
func _max_guns(s: Sim) -> void:
	for id: String in ["smg", "shotgun"]:
		s.player.add_gun(id)
	for g in s.player.guns:
		g.level = int(s.rules.t("gun_max_level"))
	s.player.fire_timer = -1e9


## The price on the shelf at stop `number` for one item of this tier price and multiplier.
func _shelf_price(number: int, tier_price: int, price_mult: float, discount: float) -> int:
	var s := _quiet({"shop_gun_chance": 0, "shop_price_growth": 0.1, "shop_discount_max": 0.5})
	_only_items(s, [_item("only", "armor_add", 1.0, 99, price_mult)])
	s.rules.rarities[0]["price"] = tier_price
	s.player.add_stat("shop_discount", discount)
	_open_stop(s, number)
	if s.shop_offers.size() != 1:
		fail("set-up: %d offers" % s.shop_offers.size())
		return -1
	return int(s.shop_offers[0]["price"])


## The next step kills a boss that has no card to give: nothing left to win, one health point, all of it there.
func _last_blow_without_loot() -> Sim:
	var s := _quiet()
	s.rules.rewards.clear()
	s.rules.perks.clear()
	s.player.guns[0].level = int(s.rules.t("gun_max_level"))
	s.player.max_hp = 1
	s.player.hp = 1
	s._start_boss()
	s.boss.x = 0.0
	s.boss.z = s.player.z + 40.0
	s.boss.hp = 1
	s.bullets.fire(0.0, s.boss.z - 3.5, s.rules.weapons["pistol"], 5)
	return s


# ---------- when it opens ----------

func test_the_stop_comes_after_the_loot_and_the_level_cards() -> void:
	var s := _quiet()
	s._start_boss()
	s._boss_defeated()
	s.boss.active = false
	s.pending_levels = 1
	var tick := s.tick
	eq([s.choice_kind, s.shop_open], ["loot", false], "first the loot")
	var ev := _pick(s, 0)
	eq([s.choice_kind, s.choices.is_empty(), s.shop_open], ["level", false, false], "then the level card")
	eq(_of(ev, K.SHOP_OPENED).size(), 0)
	ev = _pick(s, 0)
	eq([s.choices.is_empty(), s.shop_open, s.waiting()], [true, true, true], "then the stop, in the step of the last pick")
	eq(_of(ev, K.SHOP_OPENED).size(), 1)
	eq([s.tick, s.shop_visits], [tick, 1], "no time passed")
	ev = _pick(s, Sim.PICK_LEAVE)
	eq([s.shop_open, s.waiting(), s.tick], [false, false, tick + 1], "back on the road")
	eq(_of(ev, K.SHOP_CLOSED).size(), 1)
	_run(s, 30)
	eq([s.shop_visits, s.tick], [1, tick + 31], "one boss, one stop")


func test_a_boss_without_a_card_opens_the_stop_in_the_step_it_dies() -> void:
	var s := _last_blow_without_loot()
	var ev := _run(s, 1)
	eq(_of(ev, K.BOSS_DEFEATED).size(), 1, "set-up: the boss dies in this step")
	eq([s.choices.size(), s.shop_open, s.tick], [0, true, 1])
	_pick(s, Sim.PICK_LEAVE)
	eq([s.shop_open, s.tick], [false, 2])


func test_two_stops_owed_are_both_given() -> void:
	var s := _quiet()
	s.shop_pending = 2
	s.step({})
	_pick(s, Sim.PICK_LEAVE)
	eq([s.shop_open, s.shop_visits], [true, 2], "the second follows the first")
	_pick(s, Sim.PICK_LEAVE)
	eq([s.shop_open, s.shop_pending], [false, 0])


func test_a_dead_player_gets_no_stop() -> void:
	var s := _last_blow_without_loot()
	_place(s, "basic", s.player.x, s.player.z + 0.5)
	var ev := _run(s, 1)
	eq(_of(ev, K.BOSS_DEFEATED).size(), 1, "set-up: the boss dies in this step")
	eq([s.over, s.shop_open], [true, false], "and so does the player")
	for i in 5:
		s.step({"pick": 0})
	eq(s.shop_open, false)


# ---------- wrong input ----------

## The strongest check there is: everything that can matter later is in the hash.
func test_no_wrong_tap_changes_anything() -> void:
	var s := _quiet()
	s._bank(10000)
	_open_stop(s)
	_pick(s, 0)
	ok(s.shop_offers[0]["sold"], "set-up: offer 0 is sold")
	var hash_before := s.state_hash()
	for pick: Variant in [0, -1, -999, 4, 5, 6, 7, 10, 1000000, NAN, INF, -INF, "1", null, [], {}, true]:
		s.step({"pick": pick, "move": 1.0})
		eq(s.state_hash(), hash_before, "pick %s" % var_to_str(pick))
		eq(s.events.size(), 0, "pick %s says something happened" % var_to_str(pick))
	for i in 30:
		s.step({"move": 1.0})
	eq(s.state_hash(), hash_before, "half a second of steering in the stop")


func test_what_the_player_cannot_pay_stays_on_the_shelf() -> void:
	var s := _quiet({"shop_gun_chance": 0})
	_open_stop(s)
	s.scrap = 0
	var hash_before := s.state_hash()
	for pick: int in [0, 1, 2, 3, Sim.PICK_REROLL]:
		s.step({"pick": pick})
		eq(s.state_hash(), hash_before, "pick %d without scrap" % pick)
	var price := int(s.shop_offers[2]["price"])
	s.scrap = price - 1
	eq(s.can_buy(2), false, "one short")
	_pick(s, 2)
	eq([s.scrap, s.items_bought], [price - 1, 0], "one short")
	s.scrap = price
	eq(s.can_buy(2), true, "exactly enough")
	_pick(s, 2)
	eq([s.scrap, s.items_bought], [0, 1], "exactly enough")


func test_a_pick_outside_the_stop_buys_nothing() -> void:
	var s := _quiet()
	s._bank(10000)
	var t := _quiet()
	t._bank(10000)
	for pick: int in [0, 3, Sim.PICK_REROLL, Sim.PICK_LEAVE]:
		s.step({"pick": pick})
		t.step({})
	eq(s.state_hash(), t.state_hash())


func test_a_buy_takes_the_price_once_and_gives_the_item_once() -> void:
	var s := _quiet({"shop_gun_chance": 0})
	_only_items(s, [_item("plate", "thorns", 2.0), _item("other")])
	s._bank(1000)
	_open_stop(s)
	var i := _ids(s).find("plate")
	var price := int(s.shop_offers[i]["price"])
	var before := s.scrap
	var ev := _pick(s, i)
	eq(before - s.scrap, price)
	eq(s.scrap_spent, price)
	eq([s.player.items.get("plate", 0), s.player.mods["thorns"], s.items_bought], [1, 2.0, 1])
	var bought := _of(ev, K.ITEM_BOUGHT)
	eq(bought.size(), 1)
	if bought.size() == 1:
		eq([bought[0]["id"], bought[0]["price"], bought[0]["item_kind"]], ["plate", price, "item"])
	_pick(s, i)
	eq([s.player.items["plate"], s.scrap, s.items_bought], [1, before - price, 1], "the second tap")


# ---------- the shelf ----------

func test_the_same_seed_brings_the_same_offers() -> void:
	var a := _quiet({}, 77)
	var b := _quiet({}, 77)
	var c := _quiet({}, 78)
	var differs := false
	for s: Sim in [a, b, c]:
		s._bank(100000)
	for number in range(1, 5):
		for s: Sim in [a, b, c]:
			_open_stop(s, number)
		for i in 5:
			eq(a.shop_offers, b.shop_offers, "stop %d, roll %d" % [number, i])
			differs = differs or a.shop_offers != c.shop_offers
			for s: Sim in [a, b, c]:
				_pick(s, Sim.PICK_REROLL)
		for s: Sim in [a, b, c]:
			_pick(s, Sim.PICK_LEAVE)
	ok(differs, "another seed brings the same offers too")


func test_a_reroll_changes_the_shelf_and_puts_nothing_on_it_twice() -> void:
	var s := _quiet()
	s._bank(1000000)
	_open_stop(s, 6)
	var changed := 0
	for i in 50:
		var before := _ids(s)
		_pick(s, Sim.PICK_REROLL)
		var now := _ids(s)
		changed += 1 if now != before else 0
		eq(now.size(), int(s.rules.t("shop_slots")), "roll %d" % i)
		var seen := {}
		for id in now:
			ok(not seen.has(id), "roll %d: %s twice" % [i, id])
			seen[id] = true
		for o in s.shop_offers:
			eq(o["sold"], false, "roll %d: sold before it was bought" % i)
	ok(changed >= 45, "only %d of 50 rerolls changed the shelf" % changed)
	eq(s.shop_rerolls, 50)


## Two games of one seed. One rerolls three times at every stop. The road ahead must be the same, step by step.
func test_rerolling_never_changes_the_road() -> void:
	var games: Array[Sim] = []
	for i in 2:
		var s := _sim({"boss_interval": 100, "boss_base_hp": 40}, 31)
		_immortal(s)
		s.player.add_stat("damage_mult", 9.0)
		s._bank(1000000)
		games.append(s)
	for i in 1500:
		var input := {"move": sin(i * 0.013)}
		if not _to_next_tick(games[0], input, 3) or not _to_next_tick(games[1], input, 0):
			return
		if _road(games[0]) != _road(games[1]):
			fail("the road differs at tick %d, after %d stops" % [games[0].tick, games[0].shop_visits])
			return
	ok(games[0].shop_visits >= 1 and games[0].shop_visits == games[1].shop_visits, "set-up: %d and %d stops" % [games[0].shop_visits, games[1].shop_visits])
	ok(games[0].scrap_spent > 0 and games[1].scrap_spent == 0, "set-up: only one of them rerolled")


## All that is on the road, and the road's own dice.
func _road(s: Sim) -> int:
	var parts: Array = [s.tick, s.distance, s.rng.state(), s.player.x, s.player.hp, s.score, s.kills, s.boss.active, s.boss.hp, s.boss.x, s.boss.z]
	for e in s.enemies.pool:
		if e.active:
			parts.append_array([e.serial, e.type_id, e.x, e.z, e.hp])
	for d in s.drops.pool:
		if d.active:
			parts.append_array([d.serial, d.x, d.z, d.value])
	for u in s.upgrades.pool:
		if u.active:
			parts.append_array([u.serial, u.reward_id, u.x, u.z])
	for t in s.traps.pool:
		if t.active:
			parts.append_array([t.serial, t.trap_id, t.x, t.z])
	return hash(parts)


func test_an_item_at_its_most_is_never_offered_again() -> void:
	var s := _quiet()
	s._bank(1000000)
	var full := {}
	for i in s.rules.items.size():
		if i % 2 == 1:
			var row: Dictionary = s.rules.items[i]
			full[row["id"]] = true
			s.player.items[row["id"]] = int(row["max"])
	_open_stop(s, 6)
	for i in 51:
		for id in _ids(s):
			ok(not full.has(id), "roll %d offers %s, of which the player holds the most" % [i, id])
		_pick(s, Sim.PICK_REROLL)


func test_the_last_copy_takes_the_item_off_the_shelf() -> void:
	var s := _quiet({"shop_gun_chance": 0})
	_only_items(s, [_item("twice", "armor_add", 1.0, 2), _item("many")])
	s._bank(100000)
	_open_stop(s)
	for copy in 2:
		var i := _ids(s).find("twice")
		ok(i >= 0, "copy %d is on offer" % (copy + 1))
		_pick(s, i)
		_pick(s, Sim.PICK_REROLL)
	eq(s.player.items["twice"], 2)
	eq(_ids(s), ["many"] as Array[String], "only the other one is left")


func test_a_stop_with_nothing_left_to_sell_can_still_be_left() -> void:
	var s := _quiet()
	_max_guns(s)
	_hold_all_but(s, ["tin_plate"])
	s._bank(100000)
	_open_stop(s, 6)
	eq(_ids(s), ["tin_plate"] as Array[String], "one item left: one offer")
	_hold_all_but(s, [])
	_pick(s, Sim.PICK_REROLL)
	eq(s.shop_offers.size(), 0, "nothing left")
	eq([s.can_buy(0), s.can_buy(-1)], [false, false])
	_pick(s, 0)
	eq(s.shop_open, true)
	_pick(s, Sim.PICK_LEAVE)
	eq(s.shop_open, false)


func test_guns_are_offered_only_when_they_fit() -> void:
	var s := _quiet({"shop_gun_chance": 1})
	s._bank(10000000)
	s.player.add_gun("smg")
	s.player.add_gun("shotgun")
	s.player.guns[0].level = int(s.rules.t("gun_max_level"))
	s.player.fire_timer = -1e9
	_open_stop(s)
	for i in 60:
		for o in s.shop_offers:
			if o["kind"] == "gun":
				ok(o["id"] in ["smg", "shotgun"], "roll %d: %s with every slot full and the pistol at the top" % [i, o["id"]])
		_pick(s, Sim.PICK_REROLL)


func test_two_new_guns_do_not_fit_in_one_free_slot() -> void:
	for seed_value in 30:
		var s := _quiet({"shop_gun_chance": 1}, seed_value)
		s.player.guns[0].level = int(s.rules.t("gun_max_level"))
		s.player.add_gun("smg")
		s.player.guns[1].level = int(s.rules.t("gun_max_level"))
		s._bank(100000)
		_open_stop(s)
		var guns: Array[int] = []
		for i in s.shop_offers.size():
			if s.shop_offers[i]["kind"] == "gun":
				guns.append(i)
		ok(guns.size() >= 2, "set-up: seed %d has %d guns on the shelf" % [seed_value, guns.size()])
		if guns.size() < 2:
			return
		_pick(s, guns[0])
		eq(s.player.guns.size(), 3, "the first one fits")
		eq(s.can_buy(guns[1]), false, "the second one does not")
		var scrap := s.scrap
		_pick(s, guns[1])
		eq([s.player.guns.size(), s.scrap], [3, scrap])


func test_an_evolved_gun_is_not_sold_again_as_its_base() -> void:
	var s := _quiet({"shop_gun_chance": 1})
	s.player.set_weapon("lightning")
	s.player.guns[0].level = int(s.rules.t("gun_max_level"))
	s.player.evolve(0)
	s._bank(10000000)
	_open_stop(s)
	for i in 60:
		ok(not _ids(s).has("lightning"), "roll %d offers the base of a gun the player holds" % i)
		_pick(s, Sim.PICK_REROLL)


func test_every_card_can_be_read() -> void:
	var s := _quiet()
	s._bank(10000000)
	_open_stop(s, 8)
	for i in 80:
		for j in s.shop_offers.size():
			var card := s.offer_card(j)
			ok(card["name"] != "" and card["lines"].size() >= 1, "%s has no text" % card["id"])
			eq(card["lines"].size(), card["lines_good"].size(), "%s: a colour for every line" % card["id"])
			eq([card["price"], card["sold"]], [s.shop_offers[j]["price"], false])
			for line: String in card["lines"]:
				ok(not line.contains("%s") and line.strip_edges() != "", "%s says '%s'" % [card["id"], line])
		_pick(s, Sim.PICK_REROLL)


# ---------- what cannot be bought at any price ----------

## Puts only this on the shelf and tries to buy it. Returns the reason the shop gives.
func _refusal(s: Sim, kind: String, id: String) -> String:
	s.shop_offers.clear()
	s.shop_offers.append({"kind": kind, "id": id, "base": 1.0, "price": 1, "sold": false})
	var why := s.why_not(0)
	eq(s.can_buy(0), why == "", "%s: '%s'" % [id, why])
	eq(s.offer_card(0)["why_not"], why, "%s: the card" % id)
	var before := [s.scrap, s.items_bought]
	_pick(s, 0)
	eq([s.scrap, s.items_bought], [int(before[0]) - 1, int(before[1]) + 1] if why == "" else before, "%s: '%s'" % [id, why])
	return why


func test_the_shop_refuses_what_would_do_nothing_or_cost_more_than_it_says() -> void:
	var s := _quiet({"armor_max": 15, "gun_slots": 2})
	_only_items(s, [_item("plate"), _item("thin", "max_hp_add", -3.0), _item("fewer", "gun_slots_add", -1.0), _item("once", "luck", 0.1, 1)])
	var vest := _item("vest")
	vest["stat2"] = "thorns"
	vest["amount2"] = 1.0
	s.rules.items.append(vest)
	s.rules.item_by_id["vest"] = vest
	s._bank(1000)
	_open_stop(s)
	s.player.armor = 14
	eq(_refusal(s, "item", "plate"), "", "one point of armour missing")
	eq(s.player.armor, 15)
	eq(_refusal(s, "item", "plate"), "Armour is full")
	eq(_refusal(s, "item", "vest"), "", "it has more than armour to give")
	s.player.max_hp = 4
	s.player.hp = 4
	eq(_refusal(s, "item", "thin"), "", "4 - 3 leaves one")
	eq(s.player.max_hp, 1)
	s.player.max_hp = 3
	eq(_refusal(s, "item", "thin"), "Needs more max HP than you have")
	eq(_refusal(s, "item", "once"), "")
	eq(_refusal(s, "item", "once"), "You hold the most there is")
	eq(_refusal(s, "gun", "smg"), "", "the second slot is free")
	eq(_refusal(s, "gun", "laser"), "No gun slot free")
	s.player.guns[0].level = int(s.rules.t("gun_max_level"))
	eq(_refusal(s, "gun", "pistol"), "Already at its top level")
	eq(_refusal(s, "item", "fewer"), "", "two slots, one to give")
	eq(_refusal(s, "item", "fewer"), "You have no gun slot to give up")


func test_an_item_with_nothing_to_act_on_is_not_on_the_shelf() -> void:
	for case: Array in [["crit_mult_add", "crit_chance", ""], ["splash_mult", "volatile", ""], ["splash_mult", "", "rocket"]]:
		var s := _quiet({"shop_gun_chance": 0})
		_only_items(s, [_item("idle", case[0], 0.5), _item("other")])
		s._bank(10000)
		_open_stop(s)
		eq(_ids(s), ["other"] as Array[String], "%s with nothing to act on" % case[0])
		if case[1] != "":
			s.player.add_stat(case[1], 0.1)
		else:
			s.player.add_gun(case[2])
		_pick(s, Sim.PICK_REROLL)
		ok(_ids(s).has("idle"), "%s with %s%s" % [case[0], case[1], case[2]])


func test_a_gun_level_and_a_new_gun_have_their_own_price() -> void:
	var s := _quiet({"shop_gun_chance": 1, "shop_gun_level_price": 31, "shop_gun_price": 47})
	s._bank(100000)
	_open_stop(s)
	var seen := {}
	for i in 40:
		for o in s.shop_offers:
			var held: bool = o["id"] == "pistol"
			seen[held] = true
			eq(o["price"], 31 if held else 47, "%s" % o["id"])
		_pick(s, Sim.PICK_REROLL)
	eq(seen.size(), 2, "set-up: a level and a new gun were both on offer")


func test_the_stat_sheet_shows_what_is_left() -> void:
	var s := _quiet()
	s.player.add_stat("armor_add", 9.0)
	s.player.add_stat("revive", 2.0)
	s.player.add_stat("damage_mult", -0.1)
	eq(_sheet(s), {"revive": Rules.stat_text("revive", 2.0), "damage_mult": "-10% damage"}, "armour is on the road screen, not here")
	s.player.revives_used = 1
	eq(_sheet(s).get("revive"), Rules.stat_text("revive", 1.0), "one used")
	s.player.revives_used = 2
	eq(_sheet(s).has("revive"), false, "both used")


func _sheet(s: Sim) -> Dictionary:
	var out := {}
	for row in s.stat_sheet():
		out[row["stat"]] = row["text"]
	return out


# ---------- rarity ----------

func test_no_tier_is_sold_before_its_first_stop() -> void:
	var latest := 1
	for r in _rules().rarities:
		latest = maxi(latest, int(r["first_wave"]))
	ok(latest > 1, "set-up: some tier comes later")
	for number in range(1, latest + 1):
		var s := _quiet({"shop_gun_chance": 0}, number)
		s.player.add_stat("luck", 20.0)  # luck must not bring it early either
		s._bank(10000000)
		_open_stop(s, number)
		var seen := {}
		for i in 100:
			for id in _ids(s):
				var tier: String = s.rules.item_by_id[id]["rarity"]
				seen[tier] = true
				var first := int(s.rules.rarity_by_id[tier]["first_wave"])
				ok(first <= number, "%s (%s) at stop %d, its first stop is %d" % [id, tier, number, first])
			_pick(s, Sim.PICK_REROLL)
		for r in s.rules.rarities:
			if int(r["first_wave"]) <= number and int(r["weight"]) > 0:
				ok(seen.has(r["id"]), "%s is never seen at stop %d in 100 rolls" % [r["id"], number])


func test_the_chance_of_a_tier_grows_to_its_limit_and_luck_scales_all_but_the_first() -> void:
	var s := _quiet()
	var first: Dictionary = s.rules.rarities[0]
	first.merge({"weight": 100, "weight_per_wave": 0, "weight_max": 100, "first_wave": 1}, true)
	s.rules.rarities[1].merge({"weight": 10, "weight_per_wave": 5, "weight_max": 22, "first_wave": 2}, true)
	for case: Array in [[1, 0.0, 0.0], [2, 0.0, 10.0], [4, 0.0, 20.0], [5, 0.0, 22.0], [50, 0.0, 22.0], [2, 0.5, 15.0], [4, -0.5, 10.0], [4, -9.0, 0.0]]:
		s.shop_visits = case[0]
		s.player.mods["luck"] = case[1]
		var w := s.rarity_weights()
		var second: float = case[2]
		ok(is_equal_approx(w[1], second), "stop %d, luck %s: %.2f, want %.2f" % [case[0], case[1], w[1], second])
		ok(is_equal_approx(w[0], 100.0), "stop %d, luck %s: the first tier is %.2f" % [case[0], case[1], w[0]])


func test_luck_moves_the_shelf_to_the_better_tiers() -> void:
	var share: Array[float] = []
	for luck: float in [-1.0, 0.0, 1.5]:
		var s := _quiet({"shop_gun_chance": 0}, 9)
		s.player.add_stat("luck", luck)
		s._bank(100000000)
		_open_stop(s, 6)
		var plain := 0
		var all := 0
		for i in 300:
			for id in _ids(s):
				all += 1
				plain += 1 if s.rules.item_by_id[id]["rarity"] == s.rules.rarities[0]["id"] else 0
			_pick(s, Sim.PICK_REROLL)
		share.append(float(plain) / all)
	eq(share[0], 1.0, "with all luck gone only the first tier is sold")
	ok(share[1] < 0.9 and share[2] < share[1] - 0.05, "share of the first tier: %s for luck -1, 0 and 1.5" % [share])


# ---------- prices ----------

func test_prices_by_hand() -> void:
	# stop, price of the tier, multiplier, discount, want (growth 0.1 a stop, discount at most 0.5)
	for case: Array in [
		[1, 50, 1.5, 0.0, 75], [3, 50, 1.5, 0.0, 90], [1, 50, 1.5, 0.25, 57], [1, 50, 1.5, 0.5, 38], [1, 50, 1.5, 5.0, 38],
		[1, 50, 1.5, -0.25, 94], [2, 100, 1.0, 0.0, 110], [1, 1, 0.01, 0.0, 1], [1, 1, 0.01, 0.5, 1], [11, 100, 1.0, -1.0, 400],
	]:
		eq(_shelf_price(case[0], case[1], case[2], case[3]), int(case[4]), "stop %d, tier %d x %s, discount %s" % [case[0], case[1], case[2], case[3]])


func test_every_offer_costs_at_least_one_and_more_at_a_later_stop() -> void:
	var last := {}
	for number: int in [1, 5, 12]:
		var s := _quiet({}, 3)
		s.player.add_stat("shop_discount", 99.0)
		s._bank(10000000)
		_open_stop(s, number)
		var now := {}
		for i in 60:
			for o in s.shop_offers:
				ok(int(o["price"]) >= 1, "%s costs %d" % [o["id"], o["price"]])
				now[o["id"]] = int(o["price"])
			_pick(s, Sim.PICK_REROLL)
		for id: String in now:
			if last.has(id):
				var before: int = last[id]
				var price: int = now[id]
				ok(price > before, "%s: %d at stop %d, %d at the earlier stop" % [id, price, number, before])
		last = now


func test_a_discount_bought_here_lowers_the_rest_of_the_shelf() -> void:
	var s := _quiet({"shop_gun_chance": 0, "shop_discount_max": 0.5})
	_only_items(s, [_item("card", "shop_discount", 0.25), _item("other")])
	s.rules.rarities[0]["price"] = 100
	s._bank(1000)
	_open_stop(s)
	var other := _ids(s).find("other")
	eq(s.shop_offers[other]["price"], 100)
	_pick(s, _ids(s).find("card"))
	eq(s.shop_offers[other]["price"], 75)
	var scrap := s.scrap
	_pick(s, other)
	eq(scrap - s.scrap, 75, "and that is what it costs")


func test_each_reroll_costs_more_and_the_next_stop_starts_again() -> void:
	var s := _quiet({"shop_reroll_base": 4, "shop_reroll_step": 3, "shop_price_growth": 0.5})
	s._bank(1000)
	for case: Array in [[1, [4, 7, 10]], [3, [8, 14, 20]]]:
		_open_stop(s, case[0])
		for want: int in case[1]:
			eq(s.reroll_cost(), want, "stop %d" % case[0])
			var before := s.scrap
			_pick(s, Sim.PICK_REROLL)
			eq(before - s.scrap, want, "stop %d" % case[0])
		_pick(s, Sim.PICK_LEAVE)


func test_a_free_reroll_is_free_once_a_stop_and_does_not_raise_the_price() -> void:
	var s := _quiet({"shop_reroll_base": 4, "shop_reroll_step": 3, "shop_price_growth": 0})
	s.player.add_stat("reroll_free", 1.0)
	for number: int in [1, 2]:
		_open_stop(s, number)
		s.scrap = 0
		eq([s.reroll_cost(), s.can_reroll()], [0, true], "stop %d" % number)
		_pick(s, Sim.PICK_REROLL)
		eq([s.shop_rerolls, s.scrap], [1, 0], "stop %d" % number)
		eq([s.reroll_cost(), s.can_reroll()], [4, false], "stop %d: the next one costs the first price" % number)
		_pick(s, Sim.PICK_LEAVE)


# ---------- what the stop gives ----------

func test_interest_is_a_share_of_the_scrap_up_to_its_limit() -> void:
	for case: Array in [[0, 0], [9, 0], [95, 9], [400, 40], [100000, 40]]:
		var s := _quiet({"interest_max": 40})
		s.player.add_stat("interest", 0.1)
		s._bank(case[0])
		_open_stop(s)
		eq([s.scrap, s.shop_interest], [int(case[0]) + int(case[1]), int(case[1])], "interest on %d" % case[0])
	var t := _quiet()
	t._bank(95)
	_open_stop(t)
	eq(t.scrap, 95, "no interest without the stat")


func test_the_heal_at_a_stop_ends_at_full_health() -> void:
	for case: Array in [[2, 99, 5, 3], [2, 1, 3, 1], [5, 99, 5, 0]]:
		var s := _quiet()
		s.player.max_hp = 5
		s.player.hp = case[0]
		s.player.add_stat("heal_on_stop", float(case[1]))
		s.shop_pending = 1
		s.step({})
		eq([s.player.hp, s.shop_healed], [int(case[2]), int(case[3])], "from %d of 5 with %d" % [case[0], case[1]])
		eq(_of(s.events, K.PLAYER_HEALED).size(), 1 if int(case[3]) > 0 else 0, "from %d of 5 with %d" % [case[0], case[1]])


func test_free_towers_stand_on_the_road_and_only_those_that_stand_are_counted() -> void:
	for slots: int in [6, 1]:
		var s := _quiet({"tower_pool": slots})
		s.player.add_stat("tower_per_boss", 3.0)
		s.player.x = 6.9
		_open_stop(s)
		eq(s.towers.active_count(), 0, "none while the stop is open")
		_pick(s, Sim.PICK_LEAVE)
		var want := mini(3, slots)
		eq([s.towers.active_count(), s.towers_deployed], [want, want], "%d places" % slots)
		var half := s.rules.t("road_width") / 2.0
		var spots := {}
		for t in s.towers.pool:
			ok(not t.active or absf(t.x) <= half, "a tower at x %.1f" % t.x)
			if t.active:
				spots[snappedf(t.x, 0.01)] = true
		eq(spots.size(), want, "two towers on one spot at the edge: %s" % [spots.keys()])

extends "res://tests/test_case.gd"
## Helpers for the Pit Stop tests (test_scrap, test_shop, test_items, test_runners). The tables in data/ are still
## being balanced, so a test that needs an exact number sets that number itself (tweak, _only_items).

const Sim = preload("res://scripts/sim/sim.gd")
const Rules = preload("res://scripts/sim/rules.gd")
const Loader = preload("res://scripts/data/rules_loader.gd")
const GLog = preload("res://scripts/log/logger.gd")
const Sinks = preload("res://scripts/log/sinks.gd")
const Events = preload("res://scripts/sim/events.gd")
const K = Events.Kind


func _logger() -> GLog:
	var logger := GLog.new()
	logger.mirror_errors_to_engine = false
	logger.add_sink(Sinks.Memory.new())
	return logger


func _rules(tweak := {}) -> Rules:
	var rules: Rules = Loader.load_rules()
	for key: String in tweak:
		if not rules.tuning.has(key):
			fail("set-up: no tuning key %s" % key)
		rules.tuning[key] = float(tweak[key])
	return rules


func _sim(tweak := {}, seed_value := 1, runner := "rookie") -> Sim:
	return Sim.new(_rules(tweak), seed_value, _logger(), {"character": runner})


## An empty road: no waves, no drops, no traps, no boss, no shots. Only what the test puts there exists.
func _quiet(tweak := {}, seed_value := 1, runner := "rookie") -> Sim:
	var t := {"upgrade_spawn_per_second": 0, "trap_spawn_per_second": 0, "boss_interval": 1e9, "first_weapon_seconds": 1e9}
	t.merge(tweak, true)
	return _hush(_sim(t, seed_value, runner))


func _hush(s: Sim) -> Sim:
	s.enemies.pause_spawning()
	s.player.fire_timer = -1e9
	return s


## A player the road cannot kill during a long game.
func _immortal(s: Sim) -> void:
	s.player.max_hp = 1000000
	s.player.hp = 1000000


func _place(s: Sim, type_id: String, x: float, z: float) -> Variant:
	var e = s.enemies._inactive()
	s.enemies._activate(e, type_id, x, z)
	return e


func _run(s: Sim, ticks: int, input := {}) -> Array[Dictionary]:
	var all: Array[Dictionary] = []
	for i in ticks:
		s.step(input)
		all.append_array(s.events)
	return all


func _of(events: Array, kind: int) -> Array:
	return events.filter(func(e: Dictionary) -> bool: return e["kind"] == kind)


# ---------- the pit stop ----------

## Opens a pit stop the way a dead boss without a loot card does. number: which stop of the run this is.
func _open_stop(s: Sim, number := 0) -> void:
	if number > 0:
		s.shop_visits = number - 1
	s.shop_pending += 1
	s.step({})
	if not s.shop_open:
		fail("set-up: the pit stop did not open")


func _pick(s: Sim, pick: Variant) -> Array[Dictionary]:
	s.step({"pick": pick})
	return s.events.duplicate()


## Only these items exist, so an exact price or count does not hang on items.tsv.
func _only_items(s: Sim, rows: Array[Dictionary]) -> void:
	s.rules.items = rows
	s.rules.item_by_id = {}
	for row in rows:
		s.rules.item_by_id[row["id"]] = row


## An item of the first tier with one stat.
func _item(id: String, stat := "armor_add", amount := 1.0, most := 99, price_mult := 1.0) -> Dictionary:
	var first: Dictionary = _first_tier
	return {"id": id, "name": id, "rarity": first.get("id", "common"), "max": most, "price_mult": price_mult, "stat1": stat, "amount1": amount,
		"stat2": "-", "amount2": 0.0, "stat3": "-", "amount3": 0.0}


var _first_tier: Dictionary = (Loader.load_rules() as Rules).rarities[0]


## Steps until time passes. In a stop it buys what it can (buy), rerolls this often, then leaves. Never hangs.
func _to_next_tick(s: Sim, input: Dictionary, rerolls := 0, buy := false) -> bool:
	var tick := s.tick
	for i in 100:
		var inp := input.duplicate()
		if s.shop_open:
			inp["pick"] = Sim.PICK_LEAVE
			if s.shop_rerolls < rerolls and s.can_reroll():
				inp["pick"] = Sim.PICK_REROLL
			elif buy:
				for offer in s.shop_offers.size():
					if s.can_buy(offer):
						inp["pick"] = offer
		elif s.waiting():
			inp["pick"] = 0
		s.step(inp)
		if s.tick != tick or s.over:
			return true
	fail("no time passed in 100 steps at tick %d" % s.tick)
	return false

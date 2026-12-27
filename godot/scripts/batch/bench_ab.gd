extends SceneTree
## Sim cost for comparing two versions of the code on a busy machine. It plays the same worst case as
## bench_sim's quiet mode (Insane spawn rate, minigun with extra bullets, a player who cannot die) and prints
## how much work was done. It does not time itself: measure the CPU time of the whole process from outside
## (.local/tools/bench_ab.ps1 does), because wall time swings by 50% when anything else is running.
## Written to load against the code before the Pit Stop update too, so nothing here names a new member.
##   godot --headless --path godot --script res://scripts/batch/bench_ab.gd [-- --items] [--steps=7200]

const Sim = preload("res://scripts/sim/sim.gd")
const Loader = preload("res://scripts/data/rules_loader.gd")
const GLog = preload("res://scripts/log/logger.gd")
const Bot = preload("res://scripts/batch/simple_bot.gd")
const Sinks = preload("res://scripts/log/sinks.gd")


func _init() -> void:
	var rules = Loader.load_rules()
	if not rules.ok():
		print("rules failed: ", rules.errors)
		quit(1)
		return
	var steps := 7200
	var items := false
	for a in OS.get_cmdline_user_args():
		if a == "--items":
			items = true
		elif a.begins_with("--steps="):
			steps = int(a.get_slice("=", 1))
	var bullets := 0
	var enemies := 0
	var kills := 0
	for seed_value in [1, 2, 3]:
		var log := GLog.new()
		log.min_level = GLog.Level.WARN
		log.add_sink(Sinks.Memory.new())
		var s = Sim.new(rules, seed_value, log)
		s.enemies.set_manual_interval(0.3)
		s.player.set_weapon("minigun")
		s.player.mods["extra_bullets"] = 2.0
		s.player.hp = 1000000
		s.player.max_hp = 1000000
		if items:
			s.player.mods["volatile"] = 0.36
			s.player.mods["thorns"] = 6.0
			s.player.mods["lifesteal"] = 0.12
			s.player.mods["wave_add"] = 2.0
			s.player.mods["graze_scrap"] = 2.0
		var bot = Bot.new()
		if "collect_scrap" in bot:
			bot.collect_scrap = false  # steer as before the update; scrap then piles up on the road (its worst case)
		var has_shop: bool = "shop_open" in s
		for i in steps:
			var inp := {"move": bot.decide(s)}
			if has_shop and s.shop_open:
				inp["pick"] = 9  # Sim.PICK_LEAVE: buy nothing
			elif not s.choices.is_empty():
				inp["pick"] = 0
			s.step(inp)
			bullets += s.bullets.active_count()
			enemies += s.enemies.active_count()
		kills += s.kills
	var n := 3.0 * steps
	print("AB items=%s steps=%d bullets_per_step=%.1f enemies_per_step=%.1f kills=%d" % [items, int(n), bullets / n, enemies / n, kills])
	quit(0)

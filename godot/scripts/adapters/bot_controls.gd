extends "res://scripts/ports/controls.gd"
## The headless batch bot, steering the windowed game (used to drive and record the game without a person).
##
## Two options for pictures and checks (set from the command line by play_mode):
##   --bot=still      it never steers, so the run ends soon (the end screen)
##   --hold-stop=N    it plays on, and then stays in pit stop number N without buying or leaving

const Bot = preload("res://scripts/batch/simple_bot.gd")

var _bot := Bot.new()
var _still := false
var _hold_stop := 0


func configure(args: Dictionary) -> void:
	_still = str(args.get("bot", "")) == "still"
	_hold_stop = int(args.get("hold-stop", 0))


func read(sim: Object) -> Dictionary:
	var inp := {"move": 0.0 if _still else _bot.decide(sim)}
	if sim.waiting() and not (sim.shop_open and _hold_stop > 0 and sim.shop_visits >= _hold_stop):
		inp["pick"] = _bot.pick(sim)
	return inp


func name() -> String:
	return "bot"

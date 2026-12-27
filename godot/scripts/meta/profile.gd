extends RefCounted
## What is kept between runs, and which runners that opens. Pure: no file, no clock, no node.
## A profile is a plain Dictionary with exactly the keys of empty(). Every number in it is a whole int, metres too
## (rounded down, as the HUD shows them), so a goal opens at the number the player reads.

## No runner has been picked yet: the one every sim starts with.
const FIRST_RUNNER := "rookie"
const ALWAYS_OPEN := "-"
## More than anyone can play together, and still exact as a float.
const MOST := 1_000_000_000_000
const LONGEST_ID := 64
const MOST_RUNNERS := 200

## Profile key -> the key of Sim.run_summary() that is added to it after every run.
const TOTALS := {
	"total_kills": "kills",
	"total_bosses": "bosses",
	"total_scrap": "scrap_collected",
	"total_items": "items_bought",
	"total_evolutions": "evolutions",
	"total_towers": "towers_deployed",
}
## Profile key -> the key of Sim.run_summary() it is the largest of.
const BESTS := {
	"best_distance": "distance",
	"best_bosses": "bosses",
	"best_scrap_held": "scrap_peak",
	"best_gun_level": "best_gun_level",
}
## The profile keys a runner may be unlocked by: [goal, unit for one, unit for more, the player's own number].
const GOALS := {
	"runs": ["Finish %s", " run", " runs", "%s so far"],
	"best_distance": ["Reach %s in one run", " m", " m", "best %s"],
	"total_kills": ["Take down %s in total", " enemy", " enemies", "%s so far"],
	"total_bosses": ["Beat %s in total", " boss", " bosses", "%s so far"],
	"best_bosses": ["Beat %s in one run", " boss", " bosses", "best %s"],
	"total_scrap": ["Bank %s in total", " scrap", " scrap", "%s so far"],
	"best_scrap_held": ["Hold %s at once", " scrap", " scrap", "best %s"],
	"total_items": ["Buy %s at pit stops", " thing", " things", "%s so far"],
	"total_evolutions": ["Evolve %s in total", " gun", " guns", "%s so far"],
	"total_towers": ["Put up %s in total", " tower", " towers", "%s so far"],
	"best_gun_level": ["Raise a gun to level %s", "", "", "best %s"],
}


static func empty() -> Dictionary:
	var out := {"runs": 0}
	for key: String in TOTALS:
		out[key] = 0
	for key: String in BESTS:
		out[key] = 0
	out["best_by_runner"] = {}
	# Ids of the runners that have opened. They stay open when a later version asks more for them.
	out["opened"] = []
	out["last_runner"] = FIRST_RUNNER
	return out


## A profile that is safe to use, from whatever a file held. What is not a sensible value becomes the empty one.
static func sanitize(d: Variant) -> Dictionary:
	var out := empty()
	if typeof(d) != TYPE_DICTIONARY:
		return out
	var found: Dictionary = d
	out["runs"] = _count(found.get("runs"))
	for key: String in TOTALS:
		out[key] = _count(found.get(key))
	for key: String in BESTS:
		out[key] = _count(found.get(key))
	var bests: Dictionary = out["best_by_runner"]
	var found_bests: Variant = found.get("best_by_runner")
	if typeof(found_bests) == TYPE_DICTIONARY:
		for id in found_bests:
			if _is_id(id) and bests.size() < MOST_RUNNERS:
				bests[str(id)] = _count(found_bests[id])
	out["opened"] = _ids(found.get("opened"))
	if _is_id(found.get("last_runner")):
		out["last_runner"] = str(found["last_runner"])
	return out


## The profile after one more finished run. `profile` itself is not changed. Call it once per run.
## Every one of `runners` (rows of characters.tsv) that is open now is written down in "opened".
static func apply_run(profile: Dictionary, summary: Dictionary, runners: Array = []) -> Dictionary:
	var out := sanitize(profile)
	out["runs"] = _sum(out["runs"], 1)
	for key: String in TOTALS:
		out[key] = _sum(out[key], _count(summary.get(TOTALS[key])))
	for key: String in BESTS:
		out[key] = maxi(out[key], _count(summary.get(BESTS[key])))
	if _is_id(summary.get("character")):
		var id := str(summary["character"])
		var bests: Dictionary = out["best_by_runner"]
		bests[id] = maxi(_count(bests.get(id)), _count(summary.get("distance")))
		out["last_runner"] = id
	var opened: Array = out["opened"]
	for row: Dictionary in runners:
		if unlocked(out, row) and not opened.has(row["id"]) and opened.size() < MOST_RUNNERS:
			opened.append(str(row["id"]))
	return out


## Open once, open for ever. A goal on a key that is not in GOALS never opens.
static func unlocked(profile: Dictionary, runner_row: Dictionary) -> bool:
	var stat: String = runner_row["unlock_stat"]
	if stat == ALWAYS_OPEN or _ids(profile.get("opened")).has(runner_row["id"]):
		return true
	return GOALS.has(stat) and _count(profile.get(stat)) >= _need(runner_row)


## {have: int, need: int, text: String}. The text is "" for a runner that is always open.
static func progress(profile: Dictionary, runner_row: Dictionary) -> Dictionary:
	var stat: String = runner_row["unlock_stat"]
	if stat == ALWAYS_OPEN:
		return {"have": 0, "need": 0, "text": ""}
	var need := _need(runner_row)
	if not GOALS.has(stat):
		return {"have": 0, "need": need, "text": "Unknown goal: %s" % stat}
	var have := _count(profile.get(stat))
	var words: Array = GOALS[stat]
	var goal: String = words[0]
	var own: String = words[3]
	return {"have": have, "need": need, "text": "%s (%s)" % [goal % _amount(need, words), own % _amount(have, words)]}


## Ids of the runners that `after` opens and `before` did not, in the order of `runners`.
static func newly_unlocked(before: Dictionary, after: Dictionary, runners: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for row: Dictionary in runners:
		if unlocked(after, row) and not unlocked(before, row):
			out.append(str(row["id"]))
	return out


## The locked runner the player is closest to: {id, name, have, need, text}, {} when every runner is open.
static func nearest_goal(profile: Dictionary, runners: Array) -> Dictionary:
	var out := {}
	var best := -1.0
	for row: Dictionary in runners:
		if unlocked(profile, row):
			continue
		var goal := progress(profile, row)
		var part := float(goal["have"]) / maxf(1.0, float(goal["need"]))
		if part > best:
			best = part
			out = {"id": row["id"], "name": row["name"]}
			out.merge(goal)
	return out


static func _need(runner_row: Dictionary) -> int:
	return ceili(float(runner_row["unlock_amount"]))


## A whole number from 0 to MOST; 0 for anything that is not a number.
static func _count(value: Variant) -> int:
	if typeof(value) == TYPE_INT:
		return clampi(value, 0, MOST)
	if typeof(value) == TYPE_FLOAT and is_finite(value):
		return int(clampf(value, 0.0, float(MOST)))
	return 0


static func _sum(a: int, b: int) -> int:
	return mini(a + b, MOST)


static func _is_id(value: Variant) -> bool:
	if typeof(value) != TYPE_STRING and typeof(value) != TYPE_STRING_NAME:
		return false
	var length := str(value).length()
	return length > 0 and length <= LONGEST_ID


## The ids in a list from a file, each once.
static func _ids(value: Variant) -> Array:
	var out: Array = []
	if typeof(value) != TYPE_ARRAY:
		return out
	for id in value:
		if _is_id(id) and not out.has(str(id)) and out.size() < MOST_RUNNERS:
			out.append(str(id))
	return out


static func _amount(n: int, words: Array) -> String:
	var unit: String = words[1] if n == 1 else words[2]
	return _thousands(n) + unit


static func _thousands(n: int) -> String:
	var digits := str(n)
	var out := ""
	while digits.length() > 3:
		out = "," + digits.right(3) + out
		digits = digits.left(-3)
	return digits + out

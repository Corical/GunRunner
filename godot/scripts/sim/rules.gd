extends RefCounted
## Validated game rules built from already-parsed table rows (no file access here; see data/rules_loader.gd).
## Cross-checks every reference between tables. A Rules with errors must not be used to run a game.

const TABLES := {
	"weapons": ["id", "name", "fire_rate", "damage", "bullet_count", "bullet_spread", "bullet_size", "bullet_color", "max_range", "penetration", "splash_radius", "detonates", "chain_arcs"],
	"enemies": ["id", "name", "hp", "speed", "color", "size", "score", "switches_lanes", "behaviour"],
	"towers": ["id", "name", "color", "duration", "radius", "burn_damage", "slow_multiplier", "poison_duration", "poison_damage"],
	"effectiveness": ["id", "weapon", "enemy", "multiplier"],
	"evolutions": ["id", "base", "perk"],
	"rewards": ["id", "kind", "weight", "label", "color"],
	"spawns": ["id", "start"],
	"tuning": ["id", "value", "source"],
	"perks": ["id", "name", "desc", "stat", "amount", "max_stacks", "weight", "cost_stat", "cost_amount"],
	"weapon_looks": ["id", "kick_ms", "kick_amp", "muzzle_color", "muzzle_sparks", "muzzle_smoke", "bullet_stretch",
		"bullet_arc", "bullet_grow", "smoke_trail", "model_length", "model_radius", "model", "model_scale", "model_yaw"],
	"traps": ["id", "name", "effect", "amount", "seconds", "weight", "label", "color"],
	"character_looks": ["id", "model", "scale", "yaw", "anim"],
	"bosses": ["id", "name", "color", "hp_mult", "speed", "steer", "contact_dx", "contact_damage", "hold_z", "hold_seconds", "strafe",
		"summon_every", "summon_count", "summon_enemy", "shoot_every", "shot_speed", "shot_damage"],
	"rarities": ["id", "name", "color", "price", "weight", "weight_per_wave", "weight_max", "first_wave"],
	"items": ["id", "name", "rarity", "max", "price_mult", "stat1", "amount1", "stat2", "amount2", "stat3", "amount3"],
	"characters": ["id", "name", "tagline", "start_gun", "scrap", "stat1", "amount1", "stat2", "amount2", "stat3", "amount3",
		"stat4", "amount4", "unlock_stat", "unlock_amount"],
}

## The runner every run has when none is chosen; it must exist and be open from the first run.
const DEFAULT_CHARACTER := "rookie"
## Keys of the saved profile a runner's unlock_stat may name (scripts/meta/profile.gd keeps the numbers).
const UNLOCK_KEYS := ["runs", "best_distance", "total_kills", "total_bosses", "best_bosses", "total_scrap",
	"best_scrap_held", "total_items", "total_evolutions", "total_towers", "best_gun_level"]
## Stat columns a row may carry: items 3, runners 4.
const ITEM_STAT_COLUMNS := 3
const CHARACTER_STAT_COLUMNS := 4

const REWARD_KINDS := ["weapon", "tower", "heal", "armor", "maxhp", "frenzy", "speed"]
const DEFAULT_WEAPON := "pistol"

## Every tuning key the sim reads. A key in tuning.tsv that is not here is dead data and an error.
const TUNING_KEYS := [
	"game_speed", "road_width", "initial_hp", "max_hp", "player_z", "player_move_speed", "player_road_margin",
	"player_accel", "player_drag_gain", "player_drag_max_speed", "enemy_hp_per_100m", "xp_base", "xp_growth",
	"muzzle_z_offset", "enemy_speed", "enemy_spawn_distance", "enemy_spawn_jitter", "enemy_despawn_z", "enemy_pool",
	"enemy_road_margin", "enemy_radius_per_size", "spawn_interval", "spawn_interval_min", "spawn_interval_decay",
	"wave_size_max", "wave_size_metres", "spawn_min_gap", "spawn_tries", "flanker_first_min", "flanker_first_extra",
	"flanker_retarget_min", "flanker_retarget_extra", "flanker_lateral_speed", "flanker_lock_distance", "burn_tick", "poison_tick",
	"bullet_speed", "bullet_despawn_z", "bullet_pool", "bullet_spread_speed", "bullet_hit_radius",
	"splash_max_victims", "enemy_hit_player_radius", "upgrade_spawn_per_second", "upgrade_ice_hp", "upgrade_speed",
	"upgrade_pool", "upgrade_despawn_z", "upgrade_radius", "pickup_dx", "pickup_dz", "heal_amount", "armor_amount",
	"maxhp_amount", "frenzy_seconds", "frenzy_damage_mult", "speed_buff_seconds", "speed_buff_rate_mult", "tower_z",
	"tower_pool", "boss_interval", "boss_base_hp", "boss_hp_per_wave", "boss_spawn_z", "boss_radius",
	"boss_speed_bonus_at_zero_hp", "boss_contact_player_radius", "boss_pushback", "boss_score_per_wave",
	"boss_shot_radius", "boss_shot_pool",
	"trap_spawn_per_second", "trap_hp", "trap_pool", "trap_sway_amplitude", "trap_sway_speed", "upgrade_sway_amplitude",
	"upgrade_sway_speed", "upgrade_pair_chance", "drop_min_gap", "first_weapon_seconds", "first_weapon_ice_hp", "gun_slots", "gun_max_level", "gun_level_damage", "gun_slot_spacing", "chain_range", "chain_falloff", "chain_min",
	"chain_arcs_per_level", "bomber_fuse", "bomber_blast_radius", "bomber_blast_damage", "bomber_enemy_damage",
	"healer_every", "healer_radius", "healer_amount", "split_count", "split_spacing", "shield_hp", "escalation_start", "escalation_every", "escalation_wave_add",
	"wave_size_cap", "elite_per_tier", "elite_max", "elite_hp_mult", "elite_size_mult", "elite_score_mult", "formation_start",
	"formation_chance", "formation_chance_per_tier", "formation_chance_max", "formation_gap", "formation_spacing", "curse_max_hp",
	"enemy_hp_growth_per_100m", "enemy_damage_every_tiers", "armor_max",
	"scrap_pool", "scrap_per_score", "scrap_dx", "scrap_dz", "scrap_pull_range", "scrap_pull_ahead", "scrap_pull_speed",
	"boss_scrap_base", "boss_scrap_per_wave", "shop_slots", "shop_gun_chance", "shop_gun_price", "shop_gun_level_price", "range_floor", "shop_price_growth",
	"shop_reroll_base", "shop_reroll_step", "shop_discount_max", "dodge_max", "interest_max", "combo_damage_cap",
	"scrap_damage_cap", "thorns_radius", "volatile_radius", "volatile_share", "revive_seconds", "near_miss_width",
	"near_miss_score",
]
## Chances: must lie in 0..1.
const TUNING_PROBABILITY := ["upgrade_pair_chance", "shop_gun_chance", "shop_discount_max", "dodge_max"]
## Keys with a ceiling. shop_slots: picks 8 and 9 mean reroll and leave (sim.gd), so an offer may never sit there.
const TUNING_MAX := {"shop_slots": 8.0}

## Range checks for tuning (Fable review #6: xp_growth < 1 made xp_needed() round to 0 and the level-up loop never
## ended). Every key must be >= 0 unless listed in TUNING_NEGATIVE_OK; keys here need at least this value.
const TUNING_NEGATIVE_OK := ["player_z", "enemy_despawn_z", "upgrade_despawn_z"]
const TUNING_MIN := {
	"game_speed": 0.01, "road_width": 1.0, "initial_hp": 1.0, "max_hp": 1.0, "player_move_speed": 0.01,
	"enemy_speed": 0.01, "enemy_pool": 1.0, "enemy_radius_per_size": 0.01, "spawn_interval": 0.05,
	"spawn_interval_min": 0.05, "wave_size_max": 1.0, "wave_size_metres": 1.0, "spawn_tries": 1.0,
	"burn_tick": 0.05, "poison_tick": 0.05, "bullet_speed": 0.01, "bullet_pool": 1.0, "bullet_hit_radius": 0.01,
	"upgrade_ice_hp": 1.0, "upgrade_speed": 0.01, "upgrade_pool": 1.0, "upgrade_radius": 0.01, "tower_pool": 1.0,
	"boss_interval": 1.0, "boss_base_hp": 1.0, "boss_radius": 0.01, "boss_shot_radius": 0.01, "boss_shot_pool": 1.0, "xp_base": 1.0, "xp_growth": 1.0,
	"trap_hp": 1.0, "trap_pool": 1.0, "frenzy_damage_mult": 1.0, "speed_buff_rate_mult": 0.01,
	"scrap_pool": 1.0, "scrap_dx": 0.01, "scrap_dz": 0.01, "shop_slots": 1.0, "shop_gun_price": 1.0, "shop_gun_level_price": 1.0, "range_floor": 1.0,
	"combo_damage_cap": 1.0, "scrap_damage_cap": 1.0, "volatile_radius": 0.01, "thorns_radius": 0.01,
}

var errors: PackedStringArray = []
var weapons := {}        ## id -> row
var enemies := {}        ## id -> row
var enemy_ids: PackedStringArray = []   ## table order (stable iteration)
var towers := {}         ## id -> row
var effectiveness := {}  ## "weapon|enemy" -> multiplier
var evolution_of := {}   ## base gun id -> evolutions.tsv row
var base_of := {}        ## evolved gun id -> the base gun id
var rewards: Array[Dictionary] = []     ## rows in roll order
var spawn_bands: Array[Dictionary] = [] ## {id, start, weights: Array of [enemy_id, weight]} ascending by start
var tuning := {}         ## id -> float
var perks: Array[Dictionary] = []  ## rows in table order (roll order)
var traps: Array[Dictionary] = []  ## rows in roll order
var trap_by_id := {}  ## id -> row
var bosses: Array = []  ## bosses.tsv rows in order; wave n fights bosses[(n - 1) % size]
var character_looks := {}  ## "player" / enemy id / boss id -> presentation row (the sim never reads it)
var rarities: Array[Dictionary] = []    ## shop tiers, lowest first
var rarity_by_id := {}   ## id -> row
var items: Array[Dictionary] = []       ## pit stop items in table order (roll order)
var item_by_id := {}     ## id -> row
var characters: Array[Dictionary] = []  ## runners in table order (the order the picker shows them)
var character_by_id := {}  ## id -> row


## Half the road an enemy may use, read from raw tuning rows (the bosses table is checked before tuning is built).
static func tuning_half_road(tables: Dictionary) -> float:
	var v := {"road_width": 0.0, "enemy_road_margin": 0.0}
	for r in tables.get("tuning", []):
		if v.has(r["id"]):
			v[r["id"]] = float(r["value"])
	return v["road_width"] / 2.0 - v["enemy_road_margin"]
var weapon_looks := {}  ## weapon id -> presentation row (weapon_looks.tsv; the sim never reads it)
const TRAP_EFFECTS := ["fire_rate_mult", "no_crit"]

## Player modifiers a perk, an item or a runner may add to. Each has ONE reader in the sim (player.gd or sim.gd).
const PERK_STATS := ["damage_mult", "fire_rate_mult", "range_mult", "pierce_add", "extra_bullets", "bullet_speed_mult",
	"max_hp_add", "armor_add", "move_speed_mult", "crit_chance", "tower_duration_mult", "pickup_mult",
	"crit_mult_add", "splash_mult", "combo_damage", "scrap_damage", "low_hp_fire_rate", "volatile", "thorns",
	"dodge", "lifesteal", "regen", "revive", "heal_on_stop", "salvage_mult", "interest", "shop_discount", "luck",
	"reroll_free", "xp_mult", "graze_scrap", "wave_add", "tower_per_boss", "gun_slots_add"]

## How each stat reads on a card and on the stat sheet. text takes the signed number. kind: pct (x 100, with %),
## int, or flat (one decimal). good: +1 when a higher number helps the player, -1 when it hurts. flip: shown with
## the sign turned (a discount of +0.05 reads "-5% shop prices").
const STAT_INFO := {
	"damage_mult": {"text": "%s damage", "kind": "pct", "good": 1},
	"fire_rate_mult": {"text": "%s fire rate", "kind": "pct", "good": 1},
	"range_mult": {"text": "%s range", "kind": "pct", "good": 1},
	"pierce_add": {"text": "%s enemy pierced per shot", "many": "%s enemies pierced per shot", "kind": "int", "good": 1},
	"extra_bullets": {"text": "%s bullet per shot", "many": "%s bullets per shot", "kind": "int", "good": 1},
	"bullet_speed_mult": {"text": "%s bullet speed", "kind": "pct", "good": 1},
	"max_hp_add": {"text": "%s max HP", "kind": "int", "good": 1},
	"armor_add": {"text": "%s armour", "kind": "int", "good": 1},
	"move_speed_mult": {"text": "%s move speed", "kind": "pct", "good": 1},
	"crit_chance": {"text": "%s crit chance", "kind": "pct", "good": 1},
	"tower_duration_mult": {"text": "%s tower time", "kind": "pct", "good": 1},
	"pickup_mult": {"text": "%s pickup reach", "kind": "pct", "good": 1},
	"crit_mult_add": {"text": "%s crit damage (a crit is 2x)", "kind": "x", "good": 1},
	"splash_mult": {"text": "%s blast size", "kind": "pct", "good": 1},
	"combo_damage": {"text": "%s damage per 10 combo", "kind": "pct", "good": 1},
	"scrap_damage": {"text": "%s damage per 100 scrap held", "kind": "pct", "good": 1},
	"low_hp_fire_rate": {"text": "%s fire rate per missing HP", "kind": "pct", "good": 1},
	"volatile": {"text": "%s chance a kill explodes", "kind": "pct", "good": 1},
	"thorns": {"text": "%s thorns damage when you are touched", "kind": "int", "good": 1},
	"dodge": {"text": "%s dodge", "kind": "pct", "good": 1},
	"lifesteal": {"text": "%s chance to heal 1 on a kill", "kind": "pct", "good": 1},
	"regen": {"text": "%s HP per minute", "kind": "int", "good": 1},
	"revive": {"text": "%s second wind (survive a killing blow)", "many": "%s second winds (survive a killing blow)", "kind": "int", "good": 1},
	"heal_on_stop": {"text": "%s HP at every pit stop", "kind": "int", "good": 1},
	"salvage_mult": {"text": "%s scrap from drops", "kind": "pct", "good": 1},
	"interest": {"text": "%s interest on your scrap at a pit stop", "kind": "pct", "good": 1},
	"shop_discount": {"text": "%s shop prices", "kind": "pct", "good": 1, "flip": true},
	"luck": {"text": "%s luck", "kind": "pct", "good": 1},
	"reroll_free": {"text": "%s free reroll per pit stop", "many": "%s free rerolls per pit stop", "kind": "int", "good": 1},
	"xp_mult": {"text": "%s XP", "kind": "pct", "good": 1},
	"graze_scrap": {"text": "%s scrap per near miss", "kind": "int", "good": 1},
	"wave_add": {"text": "%s enemy per wave", "many": "%s enemies per wave", "kind": "int", "good": -1},
	"tower_per_boss": {"text": "%s free tower after every boss", "many": "%s free towers after every boss", "kind": "int", "good": 1},
	"gun_slots_add": {"text": "%s gun slot", "many": "%s gun slots", "kind": "int", "good": 1},
}


## kind: pct = a share shown as a percent, int = a whole number ("many" is the text for any count but one),
## x = an amount added to a multiplier.
## One stat change as the player reads it: stat_text("damage_mult", 0.08) = "+8% damage".
static func stat_text(stat: String, amount: float) -> String:
	var info: Dictionary = STAT_INFO.get(stat, {})
	if info.is_empty():
		return "%s %s" % [stat, amount]
	var shown := -amount if bool(info.get("flip", false)) else amount
	var number := ""
	var words := String(info["text"])
	match String(info["kind"]):
		"pct":
			number = "%+d%%" % int(round(shown * 100.0))
		"int":
			number = "%+d" % int(round(shown))
			if absi(int(round(shown))) != 1:
				words = String(info.get("many", words))  # "+1 gun slot", "+2 gun slots"
		"x":
			number = "%+.1fx" % shown  # added to a multiplier: +0.5x on a 2x crit is 2.5x
		_:
			number = "%+.1f" % shown
	return words % number


## True when this change helps the player (a plus on a good stat, or a minus on a bad one).
static func stat_good(stat: String, amount: float) -> bool:
	var info: Dictionary = STAT_INFO.get(stat, {})
	return (amount > 0.0) == (int(info.get("good", 1)) > 0)


## [stat, amount] for every stat column a row uses (items.tsv has 3, characters.tsv has 4).
static func stat_pairs(row: Dictionary) -> Array:
	var out: Array = []
	for i in range(1, CHARACTER_STAT_COLUMNS + 1):
		var stat := String(row.get("stat%d" % i, "-"))
		if stat != "-":
			out.append([stat, float(row.get("amount%d" % i, 0.0))])
	return out


## The lines an item or a runner shows, built from its stat columns so the text can only say what it does.
static func item_lines(row: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	for pair in stat_pairs(row):
		lines.append(stat_text(pair[0], pair[1]))
	return lines


## One bool per line of item_lines(row): true = the line helps the player, false = it is the price paid.
static func item_lines_good(row: Dictionary) -> Array[bool]:
	var out: Array[bool] = []
	for pair in stat_pairs(row):
		out.append(stat_good(pair[0], pair[1]))
	return out


func ok() -> bool:
	return errors.is_empty()


## Tuning value. Keys are validated at build time, so a missing key here is a programming error.
func t(key: String) -> float:
	assert(tuning.has(key), "unknown tuning key " + key)
	return tuning[key]


func multiplier(weapon_id: String, enemy_id: String) -> float:
	var key := weapon_id + "|" + enemy_id
	if not effectiveness.has(key) and base_of.has(weapon_id):  # an evolved gun keeps its base's strengths
		key = base_of[weapon_id] + "|" + enemy_id
	return effectiveness.get(key, 1.0)


static func from_tables(tables: Dictionary) -> Object:
	var r := new()
	for name in TABLES:
		if not tables.has(name):
			r.errors.append("missing table '%s'" % name)
			continue
		var rows: Array = tables[name]
		if rows.is_empty():
			r.errors.append("table '%s' is empty" % name)
			continue
		for col in TABLES[name]:
			if not rows[0].has(col):
				r.errors.append("table '%s' missing column '%s'" % [name, col])
	if not r.errors.is_empty():
		return r
	r._build(tables)
	return r


func _build(tables: Dictionary) -> void:
	for row in tables["perks"]:
		perks.append(row)
		if not PERK_STATS.has(row["stat"]): errors.append("perk %s: unknown stat '%s'" % [row["id"], row["stat"]])
		if row["max_stacks"] < 1: errors.append("perk %s: max_stacks must be >= 1" % row["id"])
		if row["weight"] < 1: errors.append("perk %s: weight must be >= 1" % row["id"])
		if row["amount"] <= 0.0: errors.append("perk %s: amount must be > 0" % row["id"])
		if row["cost_stat"] != "-" and not PERK_STATS.has(row["cost_stat"]):
			errors.append("perk %s: unknown cost_stat '%s'" % [row["id"], row["cost_stat"]])
	var trap_total := 0
	for row in tables["traps"]:
		traps.append(row)
		trap_by_id[row["id"]] = row
		trap_total += row["weight"]
		if not TRAP_EFFECTS.has(row["effect"]): errors.append("trap %s: unknown effect '%s'" % [row["id"], row["effect"]])
		if row["seconds"] <= 0.0: errors.append("trap %s: seconds must be > 0" % row["id"])
		if row["weight"] <= 0: errors.append("trap %s: weight must be > 0" % row["id"])
		if row["effect"] == "fire_rate_mult" and (row["amount"] <= 0.0 or row["amount"] >= 1.0):
			errors.append("trap %s: fire_rate_mult amount must be between 0 and 1 (a trap slows, never speeds)" % row["id"])
	if trap_total != 100:
		errors.append("traps: weights sum to %d, must be 100" % trap_total)
	for row in tables["weapons"]:
		weapons[row["id"]] = row
		if row["fire_rate"] <= 0.0: errors.append("weapon %s: fire_rate must be > 0" % row["id"])
		if row["damage"] < 1: errors.append("weapon %s: damage must be >= 1" % row["id"])
		if row["bullet_count"] < 1: errors.append("weapon %s: bullet_count must be >= 1" % row["id"])
		if row["penetration"] < 1: errors.append("weapon %s: penetration must be >= 1" % row["id"])
		if row["max_range"] <= 0.0: errors.append("weapon %s: max_range must be > 0" % row["id"])
	for row in tables["weapon_looks"]:
		weapon_looks[row["id"]] = row
		if not weapons.has(row["id"]): errors.append("weapon_looks %s: no such weapon" % row["id"])
	for id in weapons:
		if not weapon_looks.has(id): errors.append("weapon %s: no row in weapon_looks.tsv" % id)
	if not weapons.has(DEFAULT_WEAPON):
		errors.append("weapons: default weapon '%s' missing" % DEFAULT_WEAPON)

	for row in tables["enemies"]:
		enemies[row["id"]] = row
		enemy_ids.append(row["id"])
		if row["hp"] < 1: errors.append("enemy %s: hp must be >= 1" % row["id"])
		if row["size"] <= 0.0: errors.append("enemy %s: size must be > 0" % row["id"])
		if row["speed"] <= 0.0: errors.append("enemy %s: speed must be > 0" % row["id"])

	for row in tables["towers"]:
		towers[row["id"]] = row
		if row["duration"] <= 0.0: errors.append("tower %s: duration must be > 0" % row["id"])
		if row["radius"] <= 0.0: errors.append("tower %s: radius must be > 0" % row["id"])
		if row["burn_damage"] < 0 or row["poison_damage"] < 0: errors.append("tower %s: damage must not be negative" % row["id"])
		if row["poison_duration"] > 0.0 and row["poison_damage"] < 1: errors.append("tower %s: poisons for %ss but poison_damage is 0" % [row["id"], row["poison_duration"]])

	for id in enemies:
		if not enemies[id]["behaviour"] in ["-", "bomber", "healer", "splitter", "shield"]:
			errors.append("enemy %s: unknown behaviour '%s'" % [id, enemies[id]["behaviour"]])
	for row in tables["evolutions"]:
		if not weapons.has(row["id"]): errors.append("evolution %s: not in weapons.tsv" % row["id"])
		if not weapons.has(row["base"]): errors.append("evolution %s: unknown base gun '%s'" % [row["id"], row["base"]])
		if evolution_of.has(row["base"]): errors.append("evolution %s: %s already evolves" % [row["id"], row["base"]])
		var perk_known := false
		for p in tables["perks"]:
			perk_known = perk_known or p["id"] == row["perk"]
		if not perk_known: errors.append("evolution %s: unknown perk '%s'" % [row["id"], row["perk"]])
		for r in tables["rewards"]:
			if r["id"] == row["id"]: errors.append("evolution %s: evolved guns are earned, never dropped" % row["id"])
		evolution_of[row["base"]] = row
		base_of[row["id"]] = row["base"]
	for row in tables["effectiveness"]:
		if not weapons.has(row["weapon"]): errors.append("effectiveness %s: unknown weapon '%s'" % [row["id"], row["weapon"]])
		if not enemies.has(row["enemy"]): errors.append("effectiveness %s: unknown enemy '%s'" % [row["id"], row["enemy"]])
		var key: String = row["weapon"] + "|" + row["enemy"]
		if effectiveness.has(key): errors.append("effectiveness: pair %s listed twice" % key)
		effectiveness[key] = row["multiplier"]

	for row in tables["bosses"]:
		bosses.append(row)
		var id: String = row["id"]
		if row["hp_mult"] <= 0.0: errors.append("boss %s: hp_mult must be > 0" % id)
		if row["speed"] <= 0.0: errors.append("boss %s: speed must be > 0 (it has to reach you or its hold_z)" % id)
		if row["hold_z"] > 0.0 and row["hold_seconds"] <= 0.0:
			errors.append("boss %s: holds, so hold_seconds must be > 0 (or a boss you cannot kill is never-ending)" % id)
		for col in ["steer", "contact_dx", "hold_z", "hold_seconds", "strafe", "summon_every", "shoot_every", "shot_speed"]:
			if row[col] < 0.0: errors.append("boss %s: %s must not be negative" % [id, col])
		if row["contact_damage"] < 0 or row["summon_count"] < 0 or row["shot_damage"] < 0:
			errors.append("boss %s: contact_damage, summon_count and shot_damage must not be negative" % id)
		if row["summon_every"] > 0.0 and row["summon_count"] < 1: errors.append("boss %s: summons nothing (summon_count 0)" % id)
		if row["summon_every"] > 0.0 and not enemies.has(row["summon_enemy"]):
			errors.append("boss %s: summon_enemy '%s' is not an enemy" % [id, row["summon_enemy"]])
		if row["shoot_every"] > 0.0 and (row["shot_speed"] <= 0.0 or row["shot_damage"] < 1):
			errors.append("boss %s: shoots, so shot_speed must be > 0 and shot_damage >= 1" % id)
		if row["strafe"] > 0.0 and row["hold_z"] <= 0.0: errors.append("boss %s: strafe only works while holding (hold_z 0)" % id)
		if row["steer"] <= 0.0: errors.append("boss %s: steer must be > 0 (a charger that cannot follow you wraps round forever)" % id)
		if row["strafe"] > tuning_half_road(tables): errors.append("boss %s: strafe %s goes off the road" % [id, row["strafe"]])
		if not Color.html_is_valid(row["color"]): errors.append("boss %s: color '%s' is not a colour" % [id, row["color"]])

	var boss_ids := {}
	for b in bosses:
		boss_ids[b["id"]] = true
	for row in tables["character_looks"]:
		character_looks[row["id"]] = row
		if row["id"] != "player" and not enemies.has(row["id"]) and not boss_ids.has(row["id"]):
			errors.append("character_looks %s: not the player, an enemy or a boss" % row["id"])
		if row["scale"] <= 0.0: errors.append("character_looks %s: scale must be > 0" % row["id"])
	for id in ["player"] + enemies.keys() + boss_ids.keys():
		if not character_looks.has(id): errors.append("%s: no row in character_looks.tsv" % id)

	var reward_total := 0
	for row in tables["rewards"]:
		rewards.append(row)
		reward_total += row["weight"]
		if row["weight"] <= 0: errors.append("reward %s: weight must be > 0" % row["id"])
		if not REWARD_KINDS.has(row["kind"]): errors.append("reward %s: unknown kind '%s'" % [row["id"], row["kind"]])
		if row["kind"] == "weapon" and not weapons.has(row["id"]): errors.append("reward %s: no such weapon" % row["id"])
		if row["kind"] == "tower" and not towers.has(row["id"]): errors.append("reward %s: no such tower" % row["id"])
		if String(row["label"]).strip_edges() == "": errors.append("reward %s: label is empty" % row["id"])
		if not Color.html_is_valid(row["color"]): errors.append("reward %s: color '%s' is not a colour" % [row["id"], row["color"]])
	if reward_total != 100:
		errors.append("rewards: weights sum to %d, must be 100" % reward_total)

	var last_start := -INF
	for row in tables["spawns"]:
		var band := {"id": row["id"], "start": row["start"], "weights": []}
		var total := 0
		for col in row:
			if col == "id" or col == "start":
				continue
			if not enemies.has(col):
				errors.append("spawns: column '%s' is not an enemy id" % col)
				continue
			band["weights"].append([col, row[col]])
			total += row[col]
			if row[col] < 0: errors.append("spawns %s: negative weight for %s" % [row["id"], col])
		if total != 100: errors.append("spawns %s: weights sum to %d, must be 100" % [row["id"], total])
		if row["start"] <= last_start: errors.append("spawns %s: start %s not after previous band" % [row["id"], row["start"]])
		last_start = row["start"]
		spawn_bands.append(band)
	if not spawn_bands.is_empty() and spawn_bands[0]["start"] != 0.0:
		errors.append("spawns: first band must start at 0")

	for row in tables["tuning"]:
		tuning[row["id"]] = row["value"]
		if not TUNING_KEYS.has(row["id"]):
			errors.append("tuning: '%s' is not read by the sim (dead key)" % row["id"])
	for key in TUNING_KEYS:
		if not tuning.has(key):
			errors.append("tuning: missing '%s'" % key)
			continue
		var v: float = tuning[key]
		if TUNING_MIN.has(key) and v < TUNING_MIN[key]:
			errors.append("tuning: %s = %s, must be at least %s" % [key, v, TUNING_MIN[key]])
		elif v < 0.0 and not TUNING_NEGATIVE_OK.has(key):
			errors.append("tuning: %s = %s, must not be negative" % [key, v])
		if TUNING_PROBABILITY.has(key) and v > 1.0:
			errors.append("tuning: %s = %s, is a chance and must be at most 1" % [key, v])
		if TUNING_MAX.has(key) and v > TUNING_MAX[key]:
			errors.append("tuning: %s = %s, must be at most %s" % [key, v, TUNING_MAX[key]])
	if tuning.get("initial_hp", 1.0) > tuning.get("max_hp", 1.0):
		errors.append("tuning: initial_hp is above max_hp")
	_build_shop(tables)


## Pit stop tables: rarities, items, runners. Runs after tuning, which the runner checks read.
func _build_shop(tables: Dictionary) -> void:
	for stat in PERK_STATS:
		if not STAT_INFO.has(stat): errors.append("stat %s: no text in STAT_INFO (a card could not say what it does)" % stat)
	for row in tables["rarities"]:
		var id: String = row["id"]
		rarities.append(row)
		rarity_by_id[id] = row
		if String(row["name"]).strip_edges() == "": errors.append("rarity %s: name is empty" % id)
		if not Color.html_is_valid(row["color"]): errors.append("rarity %s: color '%s' is not a colour" % [id, row["color"]])
		if row["price"] < 1: errors.append("rarity %s: price must be >= 1" % id)
		if row["weight"] < 0 or row["weight_per_wave"] < 0: errors.append("rarity %s: weights must not be negative" % id)
		if row["weight_max"] < row["weight"]: errors.append("rarity %s: weight_max is below weight" % id)
		if row["first_wave"] < 1: errors.append("rarity %s: first_wave must be >= 1" % id)
	if not rarities.is_empty() and (rarities[0]["first_wave"] != 1 or rarities[0]["weight"] < 1):
		errors.append("rarities: the first tier must be on offer from pit stop 1 (first_wave 1, weight >= 1), or a stop could have nothing to sell")

	var items_in_rarity := {}
	for row in tables["items"]:
		var id: String = row["id"]
		items.append(row)
		item_by_id[id] = row
		items_in_rarity[row["rarity"]] = true
		if String(row["name"]).strip_edges() == "": errors.append("item %s: name is empty" % id)
		if not rarity_by_id.has(row["rarity"]): errors.append("item %s: unknown rarity '%s'" % [id, row["rarity"]])
		if row["max"] < 1: errors.append("item %s: max must be >= 1" % id)
		if row["price_mult"] <= 0.0: errors.append("item %s: price_mult must be > 0" % id)
		if weapons.has(id): errors.append("item %s: a gun has this id too" % id)
		_check_stats("item %s" % id, row, ITEM_STAT_COLUMNS)
	for r in rarities:
		if not items_in_rarity.has(r["id"]): errors.append("rarity %s: no item has it (a roll of this tier would be empty)" % r["id"])

	for row in tables["characters"]:
		var id: String = row["id"]
		characters.append(row)
		character_by_id[id] = row
		if String(row["name"]).strip_edges() == "": errors.append("runner %s: name is empty" % id)
		if not weapons.has(row["start_gun"]): errors.append("runner %s: unknown start_gun '%s'" % [id, row["start_gun"]])
		elif base_of.has(row["start_gun"]): errors.append("runner %s: start_gun '%s' is an evolved gun" % [id, row["start_gun"]])
		if row["scrap"] < 0: errors.append("runner %s: scrap must not be negative" % id)
		if row["unlock_stat"] == "-":
			if row["unlock_amount"] != 0: errors.append("runner %s: open from the start, so unlock_amount must be 0" % id)
		elif not UNLOCK_KEYS.has(row["unlock_stat"]):
			errors.append("runner %s: unknown unlock_stat '%s'" % [id, row["unlock_stat"]])
		elif row["unlock_amount"] < 1:
			errors.append("runner %s: unlock_amount must be >= 1" % id)
		_check_stats("runner %s" % id, row, CHARACTER_STAT_COLUMNS)
		var hp := tuning.get("initial_hp", 1.0) as float
		var slots := tuning.get("gun_slots", 1.0) as float
		for pair in stat_pairs(row):
			if pair[0] == "max_hp_add": hp += pair[1]
			if pair[0] == "gun_slots_add": slots += pair[1]
		if hp < 1.0: errors.append("runner %s: starts with %s HP" % [id, hp])
		if slots < 1.0: errors.append("runner %s: starts with %s gun slots" % [id, slots])
	if not character_by_id.has(DEFAULT_CHARACTER):
		errors.append("runners: default runner '%s' missing" % DEFAULT_CHARACTER)
	elif character_by_id[DEFAULT_CHARACTER]["unlock_stat"] != "-":
		errors.append("runners: default runner '%s' must be open from the start" % DEFAULT_CHARACTER)


## Stat columns of an item or runner row: known stats, a real amount, none twice, '-' rows empty.
func _check_stats(who: String, row: Dictionary, columns: int) -> void:
	var seen := {}
	for i in range(1, columns + 1):
		var stat := String(row["stat%d" % i])
		var amount := float(row["amount%d" % i])
		if stat == "-":
			if amount != 0.0: errors.append("%s: amount%d is %s but stat%d is '-'" % [who, i, amount, i])
			continue
		if not PERK_STATS.has(stat): errors.append("%s: unknown stat '%s'" % [who, stat])
		if amount == 0.0: errors.append("%s: %s changes nothing (amount 0)" % [who, stat])
		if seen.has(stat): errors.append("%s: %s listed twice" % [who, stat])
		seen[stat] = true
	if columns == ITEM_STAT_COLUMNS and seen.is_empty():
		errors.append("%s: does nothing (no stat)" % who)

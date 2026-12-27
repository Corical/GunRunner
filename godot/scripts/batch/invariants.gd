extends RefCounted
## Positive checks run after every sim step in headless batches. A batch passes only when every run
## produced kills, ended properly and never broke one of these - "no errors logged" is not enough.

const Sim = preload("res://scripts/sim/sim.gd")
const Events = preload("res://scripts/sim/events.gd")

var failures: PackedStringArray = []
var game_over_events := 0
## Steps in a row in which no time passed (a card or the pit stop open). The batch runner gives up on a run
## when this passes its own limit.
var stalled := 0
## More waiting steps than any player or bot needs for one stop (4 buys, some rerolls, leave).
const MAX_WAITING_STEPS := 64

var _prev_tick := 0
var _prev_score := 0
var _prev_kills := 0
var _prev_distance := -1.0


func check_step(s: Sim) -> void:
	if s.tick == _prev_tick and s.waiting():
		# A card or the pit stop is open: no time passes, and that is right for as long as picks keep coming.
		# (The step that opens one from the road also passes time, so it is checked as a normal step below.)
		stalled += 1
		if stalled == MAX_WAITING_STEPS + 1:
			_fail(s, "no time passed for %d steps: a card or the pit stop is not being answered" % stalled)
	else:
		stalled = 0
		if s.tick != _prev_tick + 1:
			_fail(s, "tick jumped %d -> %d" % [_prev_tick, s.tick])
		if s.distance <= _prev_distance:
			_fail(s, "distance did not grow")
	if s.score < _prev_score:
		_fail(s, "score fell %d -> %d" % [_prev_score, s.score])
	if s.kills < _prev_kills:
		_fail(s, "kills fell")
	_check_money(s)
	if s.combo < 0:
		_fail(s, "negative combo")
	var p := s.player
	var half: float = s.rules.t("road_width") / 2.0 - s.rules.t("player_road_margin")
	if p.hp < 0 or p.hp > p.max_hp or p.max_hp > p.max_hp_cap() or p.armor < 0:
		_fail(s, "player hp=%d max=%d armor=%d" % [p.hp, p.max_hp, p.armor])
	if absf(p.x) > half + 1e-6:
		_fail(s, "player off road x=%f" % p.x)
	var gun_ids := {}
	for g in p.guns:
		if gun_ids.has(g.id) or g.level < 1 or g.level > int(s.rules.t("gun_max_level")):
			_fail(s, "gun %s lv %d (twice or out of range)" % [g.id, g.level])
		gun_ids[g.id] = true
	if p.guns.is_empty() or p.guns.size() > p.gun_slots():
		_fail(s, "%d guns in %d slots" % [p.guns.size(), p.gun_slots()])
	var enemy_half: float = s.rules.t("road_width") / 2.0 - s.rules.t("enemy_road_margin")
	for e in s.enemies.pool:
		if e.active and (e.hp <= 0 or absf(e.x) > enemy_half + 1e-6):
			_fail(s, "enemy %d %s hp=%d x=%f" % [e.serial, e.type_id, e.hp, e.x])
	# Fable review #29: bullets, ice, traps, xp and level-ups were never checked.
	var road_half: float = s.rules.t("road_width") / 2.0
	for b in s.bullets.pool:
		if b.active and b.penetration <= 0:
			_fail(s, "bullet %d active with penetration %d" % [b.serial, b.penetration])
	var thawed_serials := {}
	for u in s.upgrades.pool:
		if u.active and (absf(u.x) > road_half or u.ice_hp < 0):
			_fail(s, "upgrade %d x=%f ice=%d" % [u.serial, u.x, u.ice_hp])
		if u.active and u.thawed:
			thawed_serials[u.serial] = u.partner
	# Pick one, lose the other: a pair may never have both halves free at once.
	for serial in thawed_serials:
		var partner: int = thawed_serials[serial]
		if partner != 0 and thawed_serials.has(partner):
			_fail(s, "upgrade pair %d/%d both freed" % [serial, partner])
	for t in s.traps.pool:
		if t.active and (absf(t.x) > road_half or t.hp <= 0):
			_fail(s, "trap %d x=%f hp=%d" % [t.serial, t.x, t.hp])
	for id in p.trap_left:
		if not s.rules.trap_by_id.has(id) or p.trap_left[id] <= 0.0:
			_fail(s, "trap effect %s left=%f" % [id, p.trap_left[id]])
	if s.xp < 0 or s.level < 1 or s.choices.size() > 3 or s.pending_levels < 0:
		_fail(s, "xp=%d level=%d choices=%d pending=%d" % [s.xp, s.level, s.choices.size(), s.pending_levels])
	if s.boss.active and (s.boss.hp <= 0 or s.boss.hp > s.boss.max_hp):
		_fail(s, "boss hp=%d/%d" % [s.boss.hp, s.boss.max_hp])
	# A holding boss never comes closer than its hold distance; no shot outlives its boss.
	if s.boss.active and s.boss.holds() and s.boss.z < p.z + float(s.boss.row["hold_z"]) - 1e-6:
		_fail(s, "boss %s at z=%f inside hold_z" % [s.boss.row["id"], s.boss.z])
	for sh in s.boss.shots:
		if sh.active and not s.boss.active:
			_fail(s, "boss shot alive after the boss")
	for ev in s.events:
		if ev["kind"] == Events.Kind.GAME_OVER:
			game_over_events += 1
	if s.over != (game_over_events == 1) or game_over_events > 1:
		_fail(s, "over=%s with %d GAME_OVER events" % [s.over, game_over_events])
	_prev_tick = s.tick
	_prev_score = s.score
	_prev_kills = s.kills
	_prev_distance = s.distance


## Pit Stop update: scrap is never made or lost by accident, the shop is in a state it can be in, and no item
## is held past its limit.
func _check_money(s: Sim) -> void:
	if s.scrap < 0:
		_fail(s, "scrap is %d" % s.scrap)
	if s.scrap != s.scrap_start + s.scrap_collected - s.scrap_spent:
		_fail(s, "scrap %d is not start %d + collected %d - spent %d" % [s.scrap, s.scrap_start, s.scrap_collected, s.scrap_spent])
	var on_road := 0
	var road_half: float = s.rules.t("road_width") / 2.0
	for d in s.drops.pool:
		if not d.active:
			continue
		on_road += d.value
		if d.value <= 0 or absf(d.x) > road_half + 1e-6:
			_fail(s, "scrap drop %d value=%d x=%f" % [d.serial, d.value, d.x])
	if s.scrap_dropped != s.scrap_picked + s.scrap_missed + on_road:
		_fail(s, "scrap dropped %d is not picked %d + missed %d + on the road %d" % [s.scrap_dropped, s.scrap_picked, s.scrap_missed, on_road])
	if s.scrap_peak < s.scrap:
		_fail(s, "scrap peak %d below scrap %d" % [s.scrap_peak, s.scrap])
	if s.shop_open and not s.choices.is_empty():
		_fail(s, "the pit stop and a card are open at once")
	if s.shop_pending < 0 or s.shop_free_rerolls < 0 or s.shop_paid_rerolls > s.shop_rerolls:
		_fail(s, "shop pending=%d free=%d paid=%d of %d" % [s.shop_pending, s.shop_free_rerolls, s.shop_paid_rerolls, s.shop_rerolls])
	# Every boss beaten owes exactly one stop: it is either still owed or was opened.
	if s.shop_visits + s.shop_pending != s.bosses_beaten:
		_fail(s, "%d pit stops opened + %d owed, but %d bosses beaten" % [s.shop_visits, s.shop_pending, s.bosses_beaten])
	if not s.shop_open and not s.shop_offers.is_empty():
		_fail(s, "offers on the shelf with the pit stop shut")
	if s.shop_offers.size() > int(s.rules.t("shop_slots")):
		_fail(s, "%d offers in %d slots" % [s.shop_offers.size(), int(s.rules.t("shop_slots"))])
	var offered := {}
	for o in s.shop_offers:
		if int(o["price"]) < 1 or offered.has(o["id"]):
			_fail(s, "offer %s price %d (below 1, or on the shelf twice)" % [o["id"], int(o["price"])])
		offered[o["id"]] = true
	for id in s.player.items:
		if not s.rules.item_by_id.has(id) or int(s.player.items[id]) < 1 or int(s.player.items[id]) > int(s.rules.item_by_id[id]["max"]):
			_fail(s, "item %s held %s times" % [id, s.player.items[id]])
	if s.player.revives_used > int(s.player.mods["revive"]) or s.player.revives_used < 0:
		_fail(s, "second winds used %d of %d" % [s.player.revives_used, int(s.player.mods["revive"])])


func check_end(s: Sim, tick_cap: int) -> void:
	if s.kills == 0:
		_fail(s, "run ended with no kills")
	if not s.over and s.tick < tick_cap:
		_fail(s, "run stopped early without game over")


func _fail(s: Sim, what: String) -> void:
	if failures.size() < 20:
		failures.append("tick %d: %s" % [s.tick, what])

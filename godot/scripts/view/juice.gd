extends Node3D
## Feedback for sim events: particle bursts, floating text, hit flashes, camera shake/zoom.
## Everything is pooled and capped per frame, so a minigun into a crowd can never flood the screen or
## the frame time (the Babylon build crashed from uncapped effects, commit 11645b0).
## Runs on the view clock: paused game = frozen effects.

const Events = preload("res://scripts/sim/events.gd")
const Rules = preload("res://scripts/sim/rules.gd")
const WorldView = preload("res://scripts/view/world_view.gd")
const K = Events.Kind

## Every event kind this presenter reacts to (test_events checks every kind is handled somewhere).
const HANDLED := [K.FIRED, K.ENEMY_HIT, K.ENEMY_KILLED, K.PLAYER_HURT, K.COMBO_BROKEN, K.ICE_HIT, K.ICE_SHATTERED,
	K.PICKUP, K.GUN_CHANGED, K.CHAIN_ARC, K.LOOT_TAKEN, K.SHIELD_HIT, K.ENEMY_HEALED, K.ENEMY_SPLIT, K.TOWER_DEPLOYED, K.BOSS_STARTED, K.BOSS_HIT, K.BOSS_CONTACT, K.BOSS_WRAPPED, K.BOSS_DEFEATED,
	K.GAME_OVER, K.POOL_EXHAUSTED, K.LEVEL_UP, K.PERK_TAKEN, K.EXPLOSION, K.CRIT, K.TRAP_HIT, K.TRAP_DESTROYED,
	K.TRAP_TRIGGERED, K.UPGRADE_LOST, K.BOSS_SUMMONED, K.BOSS_SHOT, K.SCRAP_COLLECTED, K.DODGED, K.NEAR_MISS,
	K.PLAYER_HEALED, K.REVIVED]

const EMITTERS := 72  ## rocket trails add ~60 short-lived puffs per second
const LABELS := 40
const MAX_BURSTS_PER_FRAME := 8
const MAX_TEXTS_PER_FRAME := 6
const MAX_BLASTS_PER_FRAME := 2  ## fire and smoke of explosions; kills that explode can chain through a crowd
const TALLY_LABELS := 4   ## labels each running total keeps for itself, after the LABELS shared ones
const TALLY_JOIN := 0.25  ## seconds: gains closer together than this grow one number
const LABEL_PIXEL := 0.02  ## metres of the world per font pixel
const BIG_FONT := 72
const BIG_VIEW_SHARE := 0.9  ## a big text is at most this share of the view's width, and of its height
const ZOOM_IN := 0.88        ## the closest zoom() goes: big texts are sized to fit even then
const CALL_GAP := 0.3     ## seconds between two "DODGE" or two "CLOSE!"
const TEXT_LIFE := 0.9

## A number that grows while gains keep coming ("+3", "+8", "+15") and floats away when they stop.
class Tally:
	extends RefCounted
	var colour: Color
	var side: float          ## metres beside the player (sim x)
	var first_label: int
	var turn := 0
	var total := 0
	var open_for := 0.0      ## seconds left in which a gain still joins this number
	var changed := false
	var x := 0.0
	var z := 0.0

	func _init(label_colour: Color, beside: float, first: int) -> void:
		colour = label_colour
		side = beside
		first_label = first


var flash_requests: Array[int] = []  ## enemy serials to flash this frame; read and cleared by Actors

var _rules: Rules
var _camera: Camera3D
var _cam_base: Transform3D
var _cam_fov := 45.0
var _rng := RandomNumberGenerator.new()
var _emitters: Array[GPUParticles3D] = []
var _next_emitter := 0
var _labels: Array[Label3D] = []
var _label_age: Array[float] = []
var _label_rise: Array[float] = []
var _label_half: Array[float] = []  ## half the width of a big text in metres; 0 for a small one
var _next_label := 0
var _shake := 0.0
var _shake_time := 0.0
var _zoom := 1.0
var _bursts_this_frame := 0
var _texts_this_frame := 0
var _blasts_this_frame := 0
var _scrap := Tally.new(Color("#FCD34D"), -1.3, LABELS)
var _healed := Tally.new(Color("#4ADE80"), 1.3, LABELS + TALLY_LABELS)
var _clock := 0.0
var _called_at := {}  ## event kind -> view time its word was last shown
var _player_x := 0.0  ## where the first gun last fired: for events that carry no place
var skipped := 0  ## effects dropped by the per-frame caps (telemetry)


func setup(rules: Rules, camera: Camera3D) -> void:
	_rules = rules
	_camera = camera
	_cam_base = camera.transform
	_cam_fov = camera.fov
	_rng.seed = 777
	var spark := SphereMesh.new()
	spark.radius = 0.12
	spark.height = 0.24
	spark.radial_segments = 6
	spark.rings = 3
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.vertex_color_use_as_albedo = true
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark.material = spark_mat
	for i in EMITTERS:
		var p := GPUParticles3D.new()
		p.one_shot = true
		p.emitting = false
		p.explosiveness = 0.95
		p.lifetime = 0.6
		p.draw_pass_1 = spark
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var m := ParticleProcessMaterial.new()
		m.direction = Vector3(0, 1, 0)
		m.spread = 180.0
		m.initial_velocity_min = 3.0
		m.initial_velocity_max = 7.0
		m.gravity = Vector3(0, -12, 0)
		m.scale_min = 0.6
		m.scale_max = 1.2
		var fade := Gradient.new()
		fade.set_color(0, Color(1, 1, 1, 1))
		fade.set_color(1, Color(1, 1, 1, 0))
		var ramp := GradientTexture1D.new()
		ramp.gradient = fade
		m.color_ramp = ramp
		p.process_material = m
		add_child(p)
		_emitters.append(p)
	for i in LABELS + TALLY_LABELS * 2:
		var l := Label3D.new()
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		# World-sized: numbers far down the road are small, near ones big (fixed size piled up at the horizon).
		l.fixed_size = false
		l.pixel_size = LABEL_PIXEL
		l.font_size = 40
		l.outline_size = 10
		l.render_priority = 20
		l.outline_render_priority = 19
		l.visible = false
		add_child(l)
		_labels.append(l)
		_label_age.append(TEXT_LIFE)
		_label_rise.append(0.0)
		_label_half.append(0.0)


## Called once per frame with every event from the sim steps run this frame.
func handle(events: Array) -> void:
	var boss := {}  ## the BOSS_DEFEATED of this batch: scrap paid at its exact place is the boss's pay
	for ev in events:
		match ev["kind"]:
			K.FIRED:
				if int(ev.get("slot", 0)) == 0:
					_player_x = float(ev["x"])
				_muzzle(ev)
			K.ENEMY_HIT:
				flash_requests.append(ev["serial"])
				_burst(ev, 0.0, 1.0, Color("#FFFFFF"), 6, 0.3, 4.0)
				_text(ev, "-%d" % ev["amount"], Color("#FFFFFF"), 1.0, 0.8)
			K.ENEMY_KILLED:
				var colour := Color(_rules.enemies[ev["enemy"]]["color"])
				_burst(ev, 0.0, 0.8, colour, 20, 0.6, 6.0)
				_text(ev, "+%d" % ev["score_gain"], Color("#FBBF24"), 1.5, 1.0)
			K.PLAYER_HURT:
				shake(0.6 if ev["source"] == "boss" else 0.3, 0.3)
			K.ICE_HIT:
				_burst(ev, 0.0, 1.0, Color("#A5F3FC"), 6, 0.35, 4.0)
			K.ICE_SHATTERED:
				_burst(ev, 0.0, 1.0, Color("#67E8F9"), 28, 0.7, 7.0)
			K.UPGRADE_LOST:
				_burst(ev, 0.0, 1.0, Color("#9CA3AF"), 18, 0.5, 5.0)
				_text(ev, "LOST", Color("#9CA3AF"), 1.6, 0.9)
			K.PICKUP:
				_burst(ev, 0.0, 1.0, Color("#FBBF24"), 24, 0.6, 5.0)
				if ev["reward_kind"] != "weapon":  # guns say what happened to your loadout (GUN_CHANGED)
					_text(ev, _pickup_text(ev), Color("#FDE047"), 2.0, 1.3)
				zoom(0.92)
			K.CHAIN_ARC:
				_bolt(ev)
				_burst({"x": ev["x2"], "z": ev["z2"]}, 0.0, 1.0, Color("#A5F3FC"), 8, 0.25, 5.0)
			K.SHIELD_HIT:
				_burst(ev, 0.0, 1.2, Color("#93C5FD"), 5 if not ev["broken"] else 30, 0.3, 5.0)
				if ev["broken"]:
					_text(ev, "SHIELD DOWN", Color("#93C5FD"), 1.8, 1.0)
			K.ENEMY_HEALED:
				_burst(ev, 0.0, 1.0, Color("#4ADE80"), 16, 0.5, float(ev["radius"]))
				_text(ev, "+HEAL", Color("#4ADE80"), 2.2, 0.9)
			K.ENEMY_SPLIT:
				_burst(ev, 0.0, 1.0, Color("#F472B6"), 20, 0.4, 5.0)
			K.LOOT_TAKEN:
				_burst(ev, 0.0, 1.2, Color("#FDE047"), 40, 0.8, 7.0)
				if String(ev["loot"]) == "heal" or String(ev["loot"]).begins_with("perk:"):
					_text(ev, "BOSS LOOT!", Color("#FDE047"), 2.0, 1.3, true)
			K.GUN_CHANGED:
				_text(ev, _gun_text(ev), Color("#FDE047"), 2.0, 1.3, ev["action"] != "added")
			K.TOWER_DEPLOYED:
				_burst(ev, 0.0, 1.0, Color(_rules.towers[ev["tower"]]["color"]), 24, 0.6, 5.0)
			K.BOSS_STARTED:
				shake(0.8, 0.6)
				var colour := Color(_rules.bosses[(int(ev["wave"]) - 1) % _rules.bosses.size()]["color"]).lightened(0.25)
				_text({"x": 0.0, "z": 20.0}, "%s INCOMING!" % ev["name"], colour, 5.0, 2.0, true)
			K.BOSS_SUMMONED:
				_burst(ev, 0.0, 1.5, Color("#A78BFA"), 30, 0.6, 6.0)
				_text(ev, "SUMMON!", Color("#C4B5FD"), 2.2, 1.0)
			K.BOSS_SHOT:
				_burst(ev, 0.0, 3.0, Color("#FBBF24"), 10, 0.3, 5.0)
			K.BOSS_HIT:
				_burst(ev, 0.0, 2.0, Color("#FCA5A5"), 6, 0.3, 4.0)
			K.BOSS_CONTACT:
				shake(0.9, 0.4)
			K.BOSS_WRAPPED:
				_text({"x": 0.0, "z": 15.0}, "IT'S COMING BACK!", Color("#F87171"), 4.0, 1.6, true)
			K.BOSS_DEFEATED:
				boss = ev
				shake(1.0, 0.7)
				for i in 3:
					_burst(ev, (i - 1) * 1.5, 2.0 + i, Color("#DC2626") if i != 1 else Color("#FBBF24"), 32, 1.0, 9.0, true)
				_text(ev, "BOSS DEFEATED! +%d" % ev["score_gain"], Color("#FBBF24"), 5.0, 2.0, true)
			K.GAME_OVER:
				shake(1.0, 0.8)
			K.TRAP_HIT:
				_burst(ev, 0.0, 0.8, Color("#F87171"), 5, 0.3, 4.0)
			K.TRAP_DESTROYED:
				_burst(ev, 0.0, 0.8, Color("#7F1D1D"), 26, 0.6, 7.0)
				_text(ev, "CLEARED", Color("#FCA5A5"), 1.8, 1.0)
			K.TRAP_TRIGGERED:
				_burst(ev, 0.0, 1.0, Color("#DC2626"), 30, 0.7, 6.0)
				_text(ev, String(_rules.trap_by_id[ev["trap"]]["label"]).get_slice(" - ", 0) + "!", Color("#EF4444"), 2.6, 1.6, true)
				shake(0.35, 0.25)
			K.CRIT:
				# Corne 19:23: "a little smoke wherever you critical strike, with a number popping up".
				var at := WorldView.view_pos(float(ev["x"]), float(ev["z"]), 1.4)
				_emit(at, Color(0.85, 0.85, 0.88, 0.8), 8, 0.7, 1.2, 1.6, true)
				_emit(at, Color("#FDE047"), 14, 0.3, 6.0, 1.2, false)
				_text(ev, "%d!" % ev["amount"], Color("#FB923C"), 3.5, 1.6, true)
			K.EXPLOSION:
				if _blasts_this_frame < MAX_BLASTS_PER_FRAME:
					_blasts_this_frame += 1
					_emit(WorldView.view_pos(float(ev["x"]), float(ev["z"]), 0.8), Color("#FB923C"), 40, 0.6, 9.0, 3.0, false)
					_emit(WorldView.view_pos(float(ev["x"]), float(ev["z"]), 1.2), Color(0.45, 0.45, 0.5, 0.8), 18, 1.2, 1.5, 2.5, true)
				else:
					skipped += 1
				_ring(ev, float(ev["radius"]))
				shake(0.35, 0.25)
			K.SCRAP_COLLECTED:
				if not boss.is_empty() and ev["x"] == boss["x"] and ev["z"] == boss["z"]:
					_text(ev, "+%d SCRAP" % ev["amount"], _scrap.colour, 2.4, 1.4, true)
				else:
					_gain(_scrap, int(ev["amount"]), ev)
			K.PLAYER_HEALED:
				_gain(_healed, int(ev["amount"]), ev)
			K.DODGED:
				if _may_call(K.DODGED):
					_text(_at_player(ev), "DODGE", Color("#A5F3FC"), 3.4, 1.4)
			K.NEAR_MISS:
				_gain(_scrap, int(ev["scrap"]), {})  # banked without a SCRAP_COLLECTED; shown at the player
				if _may_call(K.NEAR_MISS):
					_text(_at_player(ev), "CLOSE!", Color("#FDBA74"), 2.4, 1.0)
			K.REVIVED:
				var here := _at_player(ev)
				_burst(here, 0.0, 1.2, Color("#FDE047"), 40, 0.9, 8.0, true)
				_ring(here, 6.0)
				_text(here, "SECOND WIND", Color("#FDE047"), 4.0, 1.4, true)
				shake(0.5, 0.35)
				zoom(ZOOM_IN)
			K.COMBO_BROKEN, K.POOL_EXHAUSTED, K.LEVEL_UP, K.PERK_TAKEN:
				pass  # shown by the HUD / level-up cards / logged; no world effect


## camera_base: where the camera is without shake this frame (the world view's follow camera).
func update(view_dt: float, camera_base: Transform3D) -> void:
	_cam_base = camera_base
	_clock += view_dt
	_update_tally(_scrap, view_dt)
	_update_tally(_healed, view_dt)
	_update_rings(view_dt)
	_update_bolts(view_dt)
	_bursts_this_frame = 0
	_texts_this_frame = 0
	_blasts_this_frame = 0
	for i in _labels.size():
		if not _labels[i].visible:
			continue
		_label_age[i] += view_dt
		var life := TEXT_LIFE * (2.0 if _labels[i].font_size > 40 else 1.0)
		var t := _label_age[i] / life
		if t >= 1.0:
			_labels[i].visible = false
			continue
		_labels[i].position.y += _label_rise[i] * view_dt
		if _label_half[i] > 0.0:
			_keep_in_view(i)
		_labels[i].modulate.a = 1.0 - t * t
		_labels[i].outline_modulate.a = 1.0 - t * t
	_update_camera(view_dt)


## Shockwave: a flat ring growing to the real blast radius in 0.35 s and fading (pooled, 8 at once).
const RING_TIME := 0.35
var _rings: Array[MeshInstance3D] = []
var _ring_age: Array[float] = []
var _ring_radius: Array[float] = []
var _next_ring := 0


func _ring(ev: Dictionary, radius: float) -> void:
	if _rings.is_empty():
		var torus := TorusMesh.new()
		torus.inner_radius = 0.7
		torus.outer_radius = 1.0
		torus.rings = 24
		for i in 8:
			var mi := MeshInstance3D.new()
			mi.mesh = torus
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color("#FFE4B5")
			m.emission_enabled = true
			m.emission = Color("#FB923C")
			mi.material_override = m
			mi.visible = false
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			_rings.append(mi)
			_ring_age.append(RING_TIME)
			_ring_radius.append(1.0)
	var i := _next_ring
	_next_ring = (_next_ring + 1) % _rings.size()
	_rings[i].position = WorldView.view_pos(float(ev.get("x", 0.0)), float(ev.get("z", 0.0)), 0.3)
	_rings[i].visible = true
	_ring_age[i] = 0.0
	_ring_radius[i] = radius


const BOLT_TIME := 0.18
const BOLT_KINKS := 3  ## segments per arc, joined at jittered points so it looks like lightning
var _bolts: Array[MeshInstance3D] = []
var _bolt_age: Array[float] = []
var _next_bolt := 0


## A jagged, glowing line from (x, z) to (x2, z2), gone in BOLT_TIME.
func _bolt(ev: Dictionary) -> void:
	if _bolts.is_empty():
		var box := BoxMesh.new()
		box.size = Vector3(1, 1, 1)
		for i in 36:
			var mi := MeshInstance3D.new()
			mi.mesh = box
			var m := StandardMaterial3D.new()
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.albedo_color = Color("#E0FFFF")
			mi.material_override = m
			mi.visible = false
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(mi)
			_bolts.append(mi)
			_bolt_age.append(BOLT_TIME)
	var a := WorldView.view_pos(float(ev["x"]), float(ev["z"]), 1.1)
	var b := WorldView.view_pos(float(ev["x2"]), float(ev["z2"]), 1.1)
	var points: Array[Vector3] = [a]
	for k in range(1, BOLT_KINKS):
		points.append(a.lerp(b, float(k) / BOLT_KINKS) + Vector3(_rng.randf_range(-0.5, 0.5), _rng.randf_range(-0.3, 0.5), 0))
	points.append(b)
	for k in BOLT_KINKS:
		var p0 := points[k]
		var p1 := points[k + 1]
		var length := p0.distance_to(p1)
		if length < 0.01:
			continue
		var i := _next_bolt
		_next_bolt = (_next_bolt + 1) % _bolts.size()
		var mi := _bolts[i]
		mi.visible = true
		mi.look_at_from_position((p0 + p1) * 0.5, p1, Vector3.UP if absf((p1 - p0).normalized().y) < 0.99 else Vector3.RIGHT)
		mi.scale = Vector3(0.09, 0.09, length)
		_bolt_age[i] = 0.0


func _update_bolts(dt: float) -> void:
	for i in _bolts.size():
		if not _bolts[i].visible:
			continue
		_bolt_age[i] += dt
		var t := _bolt_age[i] / BOLT_TIME
		if t >= 1.0:
			_bolts[i].visible = false
			continue
		(_bolts[i].material_override as StandardMaterial3D).albedo_color.a = 1.0 - t * t


func _update_rings(dt: float) -> void:
	for i in _rings.size():
		if not _rings[i].visible:
			continue
		_ring_age[i] += dt
		var t := _ring_age[i] / RING_TIME
		if t >= 1.0:
			_rings[i].visible = false
			continue
		var r := lerpf(0.3, _ring_radius[i], 1.0 - pow(1.0 - t, 3.0))
		_rings[i].scale = Vector3(r, 0.4, r)
		(_rings[i].material_override as StandardMaterial3D).albedo_color.a = 1.0 - t


func shake(intensity: float, seconds: float) -> void:
	if intensity >= _shake:
		_shake = intensity
		_shake_time = seconds


func zoom(fov_mult: float) -> void:
	_zoom = minf(_zoom, fov_mult)


func reset() -> void:
	_shake = 0.0
	_shake_time = 0.0
	_zoom = 1.0
	flash_requests.clear()
	_called_at.clear()
	for tally: Tally in [_scrap, _healed]:
		tally.open_for = 0.0
		tally.changed = false
	for l in _labels:
		l.visible = false
	for p in _emitters:
		p.emitting = false
	if _camera != null:
		_camera.fov = _cam_fov


func _update_camera(dt: float) -> void:
	if _camera == null:
		return
	var offset := Vector3.ZERO
	if _shake_time > 0.0:
		_shake_time -= dt
		offset = Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), 0) * _shake * 0.35
		if _shake_time <= 0.0:
			_shake = 0.0
	_camera.transform = _cam_base.translated_local(offset)
	_zoom = move_toward(_zoom, 1.0, dt * 0.4)
	_camera.fov = _cam_fov * _zoom


func _burst(ev: Dictionary, dx: float, y: float, colour: Color, amount: int, life: float, speed: float, force := false) -> void:
	if not force and _bursts_this_frame >= MAX_BURSTS_PER_FRAME:
		skipped += 1
		return
	_bursts_this_frame += 1
	_emit(WorldView.view_pos(float(ev.get("x", 0.0)) + dx, float(ev.get("z", 0.0)), y), colour, amount, life, speed, 1.0, false)


## size: particle scale multiplier; smoke: rises and drifts slowly instead of flying out and falling.
func _emit(pos: Vector3, colour: Color, amount: int, life: float, speed: float, size: float, smoke: bool) -> void:
	var p := _emitters[_next_emitter]
	_next_emitter = (_next_emitter + 1) % _emitters.size()
	p.amount = amount
	p.lifetime = life
	var m := p.process_material as ParticleProcessMaterial
	m.color = colour
	m.initial_velocity_min = speed * 0.5
	m.initial_velocity_max = speed
	m.scale_min = 0.6 * size
	m.scale_max = 1.2 * size
	m.gravity = Vector3(0, 1.5, 0) if smoke else Vector3(0, -12, 0)
	m.spread = 60.0 if smoke else 180.0
	p.position = pos
	p.restart()


## Per-gun muzzle effect: [flash colour, sparks, smoke puffs] (Corne 18:48: "a little smoke coming from the gun").


func _muzzle(ev: Dictionary) -> void:
	var lk: Dictionary = _rules.weapon_looks.get(ev["weapon"], {})
	if lk.is_empty():
		return
	var spec := [lk["muzzle_color"], lk["muzzle_sparks"], lk["muzzle_smoke"]]
	var at := WorldView.view_pos(float(ev["x"]), float(ev["z"]) + 1.2, 1.1)
	if spec[1] > 0:
		_emit(at, Color(spec[0]), spec[1], 0.15, 3.0, 1.0, false)
	if spec[2] > 0:
		_emit(at, Color(0.75, 0.75, 0.78, 0.7), spec[2], 0.9, 0.8, 1.6, true)


## Burning / poisoned enemies: small rising flames or green bubbles, 8 puffs a second per enemy.
var _status_last := {}


func status_puff(serial: int, pos: Vector3, status: String, now: float) -> void:
	if now - float(_status_last.get(serial, -1.0)) < 0.07:
		return
	_status_last[serial] = now
	if _status_last.size() > 128:
		_status_last.clear()
	if status == "burn":
		_emit(pos, Color("#FDBA74"), 7, 0.5, 2.2, 2.0, true)
	else:
		_emit(pos, Color("#4ADE80"), 4, 0.8, 1.0, 1.4, true)


## Rocket smoke trail: a few slow grey puffs every 0.05 s per rocket (called by the actor view per frame).
var _trail_last := {}


func trail(serial: int, pos: Vector3, now: float) -> void:
	if now - float(_trail_last.get(serial, -1.0)) < 0.05:
		return
	_trail_last[serial] = now
	if _trail_last.size() > 64:
		_trail_last.clear()
	_emit(pos, Color(0.7, 0.7, 0.72, 0.6), 3, 0.8, 0.4, 1.4, true)


func _perk_name(id: String) -> String:
	for row in _rules.perks:
		if row["id"] == id:
			return String(row["name"]).to_upper()
	return id.to_upper()


## The id itself when no row of weapons.tsv has it.
func _gun_name(id: String) -> String:
	var row: Dictionary = _rules.weapons.get(id, {})
	return String(row.get("name", id)).to_upper()


func _gun_text(ev: Dictionary) -> String:
	var gun := _gun_name(ev["gun"])
	match ev["action"]:
		"levelled":
			return "%s LV %d" % [gun, ev["level"]]
		"maxed":
			var evo: Dictionary = _rules.evolution_of.get(ev["gun"], {})
			return "%s MAX" % gun if evo.is_empty() else "%s MAX - EVOLVES WITH %s" % [gun, _perk_name(evo["perk"])]
		"evolved":
			return "EVOLVED: %s!" % gun
		"replaced":
			return "%s REPLACES %s" % [gun, _gun_name(ev["replaced"])]
	return "+ %s" % gun


func _text(ev: Dictionary, text: String, colour: Color, y: float, rise: float, big := false) -> void:
	if not big and _texts_this_frame >= MAX_TEXTS_PER_FRAME:
		skipped += 1
		return
	_texts_this_frame += 1
	var i := _next_label
	_next_label = (_next_label + 1) % LABELS
	_show_label(i, ev, text, colour, y, rise, big)


func _show_label(i: int, ev: Dictionary, text: String, colour: Color, y: float, rise: float, big := false) -> void:
	var l := _labels[i]
	l.text = text
	l.font_size = BIG_FONT if big else 40
	l.modulate = colour
	l.outline_modulate = Color(0, 0, 0, 1)
	l.position = WorldView.view_pos(float(ev.get("x", 0.0)), float(ev.get("z", 0.0)), y)
	l.visible = true
	_label_age[i] = 0.0
	_label_rise[i] = rise
	var pixel := LABEL_PIXEL
	_label_half[i] = 0.0
	if big:
		var wide := ThemeDB.fallback_font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, BIG_FONT).x + l.outline_size * 2.0
		var view := _half_view(l.position, _cam_fov * ZOOM_IN)
		pixel = minf(LABEL_PIXEL, 2.0 * BIG_VIEW_SHARE * minf(view.x, view.y) / wide)
		_label_half[i] = wide * pixel / 2.0
		_keep_in_view(i)
	l.pixel_size = pixel


## Half the width and height, in metres, of what the camera sees at the depth of `pos`.
func _half_view(pos: Vector3, fov: float) -> Vector2:
	var depth := maxf(1.0, -(_cam_base.affine_inverse() * pos).z)
	var half_high := depth * tan(deg_to_rad(fov) / 2.0)
	var window := get_viewport().get_visible_rect().size
	return Vector2(half_high * window.x / window.y, half_high)


## Slides a big text sideways until all of it is on the screen, wherever the player stands.
func _keep_in_view(i: int) -> void:
	var l := _labels[i]
	var beside := (_cam_base.affine_inverse() * l.position).x
	var room := maxf(0.0, _half_view(l.position, _cam_fov * _zoom).x * 0.96 - _label_half[i])
	l.position += _cam_base.basis.x * (clampf(beside, -room, room) - beside)


## The event's own place, or the player's when it has none.
func _at_player(ev: Dictionary) -> Dictionary:
	return {"x": ev.get("x", _player_x), "z": ev.get("z", _rules.t("player_z"))}


func _may_call(kind: int) -> bool:
	if _clock - float(_called_at.get(kind, -CALL_GAP)) < CALL_GAP:
		skipped += 1
		return false
	_called_at[kind] = _clock
	return true


func _gain(tally: Tally, amount: int, ev: Dictionary) -> void:
	if amount <= 0:
		return
	if tally.open_for <= 0.0:
		tally.total = 0
		tally.turn = (tally.turn + 1) % TALLY_LABELS
	tally.total += amount
	tally.open_for = TALLY_JOIN
	tally.changed = true
	var here := _at_player(ev)
	tally.x = float(here["x"])
	tally.z = float(here["z"])


## Draws the number at most once a frame, however many gains came in. It hangs still while it grows.
func _update_tally(tally: Tally, dt: float) -> void:
	if tally.open_for <= 0.0:
		return
	var i := tally.first_label + tally.turn
	if tally.changed:
		tally.changed = false
		_show_label(i, {"x": tally.x + tally.side, "z": tally.z}, "+%d" % tally.total, tally.colour, 2.8, 0.0)
	tally.open_for -= dt
	if tally.open_for <= 0.0:
		_label_rise[i] = 1.4


func _pickup_text(ev: Dictionary) -> String:
	var id: String = ev["reward"]
	if _rules.weapons.has(id):
		return String(_rules.weapons[id]["name"]).to_upper() + "!"
	if _rules.towers.has(id):
		return String(_rules.towers[id]["name"]).to_upper() + "!"
	match id:
		"heal":
			return "+%d HP" % _rules.t("heal_amount")
		"armor":
			return "+%d ARMOUR" % _rules.t("armor_amount")
		"maxhp":
			return "MAX HP UP!"
		"frenzy":
			return "FRENZY %ds!" % _rules.t("frenzy_seconds")
		"speed":
			return "FIRE RATE %ds!" % _rules.t("speed_buff_seconds")
	return id.to_upper()

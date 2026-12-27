extends CanvasLayer
## In-game HUD: score, distance, weapon, combo, boss bar, HP bar with armour. Same layout as the Babylon
## build (index.html): score top-left, weapon top-right, HP bottom-centre, boss bar top-centre.
## Reads sim state each frame; holds no game state of its own.

const Sim = preload("res://scripts/sim/sim.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

var _score: Label
var _scrap: Label
var _scrap_shown := -1
var _distance: Label
var _weapon: Label
var _combo: Label
var _boss_box: Control
var _boss_name: Label
var _boss_fill: ColorRect
var _boss_bar_width := 400.0
var _hp_text: Label
var _hp_fill: ColorRect
var _hp_bar_width := 250.0
var _buffs: Label
var _debuffs: Label  ## trap effects, in red
var _stand_in: Label
var _speed: Label
var _level: Label


func build(stand_in_art: bool) -> void:
	layer = 1
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	_build_vignette(root)

	# Top-left: score and banked scrap, then distance (+ speed when not 1x). Menus put "Enemy Guide" below this block.
	var top_left := VBoxContainer.new()
	top_left.add_theme_constant_override("separation", 4)
	root.add_child(top_left)
	var score_pill := UiKit.pill(Color(0, 0, 0, 0.6))
	var score_row := HBoxContainer.new()
	score_row.add_theme_constant_override("separation", 8)
	top_left.add_child(score_row)
	score_row.add_child(score_pill)
	var scrap_pill := UiKit.pill(Color(0, 0, 0, 0.6))
	score_row.add_child(scrap_pill)
	_scrap = UiKit.label("SCRAP 0", 20, UiKit.SCRAP_COLOUR, true)
	_scrap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	scrap_pill.add_child(_scrap)
	_score = UiKit.label("0", 26, Color.WHITE, true)
	score_pill.add_child(_score)
	var info_row := HBoxContainer.new()
	info_row.add_theme_constant_override("separation", 12)
	top_left.add_child(info_row)
	_distance = UiKit.label("0m", 16, Color(1, 1, 1, 0.75))
	info_row.add_child(_distance)
	# Shown whenever the game is not at normal speed, so a saved speed can never be silently fast.
	_speed = UiKit.label("", 16, Color("#FBBF24"), true)
	info_row.add_child(_speed)
	_level = UiKit.label("LV 1", 16, Color("#A7F3D0"), true)
	info_row.add_child(_level)
	UiKit.pin(top_left, Control.PRESET_TOP_LEFT, 16)

	# Top-right: weapon. Menus put [Pause][Settings] below it.
	var weapon_pill := UiKit.pill(Color(0, 0, 0, 0.6))
	root.add_child(weapon_pill)
	_weapon = UiKit.label("PISTOL", 20, Color("#FBBF24"), true)
	weapon_pill.add_child(_weapon)
	UiKit.pin(weapon_pill, Control.PRESET_TOP_RIGHT, 16)

	# Boss bar sits above the HP bar, not top-centre: the far end of the road at the top of the screen is
	# where the boss and enemies appear, and Babylon's top-centre bar covered them.
	_boss_box = VBoxContainer.new()
	_boss_box.visible = false
	root.add_child(_boss_box)
	_boss_name = UiKit.label("BOSS", 18, Color("#FCA5A5"), true)
	_boss_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_box.add_child(_boss_name)
	var boss_bar := UiKit.bar(Vector2(_boss_bar_width, 18), Color("#DC2626"))
	_boss_box.add_child(boss_bar[0])
	_boss_fill = boss_bar[1]
	UiKit.pin(_boss_box, Control.PRESET_CENTER_TOP, 16, 86)  # below the HP block (top 12, ~70 tall)

	_combo = UiKit.label("x99 COMBO", 34, Color("#FBBF24"), true)
	_combo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_combo.add_theme_constant_override("outline_size", 6)
	_combo.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	root.add_child(_combo)
	UiKit.pin(_combo, Control.PRESET_CENTER_TOP, 16, 150)
	_combo.text = ""

	var bottom := VBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(bottom)
	_buffs = UiKit.label("", 14, Color("#FDE68A"), true)
	_buffs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_buffs)
	_debuffs = UiKit.label("", 14, Color("#F87171"), true)
	_debuffs.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_debuffs)
	_hp_text = UiKit.label("HP 5/5", 16, Color.WHITE, true)
	_hp_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bottom.add_child(_hp_text)
	var hp_bar := UiKit.bar(Vector2(_hp_bar_width, 16), Color("#22C55E"))
	bottom.add_child(hp_bar[0])
	_hp_fill = hp_bar[1]
	# Top-centre: the player runs at the bottom of the screen and the top is sky, so stats go up there.
	UiKit.pin(bottom, Control.PRESET_CENTER_TOP, 12)

	_stand_in = UiKit.label("STAND-IN ART", 12, Color(1, 1, 1, 0.45))
	_stand_in.visible = stand_in_art
	root.add_child(_stand_in)
	UiKit.pin(_stand_in, Control.PRESET_BOTTOM_LEFT, 16)


## Damage flash (Corne 19:24: "like Call of Duty... a red, like blood... subtle, but still there... can switch it
## off"): red glow at the screen edges only, never over the middle; fades in 0.4 s; Settings "Damage flash".
var hurt_flash_enabled := true
var _vignette: TextureRect
var _vignette_alpha := 0.0


func _build_vignette(root: Control) -> void:
	var g := Gradient.new()
	g.set_color(0, Color(0.7, 0.0, 0.0, 0.0))
	g.set_color(1, Color(0.7, 0.0, 0.0, 0.85))
	g.add_point(0.55, Color(0.7, 0.0, 0.0, 0.0))  # middle of the screen stays fully clear
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.05, 0.5)
	tex.width = 256
	tex.height = 128
	_vignette = TextureRect.new()
	_vignette.texture = tex
	_vignette.stretch_mode = TextureRect.STRETCH_SCALE
	_vignette.set_anchors_preset(Control.PRESET_FULL_RECT)
	_vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette.modulate.a = 0.0
	root.add_child(_vignette)


const Events = preload("res://scripts/sim/events.gd")
const HANDLED := [Events.Kind.PLAYER_HURT, Events.Kind.BOSS_CONTACT]


## Presenter entry point (same shape as Juice/SynthSfx/DeviceHaptics): the damage flash.
func handle(events: Array) -> void:
	for ev in events:
		if ev["kind"] == Events.Kind.PLAYER_HURT:
			flash_hurt(0.6)
		elif ev["kind"] == Events.Kind.BOSS_CONTACT:
			flash_hurt(1.0)


## strength 0..1 (enemy hit 0.6, boss hit 1.0).
func flash_hurt(strength: float) -> void:
	if hurt_flash_enabled:
		_vignette_alpha = maxf(_vignette_alpha, strength)


func tick(dt: float) -> void:
	if _vignette == null:
		return
	_vignette_alpha = maxf(0.0, _vignette_alpha - dt / 0.4)
	_vignette.modulate.a = _vignette_alpha
	_vignette.visible = _vignette_alpha > 0.0  # a hidden layer costs the phone nothing; a transparent one does


func update(s: Sim, speed := 1.0) -> void:
	_score.text = UiKit.thousands(s.score)
	if s.scrap != _scrap_shown:
		_scrap_shown = s.scrap
		_scrap.text = "SCRAP %s" % UiKit.thousands(s.scrap)
	_distance.text = "%dm" % int(s.distance)
	_speed.text = "SPEED %.1fx" % speed if absf(speed - 1.0) > 0.01 else ""
	_level.text = "LV %d  %d/%d XP" % [s.level, s.xp, s.xp_needed(s.level)]
	var loadout := ""  # every gun you carry, with its level: "SMG 2 · ROCKET · PISTOL"
	for g in s.player.guns:
		if loadout != "":
			loadout += "  ·  "
		loadout += String(s.rules.weapons[g.id]["name"]).to_upper() + (" %d" % g.level if g.level > 1 else "")
	if _weapon.text != loadout:
		_weapon.text = loadout
	_combo.text = "x%d COMBO" % s.combo if s.combo >= 3 else ""
	var p := s.player
	var ratio := clampf(float(p.hp) / p.max_hp, 0.0, 1.0)
	_hp_fill.size.x = (_hp_bar_width - 4.0) * ratio  # 2 px border each side
	_hp_fill.color = Color("#22C55E") if ratio > 0.6 else (Color("#FBBF24") if ratio > 0.3 else Color("#EF4444"))
	_hp_text.text = "HP %d/%d   ARMOUR %d" % [p.hp, p.max_hp, p.armor] if p.armor > 0 else "HP %d/%d" % [p.hp, p.max_hp]
	var buffs := PackedStringArray()
	if p.frenzy_timer > 0.0:
		buffs.append("FRENZY %ds" % ceili(p.frenzy_timer))
	if p.speed_timer > 0.0:
		buffs.append("FIRE RATE %ds" % ceili(p.speed_timer))
	_buffs.text = "   ".join(buffs)
	var debuffs := PackedStringArray()
	for id in p.trap_left:
		debuffs.append("%s %ds" % [s.rules.trap_by_id[id]["label"], ceili(p.trap_left[id])])
	_debuffs.text = "   ".join(debuffs)
	_boss_box.visible = s.boss.active
	if s.boss.active:
		_boss_name.text = "%s - WAVE %d" % [s.boss.row["name"], s.boss.wave]
		_boss_fill.size.x = (_boss_bar_width - 4.0) * float(s.boss.hp) / s.boss.max_hp

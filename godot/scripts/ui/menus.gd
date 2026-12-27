extends CanvasLayer
## Start, pause and game-over screens, the Settings panel and the Enemy Guide.
## The guide is written from data/*.tsv, so it can only say what the game really does (plan D3).

signal start_pressed
signal resume_pressed
signal restart_pressed
signal pause_pressed
signal settings_changed(settings: Dictionary, source: String)
## Another runner was picked on the start screen (selected_runner() gives it too).
signal runner_chosen(id: String)

const Rules = preload("res://scripts/sim/rules.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")
const Profile = preload("res://scripts/meta/profile.gd")

const SPAWN_LABELS := [[1.0, "Insane"], [1.5, "Very High"], [2.0, "High"], [2.5, "Normal"], [3.0, "Low"], [99.0, "Very Low"]]

var _start: Control
var _pause: Control
var _over: Control
var _over_stats: Label
var _settings_panel: Control
var _guide_panel: Control
var _corner_buttons: Control
var _speed_slider: HSlider
var _speed_value: Label
var _spawn_slider: HSlider
var _spawn_value: Label
var _volume_slider: HSlider
var _volume_value: Label
var _haptics_toggle: CheckButton
var _flash_toggle: CheckButton
var _music_option: OptionButton
var _music_volume_slider: HSlider
var _music_volume_value: Label
var _credits_panel: Control


## Fills the Music choice and the Credits screen from data/music.tsv (called once the music player has loaded).
func set_music_options(moods: PackedStringArray, tracks: Array) -> void:
	_quiet = true
	_music_option.clear()
	for m in moods:
		_music_option.add_item(m)
	_quiet = false
	apply_settings(_settings)
	var lines := PackedStringArray(["[b]MUSIC[/b]"])
	for t in tracks:
		lines.append("[b]%s[/b] - %s  (%s, %s)\n[url=%s]%s[/url]" % [t["title"], t["artist"], t["mood"], t["licence"], t["source_url"], t["source_url"]])
	lines.append("")
	lines.append("[b]MODELS[/b]\n[b]Blaster Kit[/b] (weapons) - Kenney  (CC0)\n[url=https://kenney.nl/assets/blaster-kit]https://kenney.nl/assets/blaster-kit[/url]")
	lines.append("[b]Blocky Characters[/b] (player, enemies, bosses) - Kenney  (CC0)\n[url=https://kenney.nl/assets/blocky-characters]https://kenney.nl/assets/blocky-characters[/url]")
	lines.append("[b]SOUNDS[/b]\n[b]The Free Firearm Sound Library[/b] (gunshots) - Ben Jaszczak, Brian Nelson, Kevin Heras, Matthew Nanney  (CC0)\n[url=https://opengameart.org/content/the-free-firearm-sound-library]https://opengameart.org/content/the-free-firearm-sound-library[/url]")
	lines.append("[b]Sci-Fi Sounds[/b] (lasers, rockets, flames, explosions) - Kenney  (CC0)\n[url=https://kenney.nl/assets/sci-fi-sounds]https://kenney.nl/assets/sci-fi-sounds[/url]")
	lines.append("")
	lines.append("[b]GAME[/b]\nMade with Godot Engine (MIT licence) - godotengine.org")
	var text: RichTextLabel = _credits_panel.get_node("Text")
	text.text = "\n".join(lines)


func _build_credits(root: Control) -> Control:
	var p := UiKit.panel(Color(0, 0, 0, 0.9))
	p.visible = false
	root.add_child(p)
	var text := RichTextLabel.new()
	text.name = "Text"
	text.bbcode_enabled = true
	text.scroll_active = true
	text.custom_minimum_size = Vector2(620, 360)
	text.add_theme_font_size_override("normal_font_size", 18)
	text.add_theme_font_size_override("bold_font_size", 18)
	text.meta_clicked.connect(func(meta): OS.shell_open(str(meta)))  # tap a link to open the source page
	p.add_child(text)
	UiKit.pin(p, Control.PRESET_CENTER, 16)
	return p
var _settings := {}
var _quiet := false  ## true while building/loading, so setting slider values doesn't echo back


func build(rules: Rules, settings: Dictionary) -> void:
	layer = 5
	_settings = settings.duplicate()
	_rules = rules
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_start = _screen(root, "GUN RUNNER", "Shoot the ice, grab the weapons, survive the bosses.", "LOCK & LOAD", "start_pressed",
		"Pick a runner (or ← →)  ·  in the run: slide your finger to steer (or ← →), firing is automatic", 48, _build_picker())
	_start_button = _start.find_child("Action", true, false) as Button
	var build_panel := UiKit.build_panel(PAUSE_BUILD)
	_pause_build = UiKit.build_text_of(build_panel)
	_pause = _screen(root, "PAUSED", "", "RESUME", "resume_pressed", "Space or Enter to resume", 48, build_panel)
	_over = _screen(root, "GAME OVER", "", "PLAY AGAIN", "restart_pressed", "Enter to play again", 56, _build_result())
	_over_stats = _over.get_node("Box/Content/Subtitle")
	_over_stats.visible = true
	_add_change_runner()
	set_profile(Profile.empty(), false)

	_corner_buttons = Control.new()
	_corner_buttons.set_anchors_preset(Control.PRESET_FULL_RECT)
	_corner_buttons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_corner_buttons)
	# Left, under the HUD's score block (pill ~52 px + distance row ~24 px).
	var guide_btn := UiKit.small_button("Enemy Guide")
	guide_btn.pressed.connect(func(): _toggle(_guide_panel))
	_corner_buttons.add_child(guide_btn)
	UiKit.pin(guide_btn, Control.PRESET_TOP_LEFT, 16, 88)
	# Right, under the HUD's weapon pill (~52 px).
	var right_row := HBoxContainer.new()
	right_row.add_theme_constant_override("separation", 8)
	_corner_buttons.add_child(right_row)
	var pause_btn := UiKit.small_button("Pause")
	pause_btn.pressed.connect(func(): pause_pressed.emit())
	right_row.add_child(pause_btn)
	var settings_btn := UiKit.small_button("Settings")
	settings_btn.pressed.connect(func(): _toggle(_settings_panel))
	right_row.add_child(settings_btn)
	UiKit.pin(right_row, Control.PRESET_TOP_RIGHT, 16, 64)

	_settings_panel = _build_settings(root)
	_guide_panel = _build_guide(root, rules)
	_credits_panel = _build_credits(root)
	show_start()


func show_start() -> void:
	_only(_start)


func show_playing() -> void:
	_only(null)


## Enemy Guide, Pause and Settings. Off while a full screen of another layer is open.
func set_corner_buttons_visible(on: bool) -> void:
	_corner_buttons.visible = on


const PAUSE_BUILD := Vector2(680.0, 420.0)
var _pause_build: RichTextLabel


func show_pause(sim: Object) -> void:
	UiKit.show_build(_pause_build, sim)
	_only(_pause)


# ---------- the runner picker ----------

const RUNNER_COLUMNS := 5
const RUNNER_LINES := 4
const TILE := Vector2(190.0, 68.0)
const TILE_GAP := 10
const DETAIL := Vector2(990.0, 184.0)
const GOAL_BAR := Vector2(440.0, 14.0)
const GOLD := Color("#FBBF24")
const GOAL_COLOUR := Color("#93C5FD")


class RunnerTile:
	extends RefCounted
	var row: Dictionary
	var button: Button
	var note: Label
	var faces: Array[StyleBoxFlat] = []
	var is_open := false


var _rules: Rules
var _profile := {}
var _tiles: Array[RunnerTile] = []
## The runner the next run starts with (always an open one), and the one whose details are shown.
var _chosen := ""
var _looked_at := -1
var _refused_line: Label
var _start_button: Button
var _runner_name: Label
var _runner_tagline: Label
var _runner_start: Label
var _runner_lines: Array[Label] = []
var _runner_plain: Label
var _runner_goal: Label
var _runner_bar: Control
var _runner_fill: ColorRect


## The saved progress: what is open, and the runner of the last run. Call it at the start and after every run.
func set_profile(profile: Dictionary, refused: bool) -> void:
	_profile = profile
	_refused_line.visible = refused
	var bests: Dictionary = profile["best_by_runner"]
	for tile in _tiles:
		var id: String = tile.row["id"]
		tile.is_open = Profile.unlocked(profile, tile.row)
		var best: int = bests.get(id, 0)
		if tile.is_open:
			UiKit.put(tile.note, "Best %s m" % UiKit.thousands(best) if best > 0 else "Not run yet")
		else:
			UiKit.put(tile.note, _short_goal(tile.row))
		tile.note.add_theme_color_override("font_color", Color(1, 1, 1, 0.65) if tile.is_open else GOAL_COLOUR)
	if not _is_open(_chosen):
		_chosen = str(profile["last_runner"])
	if not _is_open(_chosen):
		for tile in _tiles:
			if tile.is_open:
				_chosen = tile.row["id"]
				break
	_look_at(_index_of(_chosen))


## "704 / 1,000 m": how far a locked runner is from open, short enough for its tile.
func _short_goal(row: Dictionary) -> String:
	var goal := Profile.progress(_profile, row)
	var have: int = goal["have"]
	var need: int = goal["need"]
	var words: Array = Profile.GOALS.get(row["unlock_stat"], ["", "", "", ""])
	var unit: String = words[1] if need == 1 else words[2]
	# Only the gun level is counted without a unit.
	var before := "Gun level " if unit == "" else ""
	return "%s%s / %s%s" % [before, UiKit.thousands(have), UiKit.thousands(need), unit]


## Id of the runner to start with; never a locked one.
func selected_runner() -> String:
	return _chosen


func _index_of(id: String) -> int:
	for i in _tiles.size():
		if _tiles[i].row["id"] == id:
			return i
	return 0


func _is_open(id: String) -> bool:
	for tile in _tiles:
		if tile.row["id"] == id:
			return tile.is_open
	return false


## Shows a runner; an open one is also the one that runs next. A locked one can only be read.
func _pick_runner(index: int) -> void:
	var tile := _tiles[index]
	if tile.is_open and tile.row["id"] != _chosen:
		_chosen = tile.row["id"]
		runner_chosen.emit(_chosen)
	_look_at(index)


func _look_at(index: int) -> void:
	_looked_at = index
	for i in _tiles.size():
		var tile := _tiles[i]
		for face in tile.faces:
			face.border_color = Color.WHITE if i == index else (GOLD if tile.row["id"] == _chosen else Color(1, 1, 1, 0.15))
		tile.button.modulate.a = 1.0 if tile.is_open else 0.75
	var shown := _tiles[index]
	var row := shown.row
	UiKit.put(_runner_name, str(row["name"]).to_upper())
	UiKit.put(_runner_tagline, str(row["tagline"]))
	var scrap := int(row["scrap"])
	var gun: String = _rules.weapons[row["start_gun"]]["name"]
	UiKit.put(_runner_start, "Starts with: %s" % gun + (", %s scrap" % UiKit.thousands(scrap) if scrap > 0 else ""))
	var lines := Rules.item_lines(row)
	UiKit.show_lines(_runner_lines, lines, Rules.item_lines_good(row))
	_runner_plain.visible = lines.is_empty()
	_runner_goal.visible = not shown.is_open
	_runner_bar.visible = not shown.is_open
	if not shown.is_open:
		_show_goal(Profile.progress(_profile, row), "TO OPEN: ", _runner_goal, _runner_fill)
	UiKit.put_button(_start_button, "LOCK & LOAD: %s" % str(_tiles[_index_of(_chosen)].row["name"]).to_upper())


static func _show_goal(goal: Dictionary, before: String, line: Label, fill: ColorRect) -> void:
	var need: int = goal["need"]
	var have: int = goal["have"]
	UiKit.put(line, before + str(goal["text"]))
	fill.size.x = (GOAL_BAR.x - 4.0) * clampf(float(have) / float(maxi(need, 1)), 0.0, 1.0)


## Left and right walk through the runners. Before the buttons see the key, or it would move the focus instead.
func _input(event: InputEvent) -> void:
	if _start == null or not _start.visible or panels_open() or _tiles.is_empty():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	var step := int(key.physical_keycode == KEY_RIGHT) - int(key.physical_keycode == KEY_LEFT)
	if step == 0:
		return
	_pick_runner(posmod(_looked_at + step, _tiles.size()))
	get_viewport().set_input_as_handled()


func _build_picker() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	_refused_line = UiKit.label("Your progress file could not be read. It is kept aside.", 16, Color("#F87171"))
	_refused_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_refused_line.visible = false
	column.add_child(_refused_line)
	var grid := GridContainer.new()
	grid.columns = RUNNER_COLUMNS
	grid.add_theme_constant_override("h_separation", TILE_GAP)
	grid.add_theme_constant_override("v_separation", TILE_GAP)
	column.add_child(grid)
	for i in _rules.characters.size():
		var tile := _make_tile(i, _rules.characters[i])
		_tiles.append(tile)
		grid.add_child(tile.button)

	var detail := UiKit.panel(Color("#111827"), 18, 16)
	detail.custom_minimum_size = DETAIL
	column.add_child(detail)
	var halves := HBoxContainer.new()
	halves.add_theme_constant_override("separation", 24)
	detail.add_child(halves)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(GOAL_BAR.x, 0.0)
	halves.add_child(left)
	_runner_name = UiKit.label("", 26, GOLD, true)
	left.add_child(_runner_name)
	_runner_tagline = _wrapping("", 18, Color.WHITE)
	left.add_child(_runner_tagline)
	_runner_start = UiKit.label("", 16, Color(1, 1, 1, 0.6))
	left.add_child(_runner_start)
	_runner_goal = _wrapping("", 16, GOAL_COLOUR)
	left.add_child(_runner_goal)
	var bar := UiKit.bar(GOAL_BAR, GOAL_COLOUR)
	_runner_bar = bar[0]
	_runner_fill = bar[1]
	left.add_child(_runner_bar)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 4)
	halves.add_child(right)
	_runner_plain = UiKit.label("No bonus. No price.", 20, Color(1, 1, 1, 0.6))
	right.add_child(_runner_plain)
	_runner_lines = UiKit.line_labels(right, RUNNER_LINES, 20)
	return column


static func _wrapping(text: String, size: int, colour: Color) -> Label:
	var out := UiKit.label(text, size, colour)
	out.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return out


func _make_tile(index: int, row: Dictionary) -> RunnerTile:
	var tile := RunnerTile.new()
	tile.row = row
	var button := Button.new()
	tile.button = button
	button.custom_minimum_size = TILE
	# Without focus Enter keeps starting the run after a runner was tapped.
	button.focus_mode = Control.FOCUS_NONE
	var looks := {"normal": Color("#1F2937"), "hover": Color("#374151"), "pressed": Color("#4B5563")}
	for state: String in looks:
		var face := StyleBoxFlat.new()
		face.bg_color = looks[state]
		face.set_border_width_all(3)
		face.set_corner_radius_all(14)
		tile.faces.append(face)
		button.add_theme_stylebox_override(state, face)
	button.pressed.connect(func(): _pick_runner(index))
	var column := VBoxContainer.new()
	column.set_anchors_preset(Control.PRESET_FULL_RECT)
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 0)
	button.add_child(column)
	var title := UiKit.label(str(row["name"]).to_upper(), 19, Color.WHITE, true)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	column.add_child(title)
	tile.note = UiKit.label("", 14, Color(1, 1, 1, 0.65))
	tile.note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(tile.note)
	return tile


# ---------- the end of a run ----------

const FIGURE := Vector2(156.0, 84.0)
## Title -> the key of Sim.run_summary().
const FIGURES := {"DISTANCE": "distance", "SCORE": "score", "KILLS": "kills", "BOSSES": "bosses", "SCRAP": "scrap_collected", "ITEMS": "items_bought"}

var _figures := {}  ## key of the summary -> its Label
var _over_unlocked: Label
var _over_goal: Label
var _over_bar: Control
var _over_fill: ColorRect


## `profile` is the one after this run; `unlocked` are the ids it newly opened.
func show_game_over(summary: Dictionary, unlocked: PackedStringArray, profile: Dictionary) -> void:
	set_profile(profile, _refused_line.visible)
	for key: String in _figures:
		var figure: Label = _figures[key]
		UiKit.put(figure, UiKit.thousands(int(summary[key])) + (" m" if key == "distance" else ""))
	var best: int = profile["best_distance"]
	var is_best := best > 0 and int(summary["distance"]) >= best
	UiKit.put(_over_stats, "Your best run so far!" if is_best else "Your best is %s m" % UiKit.thousands(best))
	var names := PackedStringArray()
	for id in unlocked:
		names.append(str(_rules.character_by_id[id]["name"]).to_upper())
	_over_unlocked.visible = not names.is_empty()
	UiKit.put(_over_unlocked, ("NEW RUNNER: " if names.size() == 1 else "NEW RUNNERS: ") + ", ".join(names))
	var nearest: Dictionary = Profile.nearest_goal(profile, _rules.characters)
	_over_goal.visible = not nearest.is_empty()
	_over_bar.visible = not nearest.is_empty()
	if not nearest.is_empty():
		_show_goal(nearest, "NEXT RUNNER, %s: " % str(nearest["name"]).to_upper(), _over_goal, _over_fill)
	_only(_over)


func _build_result() -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 14)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", TILE_GAP)
	column.add_child(row)
	for title: String in FIGURES:
		var box := UiKit.panel(Color("#111827"), 14, 10)
		box.custom_minimum_size = FIGURE
		row.add_child(box)
		var pair := VBoxContainer.new()
		pair.alignment = BoxContainer.ALIGNMENT_CENTER
		pair.add_theme_constant_override("separation", 0)
		box.add_child(pair)
		var figure := UiKit.label("0", 28, Color.WHITE, true)
		figure.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pair.add_child(figure)
		_figures[FIGURES[title]] = figure
		var name_label := UiKit.label(title, 14, Color(1, 1, 1, 0.6))
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pair.add_child(name_label)
	_over_unlocked = _wrapping("", 28, Color("#86EFAC"))
	_over_unlocked.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_over_unlocked)
	_over_goal = _wrapping("", 18, Color("#93C5FD"))
	_over_goal.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_over_goal)
	var bar := UiKit.bar(GOAL_BAR, Color("#93C5FD"))
	_over_bar = bar[0]
	_over_fill = bar[1]
	_over_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	column.add_child(_over_bar)
	return column


## The start screen again. play_mode starts a run from it the same way as from the end screen.
func _add_change_runner() -> void:
	var button := UiKit.button("CHANGE RUNNER", Color("#93C5FD"))
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.pressed.connect(show_start)
	var action := _over.find_child("Action", true, false)
	action.add_sibling(button)


func is_showing_start() -> bool:
	return _start.visible


func panels_open() -> bool:
	return _settings_panel.visible or _guide_panel.visible


func _only(screen: Control) -> void:
	for s in [_start, _pause, _over]:
		s.visible = s == screen
	if screen != null:
		var btn := screen.find_child("Action", true, false) as Button
		if btn != null:
			btn.grab_focus.call_deferred()


func _screen(root: Control, title: String, subtitle: String, action: String, sig: String, hint: String, title_size: int, middle: Control) -> Control:
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)
	var centre := CenterContainer.new()
	centre.name = "Box"
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.add_child(centre)
	var col := VBoxContainer.new()
	col.name = "Content"
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_theme_constant_override("separation", 12)
	centre.add_child(col)
	var t := UiKit.label(title, title_size, Color("#FBBF24"), true)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(t)
	var sub := UiKit.label(subtitle, 22, Color.WHITE)
	sub.name = "Subtitle"
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.visible = subtitle != ""
	col.add_child(sub)
	col.add_child(middle)
	var btn := UiKit.button(action)
	btn.name = "Action"
	btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	btn.pressed.connect(func(): emit_signal(sig))
	btn.custom_minimum_size.x = 340.0
	col.add_child(btn)
	var h := UiKit.label(hint, 15, Color(1, 1, 1, 0.6))
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(h)
	return dim


func _toggle(panel: Control) -> void:
	var opening := not panel.visible
	_settings_panel.visible = false
	_guide_panel.visible = false
	panel.visible = opening


func _build_settings(root: Control) -> Control:
	var p := UiKit.panel(Color(0, 0, 0, 0.85))
	p.custom_minimum_size = Vector2(300, 0)
	p.visible = false
	root.add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	p.add_child(col)

	var speed_row := _slider_row(col, "Game speed")
	_speed_value = speed_row[0]
	_speed_slider = speed_row[1]
	_speed_slider.min_value = 0.3
	_speed_slider.max_value = 3.0
	_speed_slider.step = 0.1
	_speed_slider.value_changed.connect(_on_speed)

	var spawn_row := _slider_row(col, "Enemy spawn rate")
	_spawn_value = spawn_row[0]
	_spawn_slider = spawn_row[1]
	_spawn_slider.min_value = 3
	_spawn_slider.max_value = 30
	_spawn_slider.step = 1
	_spawn_slider.value_changed.connect(_on_spawn)
	var auto := UiKit.small_button("Auto (gets harder as you go)")
	auto.pressed.connect(_on_auto)
	col.add_child(auto)

	var volume_row := _slider_row(col, "Effects volume")
	_volume_value = volume_row[0]
	_volume_slider = volume_row[1]
	_volume_slider.min_value = 0.0
	_volume_slider.max_value = 1.0
	_volume_slider.step = 0.05
	_volume_slider.value_changed.connect(func(v: float):
		_volume_value.text = "%d%%" % int(round(v * 100))
		if _quiet:
			return
		_settings["volume"] = v
		settings_changed.emit(_settings.duplicate(), "volume_slider"))

	_haptics_toggle = CheckButton.new()
	_haptics_toggle.text = "Vibration"
	_haptics_toggle.custom_minimum_size = Vector2(0, 44)
	_haptics_toggle.add_theme_font_size_override("font_size", 16)
	_haptics_toggle.focus_mode = Control.FOCUS_NONE
	_haptics_toggle.toggled.connect(func(on: bool):
		if _quiet:
			return
		_settings["haptics"] = on
		settings_changed.emit(_settings.duplicate(), "haptics_toggle"))
	col.add_child(_haptics_toggle)

	_flash_toggle = CheckButton.new()
	_flash_toggle.text = "Damage flash"
	_flash_toggle.custom_minimum_size = Vector2(0, 44)
	_flash_toggle.add_theme_font_size_override("font_size", 16)
	_flash_toggle.focus_mode = Control.FOCUS_NONE
	_flash_toggle.toggled.connect(func(on: bool):
		if _quiet:
			return
		_settings["hurt_flash"] = on
		settings_changed.emit(_settings.duplicate(), "hurt_flash_toggle"))
	col.add_child(_flash_toggle)

	var music_row := HBoxContainer.new()
	col.add_child(music_row)
	var music_label := UiKit.label("Music", 16, Color.WHITE)
	music_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	music_row.add_child(music_label)
	_music_option = OptionButton.new()
	_music_option.custom_minimum_size = Vector2(160, 44)
	_music_option.focus_mode = Control.FOCUS_NONE
	_music_option.item_selected.connect(func(i: int):
		if _quiet:
			return
		_settings["music"] = _music_option.get_item_text(i)
		settings_changed.emit(_settings.duplicate(), "music_choice"))
	music_row.add_child(_music_option)

	var mv_row := _slider_row(col, "Music volume")
	_music_volume_value = mv_row[0]
	_music_volume_slider = mv_row[1]
	_music_volume_slider.min_value = 0.0
	_music_volume_slider.max_value = 1.0
	_music_volume_slider.step = 0.05
	_music_volume_slider.value_changed.connect(func(v: float):
		_music_volume_value.text = "%d%%" % int(round(v * 100))
		if _quiet:
			return
		_settings["music_volume"] = v
		settings_changed.emit(_settings.duplicate(), "music_volume_slider"))

	var credits_btn := UiKit.small_button("Credits")
	credits_btn.pressed.connect(func(): _credits_panel.visible = not _credits_panel.visible)
	col.add_child(credits_btn)

	# Two columns: one column ran off the bottom of a 720-high screen (Credits was cut off). Gameplay controls
	# left, feel/audio right. No scrolling: a scroll area would fight the slider drags on a phone.
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 24)
	p.remove_child(col)
	p.add_child(cols)
	cols.add_child(col)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.custom_minimum_size = Vector2(280, 0)
	col.custom_minimum_size = Vector2(280, 0)
	cols.add_child(right)
	var split := _haptics_toggle.get_index()
	for c in col.get_children().slice(split):
		col.remove_child(c)
		right.add_child(c)
	apply_settings(_settings)
	UiKit.pin(p, Control.PRESET_TOP_RIGHT, 16, 124)
	return p


func apply_settings(settings: Dictionary) -> void:
	_quiet = true
	_settings = settings.duplicate()
	_speed_slider.value = settings["speed"]
	_speed_value.text = "%.1fx" % settings["speed"]
	var interval: float = settings["spawn_interval"]
	_spawn_slider.value = interval * 10.0 if interval > 0.0 else 18.0
	_spawn_value.text = _spawn_label(interval)
	_music_volume_slider.value = settings.get("music_volume", 0.6)
	_music_volume_value.text = "%d%%" % int(round(_music_volume_slider.value * 100))
	for i in _music_option.item_count:
		if _music_option.get_item_text(i) == str(settings.get("music", "Off")):
			_music_option.select(i)
	_volume_slider.value = settings.get("volume", 0.8)
	_volume_value.text = "%d%%" % int(round(_volume_slider.value * 100))
	_haptics_toggle.button_pressed = settings.get("haptics", true)
	_flash_toggle.button_pressed = settings.get("hurt_flash", true)
	_quiet = false


var _speed_source := "slider"


## Arrow keys. Goes through the slider so both stay in step; the source is recorded for the log.
func change_speed(delta: float, source: String) -> void:
	_speed_source = source
	_speed_slider.value = clampf(_speed_slider.value + delta, 0.3, 3.0)
	_speed_source = "slider"


func _on_speed(v: float) -> void:
	_speed_value.text = "%.1fx" % v
	if _quiet:
		return
	_settings["speed"] = v
	settings_changed.emit(_settings.duplicate(), _speed_source)


## Babylon mapping: slider 3..30 / 10 = seconds between waves (UIManager.ts).
func _on_spawn(v: float) -> void:
	if _quiet:
		return
	_settings["spawn_interval"] = v / 10.0
	_spawn_value.text = _spawn_label(v / 10.0)
	settings_changed.emit(_settings.duplicate(), "spawn_slider")


func _on_auto() -> void:
	_settings["spawn_interval"] = 0.0
	_spawn_value.text = _spawn_label(0.0)
	settings_changed.emit(_settings.duplicate(), "auto_button")


static func _spawn_label(interval: float) -> String:
	if interval <= 0.0:
		return "Auto"
	for pair in SPAWN_LABELS:
		if interval < pair[0]:
			return pair[1]
	return "Very Low"


func _slider_row(col: VBoxContainer, title: String) -> Array:
	var row := HBoxContainer.new()
	col.add_child(row)
	var name_label := UiKit.label(title, 16, Color.WHITE)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	var value := UiKit.label("", 16, Color("#FBBF24"), true)
	row.add_child(value)
	var slider := HSlider.new()
	slider.custom_minimum_size = Vector2(260, 32)
	# Mouse/touch only: a focused slider would also eat the arrow keys that steer the player.
	slider.focus_mode = Control.FOCUS_NONE
	col.add_child(slider)
	return [value, slider]


func _build_guide(root: Control, rules: Rules) -> Control:
	var p := UiKit.panel(Color(0, 0, 0, 0.88))
	p.visible = false
	root.add_child(p)
	# Fixed height that fits a 720-tall screen under the corner buttons; scrolls when the text is longer.
	var text := RichTextLabel.new()
	text.bbcode_enabled = true
	text.fit_content = false
	text.scroll_active = true
	text.custom_minimum_size = Vector2(440, 400)
	text.add_theme_font_size_override("normal_font_size", 15)
	text.add_theme_font_size_override("bold_font_size", 15)
	text.text = guide_text(rules)
	p.add_child(text)
	UiKit.pin(p, Control.PRESET_TOP_LEFT, 16, 144)
	return p


## Built only from the data: names, hp, speed, lane switching and the weapon table. Nothing else is claimed.
static func guide_text(rules: Rules) -> String:
	var lines := PackedStringArray(["[b]ENEMIES[/b]"])
	for id in rules.enemy_ids:
		var e: Dictionary = rules.enemies[id]
		var traits := PackedStringArray(["%d HP" % e["hp"]])
		if e["speed"] >= 1.25:
			traits.append("fast")
		elif e["speed"] <= 0.75:
			traits.append("slow")
		if e["switches_lanes"]:
			traits.append("switches lanes")
		var weak := PackedStringArray()
		var strong := PackedStringArray()
		for wid in rules.weapons:
			var m := rules.multiplier(wid, id)
			if m > 1.0:
				weak.append(rules.weapons[wid]["name"])
			elif m < 1.0:
				strong.append(rules.weapons[wid]["name"])
		var line := "[color=%s]●[/color] [b]%s[/b] — %s" % [e["color"], e["name"], ", ".join(traits)]
		if not weak.is_empty():
			line += ". Weak to: " + ", ".join(weak)
		if not strong.is_empty():
			line += ". Resists: " + ", ".join(strong)
		lines.append(line)
	lines.append("")
	lines.append("[b]PICKUPS[/b]  (shoot the ice, then touch what's inside)")
	lines.append("+ Heal — restores %d HP" % rules.t("heal_amount"))
	lines.append("● Armour — +%d, absorbs damage first" % rules.t("armor_amount"))
	lines.append("◆ Max HP — +%d (up to %d)" % [rules.t("maxhp_amount"), rules.t("max_hp")])
	lines.append("★ Frenzy — %dx damage for %ds" % [rules.t("frenzy_damage_mult"), rules.t("frenzy_seconds")])
	lines.append("▲ Fire rate — x%.1f for %ds" % [rules.t("speed_buff_rate_mult"), rules.t("speed_buff_seconds")])
	lines.append("")
	lines.append("[b]TOWERS[/b]  (placed where you stand, last %ds)" % rules.towers.values()[0]["duration"])
	for id in rules.towers:
		var t: Dictionary = rules.towers[id]
		var what := ""
		if t["slow_multiplier"] < 1.0:
			what = "slows enemies to %d%% speed" % int(t["slow_multiplier"] * 100)
		elif t["burn_damage"] > 0:
			what = "burns enemies in range, %d damage per %ds" % [t["burn_damage"], rules.t("burn_tick")]
		elif t["poison_duration"] > 0.0:
			what = "poisons, %d damage every %ds for %ds after leaving" % [t["poison_damage"], rules.t("poison_tick"), t["poison_duration"]]
		lines.append("[color=%s]◆[/color] %s — %s" % [t["color"], t["name"], what])
	return "\n".join(lines)

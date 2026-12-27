extends RefCounted
## Small builders for the code-made UI, so every screen uses the same fonts, pills, bars and buttons.
## Buttons are at least 56 px tall so they work as touch targets on a phone.


## The brass of the nuts on the road (FACE in drops_view.gd).
const SCRAP_COLOUR := Color("#FFD23F")
## A line that helps the player, and one that is the price paid for it.
const HELPS := Color("#86EFAC")
const COSTS := Color("#FCA5A5")


## Changes a text only when it differs, so a label that stays the same is not laid out again.
static func put(target: Label, text: String) -> void:
	if target.text != text:
		target.text = text


static func put_button(target: Button, text: String) -> void:
	if target.text != text:
		target.text = text


## Pins a control to a screen corner/edge with a margin, sized to its content, growing away from the edge
## (so longer text never pushes it off screen). Call after its children are added. dy shifts it down.
static func pin(c: Control, preset: Control.LayoutPreset, margin := 16, dy := 0.0) -> void:
	c.set_anchors_and_offsets_preset(preset, Control.PRESET_MODE_MINSIZE, margin)
	c.offset_top += dy
	c.offset_bottom += dy
	match preset:
		Control.PRESET_TOP_RIGHT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_RIGHT:
			c.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		Control.PRESET_CENTER_TOP, Control.PRESET_CENTER_BOTTOM, Control.PRESET_CENTER:
			c.grow_horizontal = Control.GROW_DIRECTION_BOTH
		_:
			c.grow_horizontal = Control.GROW_DIRECTION_END
	match preset:
		Control.PRESET_BOTTOM_LEFT, Control.PRESET_BOTTOM_RIGHT, Control.PRESET_CENTER_BOTTOM:
			c.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_:
			c.grow_vertical = Control.GROW_DIRECTION_END


static func label(text: String, size: int, colour: Color, bold := false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", colour)
	if bold:
		l.add_theme_constant_override("outline_size", 2)
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.5))
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func pill(bg: Color) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(22)
	sb.content_margin_left = 20
	sb.content_margin_right = 20
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


static func panel(bg: Color, radius := 16, margin := 24) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	p.add_theme_stylebox_override("panel", sb)
	return p


## Returns [container, fill]. Set fill.size.x to show the value.
static func bar(size: Vector2, fill_colour: Color) -> Array:
	var bg := Panel.new()
	bg.custom_minimum_size = size
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.6)
	sb.set_corner_radius_all(int(size.y / 2))
	sb.border_color = Color(1, 1, 1, 0.3)
	sb.set_border_width_all(2)
	bg.add_theme_stylebox_override("panel", sb)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fill := ColorRect.new()
	fill.color = fill_colour
	fill.position = Vector2(2, 2)
	fill.size = Vector2(size.x - 4, size.y - 4)
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.add_child(fill)
	return [bg, fill]


static func button(text: String, colour := Color("#F59E0B")) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(220, 56)
	b.add_theme_font_size_override("font_size", 22)
	for state in ["normal", "hover", "pressed", "focus"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = colour.lightened(0.15) if state == "hover" else (colour.darkened(0.15) if state == "pressed" else colour)
		sb.set_corner_radius_all(28)
		sb.set_content_margin_all(12)
		if state == "focus":
			sb.border_color = Color.WHITE
			sb.set_border_width_all(2)
		b.add_theme_stylebox_override(state, sb)
	var off := StyleBoxFlat.new()
	off.bg_color = Color("#374151")
	off.set_corner_radius_all(28)
	off.set_content_margin_all(12)
	b.add_theme_stylebox_override("disabled", off)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.45))
	b.add_theme_color_override("font_color", Color("#111111"))
	b.add_theme_color_override("font_hover_color", Color("#111111"))
	b.add_theme_color_override("font_pressed_color", Color("#111111"))
	b.add_theme_color_override("font_focus_color", Color("#111111"))
	return b


static func small_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0, 44)
	b.add_theme_font_size_override("font_size", 16)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0, 0, 0, 0.55)
	sb.border_color = Color(1, 1, 1, 0.3)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	for state in ["normal", "hover", "pressed", "focus"]:
		b.add_theme_stylebox_override(state, sb)
	return b


## Labels for the lines of an item or a runner, one per line so each has its own colour. Made once; show_lines fills
## them.
static func line_labels(parent: Control, count: int, size: int) -> Array[Label]:
	var out: Array[Label] = []
	for i in count:
		var line := label("", size, Color.WHITE)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.visible = false
		parent.add_child(line)
		out.append(line)
	return out


static func show_lines(labels: Array[Label], lines: PackedStringArray, good: Array) -> void:
	for i in labels.size():
		var line := labels[i]
		line.visible = i < lines.size()
		if line.visible:
			put(line, lines[i])
			line.add_theme_color_override("font_color", HELPS if i >= good.size() or good[i] else COSTS)


## A panel for the build of a run: fill it with show_build(build_text_of(panel), sim). It scrolls when the build is
## longer than the panel.
static func build_panel(size: Vector2) -> PanelContainer:
	var p := panel(Color("#111827"), 18, 16)
	p.custom_minimum_size = size
	var scroll := ScrollContainer.new()
	scroll.name = "Scroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p.add_child(scroll)
	var text := RichTextLabel.new()
	text.name = "Text"
	text.bbcode_enabled = true
	text.fit_content = true
	text.scroll_active = false
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE  # the scroll area gets the drag
	text.add_theme_font_size_override("normal_font_size", 17)
	text.add_theme_font_size_override("bold_font_size", 17)
	scroll.add_child(text)
	return p


static func build_text_of(p: PanelContainer) -> RichTextLabel:
	return p.get_node("Scroll/Text") as RichTextLabel


## Writes the build: guns, items with their counts, and every stat that is not zero, all as the sim gives them.
static func show_build(target: RichTextLabel, sim: Object) -> void:
	var rules: Object = sim.rules
	var guns := PackedStringArray()
	for gun: Object in sim.player.guns:
		var level: int = gun.level
		guns.append("%s %d" % [rules.weapons[gun.id]["name"], level])
	var items := PackedStringArray()
	var owned: Dictionary = sim.player.items
	for id: String in owned:
		var row: Dictionary = rules.item_by_id[id]
		var count: int = owned[id]
		var name_shown := "[color=%s]%s[/color]" % [rules.rarity_by_id[row["rarity"]]["color"], row["name"]]
		items.append(name_shown + (" x%d" % count if count > 1 else ""))
	var stats := PackedStringArray()
	for row: Dictionary in sim.stat_sheet():
		stats.append("[cell expand=1][color=#%s]%s[/color][/cell]" % [(HELPS if row["good"] else COSTS).to_html(false), row["text"]])
	var text := "[color=#FBBF24]GUNS[/color]\n%s\n\n[color=#FBBF24]ITEMS[/color]\n%s\n\n[color=#FBBF24]STATS[/color]\n%s" % [
		",  ".join(guns), ",  ".join(items) if not items.is_empty() else "None yet", "[table=2]%s[/table]" % "".join(stats) if not stats.is_empty() else "No changes yet"]
	if target.text != text:
		target.text = text


static func thousands(n: int) -> String:
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out

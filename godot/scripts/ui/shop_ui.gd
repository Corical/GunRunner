extends CanvasLayer
## Pit stop: four offers to buy, a reroll, the way back to the road, and the build you have so far. The sim waits
## while it is open. This only shows what the sim answers and reports what was tapped; keys are read by play_mode.
## Every node is made once in build(); a purchase or a reroll only changes texts and colours.
##
## Sizes are canvas units. The window is always at least 1280 x 720 of them, so the whole screen is WIDTH x HEIGHT.

## 0..3 = buy that offer, Sim.PICK_REROLL, Sim.PICK_LEAVE.
signal picked(index: int)

const Rules = preload("res://scripts/sim/rules.gd")
const Sim = preload("res://scripts/sim/sim.gd")
const UiKit = preload("res://scripts/ui/ui_kit.gd")

const OFFERS := 4
const WIDTH := 1248.0
const HEIGHT := 688.0
const GAP := 12.0
const HEAD_HEIGHT := 56.0
const BUTTON_HEIGHT := 60.0
const CARD := Vector2(432.0, 268.0)
const BUILD_WIDTH := 360.0
const CARD_PADDING := 16.0

const CARD_FACE := Color("#1F2937")
const CARD_HOVER := Color("#374151")
const CARD_PRESSED := Color("#4B5563")
const GOLD := Color("#FBBF24")
const TOO_DEAR := Color("#F87171")
## Guns have no rarity, so they get a colour of their own.
const GUN_COLOUR := Color("#2DD4BF")
## An item has at most three stats.
const CARD_LINES := 4
## The first stat is what an item is bought for, so it is the biggest text on the card.
const FIRST_LINE_SIZE := 26
const LINE_SIZE := 20
const PRICE_SIZE := 24
## The longest reason ("Needs more max HP than you have") is wider than a card at PRICE_SIZE.
const REASON_SIZE := 20
const QUIET := Color(1, 1, 1, 0.6)


class OfferCard:
	extends RefCounted
	var button: Button
	var faces: Array[StyleBoxFlat] = []
	var title: Label
	var note: Label
	var lines: Array[Label] = []
	var price: Label


var _root: Control
var _scrap: Label
var _paid_out: Label
var _counter: Control
var _cards: Array[OfferCard] = []
var _reroll: Button
var _build: RichTextLabel
## What the screen shows now. Comparing these is all that a frame without a change costs.
var _seen_visit := -1
var _seen_rerolls := -1
var _seen_scrap := -1
var _seen_sold := -1


func build(_rules: Rules) -> void:
	layer = 6
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.visible = false
	add_child(dim)
	_root = dim
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.add_child(centre)
	var page := VBoxContainer.new()
	page.custom_minimum_size = Vector2(WIDTH, HEIGHT)
	page.add_theme_constant_override("separation", int(GAP))
	centre.add_child(page)
	page.add_child(_make_head())
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", int(GAP))
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(body)
	_counter = _make_counter()
	body.add_child(_counter)
	var build_panel := UiKit.build_panel(Vector2(BUILD_WIDTH, 0.0))
	build_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(build_panel)
	_build = UiKit.build_text_of(build_panel)


## Shows the shop while the sim is in one; hides it when not, or when `open` is false. Safe to call every frame.
## With `ready` false the offers and buttons are dim: play_mode does not listen to taps yet.
func show_shop(sim: Sim, open := true, ready := true) -> void:
	if not open or not sim.shop_open:
		if _root.visible:
			_root.visible = false
			_seen_visit = -1
		return
	_counter.modulate.a = 1.0 if ready else 0.5
	var sold := 0
	for i in sim.shop_offers.size():
		if sim.shop_offers[i]["sold"]:
			sold |= 1 << i
	if _root.visible and sim.shop_visits == _seen_visit and sim.shop_rerolls == _seen_rerolls \
			and sim.scrap == _seen_scrap and sold == _seen_sold:
		return
	_seen_visit = sim.shop_visits
	_seen_rerolls = sim.shop_rerolls
	_seen_scrap = sim.scrap
	_seen_sold = sold
	_fill(sim)
	_root.visible = true


func is_open() -> bool:
	return _root.visible


func _fill(sim: Sim) -> void:
	UiKit.put(_scrap, "SCRAP  %s" % UiKit.thousands(sim.scrap))
	var paid_out := PackedStringArray()
	if sim.shop_interest > 0:
		paid_out.append("INTEREST +%s" % UiKit.thousands(sim.shop_interest))
	if sim.shop_healed > 0:
		paid_out.append("HEALED +%d" % sim.shop_healed)
	UiKit.put(_paid_out, "     ".join(paid_out))
	for i in OFFERS:
		var card := _cards[i]
		# A hidden control leaves its place in the grid; a see-through one keeps it.
		var there := i < sim.shop_offers.size()
		card.button.modulate.a = 1.0 if there else 0.0
		card.button.disabled = not there
		if there:
			_fill_card(card, sim.offer_card(i), sim.can_buy(i))
	var reroll_text := "REROLL   %s SCRAP   [R]" % UiKit.thousands(sim.reroll_cost())
	if sim.shop_free_rerolls > 0:
		reroll_text = "REROLL   FREE (%d)   [R]" % sim.shop_free_rerolls
	UiKit.put_button(_reroll, reroll_text)
	_reroll.disabled = not sim.can_reroll()
	UiKit.show_build(_build, sim)


func _fill_card(card: OfferCard, offer: Dictionary, can_buy: bool) -> void:
	var is_gun := str(offer["kind"]) == "gun"
	var colour := GUN_COLOUR if is_gun else Color(str(offer["color"]))
	var sold: bool = offer["sold"]
	var affordable: bool = offer["affordable"]
	var owned: int = offer["owned"]
	var most: int = offer["max"]
	var lines: PackedStringArray = offer["lines"]
	var lines_good: Array = offer["lines_good"]
	var note := str(offer["rarity_name"]).to_upper()
	if is_gun:
		# For a gun `owned` is the level you have it at.
		note += "  ·  LEVEL %d / %d" % [owned, most] if owned > 0 else ""
	else:
		note += "  ·  OWNED %d / %d" % [owned, most]
	UiKit.put(card.title, str(offer["name"]).to_upper())
	UiKit.put(card.note, note)
	UiKit.show_lines(card.lines, lines, lines_good)
	var price: int = offer["price"]
	var why_not: String = offer["why_not"]
	var blocked := why_not != ""
	UiKit.put(card.price, "SOLD" if sold else (why_not if blocked else "%s SCRAP" % UiKit.thousands(price)))
	card.price.add_theme_font_size_override("font_size", REASON_SIZE if blocked else PRICE_SIZE)
	card.title.add_theme_color_override("font_color", colour)
	card.price.add_theme_color_override("font_color", QUIET if sold else (GOLD if affordable and not blocked else TOO_DEAR))
	for face in card.faces:
		face.border_color = colour
	card.button.disabled = not can_buy
	card.button.modulate.a = 1.0 if can_buy else (0.3 if sold else 0.7)


# ---------- building ----------

func _make_head() -> Control:
	var head := HBoxContainer.new()
	head.custom_minimum_size = Vector2(0.0, HEAD_HEIGHT)
	var title := UiKit.label("PIT STOP", 38, GOLD, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(title)
	_paid_out = UiKit.label("", 18, UiKit.HELPS)
	_paid_out.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(_paid_out)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(16.0, 0.0)
	head.add_child(gap)
	var pill := UiKit.pill(Color(0, 0, 0, 0.6))
	pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(pill)
	_scrap = UiKit.label("", 26, UiKit.SCRAP_COLOUR, true)
	pill.add_child(_scrap)
	return head


## The offers two by two, with the two buttons under them.
func _make_counter() -> Control:
	var counter := VBoxContainer.new()
	counter.add_theme_constant_override("separation", int(GAP))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", int(GAP))
	grid.add_theme_constant_override("v_separation", int(GAP))
	counter.add_child(grid)
	for i in OFFERS:
		var card := _make_card(i)
		_cards.append(card)
		grid.add_child(card.button)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", int(GAP))
	counter.add_child(buttons)
	_reroll = _make_button("REROLL", Color("#93C5FD"), Sim.PICK_REROLL)
	buttons.add_child(_reroll)
	buttons.add_child(_make_button("BACK ON THE ROAD   [Enter]", Color("#F59E0B"), Sim.PICK_LEAVE))
	return counter


func _make_button(text: String, colour: Color, index: int) -> Button:
	var button := UiKit.button(text, colour)
	button.custom_minimum_size = Vector2(CARD.x, BUTTON_HEIGHT)
	# Without focus Enter and Space always reach play_mode, whatever was tapped last.
	button.focus_mode = Control.FOCUS_NONE
	button.pressed.connect(func(): picked.emit(index))
	return button


func _make_card(index: int) -> OfferCard:
	var card := OfferCard.new()
	var button := Button.new()
	card.button = button
	button.custom_minimum_size = CARD
	button.focus_mode = Control.FOCUS_NONE
	button.clip_contents = true
	var looks := {"normal": CARD_FACE, "hover": CARD_HOVER, "pressed": CARD_PRESSED, "disabled": CARD_FACE}
	for state: String in looks:
		var face := StyleBoxFlat.new()
		face.bg_color = looks[state]
		face.set_border_width_all(3)
		face.set_corner_radius_all(18)
		card.faces.append(face)
		button.add_theme_stylebox_override(state, face)
	button.pressed.connect(func(): picked.emit(index))

	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, int(CARD_PADDING))
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_theme_constant_override("separation", 4)
	button.add_child(column)
	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(top)
	card.title = UiKit.label("", 24, Color.WHITE, true)
	card.title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(card.title)
	top.add_child(UiKit.label("[%d]" % (index + 1), 18, QUIET))
	card.note = UiKit.label("", 15, QUIET)
	column.add_child(card.note)
	var lines := VBoxContainer.new()
	lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.add_theme_constant_override("separation", 0)
	column.add_child(lines)
	card.lines = UiKit.line_labels(lines, CARD_LINES, LINE_SIZE)
	card.lines[0].add_theme_font_size_override("font_size", FIRST_LINE_SIZE)
	card.price = UiKit.label("", PRICE_SIZE, GOLD, true)
	column.add_child(card.price)
	return card

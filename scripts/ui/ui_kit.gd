class_name UiKit
## Small factory helpers so every panel looks the same.

const TEXT := Color(1, 1, 1)
const TEXT_2 := Color(0.76, 0.76, 0.72)
const SECTION := Color(0.65, 0.75, 0.9)
## Added to every text size in the game (UI and map). Sizes in code are the original
## design sizes; always pass them through size() (label/title/section/hint do it).
const TEXT_BOOST := 4
const HINT_WIDTH := 380.0
## Extra space added to every gap and margin in the UI (see gap() and theme()).
const PAD := 8
## Extra tooltip padding on top of Godot's default: x left/right, y top/bottom.
const TOOLTIP_PAD := Vector2(10, 8)
## Tooltip text is wrapped at about this many characters (see tip()).
const TOOLTIP_CHARS := 40
## Colours for picking cargo up and dropping it off, used everywhere a list shows.
const PICKUP_COLOR := Color(0.3, 0.8, 0.4)
const DROPOFF_COLOR := Color(1.0, 0.62, 0.25)
## Accent colours for the big buttons.
const ADD_COLOR := Color(0.18, 0.6, 0.32)
const CARGO_COLOR := Color(0.85, 0.6, 0.12)
const CANCEL_COLOR := Color(0.75, 0.25, 0.22)
## The town panel's LEVEL UP! button: bright yellow with dark text (v0.2.9), and the gold level bar.
const LEVEL_UP_COLOR := Color(1.0, 0.86, 0.1)
const LEVEL_UP_TEXT := Color(0.16, 0.11, 0.0)
const LEVEL_BAR_COLOR := Color(1.0, 0.78, 0.25)
const BIG_BUTTON_H := 52.0
## Colours of a route's stops A, B, C... (map outlines, train list, setup screen).
const STOP_COLORS := [Color(0.3, 0.7, 1.0), Color(1.0, 0.6, 0.2), Color(0.5, 0.9, 0.5), Color(0.9, 0.6, 0.95)]

static var _theme: Theme


## Stop letter for route position i: A, B, C... then numbers.
static func stop_letter(i: int) -> String:
	return char(65 + i) if i < 26 else str(i + 1)


## Colour of route position i.
static func stop_color(i: int) -> Color:
	return STOP_COLORS[i % STOP_COLORS.size()]


## Units of one good a train can carry (every carriage holds this many of one type).
static func per_type_capacity() -> int:
	return Config.integer("train.capacity_per_carriage")


## Units a train can carry in all (carriages × per-carriage capacity).
static func total_capacity() -> int:
	return Config.integer("train.carriages") * per_type_capacity()


## Green for Train.PICKUP, orange for Train.DROPOFF.
static func kind_color(kind: String) -> Color:
	return PICKUP_COLOR if kind == Train.PICKUP else DROPOFF_COLOR


## A gap or margin of design size n, with the UI's extra padding.
static func gap(n: float) -> int:
	return int(n) + PAD


## The theme for all screen UI (Hud applies it to its root, so every panel, dialog and
## tooltip inherits it): buttons get PAD more space around their text, boxes, grids and
## flows PAD more space between items, tooltips TOOLTIP_PAD more padding.
static func theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	var base := ThemeDB.get_default_theme()
	for style in ["normal", "hover", "pressed", "disabled", "hover_pressed", "focus"]:
		var sb: StyleBox = base.get_stylebox(style, "Button")
		if sb:
			t.set_stylebox(style, "Button", grown(sb, Vector2(PAD, PAD)))
	for type in ["BoxContainer", "VBoxContainer", "HBoxContainer"]:
		t.set_constant("separation", type, gap(base.get_constant("separation", type)))
	for type in ["GridContainer", "HFlowContainer", "VFlowContainer"]:
		for k in ["h_separation", "v_separation"]:
			t.set_constant(k, type, gap(base.get_constant(k, type)))
	t.set_stylebox("panel", "TooltipPanel", grown(base.get_stylebox("panel", "TooltipPanel"), TOOLTIP_PAD))
	_theme = t
	return t


## A copy of sb with its content margins grown by by.x left/right and by.y top/bottom.
static func grown(sb: StyleBox, by: Vector2) -> StyleBox:
	var d: StyleBox = sb.duplicate()
	for side in [SIDE_LEFT, SIDE_RIGHT]:
		d.set_content_margin(side, maxf(sb.get_content_margin(side), 0.0) + by.x)
	for side in [SIDE_TOP, SIDE_BOTTOM]:
		d.set_content_margin(side, maxf(sb.get_content_margin(side), 0.0) + by.y)
	return d


## Tooltip text wrapped at about TOOLTIP_CHARS characters a line (Godot doesn't wrap them).
static func tip(text: String) -> String:
	var out := PackedStringArray()
	for para in text.split("\n"):
		var line := ""
		for w in para.split(" ", false):
			if line != "" and line.length() + 1 + w.length() > TOOLTIP_CHARS:
				out.append(line)
				line = w
			else:
				line = w if line == "" else line + " " + w
		out.append(line)
	return "\n".join(out)


## A big, coloured call-to-action button (Add stop, Cargo, Cancel).
static func big_button(text: String, col: Color, on_press: Callable, height := BIG_BUTTON_H) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = height
	b.add_theme_font_size_override("font_size", size(18))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(k, Color.WHITE)
	b.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.5))
	b.add_theme_constant_override("outline_size", 4)
	set_button_color(b, col, false)
	b.pressed.connect(on_press)
	return b


## A small button in a train line's colour showing its title ("Line 2"), for lists of lines.
## lit = drawn brighter with a light border (the selected line).
static func line_button(line: TrainLine, on_press: Callable, lit := false) -> Button:
	var b := Button.new()
	b.text = line.title()
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", size(14))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		b.add_theme_color_override(k, Color.WHITE)
	b.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	b.add_theme_constant_override("outline_size", 4)
	set_button_color(b, line.color.darkened(0.25), lit)
	b.pressed.connect(on_press)
	return b


## Colour a big button; lit = drawn brighter with a light border (e.g. its list is open).
static func set_button_color(b: Button, col: Color, lit: bool) -> void:
	var states := {"normal": col if not lit else col.lightened(0.18), "hover": col.lightened(0.12 if not lit else 0.25),
		"pressed": col.darkened(0.15), "hover_pressed": col.darkened(0.1), "disabled": col.darkened(0.5)}
	for k in states:
		var sb := StyleBoxFlat.new()
		sb.bg_color = states[k]
		sb.set_corner_radius_all(8)
		sb.set_content_margin_all(gap(8))
		sb.content_margin_left = gap(14)
		sb.content_margin_right = gap(14)
		sb.border_color = Color(1, 1, 1, 0.85) if lit else col.lightened(0.3)
		sb.set_border_width_all(3 if lit else 1)
		b.add_theme_stylebox_override(k, sb)
	b.set_meta("accent", col)
	b.set_meta("lit", lit)


## Godot's own default size (buttons, tooltips, any text without a size): 16 boosted.
## Main applies it at start-up via apply_default_font_size(); the Hud applies theme().
static func apply_default_font_size() -> void:
	ThemeDB.fallback_font_size = size(16)


## Scale of all screen UI (the Hud canvas layer): config ui.scale times the player's relative
## Settings.ui_size (1.0 = 100%).
static func ui_scale() -> float:
	Settings.ensure_loaded()
	return Config.num("ui.scale") * Settings.ui_size


## The screen size in Hud units (the viewport's visible size divided by ui_scale): what UI
## layout under the Hud must use instead of the real viewport size.
static func ui_size(node: CanvasItem) -> Vector2:
	return node.get_viewport().get_visible_rect().size / ui_scale()


## The real font size for a design size n.
static func size(n: int) -> int:
	return n + TEXT_BOOST


static func panel(alpha: float = 0.88) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, alpha)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(gap(10))
	sb.border_color = Color(1, 1, 1, 0.12)
	sb.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", sb)
	return p


static func label(text: String, font_size: int = 16, col: Color = TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size(font_size))
	l.add_theme_color_override("font_color", col)
	return l


static func title(text: String) -> Label:
	return label(text, 24)


static func section(text: String) -> Label:
	return label(text, 15, SECTION)


static func hint(text: String) -> Label:
	var l := label(text, 13, TEXT_2)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = HINT_WIDTH
	return l


## Pixel height of a town's flag next to text of design size n.
static func flag_height(n: int) -> int:
	return int(round(size(n) * 1.05))


## A town's flag (TownFlag.texture) as a TextureRect next to its name: HBox "Flag" + "Name".
## `text` overrides the name shown (e.g. a station called "Oakford 2"); null town = name only.
## Used in panels and dialogs, never in toasts or map bubbles.
static func town_name(town: Town, n: int, col: Color = TEXT, text := "") -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", gap(4))
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if town:
		var flag := TextureRect.new()
		flag.name = "Flag"
		flag.texture = TownFlag.texture(town, flag_height(n))
		flag.expand_mode = TextureRect.EXPAND_KEEP_SIZE
		flag.stretch_mode = TextureRect.STRETCH_KEEP
		flag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hb.add_child(flag)
	var l := label(text if text != "" else (town.name if town else ""), n, col)
	l.name = "Name"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(l)
	return hb


static func button(text: String, on_press: Callable, min_w: float = 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.x = min_w
	b.pressed.connect(on_press)
	return b


## Toggle button showing a resource icon (tinted like everywhere else). on_color is its
## background while on (PICKUP_COLOR / DROPOFF_COLOR in the train panel).
static func resource_toggle(r: int, pressed: bool, on_toggle: Callable, on_color := Color(0.2, 0.45, 0.75)) -> Button:
	var b := Button.new()
	b.toggle_mode = true
	b.button_pressed = pressed
	b.focus_mode = Control.FOCUS_NONE
	b.icon = load(GameData.res(r)["icon"])
	b.expand_icon = true
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.custom_minimum_size = Vector2(46, 46)
	b.tooltip_text = tip(res_tooltip(r, "%s ($%d/unit)" % [GameData.res_name(r), int(GameData.price(r))]))
	var tint: Color = GameData.res(r)["tint"]
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_hover_pressed_color", "icon_focus_color"]:
		b.add_theme_color_override(key, tint)
	b.add_theme_color_override("icon_disabled_color", Color(tint, 0.3))
	var on := StyleBoxFlat.new()
	on.bg_color = Color(on_color.darkened(0.15), 0.95)
	on.set_corner_radius_all(6)
	on.border_color = on_color.lightened(0.45)
	on.set_border_width_all(2)
	b.add_theme_stylebox_override("pressed", on)
	b.add_theme_stylebox_override("hover_pressed", on)
	b.set_meta("on_color", on_color)
	b.toggled.connect(func(_on: bool): on_toggle.call())
	TierGlow.apply_button(b, r)
	return b


## Tooltip text about good r: `text` followed, for tier 2 and 3 goods, by a line "Tier 2 · rare" /
## "Tier 3 · very rare" (TierGlow.tier_text). Not wrapped: pass the result through tip().
static func res_tooltip(r: int, text: String) -> String:
	var note := TierGlow.tier_text(r)
	return text if note == "" else text + "\n" + note


## A text toggle button whose "on" state is filled with col (the cargo list's
## ↑ Pick up / ↓ Drop off buttons). Off it is outlined in col so the colour still reads.
static func colored_toggle(text: String, col: Color, pressed: bool, on_toggle: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.button_pressed = pressed
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", size(14))
	var states := {
		"normal": [Color(col, 0.12), Color(col, 0.6), 1],
		"hover": [Color(col, 0.25), Color(col, 0.9), 1],
		"pressed": [col.darkened(0.15), col.lightened(0.45), 2],
		"hover_pressed": [col.darkened(0.05), col.lightened(0.55), 2],
		"disabled": [Color(0.3, 0.3, 0.3, 0.25), Color(0.5, 0.5, 0.5, 0.3), 1],
	}
	for k in states:
		var sb := StyleBoxFlat.new()
		sb.bg_color = states[k][0]
		sb.border_color = states[k][1]
		sb.set_border_width_all(states[k][2])
		sb.set_corner_radius_all(6)
		sb.set_content_margin_all(gap(4))
		sb.content_margin_left = gap(8)
		sb.content_margin_right = gap(8)
		b.add_theme_stylebox_override(k, sb)
	for k in ["font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(k, Color.WHITE)
	b.add_theme_color_override("font_disabled_color", Color(1, 1, 1, 0.3))
	b.set_meta("on_color", col)
	b.toggled.connect(func(_on: bool): on_toggle.call())
	return b


## Amber warning colour (pick-ups that are never dropped off) and its box background.
const WARN_COLOR := Color(1.0, 0.75, 0.25)
const WARN_BG := Color(0.4, 0.26, 0.04, 0.85)


## An amber warning box (hidden) named `node_name` for the goods a line picks up but never drops off
## (LinePickupWarning in the Line panel, hidden while the line's setup screen is open); fill it with
## set_pickup_warning.
static func pickup_warning_box(node_name: String) -> PanelContainer:
	var p := PanelContainer.new()
	p.name = node_name
	var sb := StyleBoxFlat.new()
	sb.bg_color = WARN_BG
	sb.border_color = WARN_COLOR
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(gap(2))
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_STOP  # shows the tooltip
	p.tooltip_text = tip(PICKUP_WARNING_TIP)
	var vb := VBoxContainer.new()
	vb.name = "Rows"
	vb.add_theme_constant_override("separation", gap(-6))
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(vb)
	p.visible = false
	return p


const PICKUP_WARNING_TIP := "Trains load these goods but no stop of this line drops them off, so they only ride along and get stashed back into station storage, earning nothing. Tick ↓ Drop off at a stop that wants them, or stop picking them up."


## One row per good in `goods` ("<icon> Grain is picked up but never dropped off"); hidden when
## empty. Rebuilt only when the list changes. Returns true when its contents changed.
static func set_pickup_warning(box: PanelContainer, goods: Array) -> bool:
	var key := str(goods)
	if box.get_meta("goods_key", "") == key:
		return false
	box.set_meta("goods_key", key)
	var vb: VBoxContainer = box.get_node("Rows")
	clear(vb)
	for r in goods:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", gap(-2))
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var warn := label("⚠", 14, WARN_COLOR)
		warn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(warn)
		var icon := GameData.make_icon(int(r), 20)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(icon)
		var l := label("%s is picked up but never dropped off" % GameData.res_name(int(r)), 13, WARN_COLOR)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.custom_minimum_size.x = 200.0
		row.add_child(l)
		vb.add_child(row)
	box.visible = not goods.is_empty()
	return true


## Row: icon, name, value text.
static func resource_row(r: int, value_text: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_child(GameData.make_icon(r, 26))
	var n := label(GameData.res_name(r) + ("" if GameData.tier(r) == 1 else " (T%d)" % GameData.tier(r)))
	n.custom_minimum_size.x = 130
	hb.add_child(n)
	hb.add_child(label(value_text))
	return hb


## A process's goods (v0.2.11): its input icons (tier 3: both, joined by "+") → its output icon.
static func process_icons(inputs: Array, output: int, icon_size := 26) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", gap(2))
	for i in inputs.size():
		if i > 0:
			hb.add_child(label("+", 15, TEXT_2))
		hb.add_child(GameData.make_icon(int(inputs[i]), icon_size))
	var arrow := label("→", 20, LEVEL_BAR_COLOR)
	hb.add_child(arrow)
	hb.add_child(GameData.make_icon(output, icon_size))
	return hb


## Units a town's process (Town.processes entry) has turned out this year: per_year minus the most
## of any input still to take (tier 3 needs one of each input per output).
static func process_done(p: Dictionary) -> int:
	var n := int(p.get("per_year", 0))
	var left: Dictionary = p.get("left", {})
	var most := 0
	for r in p.get("inputs", []):
		most = maxi(most, int(left.get(r, 0)))
	return maxi(0, n - most)


## "Process [in] → [out]  Bread  value_text": one row for a town's process (StationPanel, banners).
static func process_row(p: Dictionary, value_text: String) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", gap(4))
	hb.add_child(label("Process", 15, LEVEL_BAR_COLOR))
	hb.add_child(process_icons(p.get("inputs", []), int(p.get("output", 0))))
	hb.add_child(label(GameData.res_name(int(p.get("output", 0))) + ("  " + value_text if value_text != "" else "")))
	var names := PackedStringArray()
	for r in p.get("inputs", []):
		names.append(GameData.res_name(int(r)))
	var out_name := GameData.res_name(int(p.get("output", 0)))
	if names.size() > 1:
		hb.tooltip_text = tip("Goods dropped off here (%s) are sold as usual, and one of each makes one %s in the town's stock, ready for trains to pick up." % [" + ".join(names), out_name])
	else:
		hb.tooltip_text = tip("Goods dropped off here (%s) are sold as usual, and each one sold turns into %s in the town's stock, ready for trains to pick up." % [" + ".join(names), out_name])
	hb.mouse_filter = Control.MOUSE_FILTER_PASS
	return hb


static func clear(node: Node) -> void:
	for ch in node.get_children():
		node.remove_child(ch)
		ch.queue_free()

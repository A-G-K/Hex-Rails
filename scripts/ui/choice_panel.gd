class_name ChoicePanel
extends VBoxContainer
## The "pick 1 of N" chooser (Hud.show_choice_panel, driven by Main): a town's level-up (gold,
## "LEVEL UP <TOWN>", level_card, with a Later button = ChoiceLater) and the year-start contract
## choice (red-orange, "CHOOSE A CONTRACT", contract_card, quota.choose true). A strip docked
## bottom-centre above the toolbar, so the middle of the map stays in view: a header (title in the
## accent colour, a hint, then Later when given, else Hide ▾ = ChoiceHide), then up to 3 cards side by
## side. A card (ChoiceCard<i>, a Button) shows a heading (the upgrade's name) or the town's flag and
## name, and its body rows (text with resource icons); clicking it glides the camera to the town and
## rings it (on_focus, Main.focus_choice), and it shows lit. Each card has a big Accept button
## (ChoiceAccept<i>, on_accept(i)), or one button per good (ChoiceKeep<i>_<res>, on_accept(i, res):
## Streamline's "Keep Planks"), or one per process option (ChoiceProcess<i>_<res>, on_accept(i, res):
## Processing's "Make Bread", v0.2.11; a single option keeps Accept, which passes accept_res). Hide collapses the strip to a single "Show choices" button
## (ChoiceShow) so the player can look round the map (Main.set_choices_hidden; map input works while hidden).

const CARD_WIDTH := 310.0
const TITLE_FONT := 24
const NAME_FONT := 18
const ROW_FONT := 14
const ICON_SIZE := 22
const ACCEPT_HEIGHT := 38.0
## The level-up choice's accent (gold) and the contract choice's (red-orange).
const UPGRADE_COLOR := Color(1.0, 0.82, 0.3)
const CONTRACT_COLOR := Color(1.0, 0.45, 0.3)
const CARD_BG := Color(0.12, 0.13, 0.18, 0.95)

var accent: Color
var cards: Array = []          # the card dictionaries (see _init)
var selected := -1             # the card last clicked (lit), or -1
var collapsed := false

var _on_accept: Callable       # func(i: int)
var _on_focus: Callable        # func(i: int)
var _on_hide: Callable         # func(hidden: bool)
var _on_later: Callable        # func() (Later), or invalid: no Later button
var _box: PanelContainer
var _show: Button
var _card_nodes: Array[Button] = []


## title: the header text; col: the accent colour; card_list: [{town: Town, heading (optional: shown
## instead of the town's name), tag (optional short note right of the name), keep (optional [res]:
## one "Keep <good>" button each instead of Accept), process (optional [{inputs, output}]: one "Make <good>"
## button each), accept_res (optional res: Accept calls on_accept(i, res)), rows: [{label (optional caption before the icons), icons: [res], town (optional
## Town: its flag and name after the icons), text, color, font (optional design size), label2 /
## icons2 / color2 (optional second caption and icons after the text, on the same line), text2 (optional
## text after icons2)}]}];
## on_accept(i) (or on_accept(i, res) for a keep button) / on_focus(i) run for card i; on_hide(hidden)
## for Hide and Show; on_later (optional) adds a Later button that closes the choice (and drops Hide).
func _init(title: String, col: Color, card_list: Array, hint: String, on_accept: Callable, on_focus: Callable,
		on_hide: Callable, on_later := Callable()) -> void:
	name = "ChoicePanel"
	accent = col
	cards = card_list
	_on_accept = on_accept
	_on_focus = on_focus
	_on_hide = on_hide
	_on_later = on_later
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 0)
	# Collapsed state: one button.
	_show = UiKit.big_button("▴ Show choices: " + title.capitalize(), col.darkened(0.35), func(): _on_hide.call(false), 44)
	_show.name = "ChoiceShow"
	_show.tooltip_text = UiKit.tip("Bring the choices back." if on_later.is_valid() else "Bring the choices back. The year starts once you pick one.")
	_show.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_show.visible = false
	add_child(_show)
	# Open state: header and cards.
	_box = PanelContainer.new()
	_box.name = "ChoiceBox"
	_box.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.94)
	sb.border_color = col
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(10)
	sb.set_content_margin_all(UiKit.gap(8))
	_box.add_theme_stylebox_override("panel", sb)
	add_child(_box)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(2))
	_box.add_child(vb)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(8))
	vb.add_child(head)
	var t := UiKit.label(title, TITLE_FONT, col)
	t.name = "ChoiceTitle"
	t.add_theme_color_override("font_outline_color", Color.BLACK)
	t.add_theme_constant_override("outline_size", 6)
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(t)
	var h := UiKit.label(hint, 14, UiKit.TEXT_2)
	h.name = "ChoiceHint"
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(h)
	if _on_later.is_valid():
		var later := UiKit.button("Later", func(): _on_later.call())
		later.name = "ChoiceLater"
		later.add_theme_font_size_override("font_size", UiKit.size(14))
		later.tooltip_text = UiKit.tip("Close this for now. The level-up stays ready, with the same choices.")
		later.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(later)
	if not _on_later.is_valid():
		# Hide only when there is no Later (the contract choice); a level-up closes with Later instead.
		var hide_b := UiKit.button("Hide ▾", func(): _on_hide.call(true))
		hide_b.name = "ChoiceHide"
		hide_b.add_theme_font_size_override("font_size", UiKit.size(14))
		hide_b.tooltip_text = UiKit.tip("Hide the choices to look round the map (pan, zoom, click towns and stations). Show them again to pick.")
		hide_b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(hide_b)
	var row := HBoxContainer.new()
	row.name = "ChoiceCards"
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", UiKit.gap(4))
	vb.add_child(row)
	for i in cards.size():
		var c := _make_card(i, cards[i])
		row.add_child(c)
		_card_nodes.append(c)


## Show the strip (false) or collapse it to the ChoiceShow button (true).
func set_collapsed(c: bool) -> void:
	collapsed = c
	_box.visible = not c
	_show.visible = c
	reset_size()


## Light card i (the one the camera went to); -1 none.
func set_selected(i: int) -> void:
	selected = i
	for k in _card_nodes.size():
		_style_card(_card_nodes[k], k == i)


func card_count() -> int:
	return _card_nodes.size()


func card(i: int) -> Button:
	return _card_nodes[i] if i >= 0 and i < _card_nodes.size() else null


# ---------------------------------------------------------------- cards

func _make_card(i: int, data: Dictionary) -> Button:
	var b := Button.new()
	b.name = "ChoiceCard%d" % i
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = UiKit.tip("Click to look at this town on the map.")
	_style_card(b, false)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", UiKit.gap(-2))
	inner.custom_minimum_size.x = CARD_WIDTH
	var town: Town = data.get("town")
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(0))
	if str(data.get("heading", "")) != "":
		var hl := UiKit.label(str(data["heading"]), NAME_FONT + 2, Color.WHITE)
		hl.name = "Heading"
		hl.add_theme_color_override("font_outline_color", Color.BLACK)
		hl.add_theme_constant_override("outline_size", 4)
		hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(hl)
	else:
		var name_row := UiKit.town_name(town, NAME_FONT, Color.WHITE)
		name_row.name = "TownName"
		name_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_child(name_row)
	if str(data.get("tag", "")) != "":
		# A short note right of the name ("→ Level 2"), in the accent colour.
		var tag := UiKit.label(str(data["tag"]), NAME_FONT - 2, accent)
		tag.name = "Tag"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(tag)
	inner.add_child(head)
	for r: Dictionary in data.get("rows", []):
		inner.add_child(_body_row(r))
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	inner.add_child(spacer)
	var action_buttons: Array = []
	var keep: Array = data.get("keep", [])
	var procs: Array = data.get("process", [])
	if not procs.is_empty():
		# One button per process the player may pick (Processing with several options): "Make Bread".
		for opt: Dictionary in procs:
			var out := int(opt.get("output", -1))
			var pb := UiKit.big_button("Make " + GameData.res_name(out), accent.darkened(0.3), func(): _on_accept.call(i, out), ACCEPT_HEIGHT)
			pb.name = "ChoiceProcess%d_%d" % [i, out]
			pb.tooltip_text = UiKit.tip("Turn %s delivered here into %s." % [_res_list(opt.get("inputs", [])), GameData.res_name(out)])
			pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			inner.add_child(pb)
			action_buttons.append(pb)
	elif keep.is_empty():
		var accept_res := int(data.get("accept_res", -1))
		var on_press := func():
			if accept_res < 0:
				_on_accept.call(i)
			else:
				_on_accept.call(i, accept_res)  # Processing with one option: keep_res = its output
		var accept := UiKit.big_button("Accept", accent.darkened(0.3), on_press, ACCEPT_HEIGHT)
		accept.name = "ChoiceAccept%d" % i
		accept.tooltip_text = UiKit.tip("Choose this one.")
		accept.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		inner.add_child(accept)
		action_buttons.append(accept)
	else:
		# One button per good the player may keep (Streamline): "Keep Planks".
		for res in keep:
			var r := int(res)
			var kb := UiKit.big_button("Keep " + GameData.res_name(r), accent.darkened(0.3), func(): _on_accept.call(i, r), ACCEPT_HEIGHT)
			kb.name = "ChoiceKeep%d_%d" % [i, r]
			kb.tooltip_text = UiKit.tip("Keep only %s, made at x%s; the town stops making its other goods." % [
				GameData.res_name(r), str(Config.num("town_upgrades.streamline.value"))])
			kb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			inner.add_child(kb)
			action_buttons.append(kb)
	for c in inner.find_children("*", "Control", true, false):
		if not action_buttons.has(c):
			c.mouse_filter = Control.MOUSE_FILTER_IGNORE  # clicks go to the card (or its buttons)
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := UiKit.gap(4)
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, m)
	b.add_child(inner)
	# The card is a Button (so it can be clicked by name); its size follows the content.
	var fit := func():
		if is_instance_valid(b) and is_instance_valid(inner):
			b.custom_minimum_size = inner.get_combined_minimum_size() + Vector2(m, m) * 2.0
	inner.minimum_size_changed.connect(fit)
	fit.call()
	b.pressed.connect(func(): _on_focus.call(i))
	return b


## One body row: an optional caption, resource icons, then the text, in the row's colour.
func _body_row(r: Dictionary) -> Control:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", UiKit.gap(-3))
	var col: Color = r.get("color", UiKit.TEXT)
	var font: int = int(r.get("font", ROW_FONT))
	var used := 0.0  # width taken before the text (caption, icons, separations)
	if r.has("label"):
		var cap := UiKit.label(str(r["label"]), font, col)
		cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(cap)
		used += cap.get_minimum_size().x + UiKit.gap(-3)
	for res in r.get("icons", []):
		var icon := GameData.make_icon(int(res), ICON_SIZE)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(icon)
		used += ICON_SIZE + UiKit.gap(-3)
	var rt: Town = r.get("town")
	if rt != null:
		var tn := UiKit.town_name(rt, font, Color.WHITE)
		tn.name = "BuyerName"
		tn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(tn)
		used += tn.get_combined_minimum_size().x + UiKit.gap(-3)
	if str(r.get("text", "")) != "":
		var l := UiKit.label(str(r["text"]), font, col)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		# Wraps only when longer than the room left in the card (a wrapping label's minimum width
		# decides its height, so give it all of that room).
		var room := maxf(80.0, CARD_WIDTH - used)
		if l.get_minimum_size().x > room:
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size.x = room
		hb.add_child(l)
	if r.has("icons2"):
		var col2: Color = r.get("color2", col)
		var gap := Control.new()
		gap.custom_minimum_size.x = UiKit.gap(4)
		hb.add_child(gap)
		if r.has("label2"):
			var cap2 := UiKit.label(str(r["label2"]), font, col2)
			cap2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			hb.add_child(cap2)
		for res in r["icons2"]:
			var icon2 := GameData.make_icon(int(res), ICON_SIZE)
			icon2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			hb.add_child(icon2)
	if str(r.get("text2", "")) != "":
		var l2 := UiKit.label(str(r["text2"]), font, r.get("color2", col))
		l2.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		hb.add_child(l2)
	return hb


## Card look: a dark box with a faint accent border; hover brighter; lit (selected) a thick border.
func _style_card(b: Button, lit: bool) -> void:
	var states := {"normal": [CARD_BG, Color(accent, 0.45), 1], "hover": [CARD_BG.lightened(0.08), Color(accent, 0.85), 2],
		"pressed": [CARD_BG.lightened(0.04), accent, 2], "hover_pressed": [CARD_BG.lightened(0.08), accent, 2],
		"focus": [Color(0, 0, 0, 0), Color(0, 0, 0, 0), 0], "disabled": [CARD_BG.darkened(0.3), Color(accent, 0.2), 1]}
	for k in states:
		var sb := StyleBoxFlat.new()
		sb.bg_color = states[k][0]
		sb.border_color = accent if lit and k != "focus" else states[k][1]
		sb.set_border_width_all(3 if lit and k != "focus" else states[k][2])
		sb.set_corner_radius_all(8)
		sb.set_content_margin_all(UiKit.gap(4))
		if k == "focus":
			sb.draw_center = false
		b.add_theme_stylebox_override(k, sb)


# ---------------------------------------------------------------- card contents

## A level-up card for offer {id, town, title, text, res (luxury), makes (streamline)}
## (Upgrades.roll_level_offers): the upgrade's name as the heading, "→ Level N" by it, its description
## (Upgrades.describe), then for Luxury "Makes <icon> Tools" (the town starts making it), and
## for Streamline one "Keep <good>" button per good it makes (keep) and its icons; for Processing
## (offer.options) one "Process [in] → [out]" row per option and Accept (one option) or one "Make
## <good>" button per option. Other cards show the town's makes / wants and its processes.
static func level_card(offer: Dictionary) -> Dictionary:
	var t: Town = offer["town"]
	var id := str(offer.get("id", ""))
	var rows := [{"text": Upgrades.describe(offer), "color": UiKit.TEXT, "font": 15}]
	var card := {"town": t, "heading": str(offer.get("title", Upgrades.title(id))), "tag": "→ Level %d" % (t.level + 1)}
	if id == "luxury" and offer.has("res"):
		var r := int(offer["res"])
		rows.append({"label": "Makes", "icons": [r], "text": GameData.res_name(r), "color": UiKit.PICKUP_COLOR, "font": 16})
	elif id == "streamline":
		var makes: Array = offer.get("makes", [])
		rows.append({"label": "Pick the good to keep:", "icons": makes, "color": UiKit.PICKUP_COLOR})
		card["keep"] = makes
	elif id == "processing":
		# Each option: "Process [in] (+ [in]) → [out] Bread". One option: Accept passes its output
		# (accept_res); several: one "Make <good>" button each (ChoiceProcess<i>_<res>).
		var opts: Array = offer.get("options", [])
		for opt: Dictionary in opts:
			rows.append(process_card_row(opt))
		if opts.size() == 1:
			card["accept_res"] = int(opts[0].get("output", -1))
		elif opts.size() > 1:
			card["process"] = opts
	else:
		# What the town makes and wants now, on one line.
		# Growth (+wants) shows only what the town wants.
		var now := {}
		if id != "growth" and not t.production.is_empty():
			now = {"label": "Makes:", "icons": t.production.keys(), "color": UiKit.PICKUP_COLOR}
		if not t.demand_cap.is_empty():
			if now.is_empty():
				now = {"label": "Wants:", "icons": t.demand_cap.keys(), "color": UiKit.DROPOFF_COLOR}
			else:
				now.merge({"label2": "Wants:", "icons2": t.demand_cap.keys(), "color2": UiKit.DROPOFF_COLOR})
		if not now.is_empty():
			rows.append(now)
		for p: Dictionary in t.processes:
			rows.append(process_card_row(p))
	card["rows"] = rows
	return card


## A body row for a process or processing option {inputs, output}: "Process [in] → [out] Bread".
static func process_card_row(p: Dictionary) -> Dictionary:
	var out := int(p.get("output", -1))
	return {"label": "Process", "icons": p.get("inputs", []), "label2": "→", "icons2": [out],
		"text2": GameData.res_name(out), "color": UiKit.DROPOFF_COLOR, "color2": UiKit.PICKUP_COLOR, "font": 15}


## "Wheat" / "Glass + Tools": a list of goods by name.
static func _res_list(res: Array) -> String:
	var names := PackedStringArray()
	for r in res:
		names.append(GameData.res_name(int(r)))
	return " + ".join(names)


## A contract card for offer {town, need} (Quotas.roll_offers): "Satisfy N of its M wants before the
## year ends", then each want (its icon) with the distance to its nearest producer (`quotas`:
## Quotas.nearest_producer_distance, on `map`).
static func contract_card(offer: Dictionary, quotas, map: WorldMap) -> Dictionary:
	var t: Town = offer["town"]
	var need := int(offer["need"])
	var wants: Array = t.demand_cap.keys()
	var m := wants.size()
	var rows := [{"text": "Satisfy %d of its %d want%s this year" % [need, m, "" if m == 1 else "s"],
		"color": CONTRACT_COLOR, "font": 15}]
	for r in wants:
		var d: int = quotas.nearest_producer_distance(t, int(r), map)
		var where := "no producer yet" if d < 0 else "nearest producer %d tile%s" % [d, "" if d == 1 else "s"]
		rows.append({"icons": [int(r)], "text": where,
			"color": UiKit.DROPOFF_COLOR if d >= 0 else Color(0.7, 0.7, 0.72)})
	return {"town": t, "rows": rows}


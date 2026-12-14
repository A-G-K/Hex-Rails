class_name TrainList
extends PanelContainer
## Bottom-left list of every train (Hud.train_list, docked above the bottom strip). Header
## "Trains (n)" with a collapse toggle (TrainListToggle); then one flat button per train
## (TrainRow<number>) with Setup (TrainSetup<number>) and Sell (TrainSell<number>, asks first) buttons and two lines: "#3", what it is doing and its cargo (icons with
## counts, or "empty") and load; then the full route as stop letters and station names in
## UiKit.STOP_COLORS, the next stop marked > and pass-through stops dimmed. The
## selected train's row is lit. Clicking a row calls Main.focus_train (camera glides to it,
## it is selected). Hidden while there are no trains. refresh() runs from Hud.refresh_info
## (every 0.25 s); rows are rebuilt only when the set of trains, a route or the selection
## changes. The mouse wheel over the list scrolls it and never reaches the camera.

const WIDTH := 430.0
const ROW_FONT := 14
const ICON_SIZE := 20
const PASS_COLOR := Color(0.55, 0.57, 0.6)
const ROW_LIT := Color(0.55, 0.85, 1.0)

var main
var collapsed := false

var _title: Label
var _toggle: Button
var _scroll: ScrollContainer
var _rows: VBoxContainer
var _row_nodes := {}   # Train -> Button
var _key := ""


func _init(m) -> void:
	main = m
	name = "TrainList"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.88)
	sb.set_corner_radius_all(0)
	sb.corner_radius_top_right = 8  # flush in the bottom-left corner: only the inner corner is rounded
	sb.set_border_width_all(0)
	sb.set_content_margin_all(UiKit.gap(12))  # 16 px padding
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(2))
	add_child(vb)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(4))
	vb.add_child(head)
	_title = UiKit.label("Trains", 16)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_title)
	_toggle = Button.new()
	_toggle.name = "TrainListToggle"
	_toggle.text = "▾"
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.add_theme_font_size_override("font_size", UiKit.size(14))
	_toggle.tooltip_text = UiKit.tip("Hide or show the train list.")
	_toggle.pressed.connect(func(): set_collapsed(not collapsed))
	head.add_child(_toggle)
	_scroll = ScrollContainer.new()
	_scroll.name = "TrainListScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", UiKit.gap(2))
	_rows.custom_minimum_size.x = WIDTH
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)
	visible = false


## The wheel over the list never zooms the map (a list too short to scroll doesn't accept
## it, so it bubbles up to here).
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		accept_event()


func set_collapsed(c: bool) -> void:
	collapsed = c
	_toggle.text = "▴" if c else "▾"
	_scroll.visible = not c
	if main and main.hud:
		main.hud.relayout_train_list()


static func row_name(t: Train) -> String:
	return "TrainRow%d" % t.number


func row_for(t: Train) -> Button:
	return _row_nodes.get(t)


func row_count() -> int:
	return _row_nodes.size()


func _trains() -> Array:
	return main.trains.filter(func(t): return is_instance_valid(t))


func _layout_key() -> String:
	var parts := []
	for t: Train in _trains():
		var s := "%d:" % t.number
		for st in t.stops:
			s += "%d/%d," % [st["station"].get_instance_id(), st["mode"]]
		parts.append(s)
	var sel = main.selected_train
	parts.append("sel%d" % (sel.number if sel and is_instance_valid(sel) else -1))
	return "|".join(parts)


## Always true (the list never closes the selection).
func refresh() -> bool:
	var ts := _trains()
	visible = not ts.is_empty()
	_title.text = "Trains (%d)" % ts.size()
	var k := _layout_key()
	if k != _key:
		_key = k
		_rebuild(ts)
	for t: Train in ts:
		var b: Button = _row_nodes.get(t)
		if b:
			_fill_row(b, t)
			_fit_row(b)
	_update_size()
	return true


func _rebuild(ts: Array) -> void:
	UiKit.clear(_rows)
	_row_nodes.clear()
	for t: Train in ts:
		var b := _make_row(t)
		_rows.add_child(b)
		_row_nodes[t] = b


func _make_row(t: Train) -> Button:
	var b := Button.new()
	b.name = row_name(t)
	b.focus_mode = Control.FOCUS_NONE
	var lit: bool = main.selected_train == t
	for state in ["normal", "hover", "pressed", "hover_pressed"]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.16, 0.2, 0.28, 0.95) if state.begins_with("hover") else Color(0.12, 0.14, 0.19, 0.9)
		sb.set_corner_radius_all(6)
		sb.set_content_margin_all(UiKit.gap(4))
		if lit:
			sb.border_color = ROW_LIT
			sb.set_border_width_all(2)
		b.add_theme_stylebox_override(state, sb)
	var vb := VBoxContainer.new()
	vb.name = "Lines"
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 0)
	vb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UiKit.gap(4))
	b.add_child(vb)
	var top := HBoxContainer.new()
	top.name = "Top"
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_theme_constant_override("separation", UiKit.gap(3))
	vb.add_child(top)
	var route := RichTextLabel.new()
	route.name = "Route"
	route.bbcode_enabled = true
	route.fit_content = true
	route.scroll_active = false
	route.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	route.mouse_filter = Control.MOUSE_FILTER_IGNORE
	route.custom_minimum_size.x = WIDTH - UiKit.gap(4) * 2
	route.add_theme_font_size_override("normal_font_size", UiKit.size(ROW_FONT))
	route.add_theme_font_size_override("bold_font_size", UiKit.size(ROW_FONT))
	vb.add_child(route)
	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	actions.add_theme_constant_override("separation", UiKit.gap(2))
	vb.add_child(actions)
	var setup := UiKit.button("Setup", func(): main.open_train_setup(t))
	setup.name = "TrainSetup%d" % t.number
	setup.tooltip_text = UiKit.tip("Open this train's setup screen: stops and cargo.")
	setup.focus_mode = Control.FOCUS_NONE
	setup.add_theme_font_size_override("font_size", UiKit.size(ROW_FONT))
	actions.add_child(setup)
	var sell := UiKit.button("Sell", func(): main.confirm_sell_train(t))
	sell.name = "TrainSell%d" % t.number
	sell.tooltip_text = UiKit.tip("Sell this train (asks first).")
	sell.add_theme_font_size_override("font_size", UiKit.size(ROW_FONT))
	actions.add_child(sell)
	vb.minimum_size_changed.connect(func(): _fit_row(b))
	b.pressed.connect(func(): main.focus_train(t))
	_fill_row(b, t)
	return b


## A Button doesn't size to its children: give it the lines' size plus the margins.
func _fit_row(b: Button) -> void:
	var vb: Control = b.get_node("Lines")
	b.custom_minimum_size = vb.get_combined_minimum_size() + Vector2(UiKit.gap(4) * 2, UiKit.gap(4) * 2)


## "→ B", "loading", "turning around", "waiting" (for a station), "stuck", "no route" or "idle".
static func state_text(t: Train) -> String:
	if t.stops.is_empty():
		return "no route"
	match t.state:
		Train.State.LOADING:
			# Turnaround is a LOADING wait with its own status text.
			return "turning around" if t.status_text() == "Turning around" else "loading"
		Train.State.WAITING:
			return "waiting"
		Train.State.NO_ROUTE:
			return "stuck"
		Train.State.IDLE:
			return "idle"
	return "→ " + UiKit.stop_letter(t.stop_index)


## The route as BBCode: "A Millton → [b]▶ B Oakford[/b] → C Riverside", each stop in its
## colour, pass-through stops grey.
static func route_bbcode(t: Train) -> String:
	if t.stops.is_empty():
		return "[color=#%s]no route yet[/color]" % PASS_COLOR.to_html(false)
	var parts := []
	for i in t.stops.size():
		var s: Dictionary = t.stops[i]
		var col: Color = UiKit.stop_color(i)
		if s["mode"] == Train.StopMode.PASS:
			col = PASS_COLOR
		var txt := "%s %s" % [UiKit.stop_letter(i), s["station"].display_name]
		if i == t.stop_index:
			txt = "[b]▶ %s[/b]" % txt
		parts.append("[color=#%s]%s[/color]" % [col.to_html(false), txt])
	return " → ".join(parts)


## Fill a RichTextLabel with the route like route_bbcode, but with each town's flag in front of
## the station name (an inline image). Pass-through stops are grey, the next stop bold.
static func fill_route(route: RichTextLabel, t: Train) -> void:
	route.clear()
	if t.stops.is_empty():
		route.push_color(PASS_COLOR)
		route.add_text("no route yet")
		route.pop()
		return
	for i in t.stops.size():
		var s: Dictionary = t.stops[i]
		var col: Color = UiKit.stop_color(i)
		if s["mode"] == Train.StopMode.PASS:
			col = PASS_COLOR
		var st: Station = s["station"]
		if i > 0:
			route.add_text(" → ")
		route.push_color(col)
		if i == t.stop_index:
			route.push_bold()
			route.add_text("▶ ")
		route.add_text(UiKit.stop_letter(i) + " ")
		if st.town:
			var tex := TownFlag.texture(st.town, UiKit.flag_height(ROW_FONT))
			route.add_image(tex, tex.get_width(), tex.get_height())
			route.add_text(" ")
		route.add_text(st.display_name)
		if i == t.stop_index:
			route.pop()
		route.pop()


## The route as plain text (tests, tooltip).
static func route_text(t: Train) -> String:
	var parts := []
	for i in t.stops.size():
		var s: Dictionary = t.stops[i]
		var txt := "%s %s" % [UiKit.stop_letter(i), s["station"].display_name]
		if s["mode"] == Train.StopMode.PASS:
			txt += " (passes)"
		if i == t.stop_index:
			txt = "▶ " + txt
		parts.append(txt)
	return " → ".join(parts) if not parts.is_empty() else "no route yet"


func _fill_row(b: Button, t: Train) -> void:
	var top: HBoxContainer = b.get_node("Lines/Top")
	var route: RichTextLabel = b.get_node("Lines/Route")
	var by_res := Cargo.summary(t.cargo)
	var key := "%s|%s|%s|%d" % [state_text(t), str(by_res), route_bbcode(t), t.cargo_count()]
	if b.get_meta("fill_key", "") == key:
		return
	b.set_meta("fill_key", key)
	UiKit.clear(top)
	var num := UiKit.label("#%d" % t.number, ROW_FONT + 2)
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(num)
	var st := UiKit.label(state_text(t), ROW_FONT, UiKit.TEXT_2)
	st.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(st)
	var gap := Control.new()
	gap.custom_minimum_size.x = UiKit.gap(4)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(gap)
	if by_res.is_empty():
		var e := UiKit.label("empty", ROW_FONT, PASS_COLOR)
		e.name = "Empty"
		e.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top.add_child(e)
	else:
		for r in by_res:
			var ic := GameData.make_icon(r, ICON_SIZE)
			ic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			top.add_child(ic)
			var n := UiKit.label(str(by_res[r]), ROW_FONT)
			n.name = "Count%d" % r
			n.mouse_filter = Control.MOUSE_FILTER_IGNORE
			top.add_child(n)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(fill)
	var ld := UiKit.label("%d/%d" % [t.cargo_count(), UiKit.total_capacity()], ROW_FONT, UiKit.TEXT_2)
	ld.name = "Load"
	ld.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(ld)
	fill_route(route, t)
	b.tooltip_text = UiKit.tip("Train #%d: %s.\nRoute: %s\nCarrying: %s\nClick to go to this train." % [
		t.number, t.status_text(), route_text(t), Cargo.describe(by_res) if not by_res.is_empty() else "nothing"])


## The scroll area grows with the rows up to ui.train_list_max_height_frac of the screen.
func _update_size() -> void:
	var vp := get_viewport_rect().size if is_inside_tree() else Vector2(1600, 900)
	var cap := vp.y * Config.num("ui.train_list_max_height_frac")
	_scroll.custom_minimum_size.y = minf(_rows.get_combined_minimum_size().y, cap)

class_name LinePanel
extends VBoxContainer
## Info panel for one train line (shown by Hud.show_info on the right, opened by selecting a line).
## Top to bottom: the title row ("Line N" in the line's colour, a small Focus button LineFocus that
## pans the camera to the line, and a square colour swatch LineColor, a ColorPickerButton: the colour is
## applied when its popup closes, so the panel is never rebuilt under an open popup); "Line k of n
## here" when several lines share the clicked tile; the amber LinePickupWarning ("Grain is picked up
## but never dropped off", one row per good of TrainLine.undropped_pickups (also while the line's
## cargo setup screen is open, v0.2.10); the red LineConflictWarning (v0.2.11, conflict_texts: "⚠ Collides
## with Line N: add a passing place or a second platform" per Main.line_conflicts_of entry); the ROUTING POINTS component (own darker background):
## rows "1 · <flag> Oakford" or "2 · Waypoint", each a clickable button LineStop<i> (pans to the
## point) with up / down buttons LineStopUp<i> / LineStopDown<i> (Main.reorder_waypoint); the TRAINS
## component (own background, collapsed by default, header toggle LineTrainsToggle "Trains (n) ▸/▾"
## showing each train's state and cargo) with Buy train (LineBuyTrain) and Sell train
## (LineSellTrain, sells the newest train at once) right under it, always visible even when the list is collapsed; "This year" and "Last year" units and profit;
## Redraw (LineRedraw: BuildController redraw mode) and Delete line (LineDelete, asks first); and at
## the very bottom one full-width Configure Cargo button (LineConfigureCargo: Main.open_line_setup).
## refresh() runs every 0.25 s from Hud.refresh_info: the point rows and the train rows are only
## rebuilt when what they show changes, so a click is never lost to a rebuild.

const WIDTH := 360.0
const ROW_FONT := 14
const ICON_SIZE := 20
const PASS_COLOR := Color(0.6, 0.62, 0.66)
const BOX_BG := Color(0.0, 0.0, 0.0, 0.25)
const EXPENSE_COLOR := Color(1.0, 0.5, 0.45)
## The line-conflict warning's text colour and tooltip (v0.2.11).
const CONFLICT_COLOR := Color(1.0, 0.55, 0.5)
const CONFLICT_TIP := "Trains of these lines can meet head-on with no place to pass, so they are forced to collide. Add a passing place (a second track beside the shared one) or a second platform at the station where they meet."

var main
var line: TrainLine

var _hint: Label
var _warn: PanelContainer
var _warn_buy: Button
var _pickup_warn: PanelContainer
var _conflict_warn: PanelContainer   # LineConflictWarning: one red row per conflict_texts entry
var _conflict_key := ""
var _stops_box: VBoxContainer
var _trains_toggle: Button
var _trains_box: VBoxContainer
var _trains_open := false
var _buy: Button
var _sell: Button
var _buy_row: HBoxContainer
var _stats_box: VBoxContainer
var _expenses: Label
var _stats_key := ""
var _color_btn: ColorPickerButton
var _stops_key := ""
var _trains_key := ""


func _init(m, l: TrainLine) -> void:
	main = m
	line = l
	name = "LinePanel"
	add_theme_constant_override("separation", UiKit.gap(8))
	custom_minimum_size.x = WIDTH
	# Title row: Line N, focus, colour.
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(8))
	var title := UiKit.title(line.title())
	title.name = "Title"
	title.add_theme_color_override("font_color", line.color)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var focus := UiKit.button("Focus", func(): main.focus_line(line))
	focus.name = "LineFocus"
	focus.add_theme_font_size_override("font_size", UiKit.size(ROW_FONT))
	focus.tooltip_text = UiKit.tip("Move the camera to this line.")
	focus.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(focus)
	_color_btn = ColorPickerButton.new()
	_color_btn.name = "LineColor"
	_color_btn.color = line.color
	_color_btn.edit_alpha = false
	_color_btn.focus_mode = Control.FOCUS_NONE
	_color_btn.custom_minimum_size = Vector2(UiKit.size(28), UiKit.size(28))
	_color_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_swatch(_color_btn, line.color)
	# The swatch's colour is drawn over the stylebox, so hover brightens the whole button.
	_color_btn.mouse_entered.connect(func(): _color_btn.self_modulate = Color(1.2, 1.2, 1.2))
	_color_btn.mouse_exited.connect(func(): _color_btn.self_modulate = Color.WHITE)
	_color_btn.tooltip_text = UiKit.tip("Change this line's colour.")
	_color_btn.popup_closed.connect(_apply_color)
	head.add_child(_color_btn)
	add_child(head)
	# Red warning while the line has no trains.
	_warn = PanelContainer.new()
	_warn.name = "LineWarning"
	var wsb := StyleBoxFlat.new()
	wsb.bg_color = Color(0.45, 0.08, 0.08, 0.85)
	wsb.border_color = Color(1.0, 0.35, 0.3)
	wsb.set_border_width_all(1)
	wsb.set_corner_radius_all(6)
	wsb.set_content_margin_all(UiKit.gap(2))
	_warn.add_theme_stylebox_override("panel", wsb)
	var wvb := VBoxContainer.new()
	wvb.add_theme_constant_override("separation", UiKit.gap(0))
	var wl := UiKit.label("No trains - this line does nothing. Buy a train", 13, Color(1.0, 0.8, 0.78))
	wl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	wvb.add_child(wl)
	_warn_buy = UiKit.big_button("", Color(0.85, 0.2, 0.18), func(): main.buy_line_train(line), 36)
	_warn_buy.name = "LineWarnBuy"
	_warn_buy.text = "Buy train"
	_warn_buy.tooltip_text = UiKit.tip("Buy a train for this line. It starts at the line's first station.")
	_warn_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wvb.add_child(_warn_buy)
	_warn.add_child(wvb)  # added inside the Trains card, above Sell/Buy
	_hint =UiKit.label("", 13, UiKit.TEXT_2)
	_hint.name = "LineHint"
	add_child(_hint)
	# Amber warning: goods some stop picks up that no stop drops off (TrainLine.undropped_pickups).
	_pickup_warn = UiKit.pickup_warning_box("LinePickupWarning")
	add_child(_pickup_warn)
	# Red warning (v0.2.11): the line can't run without collisions (Main.line_conflicts_of).
	_conflict_warn = PanelContainer.new()
	_conflict_warn.name = "LineConflictWarning"
	var csb := wsb.duplicate()
	_conflict_warn.add_theme_stylebox_override("panel", csb)
	_conflict_warn.mouse_filter = Control.MOUSE_FILTER_STOP  # shows the tooltip
	_conflict_warn.tooltip_text = UiKit.tip(CONFLICT_TIP)
	var cvb := VBoxContainer.new()
	cvb.name = "Rows"
	cvb.add_theme_constant_override("separation", UiKit.gap(-6))
	cvb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_conflict_warn.add_child(cvb)
	_conflict_warn.visible = false
	add_child(_conflict_warn)
	# Routing points component.
	var stops_card := _card()
	var stops_vb: VBoxContainer = stops_card.get_child(0)
	stops_vb.add_child(UiKit.section("Routing points"))
	_stops_box = VBoxContainer.new()
	_stops_box.name = "LineStops"
	_stops_box.add_theme_constant_override("separation", UiKit.gap(-8))  # "+ Add point" rows sit tight between points
	stops_vb.add_theme_constant_override("separation", UiKit.gap(-8))
	stops_vb.add_child(_stops_box)
	var add_first := _plus_button(0, "LineAddStopFirst", "Add a point at the start.")
	stops_vb.add_child(add_first)
	stops_vb.move_child(add_first, 1)  # right under the "Routing points" heading
	stops_vb.add_child(_plus_button(-1, "LineAddStop", "Add a point at the end."))
	add_child(stops_card)
	# Trains component (collapsed by default) with Buy / Sell right under it.
	var trains_card := _card()
	var trains_vb: VBoxContainer = trains_card.get_child(0)
	_trains_toggle = UiKit.button("", func(): _toggle_trains())
	_trains_toggle.name = "LineTrainsToggle"
	_trains_toggle.flat = true
	_trains_toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_trains_toggle.add_theme_font_size_override("font_size", UiKit.size(15))
	_trains_toggle.add_theme_color_override("font_color", UiKit.SECTION)
	_trains_toggle.tooltip_text = UiKit.tip("Show or hide this line's trains.")
	trains_vb.add_child(_trains_toggle)
	_trains_box = VBoxContainer.new()
	_trains_box.name = "LineTrains"
	_trains_box.add_theme_constant_override("separation", UiKit.gap(2))
	_trains_box.visible = false
	trains_vb.add_child(_trains_box)
	add_child(trains_card)
	# Buy/Sell sit inside the Trains card under its list, always visible (not part of the collapse).
	var buy_row := HBoxContainer.new()
	buy_row.name = "LineTrainButtons"
	buy_row.add_theme_constant_override("separation", UiKit.gap(8))
	_buy_row = buy_row
	_buy = UiKit.button("", func(): main.buy_line_train(line))
	_buy.name = "LineBuyTrain"
	_buy.text = "Buy train"
	_buy.tooltip_text = UiKit.tip("Buy a train for this line. It starts at the line's first station.")
	_buy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buy_row.add_child(_buy)
	_sell = UiKit.button("", func(): _sell_now.call_deferred())
	_sell.name = "LineSellTrain"
	_sell.text = "Sell train"
	_sell.tooltip_text = UiKit.tip("Sell the line's newest train for %s." % GameData.format_money(main.train_refund()))
	_sell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buy_row.add_child(_sell)
	buy_row.move_child(_sell, 0)  # Sell on the left, Buy on the right
	# The no-trains warning sits in the Trains card above Sell/Buy (shown even when collapsed);
	# while it shows, its red Buy replaces LineBuyTrain.
	trains_vb.add_child(_warn)
	trains_vb.add_child(buy_row)
	# Statistics: a table per good (this year / last year) and the expected expenses.
	_stats_box = VBoxContainer.new()
	_stats_box.name = "LineStatsTable"
	_stats_box.add_theme_constant_override("separation", UiKit.gap(2))
	add_child(_stats_box)
	_expenses = UiKit.label("", 14, EXPENSE_COLOR)
	_expenses.name = "LineExpenses"
	add_child(_expenses)
	# Redraw and Delete.
	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", UiKit.gap(8))
	var redraw := UiKit.button("Redraw line", func(): main.controller.begin_redraw(line))
	redraw.name = "LineRedraw"
	redraw.tooltip_text = UiKit.tip("Click new points on the map to replace this line's points. Its colour, trains and cargo settings are kept where they still fit.")
	bottom.add_child(redraw)
	var del := UiKit.button("Delete line", func(): _ask_delete())
	del.name = "LineDelete"
	del.tooltip_text = UiKit.tip("Delete this line and sell its trains (asks first).")
	bottom.add_child(del)
	add_child(bottom)
	# Configure Cargo, full width at the very bottom.
	var cargo := UiKit.big_button("Configure Cargo", UiKit.CARGO_COLOR, func(): main.open_line_setup(line))
	cargo.name = "LineConfigureCargo"
	cargo.tooltip_text = UiKit.tip("Choose what to pick up and drop off at the line's stations.")
	cargo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(cargo)
	refresh()


## A darker rounded box with a VBoxContainer inside (child 0).
func _card() -> PanelContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = BOX_BG
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(UiKit.gap(6))
	pc.add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(3))
	pc.add_child(vb)
	return pc


## Background of a selectable row (point or train): clear, or a lighter fill with a soft light-blue
## border while the mouse is over it, so it reads as clickable. Same margins either way.
static func _select_style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.08) if hover else Color(0, 0, 0, 0)
	sb.set_corner_radius_all(5)
	sb.set_border_width_all(1)
	sb.border_color = Color(0.55, 0.8, 1.0, 0.55) if hover else Color(0, 0, 0, 0)
	sb.shadow_color = Color(0.55, 0.8, 1.0, 0.18) if hover else Color(0, 0, 0, 0)
	sb.shadow_size = 4 if hover else 0
	sb.set_content_margin_all(UiKit.gap(-6))
	return sb


## Give a control the selectable look: hover glow and a pointing-hand cursor.
static func _selectable(c: Control) -> void:
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if c is Button:
		for s in ["normal", "pressed", "focus", "disabled"]:
			c.add_theme_stylebox_override(s, _select_style(false))
		for s in ["hover", "hover_pressed"]:
			c.add_theme_stylebox_override(s, _select_style(true))
	else:
		c.add_theme_stylebox_override("panel", _select_style(false))
		c.mouse_entered.connect(func(): c.add_theme_stylebox_override("panel", _select_style(true)))
		c.mouse_exited.connect(func(): c.add_theme_stylebox_override("panel", _select_style(false)))


## Apply the picked colour once the popup is closed (Main refreshes the panels).
func _apply_color() -> void:
	if line != null and main.lines.has(line) and _color_btn.color != line.color:
		main.set_line_color(line, _color_btn.color)
		_style_swatch(_color_btn, line.color)


## The LineColor button looks like a plain colour swatch: a square filled with the line colour,
## a white 2 px border and a thin dark outline, with no button chrome (hover a little brighter).
static func _style_swatch(b: ColorPickerButton, col: Color) -> void:
	for state in ["normal", "pressed", "hover", "hover_pressed", "focus", "disabled"]:
		var lit: bool = state.begins_with("hover") or state == "pressed"
		var sb := StyleBoxFlat.new()
		sb.bg_color = col.lightened(0.15) if lit else col
		sb.border_color = Color(1, 1, 1) if lit else Color(0.95, 0.95, 0.95)
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(3)
		sb.set_content_margin_all(2)  # the picked colour fills exactly the inside of the border
		sb.shadow_color = Color(0, 0, 0, 0.85)  # the dark outline round the white border
		sb.shadow_size = 1
		if state == "focus":
			sb.draw_center = false
			sb.border_color = Color(0, 0, 0, 0)
			sb.shadow_size = 0
		b.add_theme_stylebox_override(state, sb)


func _toggle_trains() -> void:
	_trains_open = not _trains_open
	_trains_box.visible = _trains_open
	_update_trains_title()
	_relayout()


## "⚠ Collides with Line N: add a passing place or a second platform", one per other line in
## main.line_conflicts_of(l) (v0.2.11; untyped Main, [] until Main has it). A conflict of the line
## with itself (2+ trains) reads "⚠ Its own trains collide: ...".
static func conflict_texts(m, l: TrainLine) -> PackedStringArray:
	var out := PackedStringArray()
	if m == null or not m.has_method("line_conflicts_of"):
		return out
	var seen := {}
	for c in m.line_conflicts_of(l):
		if not (c is Dictionary):
			continue
		var other = c.get("other")
		if c.get("line") != l and c.get("line") != null:
			other = c.get("line")  # this line is the conflict's `other` side
		if other == null or seen.has(other):
			continue
		seen[other] = true
		if other == l:
			out.append("⚠ Its own trains collide: add a passing place or a second platform")
		else:
			out.append("⚠ Collides with %s: add a passing place or a second platform" % other.title())
	return out


## Rebuild the red LineConflictWarning when its texts change; true when it changed.
func _refresh_conflicts() -> bool:
	var texts := conflict_texts(main, line)
	var key := "|".join(texts)
	if key == _conflict_key:
		return false
	_conflict_key = key
	var vb: VBoxContainer = _conflict_warn.get_node("Rows")
	UiKit.clear(vb)
	for t in texts:
		var l := UiKit.label(t, 13, CONFLICT_COLOR)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 300.0
		vb.add_child(l)
	_conflict_warn.visible = not texts.is_empty()
	return true


## Shrink or grow the panel to its content and let the Hud re-place it (deferred), after a
## section was shown or hidden or rows were rebuilt.
func _relayout() -> void:
	reset_size.call_deferred()
	if main != null and main.hud != null:
		main.hud.relayout_info()


func _update_trains_title() -> void:
	_trains_toggle.text = "Trains (%d) · %s each %s" % [line.trains.size(),
		GameData.format_money(Config.integer("costs.train")), "▾" if _trains_open else "▸"]


## False once the line is gone (Main then deselects).
func refresh() -> bool:
	if line == null or not main.lines.has(line):
		return false
	var empty := line.trains.is_empty()
	var changed := _warn.visible != empty
	_warn.visible = empty
	_buy.visible = not empty  # the warning's red Buy is the only buy button while it shows
	_refresh_hint()
	var undropped: Array = line.undropped_pickups()
	if UiKit.set_pickup_warning(_pickup_warn, undropped):
		changed = true
	if _refresh_conflicts():
		changed = true
	_refresh_stops()
	_refresh_trains()
	_sell.disabled = empty
	_refresh_stats()
	if changed:
		_relayout()
	var n := line.trains.size()
	_expenses.text = "Expected expenses this year: %s (%d train%s)" % [
		GameData.format_money(main.line_expenses(line)), n, "" if n == 1 else "s"]
	return true


## The statistics table: one row per good plus a totals row; rebuilt only when the numbers change.
func _refresh_stats() -> void:
	var goods := {}
	for r in line.year_by_res:
		goods[r] = true
	for r in line.last_year_by_res:
		goods[r] = true
	var keys: Array = goods.keys()
	keys.sort()
	var key := "%s|%s|%d|%d|%d|%d" % [str(keys), str([line.year_by_res, line.last_year_by_res]),
		line.year_units, line.year_profit, line.last_year_units, line.last_year_profit]
	if key == _stats_key:
		return
	_stats_key = key
	UiKit.clear(_stats_box)
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", UiKit.gap(10))
	grid.add_theme_constant_override("v_separation", UiKit.gap(2))
	grid.add_child(Control.new())
	grid.add_child(_cell("This year", UiKit.SECTION, true))
	grid.add_child(_cell("Last year", UiKit.SECTION, true))
	for r in keys:
		var icon := GameData.make_icon(r, ICON_SIZE)
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		grid.add_child(icon)
		grid.add_child(_stat_cell(line.year_by_res.get(r, {})))
		grid.add_child(_stat_cell(line.last_year_by_res.get(r, {}), UiKit.TEXT_2))
	grid.add_child(_cell("Total", UiKit.TEXT, false))
	grid.add_child(_stat_cell({"units": line.year_units, "profit": line.year_profit}, Color(0.8, 0.9, 0.6)))
	grid.add_child(_stat_cell({"units": line.last_year_units, "profit": line.last_year_profit}, UiKit.TEXT_2))
	_stats_box.add_child(grid)


func _cell(text: String, col: Color, grow: bool) -> Label:
	var l := UiKit.label(text, 14, col)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL if grow else Control.SIZE_FILL
	return l


## "12 units · $340" for a {"units", "profit"} entry (empty: zeros).
func _stat_cell(d: Dictionary, col := UiKit.TEXT) -> Label:
	var units: int = d.get("units", 0)
	var profit: int = d.get("profit", 0)
	return _cell("%d units · %s" % [units, GameData.format_money(profit)], col, true)


## "Line 2 of 3 here · click again for next" when the clicked tile has several lines.
func _refresh_hint() -> void:
	var here: Array = main.lines_at(main.line_click_cell())
	var k := here.find(line)
	_hint.visible = here.size() > 1 and k >= 0
	if _hint.visible:
		_hint.text = "Line %d of %d here · click again for next" % [k + 1, here.size()]


func _refresh_stops() -> void:
	var parts := PackedStringArray()
	for i in line.size():
		var st: Station = line.station_at(i)
		parts.append("%d:%s:%s" % [i, str(line.waypoints[i]), st.display_name if st else ""])
	var key := "|".join(parts)
	if key == _stops_key:
		return
	_stops_key = key
	UiKit.clear(_stops_box)
	for i in line.size():
		if i > 0:
			_stops_box.add_child(_insert_button(i))
		_stops_box.add_child(_stop_row(i))
	_relayout()


## A faded "+ Add point" between point i-1 and point i: grows and brightens under the mouse (real time).
func _insert_button(i: int) -> Button:
	return _plus_button(i, "LineInsertStop%d" % i, "Add a point between points %d and %d." % [i, i + 1])


## The faded "+ Add point" button (start, between points, end): no padding, a full-row hit area
## 20 px tall, text size 15 growing to 17 on hover. `i` is the insert index (-1 = append).
func _plus_button(i: int, node_name: String, tip: String) -> Button:
	var b := Button.new()
	b.name = node_name
	b.text = "+ Add point"
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size.y = 20.0
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.tooltip_text = UiKit.tip(tip)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		var sb := StyleBoxEmpty.new()
		sb.set_content_margin_all(0)
		b.add_theme_stylebox_override(state, sb)
	var set_look := func(t: float):
		b.add_theme_font_size_override("font_size", UiKit.size(int(lerpf(15.0, 17.0, t))))
		b.add_theme_color_override("font_color", Color(0.8, 0.9, 1.0, lerpf(0.3, 1.0, t)))
		b.add_theme_color_override("font_hover_color", Color(0.8, 0.9, 1.0, lerpf(0.3, 1.0, t)))
		b.add_theme_color_override("font_pressed_color", Color(0.8, 0.9, 1.0, 1.0))
	set_look.call(0.0)
	var fade := func(to: float):
		var tw := b.create_tween()
		tw.set_ignore_time_scale(true)
		tw.tween_method(set_look, 1.0 - to, to, 0.12)
	# Always "+ Add point": hover brightens it and grows it a little; the row height stays the same.
	b.mouse_entered.connect(func(): fade.call(1.0))
	b.mouse_exited.connect(func(): fade.call(0.0))
	b.pressed.connect(func(): main.controller.begin_add_stop(line, i))  # -1 appends
	return b


## "1 · <flag> Oakford" (a clickable button that pans to the point) with ▲ / ▼ to reorder.
func _stop_row(i: int) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.name = "LineStopRow%d" % i
	hb.add_theme_constant_override("separation", UiKit.gap(4))
	var st: Station = line.station_at(i)
	var inner := HBoxContainer.new()
	inner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_theme_constant_override("separation", UiKit.gap(6))
	var num := UiKit.label("%d ·" % (i + 1), 16, UiKit.stop_color(i))
	num.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(num)
	if st != null:
		inner.add_child(UiKit.town_name(st.town, 16, UiKit.TEXT, st.display_name))
	else:
		var wl := UiKit.label("Waypoint", 16, PASS_COLOR)
		wl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		inner.add_child(wl)
	var b := Button.new()
	b.name = "LineStop%d" % i
	b.focus_mode = Control.FOCUS_NONE
	b.flat = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.tooltip_text = UiKit.tip("Move the camera to this point.")
	_selectable(b)
	b.custom_minimum_size = inner.get_combined_minimum_size() + Vector2(UiKit.gap(8), UiKit.gap(4))
	inner.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, UiKit.gap(4))
	b.add_child(inner)
	var cell: Vector2i = line.waypoints[i]
	b.pressed.connect(func(): main.focus_cell(cell))
	hb.add_child(b)
	var up := UiKit.button("▲", func(): _move(i, -1))
	up.name = "LineStopUp%d" % i
	up.disabled = line.size() < 2
	up.tooltip_text = UiKit.tip("Move this point earlier in the loop.")
	up.add_theme_font_size_override("font_size", UiKit.size(12))
	hb.add_child(up)
	var down := UiKit.button("▼", func(): _move(i, 1))
	down.name = "LineStopDown%d" % i
	down.disabled = line.size() < 2
	down.tooltip_text = UiKit.tip("Move this point later in the loop.")
	down.add_theme_font_size_override("font_size", UiKit.size(12))
	hb.add_child(down)
	var rm := UiKit.button("✕", func(): _remove(i))
	rm.name = "LineStopRemove%d" % i
	rm.tooltip_text = UiKit.tip("Remove this point (a line needs at least 2).")
	rm.add_theme_font_size_override("font_size", UiKit.size(12))
	hb.add_child(rm)
	return hb


## Remove point i, then rebuild the rows next frame (the clicked button lives in the rows).
func _remove(i: int) -> void:
	main.remove_waypoint(line, i)
	_stops_key = ""
	(func():
		if is_instance_valid(self) and line != null and main.lines.has(line):
			_refresh_stops()).call_deferred()


## Reorder, then rebuild the rows next frame (the clicked button lives in the rows being rebuilt).
func _move(i: int, dir: int) -> void:
	main.reorder_waypoint(line, i, dir)
	_stops_key = ""
	(func():
		if is_instance_valid(self) and line != null and main.lines.has(line):
			_refresh_stops()).call_deferred()


func _refresh_trains() -> void:
	var parts := PackedStringArray()
	for t in line.trains:
		if is_instance_valid(t):
			parts.append("%d|%s|%s" % [t.number, t.status_text(), str(Cargo.summary(t.cargo))])
	var key := ";".join(parts)
	_update_trains_title()
	if key == _trains_key:
		return
	_trains_key = key
	UiKit.clear(_trains_box)
	if line.trains.is_empty():
		_trains_box.add_child(UiKit.label("No trains yet", ROW_FONT, PASS_COLOR))
	for t in line.trains:
		if is_instance_valid(t):
			_trains_box.add_child(_train_row(t))
	_relayout()


## "#3  Heading to Oakford  [icon 5] [icon 2]  7/20": state, then the cargo or "empty", then the load.
## The row glows on hover; a click moves the camera to the train.
func _train_row(t: Train) -> Control:
	var pc := PanelContainer.new()
	pc.name = "LineTrain%d" % t.number
	pc.mouse_filter = Control.MOUSE_FILTER_STOP
	pc.tooltip_text = UiKit.tip("Move the camera to train #%d." % t.number)
	_selectable(pc)
	var tr := t
	pc.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			pc.accept_event()
			if is_instance_valid(tr):
				main.focus_cell(tr.cell))
	var vb := VBoxContainer.new()
	vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vb.add_theme_constant_override("separation", 0)
	pc.add_child(vb)
	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", UiKit.gap(3))
	top.add_child(UiKit.label("#%d" % t.number, ROW_FONT + 2))
	var st := UiKit.label(t.status_text(), ROW_FONT, UiKit.TEXT_2)
	st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(st)
	top.add_child(UiKit.label("%d/%d" % [t.cargo_count(), UiKit.total_capacity()], ROW_FONT, UiKit.TEXT_2))
	vb.add_child(top)
	var cargo := HBoxContainer.new()
	cargo.add_theme_constant_override("separation", UiKit.gap(2))
	var by_res := Cargo.summary(t.cargo)
	if by_res.is_empty():
		cargo.add_child(UiKit.label("empty", ROW_FONT, PASS_COLOR))
	for r in by_res:
		cargo.add_child(GameData.make_icon(r, ICON_SIZE))
		cargo.add_child(UiKit.label(str(by_res[r]), ROW_FONT))
	vb.add_child(cargo)
	for c in vb.find_children("*", "Control", true, false):
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE  # clicks and hover go to the row
	return pc


## Sell train: sells the line's newest train at once (no confirm; deferred, as the panel rebuilds).
func _sell_now() -> void:
	main.sell_line_train(line)


func _ask_delete() -> void:
	var l := line
	var n := l.trains.size()
	var msg := "Delete %s?" % l.title()
	if n > 0:
		msg += " Its %d train%s will be sold for %s." % [n, "" if n == 1 else "s", GameData.format_money(main.train_refund() * n)]
	main.hud.show_confirm(msg, func(): main.delete_line(l), "Delete")

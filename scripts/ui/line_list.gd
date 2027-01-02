class_name LineList
extends PanelContainer
## Compact bottom-left list of every train line (Hud.line_list, docked above the bottom strip).
## Header "Lines (n)" with a collapse toggle (LineListToggle); then one plain clickable row per line
## (no button box; faint hover highlight), in creation order (LineRow<number>), laid out in aligned
## columns: a swatch in the line's colour,
## "Line 2", the stop names (short, clipped with "…"), and the train count. Clicking a row selects
## the line (Main.select_line, which opens its panel) and moves the camera to it (Main.focus_line);
## the selected row's text is brighter and bolder; a small amber "!" after the name marks a line that picks
## up a good no stop drops off (TrainLine.undropped_pickups, also while the line's cargo
## setup screen is open); a second amber "!" (ConflictWarning, v0.2.11) marks a line that can't run
## without collisions (LinePanel.conflict_texts as its tooltip). Hidden while there are no lines. refresh() runs from Hud.refresh_info
## (every 0.25 s); rows are rebuilt only when the set of lines, their stops, a train count or the
## selection changes. The mouse wheel over the list scrolls it and never reaches the camera.

const WIDTH := 330.0
const ROW_FONT := 14
const ROW_LIT := Color(0.55, 0.85, 1.0)
const NAME_W := 58.0
const COUNT_W := 52.0
const MAX_STOPS_SHOWN := 4

var main
var collapsed := false

var _title: Label
var _toggle: Button
var _scroll: ScrollContainer
var _rows: VBoxContainer
var _row_nodes := {}   # TrainLine -> PanelContainer (a plain clickable row)
var _key := ""


func _init(m) -> void:
	main = m
	name = "LineList"
	mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.88)
	sb.set_corner_radius_all(0)
	sb.corner_radius_top_right = 8  # flush in the bottom-left corner: only the inner corner is rounded
	sb.set_border_width_all(0)
	sb.set_content_margin_all(UiKit.gap(10))
	add_theme_stylebox_override("panel", sb)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", UiKit.gap(6))
	add_child(vb)
	var head_margin := MarginContainer.new()
	head_margin.add_theme_constant_override("margin_left", UiKit.gap(6))
	head_margin.add_theme_constant_override("margin_right", UiKit.gap(2))
	vb.add_child(head_margin)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", UiKit.gap(8))
	head_margin.add_child(head)
	_title = UiKit.label("Lines", 16)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_title)
	_toggle = Button.new()
	_toggle.name = "LineListToggle"
	_toggle.text = "▾"
	_toggle.focus_mode = Control.FOCUS_NONE
	_toggle.add_theme_font_size_override("font_size", UiKit.size(14))
	_toggle.tooltip_text = UiKit.tip("Hide or show the list of lines.")
	_toggle.pressed.connect(func(): set_collapsed(not collapsed))
	head.add_child(_toggle)
	_scroll = ScrollContainer.new()
	_scroll.name = "LineListScroll"
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(_scroll)
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", UiKit.gap(3))
	_rows.custom_minimum_size.x = UiKit.gap(WIDTH)
	_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_rows)
	visible = false


## The wheel over the list never zooms the map.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP,
			MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
		accept_event()


func set_collapsed(c: bool) -> void:
	collapsed = c
	_toggle.text = "▴" if c else "▾"
	_scroll.visible = not c
	if main and main.hud:
		main.hud.relayout_line_list()


static func row_name(line: TrainLine) -> String:
	return "LineRow%d" % line.number


func row_for(line: TrainLine) -> PanelContainer:
	return _row_nodes.get(line)


func row_count() -> int:
	return _row_nodes.size()


## The line's stop names, short: "Oakford → Pine Bay → …" (waypoints are skipped).
static func stops_text(line: TrainLine) -> String:
	var names := PackedStringArray()
	for i in line.size():
		var st: Station = line.station_at(i)
		if st != null:
			names.append(st.display_name)
	var shown := names.slice(0, MAX_STOPS_SHOWN)
	var t := " → ".join(shown)
	if names.size() > MAX_STOPS_SHOWN:
		t += " → …"
	return t if t != "" else "no stations"


## The goods the row's amber "!" warns about: TrainLine.undropped_pickups (also while the line's
## cargo setup screen is open, v0.2.10).
func _shown_pickups(line: TrainLine) -> Array:
	return line.undropped_pickups()


func _layout_key() -> String:
	var parts := []
	for line: TrainLine in main.lines:
		parts.append("%d:%d:%s:%s:%s" % [line.number, line.trains.size(), stops_text(line), str(_shown_pickups(line)),
			"/".join(LinePanel.conflict_texts(main, line))])
	parts.append("sel%d" % (main.selected_line.number if main.selected_line else -1))
	return "|".join(parts)


## Always true (the list never closes the selection).
func refresh() -> bool:
	var ls: Array = main.lines
	visible = not ls.is_empty()
	_title.text = "Lines (%d)" % ls.size()
	var k := _layout_key()
	if k != _key:
		_key = k
		_rebuild(ls)
	_update_size()
	return true


func _rebuild(ls: Array) -> void:
	UiKit.clear(_rows)
	_row_nodes.clear()
	for line: TrainLine in ls:  # creation order
		var b := _make_row(line)
		_rows.add_child(b)
		_row_nodes[line] = b


## A row's background: transparent, or a faint highlight while hovered. Same content margins either
## way, so nothing moves.
static func _row_style(hover: bool) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.07) if hover else Color(0, 0, 0, 0)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = UiKit.gap(2)
	sb.content_margin_right = UiKit.gap(2)
	sb.content_margin_top = UiKit.gap(-4)
	sb.content_margin_bottom = UiKit.gap(-4)
	return sb


## One row, a plain clickable line (no button box): swatch | "Line N" | stop names (expands,
## clipped) | train count, vertically centred. The selected line's text is brighter and bold-ish
## (outlined); hovering shows a faint highlight. A left click selects the line and focuses it.
func _make_row(line: TrainLine) -> PanelContainer:
	var b := PanelContainer.new()
	b.name = row_name(line)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_stylebox_override("panel", _row_style(false))
	b.mouse_entered.connect(func(): b.add_theme_stylebox_override("panel", _row_style(true)))
	b.mouse_exited.connect(func(): b.add_theme_stylebox_override("panel", _row_style(false)))
	var lit: bool = main.selected_line == line
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_theme_constant_override("separation", UiKit.gap(2))
	hb.alignment = BoxContainer.ALIGNMENT_BEGIN
	b.add_child(hb)
	var swatch := ColorRect.new()
	swatch.color = line.color
	swatch.custom_minimum_size = Vector2(UiKit.size(ROW_FONT), UiKit.size(ROW_FONT))
	swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(swatch)
	var name_l := UiKit.label(line.title(), ROW_FONT, ROW_LIT if lit else Color(0.92, 0.94, 0.98))
	name_l.custom_minimum_size.x = UiKit.size(int(NAME_W))
	name_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if lit:
		# "Bold" for the selected line: a thin outline in the same colour thickens the glyphs.
		name_l.add_theme_constant_override("outline_size", 2)
		name_l.add_theme_color_override("font_outline_color", ROW_LIT)
	hb.add_child(name_l)
	var undropped := _shown_pickups(line)
	if not undropped.is_empty():
		# Small amber "!": some good is picked up but never dropped off (its own tooltip says which).
		var warn := UiKit.label("!", ROW_FONT, UiKit.WARN_COLOR)
		warn.name = "PickupWarning"
		warn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		warn.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		warn.add_theme_constant_override("outline_size", 4)
		warn.mouse_filter = Control.MOUSE_FILTER_PASS  # its tooltip shows; clicks still reach the row
		var names := PackedStringArray(undropped.map(func(r: int) -> String: return GameData.res_name(r)))
		warn.tooltip_text = UiKit.tip("%s: %s %s picked up but never dropped off. %s" % [line.title(), ", ".join(names),
			"is" if names.size() == 1 else "are", UiKit.PICKUP_WARNING_TIP])
		hb.add_child(warn)
	var conflicts := LinePanel.conflict_texts(main, line)
	if not conflicts.is_empty():
		# The same amber "!" for a line that can't run without collisions (v0.2.11).
		var cw := UiKit.label("!", ROW_FONT, UiKit.WARN_COLOR)
		cw.name = "ConflictWarning"
		cw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		cw.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		cw.add_theme_constant_override("outline_size", 4)
		cw.mouse_filter = Control.MOUSE_FILTER_PASS  # its tooltip shows; clicks still reach the row
		cw.tooltip_text = UiKit.tip("%s: %s" % [line.title(), "\n".join(conflicts)])
		hb.add_child(cw)
	var stops_l := UiKit.label(stops_text(line), ROW_FONT, Color(0.85, 0.9, 1.0) if lit else UiKit.TEXT_2)
	stops_l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	stops_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stops_l.clip_text = true
	stops_l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	stops_l.custom_minimum_size.x = 40.0
	stops_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(stops_l)
	var n := line.trains.size()
	var cnt := UiKit.label("%d train%s" % [n, "" if n == 1 else "s"], ROW_FONT, Color(0.85, 0.9, 1.0) if lit else UiKit.TEXT_2)
	if n == 0:
		cnt.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3))
	cnt.custom_minimum_size.x = UiKit.size(int(COUNT_W))
	cnt.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cnt.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cnt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.add_child(cnt)
	var l := line
	b.tooltip_text = UiKit.tip("%s: %d train%s. Click to select it and move the camera there." % [line.title(), n, "" if n == 1 else "s"])
	b.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed:
			b.accept_event()
			if main.setup_line == null:
				main.select_line(l)
				main.focus_line(l))
	return b


## The scroll area grows with the rows up to ui.train_list_max_height_frac of the screen.
func _update_size() -> void:
	var vp := UiKit.ui_size(self) if is_inside_tree() else Vector2(1600, 900)
	var cap := vp.y * Config.num("ui.train_list_max_height_frac")
	_scroll.custom_minimum_size.y = minf(_rows.get_combined_minimum_size().y, cap)

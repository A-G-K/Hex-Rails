class_name TownLabel
extends PanelContainer
## Floating panel over a town: name, level stars, and each resource it makes or
## wants with a live number (units waiting / units wanted) next to the icon.

var town: Town
var _numbers := {}   # "make:<res>" / "want:<res>" -> Label
var _box: VBoxContainer
var _scale := 1.0


func _init(t: Town) -> void:
	town = t
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.78)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(UiKit.gap(6))
	add_theme_stylebox_override("panel", sb)
	_box = VBoxContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", UiKit.gap(2))
	add_child(_box)
	town.changed.connect(rebuild)
	rebuild()


func rebuild() -> void:
	for ch in _box.get_children():
		_box.remove_child(ch)
		ch.queue_free()
	_numbers.clear()
	var title := Label.new()
	title.text = town.name + ("  " + "★".repeat(town.level - 1) if town.level > 1 else "")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", UiKit.size(22))
	_box.add_child(title)
	_box.add_child(_row("Makes", "make", town.production.keys(), Color(0.6, 1.0, 0.6)))
	_box.add_child(_row("Wants", "want", town.demand.keys(), Color(1.0, 0.8, 0.45)))
	refresh()
	_place.call_deferred()


func _row(caption: String, kind: String, res_list: Array, col: Color) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", UiKit.gap(3))
	var l := Label.new()
	l.text = caption
	l.add_theme_color_override("font_color", col)
	l.add_theme_font_size_override("font_size", UiKit.size(14))
	hb.add_child(l)
	for r in res_list:
		hb.add_child(GameData.make_icon(r, 24))
		var n := Label.new()
		n.add_theme_font_size_override("font_size", UiKit.size(15))
		n.custom_minimum_size.x = 22
		if GameData.tier(r) > 1:
			n.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
		hb.add_child(n)
		_numbers["%s:%d" % [kind, r]] = n
	return hb


## Update the numbers only (cheap; called a few times per second).
func refresh() -> void:
	for r in town.production:
		var l: Label = _numbers.get("make:%d" % r)
		if l:
			l.text = str(int(town.stock[r]))
	for r in town.demand:
		var l: Label = _numbers.get("want:%d" % r)
		if l:
			l.text = str(town.wanted(r))


func set_zoom_scale(s: float) -> void:
	_scale = s
	scale = Vector2.ONE * s


func _place() -> void:
	reset_size()
	pivot_offset = Vector2(size.x * 0.5, size.y)
	position = Hex.center(town.center) + Vector2(-size.x * 0.5, -75 - size.y)
	scale = Vector2.ONE * _scale

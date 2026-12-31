class_name TownLabel
extends PanelContainer
## Floating panel over a town: flag, name, role (Consumer/Producer), level stars, and each
## resource it makes or wants with a live fraction next to the icon (makes: "in stock / made per
## year", wants: "still wanted / wanted per year"), plus a "Has" row with the goods in its shared inventory, and a "Must have" line (red; green with ✓ once met)
## while the town has a must-have quota (Quotas; tooltip explains it). Towns that
## appeared at the last year end carry a gold "NEW" tag next to the name (set_new). While the town's
## level bar is full (Town.can_level_up) a big solid-gold "▲ LEVEL UP" pill (LevelUpTag, dark text) sits
## on top, pulsing in brightness and size (config ui.level_up_tag_*; WorldMap also rings the town).

const MAX_SHOWN := 5   # kinds of stored goods shown in the "Has" row
const ICON_GAP := 2    # extra px between one good (icon + number) and the next
const NEW_COLOR := Color(1.0, 0.82, 0.3)

var town: Town
## Shows the "NEW" tag; Main sets it for the towns added at the last year end.
var is_new := false
const PRODUCER_COLOR := Color(0.6, 1.0, 0.6)
const CONSUMER_COLOR := Color(1.0, 0.8, 0.45)
const QUOTA_COLOR := Color(1.0, 0.35, 0.3)
## The "Must have" line once the quota is met for this year (green, with a tick).
const QUOTA_MET_COLOR := Color(0.45, 0.9, 0.45)

var _numbers := {}   # "make:<res>" / "want:<res>" -> Label
var _has_numbers := {}   # res -> Label in the "Has" row
var _has_keys: Array = []   # resources shown in the "Has" row
var _has_hidden := 0   # kinds not shown ("+N")
var _has_row_node: HBoxContainer
var _quota_label: Label   # red "Must have" line, only while the town has a must-have quota
var _box: VBoxContainer
var _scale := 1.0
var _level_tag: Label   # the "▲ LEVEL UP" tag while a level-up is ready, else null
var _level_tag_shown := false
var _pulse_t := 0.0
## Click hooks set by Main._add_town_label (v0.2.10): a press on the label selects the town
## (on_select), on the LEVEL UP pill opens the level-up choice (on_level_up), only while
## can_click returns true (no tool or mode active, input not locked).
var on_select: Callable
var on_level_up: Callable
var can_click: Callable


func _init(t: Town) -> void:
	town = t
	# PASS: _gui_input sees presses (on_select / on_level_up) and children's tooltips still work;
	# a press it doesn't take falls through to the map.
	mouse_filter = Control.MOUSE_FILTER_PASS
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.1, 0.14, 0.78)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(UiKit.gap(1))
	add_theme_stylebox_override("panel", sb)
	_box = VBoxContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", UiKit.gap(-4))
	add_child(_box)
	town.changed.connect(rebuild)
	rebuild()


func rebuild() -> void:
	for ch in _box.get_children():
		_box.remove_child(ch)
		ch.queue_free()
	_numbers.clear()
	_has_numbers.clear()
	_level_tag = null
	_level_tag_shown = town.can_level_up()
	if _level_tag_shown:
		_level_tag = Label.new()
		_level_tag.name = "LevelUpTag"
		_level_tag.text = "▲ LEVEL UP"
		_level_tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_level_tag.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		_level_tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_level_tag.add_theme_font_size_override("font_size", UiKit.size(Config.integer("ui.level_up_tag_font_size")))
		_level_tag.add_theme_color_override("font_color", UiKit.LEVEL_UP_TEXT)
		var tsb := StyleBoxFlat.new()
		tsb.bg_color = UiKit.LEVEL_UP_COLOR
		tsb.set_corner_radius_all(999)  # a pill
		tsb.content_margin_left = UiKit.gap(8)
		tsb.content_margin_right = UiKit.gap(8)
		tsb.content_margin_top = UiKit.gap(1)
		tsb.content_margin_bottom = UiKit.gap(1)
		tsb.shadow_color = Color(UiKit.LEVEL_UP_COLOR, 0.55)
		tsb.shadow_size = UiKit.gap(4)
		_level_tag.add_theme_stylebox_override("normal", tsb)
		_box.add_child(_level_tag)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_theme_constant_override("separation", UiKit.gap(0))
	_box.add_child(head)
	if is_new:
		var tag := Label.new()
		tag.name = "NewTag"
		tag.text = "NEW"
		tag.add_theme_font_size_override("font_size", UiKit.size(12))
		tag.add_theme_color_override("font_color", Color(0.12, 0.09, 0.02))
		var sb := StyleBoxFlat.new()
		sb.bg_color = NEW_COLOR
		sb.set_corner_radius_all(5)
		sb.content_margin_left = UiKit.gap(2)
		sb.content_margin_right = UiKit.gap(2)
		tag.add_theme_stylebox_override("normal", sb)
		head.add_child(tag)
	var flag := TextureRect.new()
	flag.name = "Flag"
	flag.texture = TownFlag.texture(town, 22)
	flag.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	flag.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	flag.custom_minimum_size = Vector2(33, 22)
	flag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(flag)
	var title := Label.new()
	title.text = town.name + ("  " + "★".repeat(town.level - 1) if town.level > 1 else "")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", UiKit.size(18))
	head.add_child(title)
	var role := Label.new()
	role.name = "Role"
	role.text = town.role_name()
	role.add_theme_font_size_override("font_size", UiKit.size(12))
	role.add_theme_color_override("font_color", PRODUCER_COLOR if town.role == Town.Role.PRODUCER else CONSUMER_COLOR)
	head.add_child(role)
	_box.add_child(_row("Makes", "make", town.production.keys(), Color(0.6, 1.0, 0.6)))
	_box.add_child(_row("Wants", "want", town.demand.keys(), Color(1.0, 0.8, 0.45)))
	_box.add_child(_has_row())
	_quota_label = null
	if town.quota_need > 0:
		_quota_label = Label.new()
		_quota_label.name = "QuotaLine"
		_quota_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_quota_label.mouse_filter = Control.MOUSE_FILTER_PASS  # shows its tooltip
		_quota_label.add_theme_font_size_override("font_size", UiKit.size(12))
		_quota_label.add_theme_color_override("font_color", QUOTA_COLOR)
		_box.add_child(_quota_label)
	refresh()
	_place.call_deferred()


## The third row: what is in the town's shared inventory (units per resource). Hovering it
## shows the money made from selling that inventory to the town.
func _has_row() -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.name = "HasRow"
	hb.mouse_filter = Control.MOUSE_FILTER_PASS  # needs the mouse to show its tooltip
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", UiKit.gap(-3))
	var l := Label.new()
	l.text = "Has"
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_color", Color(0.7, 0.85, 1.0))
	l.add_theme_font_size_override("font_size", UiKit.size(12))
	hb.add_child(l)
	_has_keys = _stored_keys()
	_has_hidden = _hidden_kinds()
	_has_numbers.clear()
	for r in _has_keys:
		var icon := GameData.make_icon(r, 20)
		hb.add_child(icon)
		var n := Label.new()
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		n.add_theme_font_size_override("font_size", UiKit.size(13))
		n.custom_minimum_size.x = 18 + ICON_GAP  # +2 px before the next good's icon
		if GameData.tier(r) > 1:
			n.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
		hb.add_child(n)
		_has_numbers[r] = n
	if _hidden_kinds() > 0:
		var more := Label.new()
		more.text = "+%d" % _hidden_kinds()
		more.mouse_filter = Control.MOUSE_FILTER_IGNORE
		more.add_theme_font_size_override("font_size", UiKit.size(13))
		hb.add_child(more)
	if _has_keys.is_empty():
		var none := Label.new()
		none.text = "-"
		none.mouse_filter = Control.MOUSE_FILTER_IGNORE
		none.add_theme_font_size_override("font_size", UiKit.size(13))
		hb.add_child(none)
	_has_row_node = hb
	return hb


func _stored_keys() -> Array:
	var by_res := Cargo.summary(town.storage)
	var keys: Array = by_res.keys()
	keys.sort_custom(func(a, b): return by_res[a] > by_res[b] or (by_res[a] == by_res[b] and a < b))
	keys = keys.slice(0, MAX_SHOWN)
	keys.sort()
	return keys


## Kinds of stored goods beyond MAX_SHOWN (shown as "+N").
func _hidden_kinds() -> int:
	return maxi(Cargo.summary(town.storage).size() - MAX_SHOWN, 0)


func _row(caption: String, kind: String, res_list: Array, col: Color) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hb.alignment = BoxContainer.ALIGNMENT_CENTER
	hb.add_theme_constant_override("separation", UiKit.gap(-3))
	var l := Label.new()
	l.text = caption
	l.add_theme_color_override("font_color", col)
	l.add_theme_font_size_override("font_size", UiKit.size(12))
	hb.add_child(l)
	for r in res_list:
		hb.add_child(GameData.make_icon(r, 20))
		var n := Label.new()
		n.mouse_filter = Control.MOUSE_FILTER_IGNORE
		n.add_theme_font_size_override("font_size", UiKit.size(13))
		n.custom_minimum_size.x = 18 + ICON_GAP  # +2 px before the next good's icon
		n.text = "0/0 "  # sized by its "now/per year" text (refresh); the trailing space parts it from the next icon
		if GameData.tier(r) > 1:
			n.add_theme_color_override("font_color", Color(0.75, 0.85, 1.0))
		hb.add_child(n)
		_numbers["%s:%d" % [kind, r]] = n
	return hb


## Update the numbers only (cheap; called a few times per second).
func refresh() -> void:
	if town.can_level_up() != _level_tag_shown:
		rebuild()  # Town.changed normally does this; a safety net
		return
	if (_stored_keys() != _has_keys or _hidden_kinds() != _has_hidden) and _has_row_node != null:
		# A different set of goods is stored: rebuild just the third row (once per change).
		var idx := _has_row_node.get_index()
		_box.remove_child(_has_row_node)
		_has_row_node.queue_free()
		_box.add_child(_has_row())
		_box.move_child(_has_row_node, idx)
		_place.call_deferred()
	var stored := Cargo.summary(town.storage)
	for r in _has_keys:
		var h: Label = _has_numbers.get(r)
		if h:
			h.text = str(stored.get(r, 0))
	if _has_row_node != null:
		_has_row_node.tooltip_text = UiKit.tip("Money made from selling this town's inventory: %s" % GameData.format_money(town.inventory_earned))
	# Fractions (v0.2.10): makes "in stock / made per year", wants "still wanted / wanted per year".
	for r in town.production:
		var l: Label = _numbers.get("make:%d" % r)
		if l:
			_set_number(l, "%d/%d " % [int(town.stock.get(r, 0)), int(town.production[r])])
	for r in town.demand:
		var l: Label = _numbers.get("want:%d" % r)
		if l:
			_set_number(l, "%d/%d " % [town.wanted(r), int(town.demand_cap.get(r, town.wanted(r)))])
	if _quota_label != null:
		var need := mini(town.quota_need, town.demand.size())
		var met := town.wants_satisfied()
		var done := met >= need
		_quota_label.text = "Must have: %d of %d wants (%d/%d met%s)" % [need, town.demand.size(), mini(met, need), need,
			" ✓" if done else ""]
		_quota_label.add_theme_color_override("font_color", QUOTA_MET_COLOR if done else QUOTA_COLOR)
		if done:
			_quota_label.tooltip_text = UiKit.tip("Must-have quota met for this year: %d of this town's %d wants are satisfied." % [
				need, town.demand.size()])
		else:
			_quota_label.tooltip_text = UiKit.tip(("Must-have quota: satisfy %d of this town's %d wants before the year ends, or you lose. "
				+ "A want counts once the town has bought %d%% of its yearly amount.") % [
				need, town.demand.size(), roundi(Config.num("quota.want_fill_share") * 100.0)])


## Set a number label's text; a change in length re-centres the label over the town.
func _set_number(l: Label, t: String) -> void:
	if l.text == t:
		return
	var relayout := l.text.length() != t.length()
	l.text = t
	if relayout:
		_place.call_deferred()


## A left press on the label (v0.2.10): when can_click allows it (no tool, no line mode, input not
## locked) the press is taken: on the LevelUpTag it calls on_level_up, elsewhere on_select. Otherwise
## it is left alone, so it reaches the map (_unhandled_input) like a click on the town.
func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var ok := _clickable()
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if ok else Control.CURSOR_ARROW
		return
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if mb.button_index != MOUSE_BUTTON_LEFT or not mb.pressed or not _clickable():
		return
	accept_event()
	if _level_tag != null and is_instance_valid(_level_tag) and on_level_up.is_valid() and _on_level_tag(get_global_mouse_position()):
		on_level_up.call()
	elif on_select.is_valid():
		on_select.call()


func _clickable() -> bool:
	return can_click.is_valid() and bool(can_click.call())


## Whether world point p is on the LevelUpTag (its pulse and the label's zoom scale included).
func _on_level_tag(p: Vector2) -> bool:
	var local := _level_tag.get_global_transform().affine_inverse() * p
	return Rect2(Vector2.ZERO, _level_tag.size).grow(UiKit.gap(2)).has_point(local)


## The LEVEL UP tag pulses (real time, ui.level_up_pulse_seconds per pulse): brightness up to
## ui.level_up_tag_brightness and size up to 1 + ui.level_up_tag_pulse_scale, round its centre.
func _process(delta: float) -> void:
	if _level_tag == null:
		return
	_pulse_t += delta
	var period := maxf(0.1, Config.num("ui.level_up_pulse_seconds"))
	var k := 0.5 + 0.5 * sin(_pulse_t / period * TAU)
	var b := Config.num("ui.level_up_tag_brightness")
	_level_tag.modulate = Color(1, 1, 1).lerp(Color(b, b, b * 0.85), k)
	_level_tag.pivot_offset = _level_tag.size * 0.5
	_level_tag.scale = Vector2.ONE * (1.0 + Config.num("ui.level_up_tag_pulse_scale") * k)


func has_level_up_tag() -> bool:
	return _level_tag != null


func set_new(v: bool) -> void:
	if v != is_new:
		is_new = v
		rebuild()


func has_new_tag() -> bool:
	return is_new and find_child("NewTag", true, false) != null


func set_zoom_scale(s: float) -> void:
	_scale = s
	scale = Vector2.ONE * s


## World point just above the label's top edge (centred), where sale bubbles start.
func top_point() -> Vector2:
	return Hex.center(town.center) + Vector2(0, -75 - size.y * _scale - 8.0)


func _place() -> void:
	reset_size()
	pivot_offset = Vector2(size.x * 0.5, size.y)
	position = Hex.center(town.center) + Vector2(-size.x * 0.5, -75 - size.y)
	scale = Vector2.ONE * _scale

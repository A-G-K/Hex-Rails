class_name StationPanel
extends VBoxContainer
## Info panel for a town and/or a station: production, demand, its level and the goods
## in stock (the town's shared inventory, which all its stations use: Station.storage /
## Town.storage, capped per good at trade.inventory_cap_per_resource). Titles and the
## "Station serving" line show the town's flag (UiKit.town_name). Under the growth line a town
## shows "This year: imported N · exported N · profit $X", and a "Lines" list (the station's lines,
## or the town's when only the town is shown) of line-coloured buttons (StationLine<n>) that open
## each line's panel.
## Town level (v0.2.9): under the title a gold level bar (TownLevelBar, "Level N · x / y goods" =
## TownLevel: wanted goods bought fill it), the upgrades taken (TownUpgrades), and once the bar is
## full a bright-yellow pulsing LEVEL UP! button (TownLevelUp, Main.open_level_up) right under the
## title. A station hint reminds that the map shows where the station can be extended.

var main
var town: Town
var station: Station

var _prod: VBoxContainer
var _dem: VBoxContainer
var _level_up: Button
var _level_up_sb: StyleBoxFlat   # the LEVEL UP! button's normal style (its glow pulses)
var _level_label: Label
var _level_bar: ProgressBar
var _upgrades_box: VBoxContainer
var _upgrades_key := ""
var _pulse_t := 0.0
var _year: Label
var _lines_box: VBoxContainer
var _lines_key := ""
var _storage: VBoxContainer


func _init(m, t: Town, st: Station) -> void:
	main = m
	town = t
	station = st
	add_theme_constant_override("separation", UiKit.gap(6))
	custom_minimum_size.x = 330
	var head: Control
	if t:
		head = UiKit.town_name(t, 24, UiKit.TEXT, st.display_name if st else "")
	else:
		head = UiKit.title(st.display_name)
	head.name = "Title"
	add_child(head)
	if t:
		_build_level(t)
	if st and t:
		var serving := HBoxContainer.new()
		serving.name = "Serving"
		serving.add_child(UiKit.label("Station serving ", 15, UiKit.TEXT_2))
		serving.add_child(UiKit.town_name(t, 15, UiKit.TEXT_2))
		add_child(serving)
	elif st:
		add_child(UiKit.hint("Not near a town. A line can drop goods off here to store them for another line to collect, or just pass through as a waypoint."))
	if t:
		add_child(UiKit.section("Produces  (per year · in stock now)"))
		_prod = VBoxContainer.new()
		add_child(_prod)
		add_child(UiKit.section("Demands  (per year · wanted now · price)"))
		_dem = VBoxContainer.new()
		add_child(_dem)
		_year = UiKit.label("", 14, Color(0.8, 0.9, 0.6))
		_year.name = "TownYear"
		add_child(_year)
	if st or t:
		var ext_hint := UiKit.hint("The yellow arrows on the map show where this station can be extended: click one to build a tile there." if st != null or _town_has_station()
			else "This town has no station yet: the arrows on the map show where one can be built. Click one to build it.")
		ext_hint.name = "ExtendHint"
		add_child(ext_hint)
		add_child(UiKit.section("Lines"))
		_lines_box = VBoxContainer.new()
		_lines_box.name = "StationLines"
		add_child(_lines_box)
		add_child(UiKit.section("In stock  (shared by all of %s's stations)" % t.name if t else "Stored at station"))
		_storage = VBoxContainer.new()
		add_child(_storage)
	add_child(UiKit.button("Close", func(): main.deselect()))
	refresh()


func refresh() -> bool:
	if station and not is_instance_valid(station):
		return false
	if town:
		UiKit.clear(_prod)
		UiKit.clear(_dem)
		for r in town.production:
			_prod.add_child(UiKit.resource_row(r, "%s · %d now" % [Town.per_year_text(town.production[r]), town.stock[r]]))
		for r in town.demand:
			_dem.add_child(UiKit.resource_row(r, "%s · %d now · $%d/unit" % [Town.per_year_text(int(town.demand_cap.get(r, 0))), town.wanted(r), int(GameData.price(r))]))
		_refresh_level()
		_year.text = "This year: imported %d · exported %d · profit %s" % [town.year_imported, town.year_exported, GameData.format_money(town.year_profit)]
	if _lines_box:
		_refresh_lines()
	if station:
		UiKit.clear(_storage)
		var stored := Cargo.summary(station.storage)
		if stored.is_empty():
			_storage.add_child(UiKit.label("empty", 15, UiKit.TEXT_2))
		for r in stored:
			_storage.add_child(UiKit.resource_row(r, str(stored[r])))
	return true


## The line buttons, rebuilt only when the set of lines changes (so a click is never lost).
func _refresh_lines() -> void:
	var ls: Array = main.lines_for_station(station) if station else main.lines_for_town(town)
	var key := ",".join(PackedStringArray(ls.map(func(l: TrainLine) -> String: return str(l.number))))
	if key == _lines_key:
		return
	_lines_key = key
	UiKit.clear(_lines_box)
	if ls.is_empty():
		_lines_box.add_child(UiKit.label("no lines stop here yet", 14, UiKit.TEXT_2))
		return
	var flow := HFlowContainer.new()
	for l: TrainLine in ls:
		var line := l
		var b := UiKit.line_button(line, func(): main.select_line(line))
		b.name = "StationLine%d" % line.number
		b.tooltip_text = UiKit.tip("Open %s." % line.title())
		flow.add_child(b)
	_lines_box.add_child(flow)


func _town_has_station() -> bool:
	if town == null:
		return false
	for s in main.station_list():
		if s.town == town:
			return true
	return false


## The level block under the title: LEVEL UP! (hidden until ready), "Level N · x / y goods", the gold
## bar and the upgrades taken.
func _build_level(t: Town) -> void:
	_level_up = UiKit.big_button("▲  LEVEL UP!  ▲", UiKit.LEVEL_UP_COLOR, func(): main.open_level_up(town), 56)
	_level_up.name = "TownLevelUp"
	_level_up.add_theme_font_size_override("font_size", UiKit.size(22))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		_level_up.add_theme_color_override(k, UiKit.LEVEL_UP_TEXT)
	_level_up.add_theme_color_override("font_outline_color", Color(1, 1, 0.8, 0.6))
	_level_up.add_theme_constant_override("outline_size", 2)
	_level_up.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_level_up.tooltip_text = UiKit.tip("%s's level bar is full: pick one of %d upgrades for it." % [t.name, Config.integer("town_upgrades.choices")])
	_level_up_sb = _level_up.get_theme_stylebox("normal").duplicate()
	_level_up_sb.shadow_color = Color(UiKit.LEVEL_UP_COLOR, 0.6)
	_level_up.add_theme_stylebox_override("normal", _level_up_sb)
	_level_up.pivot_offset = Vector2.ZERO
	_level_up.visible = false
	add_child(_level_up)
	_level_label = UiKit.label("", 15, UiKit.LEVEL_BAR_COLOR)
	_level_label.name = "TownLevel"
	add_child(_level_label)
	_level_bar = ProgressBar.new()
	_level_bar.name = "TownLevelBar"
	_level_bar.show_percentage = false
	_level_bar.custom_minimum_size = Vector2(0, UiKit.gap(14))
	_level_bar.mouse_filter = Control.MOUSE_FILTER_PASS
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.18, 0.16, 0.1, 0.9)
	bg.border_color = Color(UiKit.LEVEL_BAR_COLOR, 0.5)
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(5)
	_level_bar.add_theme_stylebox_override("background", bg)
	var fill := StyleBoxFlat.new()
	fill.bg_color = UiKit.LEVEL_BAR_COLOR
	fill.set_corner_radius_all(5)
	_level_bar.add_theme_stylebox_override("fill", fill)
	add_child(_level_bar)
	_upgrades_box = VBoxContainer.new()
	_upgrades_box.name = "TownUpgrades"
	add_child(_upgrades_box)
	set_process(true)


func _refresh_level() -> void:
	if _level_bar == null:
		return
	var need := town.level_needed()
	if need <= 0:
		_level_label.text = "Level %d (max)" % town.level
		_level_bar.max_value = 1.0
		_level_bar.value = 1.0
		_level_bar.tooltip_text = UiKit.tip("%s is at the top level." % town.name)
	else:
		_level_label.text = "Level %d · %d / %d goods" % [town.level, mini(town.level_progress, need), need]
		_level_bar.max_value = need
		_level_bar.value = mini(town.level_progress, need)
		_level_bar.tooltip_text = UiKit.tip("Every wanted good %s buys fills its level bar. When it is full, level the town up and pick an upgrade." % town.name)
	var ready := town.can_level_up()
	if _level_up.visible != ready:
		_level_up.visible = ready
		if main.hud:
			main.hud.relayout_info()
	var key := ",".join(PackedStringArray(town.upgrades_taken))
	if key != _upgrades_key:
		_upgrades_key = key
		UiKit.clear(_upgrades_box)
		if not town.upgrades_taken.is_empty():
			var counts := {}
			var order: Array[String] = []
			for id in town.upgrades_taken:
				if not counts.has(id):
					order.append(id)
				counts[id] = int(counts.get(id, 0)) + 1
			var parts := PackedStringArray()
			for id in order:
				parts.append(Upgrades.title(id) + (" ×%d" % counts[id] if counts[id] > 1 else ""))
			var l := UiKit.label("Upgrades: " + ", ".join(parts), 14, UiKit.LEVEL_BAR_COLOR.lightened(0.3))
			l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l.custom_minimum_size.x = 300.0
			_upgrades_box.add_child(l)
		if main.hud:
			main.hud.relayout_info()


## The LEVEL UP! button's glow pulses (real time, ui.level_up_pulse_seconds per pulse).
func _process(delta: float) -> void:
	if _level_up == null or not _level_up.visible:
		return
	_pulse_t += delta
	var period := maxf(0.1, Config.num("ui.level_up_pulse_seconds"))
	var k := 0.5 + 0.5 * sin(_pulse_t / period * TAU)
	_level_up_sb.shadow_size = int(lerpf(2.0, 12.0, k))
	_level_up_sb.bg_color = UiKit.LEVEL_UP_COLOR.lightened(lerpf(0.0, 0.25, k))

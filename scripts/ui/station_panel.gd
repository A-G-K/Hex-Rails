class_name StationPanel
extends VBoxContainer
## Info panel for a town and/or a station: production, demand, its level and the goods
## in stock (the town's shared inventory, which all its stations use: Station.storage /
## Town.storage, capped per good at trade.inventory_cap_per_resource). Titles and the
## "Station serving" line show the town's flag (UiKit.town_name). Under the growth line a town
## shows "This year: imported N · exported N · profit $X", and a "Lines" list (the station's lines,
## or the town's when only the town is shown) of line-coloured buttons (StationLine<n>) that open
## each line's panel.

var main
var town: Town
var station: Station

var _prod: VBoxContainer
var _dem: VBoxContainer
var _growth: Label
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
		_growth = UiKit.label("", 14, Color(0.8, 0.9, 0.6))
		add_child(_growth)
		_year = UiKit.label("", 14, Color(0.8, 0.9, 0.6))
		_year.name = "TownYear"
		add_child(_year)
	if st or t:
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
		var step := town.next_growth()
		if step.is_empty():
			_growth.text = "Level %d (max)" % town.level
		else:
			# Towns level up only through the year-start upgrade choice (Main.choose_upgrade).
			_growth.text = "Level %d - can be picked for an upgrade at a year start (a tier %d product)" % [
				town.level, int(step.get("unlocks_tier", town.level + 1))]
		_growth.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_growth.custom_minimum_size.x = 300.0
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

class_name StationPanel
extends VBoxContainer
## Info panel for a town and/or a station: production, demand, growth progress and
## goods stored at the station.

var main
var town: Town
var station: Station

var _prod: VBoxContainer
var _dem: VBoxContainer
var _growth: Label
var _storage: VBoxContainer


func _init(m, t: Town, st: Station) -> void:
	main = m
	town = t
	station = st
	add_theme_constant_override("separation", UiKit.gap(6))
	custom_minimum_size.x = 330
	add_child(UiKit.title(st.display_name if st else t.name))
	if st and t:
		add_child(UiKit.label("Station serving %s" % t.name, 15, UiKit.TEXT_2))
	elif st:
		add_child(UiKit.hint("Not near a town. Set a train's stop here to Drop off to store goods for another train to collect, or Pass through to use it as a waypoint."))
	if t:
		add_child(UiKit.section("Produces  (per minute · waiting)"))
		_prod = VBoxContainer.new()
		add_child(_prod)
		add_child(UiKit.section("Demands  (wanted now · price)"))
		_dem = VBoxContainer.new()
		add_child(_dem)
		_growth = UiKit.label("", 14, Color(0.8, 0.9, 0.6))
		add_child(_growth)
	if st:
		add_child(UiKit.section("Stored at station"))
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
			_prod.add_child(UiKit.resource_row(r, "%.1f/min · %d" % [town.production[r], int(town.stock[r])]))
		for r in town.demand:
			_dem.add_child(UiKit.resource_row(r, "%d · $%d/unit" % [town.wanted(r), int(GameData.price(r))]))
		var step := town.next_growth()
		if step.is_empty():
			_growth.text = "Level %d (max) - %d units delivered" % [town.level, town.delivered]
		else:
			_growth.text = "Level %d - %d / %d units delivered to grow (unlocks tier %d)" % [
				town.level, town.delivered, int(step["deliveries_needed"]), int(step["unlocks_tier"])]
	if station:
		UiKit.clear(_storage)
		var stored := Cargo.summary(station.storage)
		if stored.is_empty():
			_storage.add_child(UiKit.label("empty", 15, UiKit.TEXT_2))
		for r in stored:
			_storage.add_child(UiKit.resource_row(r, str(stored[r])))
	return true

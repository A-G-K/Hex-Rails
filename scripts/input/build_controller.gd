class_name BuildController
extends Node2D
## Map input: the active tool, clicking/sweeping to build, picking route stops for a
## train, and the hover overlay (highlight, cost or refund text, selected train's stops)
## with a hologram preview of the build (BuildGhost child).
## Right-click: puts a tool away; with no tool, closes an open panel, or else turns on
## Bulldoze. It never cancels stop picking (nor does Esc): only the Cancel buttons do.

## SELECT means no build tool is active: clicks select trains, stations and towns.
## It has no toolbar button; clicking the active tool's button (or key) returns to it.
enum Tool { SELECT, TRACK, STATION, TRAIN, SIGN, BULLDOZE }
const NO_CELL := Vector2i(-1, -1)

var main
var tool := Tool.SELECT
var hover := NO_CELL
var dragging := false
var pick_train: Train      # train whose route stops are being picked, or null
var picks_left := 0
var picks_total := 0       # how many stops this pick asked for (PickBanner's "1 of 2")
var _pick_first := 0       # index of the first stop added by this pick

var _drag_last := NO_CELL
var _drag_cost := 0
var _drag_cost_pos := Vector2.ZERO
var ghost: BuildGhost


func _ready() -> void:
	z_index = 3
	ghost = BuildGhost.new()
	ghost.main = main
	add_child(ghost)


func set_tool(t: int) -> void:
	tool = t
	dragging = false
	cancel_pick()
	main.hud.set_tool(t)
	queue_redraw()


## Toolbar buttons and number keys: turn tool t on, or off (back to SELECT) if it is
## already the active tool.
func toggle_tool(t: int) -> void:
	set_tool(Tool.SELECT if tool == t else t)


## Next `count` station clicks become route stops for `train`.
func begin_stop_pick(train: Train, count: int) -> void:
	pick_train = train
	picks_left = count
	picks_total = count
	_pick_first = train.stops.size()
	main.hud.close_cargo_setup()
	main.hud.refresh_info()
	queue_redraw()


func cancel_pick() -> void:
	if pick_train:
		pick_train = null
		picks_left = 0
		main.hud.refresh_info()
		queue_redraw()


## Money spent while sweeping track is shown as one bubble at the end.
func add_drag_cost(cost: int, where: Vector2) -> void:
	_drag_cost += cost
	_drag_cost_pos = where


func flush_drag_cost() -> void:
	if _drag_cost > 0:
		main.fx.bubble(_drag_cost_pos, "-" + GameData.format_money(_drag_cost), Color(1.0, 0.45, 0.4), 20)
	_drag_cost = 0


func _process(_delta: float) -> void:
	var h := Hex.from_pixel(get_global_mouse_position())
	if h != hover:
		hover = h
		queue_redraw()
	if main.selected_train:
		queue_redraw()
	var preview := tool != Tool.SELECT and not pick_train and Hex.in_bounds(hover)
	var was_shown := ghost.visible
	ghost.update_for(tool if preview else Tool.SELECT, hover, preview and _hover_valid())
	if ghost.visible != was_shown:
		queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_on_press(Hex.from_pixel(get_global_mouse_position()))
			else:
				dragging = false
				flush_drag_cost()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			on_right_click()
	elif event is InputEventMouseMotion and dragging:
		_on_drag(Hex.from_pixel(get_global_mouse_position()))
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1: toggle_tool(Tool.TRACK)
			KEY_2: toggle_tool(Tool.STATION)
			KEY_3: toggle_tool(Tool.TRAIN)
			KEY_4: toggle_tool(Tool.SIGN)
			KEY_5: toggle_tool(Tool.BULLDOZE)
			KEY_F: main.toggle_finances()
			KEY_SPACE: main.toggle_pause()
			KEY_ESCAPE:
				if pick_train:
					_pick_cancel_hint()
				else:
					set_tool(Tool.SELECT)
					main.deselect()


## Right-click: never cancels stop picking; puts a tool away; with no tool it closes
## the open panel, or (nothing selected) turns on Bulldoze.
func on_right_click() -> void:
	dragging = false
	flush_drag_cost()
	if pick_train:
		_pick_cancel_hint()
	elif tool != Tool.SELECT:
		set_tool(Tool.SELECT)
	elif main.hud.info_visible():
		main.deselect()
	else:
		set_tool(Tool.BULLDOZE)


func _pick_cancel_hint() -> void:
	main.hud.toast("Click a station, or press Cancel to stop choosing stations.")
	main.sfx.play("error")


func _on_press(c: Vector2i) -> void:
	if pick_train:
		_pick_station(c)
		return
	match tool:
		Tool.SELECT:
			main.select_at(get_global_mouse_position(), c)
		Tool.TRACK:
			if main.place_track(c):
				dragging = true
				_drag_last = c
			else:
				flush_drag_cost()
		Tool.STATION:
			main.place_station(c)
		Tool.TRAIN:
			main.place_train(c)
		Tool.SIGN:
			main.place_sign(c)
		Tool.BULLDOZE:
			dragging = true
			_drag_last = c
			main.bulldoze(c)


func _pick_station(c: Vector2i) -> void:
	if not main.stations.has(c):
		main.hud.toast("Click on a station (outlined in yellow), or press Cancel.")
		main.sfx.play("error")
		return
	if not main.add_stop(pick_train, main.stations[c]):
		return
	picks_left -= 1
	if picks_left <= 0:
		# Route stops chosen: walk the player through each new stop's cargo.
		var t := pick_train
		pick_train = null
		main.hud.show_cargo_setup(t, range(_pick_first, t.stops.size()))
	main.hud.refresh_info()
	queue_redraw()


func _on_drag(c: Vector2i) -> void:
	if c == _drag_last or not Hex.in_bounds(c):
		return
	if tool == Tool.TRACK:
		var line := Hex.line(_drag_last, c)
		for i in range(1, line.size()):
			if not main.place_track(line[i]):
				dragging = false
				flush_drag_cost()
				return
			_drag_last = line[i]
	elif tool == Tool.BULLDOZE:
		_drag_last = c
		main.bulldoze(c)


# ---------------------------------------------------------------- overlay

func _hover_valid() -> bool:
	match tool:
		Tool.TRACK: return main.network.has(hover) or main.world.can_hold_track(hover)
		Tool.STATION: return main.network.has(hover) and not main.stations.has(hover)
		Tool.TRAIN: return main.network.has(hover)
		Tool.SIGN: return not main.network.connected_dirs(hover).is_empty()
		Tool.BULLDOZE: return main.network.has(hover) or main.stations.has(hover)
	return true


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var t: Train = main.selected_train
	if t and is_instance_valid(t):
		for i in t.stops.size():
			var col: Color = TrainPanel.STOP_COLORS[i % TrainPanel.STOP_COLORS.size()]
			var p := Hex.center(t.stops[i]["station"].cell)
			draw_polyline(_closed(Hex.corners(p, 0.92)), col, 5.0)
			var tag := TrainPanel._letter(i)
			draw_string_outline(font, p + Vector2(-10, -40), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(34), 6, Color.BLACK)
			draw_string(font, p + Vector2(-10, -40), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(34), col)
	if pick_train:
		for c in main.stations:
			draw_polyline(_closed(Hex.corners(Hex.center(c), 0.9)), Color(1, 0.95, 0.3), 4.0)
	if not Hex.in_bounds(hover):
		return
	var center := Hex.center(hover)
	if tool == Tool.SELECT and not pick_train:
		draw_polyline(_closed(Hex.corners(center, 0.96)), Color(1, 1, 1, 0.5), 2.0)
		return
	var valid := _hover_valid()
	var col := Color(0.3, 1.0, 0.4) if valid else Color(1.0, 0.3, 0.3)
	if tool == Tool.BULLDOZE:
		col = Color(1.0, 0.25, 0.2) if valid else Color(1, 1, 1, 0.35)  # red: this will be removed
	# Lighter fill while a hologram is shown, so the preview stays readable.
	draw_colored_polygon(Hex.corners(center, 0.94), Color(col, 0.08 if ghost.visible else 0.22))
	draw_polyline(_closed(Hex.corners(center, 0.94)), col, 3.0)
	var text := ""
	match tool:
		Tool.TRACK:
			if valid and not main.network.has(hover):
				var cost: int = main.world.track_cost(hover)
				match main.world.terrain_at(hover):
					GameData.Terrain.FOREST: text = "Clear forest $%d" % cost
					GameData.Terrain.RIVER: text = "Bridge $%d" % cost
					GameData.Terrain.WATER: text = "Ocean track $%d" % cost
					_: text = "$%d" % cost
		Tool.STATION:
			if valid:
				var town: Town = main.world.town_near(hover)
				text = "$%d  %s" % [Config.integer("costs.station"), ("serves " + town.name) if town else "interchange / waypoint"]
				if town:
					for tc in town.tiles:
						draw_polyline(_closed(Hex.corners(Hex.center(tc), 0.9)), Color(0.4, 0.9, 1.0), 3.0)
		Tool.TRAIN:
			if valid:
				text = "$%d" % Config.integer("costs.train")
		Tool.SIGN:
			if valid:
				text = "Flip sign" if main.network.signs.has(hover) else "One-way sign $%d" % Config.integer("costs.sign")
		Tool.BULLDOZE:
			text = bulldoze_text(hover)
	if text != "":
		var pos := center + Vector2(-60, -52)
		draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(22), 6, Color.BLACK)
		draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(22), Color.WHITE)


## What bulldozing c would do, in the order Main.bulldoze removes things.
func bulldoze_text(c: Vector2i) -> String:
	if main.stations.has(c):
		return "Remove station +%s" % GameData.format_money(main._refund_of("costs.station"))
	if main.network.signs.has(c):
		return "Remove sign +%s" % GameData.format_money(main._refund_of("costs.sign"))
	if main.network.has(c):
		for t in main.trains:
			if t.cell == c or t.next_cell == c:
				return "A train is on this track"
		return "Remove track +%s" % GameData.format_money(main._refund_of("costs.track"))
	return ""


func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	pts.append(pts[0])
	return pts

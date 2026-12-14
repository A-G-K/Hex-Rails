class_name BuildController
extends Node2D
## Map input: the active tool, clicking/sweeping to build, picking route stops for a
## train, and the hover overlay (highlight, cost or refund text, selected train's stops)
## with a hologram preview of the build (BuildGhost child).
## Dragging Track or Bulldoze uses an invisible brush: a circle round the cursor that only takes a
## cell when that cell's centre is inside it (see brush_radius / drag_target), so wobbling near a
## cell edge doesn't flip between neighbours. The brush shrinks as the mouse moves faster, so a
## quick stroke only takes the cells it really crosses and Hex.line fills the gaps (track only)
## with a straight run. A plain click still takes the nearest cell.
## Right-click: puts a tool away; with no tool, closes an open panel, or else turns on
## Bulldoze. It never cancels stop picking (nor does Esc): only the Cancel buttons do.

## SELECT means no build tool is active: clicks select trains, stations and towns.
## It has no toolbar button; clicking the active tool's button (or key) returns to it.
enum Tool { SELECT, TRACK, STATION, TRAIN, SIGN, BULLDOZE }
const NO_CELL := Vector2i(-1, -1)
## The hex direction each edge of Hex.corners faces (edge i runs from corner i to i+1).
const EDGE_DIRS := [1, 0, 5, 4, 3, 2]

var main
var tool := Tool.SELECT
var hover := NO_CELL
var dragging := false
var pick_train: Train      # train whose route stops are being picked, or null
var picks_left := 0
var picks_total := 0       # how many stops this pick asked for (PickBanner's "1 of 2")
var _pick_first := 0       # index of the first stop added by this pick
var _reopen_setup := false # this pick came from the setup dialog's Add stop: Cancel goes back to it

var _drag_last := NO_CELL
var ghost: BuildGhost
## Smoothed mouse speed in screen px/s (real time; drives brush_radius).
var mouse_speed := 0.0
var _mouse_screen := Vector2.ZERO
var _mouse_moved := 0.0   # screen px moved since the last _process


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


## Next `count` station clicks become route stops for `train`. from_setup: started by the
## setup dialog's Add stop, so cancelling reopens that dialog instead of ending setup.
func begin_stop_pick(train: Train, count: int, from_setup := false) -> void:
	pick_train = train
	picks_left = count
	picks_total = count
	_pick_first = train.stops.size()
	_reopen_setup = from_setup
	main.hud.close_cargo_setup(false)
	main.begin_setup(train)
	main.hud.refresh_info()
	queue_redraw()


func cancel_pick() -> void:
	if pick_train:
		var t := pick_train
		pick_train = null
		picks_left = 0
		var back := _reopen_setup
		_reopen_setup = false
		main.hud.refresh_info()
		queue_redraw()
		if back and is_instance_valid(t):
			main.hud.show_cargo_setup(t)  # Add stop from the setup dialog: go back to it
		if main.hud.cargo_setup == null and main.setup_train == t:
			main.end_setup()


## Kept as harmless shims: Main.place_track now shows its own "-$X" bubble on every tile as
## it is laid, so a sweep no longer collects its cost into one bubble at the end.
func add_drag_cost(_cost: int, _where: Vector2) -> void:
	pass


func flush_drag_cost() -> void:
	pass


## Brush radius in world units: brush_slow (still mouse) down to brush_fast (at
## brush_speed_ref screen px/s and above), as a fraction of a cell's centre-to-edge distance.
## World units scale with the cell, so the brush covers the same part of a hex at every
## zoom; only the speed is measured on screen.
func brush_radius() -> float:
	var k := clampf(mouse_speed / Config.num("input.brush_speed_ref"), 0.0, 1.0)
	return lerpf(Config.num("input.brush_slow"), Config.num("input.brush_fast"), k) * Hex.TILE_W * 0.5


## The cell whose centre is nearest world_pos, if within radius; else NO_CELL (the cursor is
## in the gap between centres, so nothing is taken).
static func drag_target(world_pos: Vector2, radius: float) -> Vector2i:
	var c0 := Hex.from_pixel(world_pos)
	var best := NO_CELL
	var best_d := radius
	for c in [c0] + Hex.neighbors(c0):
		if not Hex.in_bounds(c):
			continue
		var d := world_pos.distance_to(Hex.center(c))
		if d <= best_d:
			best = c
			best_d = d
	return best


## Whether the active tool drags with the brush.
func _brushes() -> bool:
	return tool == Tool.TRACK or tool == Tool.BULLDOZE


func _update_speed(delta: float) -> void:
	var p := get_viewport().get_mouse_position()
	_mouse_moved += p.distance_to(_mouse_screen)
	_mouse_screen = p
	if delta <= 0.0:
		return
	var inst := _mouse_moved / delta
	_mouse_moved = 0.0
	var tau := maxf(Config.num("input.brush_smoothing"), 0.001)
	mouse_speed += (inst - mouse_speed) * (1.0 - exp(-delta / tau))


func _process(delta: float) -> void:
	_update_speed(delta)
	var h := Hex.from_pixel(get_global_mouse_position())
	if dragging and _brushes():
		# While brushing, the highlight follows what the brush would take (or stays on the
		# last cell taken while the cursor is between centres).
		var t := drag_target(get_global_mouse_position(), brush_radius())
		h = t if t != NO_CELL else _drag_last
	if h != hover:
		hover = h
		queue_redraw()
	if main.selected_train:
		queue_redraw()
	var preview := tool != Tool.SELECT and not pick_train and Hex.in_bounds(hover)
	var was_shown := ghost.visible
	ghost.update_for(tool if preview else Tool.SELECT, hover, preview and _hover_valid(), drag_from())
	if ghost.visible != was_shown:
		queue_redraw()


## Tab cycles the game speed. Handled here, before the GUI, so it never moves keyboard focus
## between HUD buttons (ui_focus_next) even when a button has focus.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_TAB:
		get_viewport().set_input_as_handled()
		main.cycle_speed()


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
		_on_drag(drag_target(get_global_mouse_position(), brush_radius()))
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
		# Stops chosen: the setup dialog shows every stop of the route with its cargo.
		var t := pick_train
		pick_train = null
		_reopen_setup = false
		main.hud.show_cargo_setup(t)
		if main.hud.cargo_setup == null and main.setup_train == t:
			main.end_setup()  # nothing to ask (pass-through stops)
	main.hud.refresh_info()
	queue_redraw()


## A drag reached cell c (the brush target; NO_CELL between centres does nothing). Track
## fills the gap from the last cell with a straight line; Bulldoze takes only c.
func _on_drag(c: Vector2i) -> void:
	if c == NO_CELL or c == _drag_last or not Hex.in_bounds(c):
		return
	if tool == Tool.TRACK:
		var line := Hex.line(_drag_last, c)
		for i in range(1, line.size()):
			if not main.place_track(line[i], line[i - 1]):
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
		Tool.STATION: return not main.stations.has(hover) and (main.network.has(hover) or main.world.can_hold_track(hover))
		Tool.TRAIN: return main.network.has(hover)
		Tool.SIGN: return not main.network.connected_dirs(hover).is_empty()
		Tool.BULLDOZE: return main.network.has(hover) or main.stations.has(hover)
	return true


## The town under the cursor while no tool is active (its tiles glow, see _draw_town_glow).
func _hover_town() -> Town:
	if tool != Tool.SELECT or pick_train or not Hex.in_bounds(hover):
		return null
	return main.world.town_at.get(hover)


## Every tile of town pulses with a soft tint, and a ring follows the town's outer boundary
## (the edges of its tiles that touch a non-town tile).
func _draw_town_glow(town: Town) -> void:
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.006)
	var fill := Color(1.0, 0.9, 0.5, lerpf(0.10, 0.28, pulse))
	var ring := Color(1.0, 0.92, 0.55, lerpf(0.7, 1.0, pulse))
	var own := {}
	for tc in town.tiles:
		own[tc] = true
	for tc in town.tiles:
		draw_colored_polygon(Hex.corners(Hex.center(tc), 1.0), fill)
	for tc in town.tiles:
		var pts := Hex.corners(Hex.center(tc), 1.0)
		for i in 6:
			# Edge i (corner i to i+1) faces direction EDGE_DIRS[i].
			if not own.has(Hex.neighbor(tc, EDGE_DIRS[i])):
				draw_line(pts[i], pts[(i + 1) % 6], ring, 5.0)


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var glow := _hover_town()
	if glow:
		_draw_town_glow(glow)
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
			if valid and _joins(hover):
				text = "Connect track"
			elif valid and not main.network.has(hover):
				var cost: int = main.world.track_cost(hover)
				match main.world.terrain_at(hover):
					GameData.Terrain.FOREST: text = "Clear forest $%d" % cost
					GameData.Terrain.RIVER: text = "Bridge $%d" % cost
					GameData.Terrain.WATER: text = "Ocean track $%d" % cost
					_: text = "$%d" % cost
		Tool.STATION:
			if valid:
				text = station_cost_text(hover)
				var town: Town = main.world.town_near(hover)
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


## The tile a track drag would link the hovered tile to (the last tile laid), or NO_CELL
## when not dragging track.
func drag_from() -> Vector2i:
	return _drag_last if dragging and tool == Tool.TRACK else NO_CELL


## Whether dragging onto existing track at c would join it to the drag's last tile (free).
func _joins(c: Vector2i) -> bool:
	var from := drag_from()
	return main.network.has(c) and main.network.has(from) and Hex.dir_between(from, c) >= 0 \
		and not main.network.has_edge(from, c)


## Station hover cost: "$Y" on track, "Track $X + Station $Y = $Z" on a bare tile.
func station_cost_text(c: Vector2i) -> String:
	var st := Config.integer("costs.station")
	if main.network.has(c):
		return "$%d" % st
	var tr: int = main.world.track_cost(c)
	return "Track $%d + Station $%d = $%d" % [tr, st, tr + st]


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

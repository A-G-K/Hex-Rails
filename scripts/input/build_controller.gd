class_name BuildController
extends Node2D
## Map input: the active tool, clicking/sweeping to build, creating and editing train lines
## (waypoints picked on the map, previewed by Main.overlay), and the hover overlay (highlight,
## cost or refund text) with a hologram preview of the build (BuildGhost child).
## Dragging Track walks the mouse's actual world-space path (track_drag_steps): every cell the
## path crosses is laid in order, each a neighbour of the last, so steep and vertical strokes
## follow the mouse instead of skipping rows or zigzagging to the wrong side. A cell is only taken
## once the cursor is clearly inside it (input.drag_switch_margin), and after two steps the same
## way the drag locks onto that straight line while the cursor stays within
## input.drag_lock_tolerance of it, so a wobbly horizontal stroke stays one straight row.
## Dragging Bulldoze uses an invisible brush: a circle round the cursor that only takes a cell when
## that cell's centre is inside it (see brush_radius / drag_target); it shrinks as the mouse moves
## faster. A plain click still takes the nearest cell.
## Line tool (create mode): click the first stop, then the second: the line is created at once
## (Main.create_line, it loops back to stop 1); more stops are added from the Line panel.
## Right-click removes the picked first stop (none: puts the tool away).
## Redraw (begin_redraw, from the Line panel): the Line tool for an existing line (redraw_target):
## click any number of stops, then Enter, Done or stop 1 again (2+ stops) calls Main.redraw_line.
## Right-click otherwise: puts a tool away; with no tool, closes an open panel, or else turns on
## Bulldoze.

## SELECT means no build tool is active: clicks select trains, lines, stations and towns.
## It has no toolbar button; clicking the active tool's button (or key) returns to it.
enum Tool { SELECT, TRACK, STATION, LINE, BULLDOZE }
const NO_CELL := Vector2i(-1, -1)
## The hex direction each edge of Hex.corners faces (edge i runs from corner i to i+1).
const EDGE_DIRS := [1, 0, 5, 4, 3, 2]

var main
var tool := Tool.SELECT
var hover := NO_CELL
var dragging := false
## Waypoints picked so far while the Line tool is active (the unfinished line).
var line_cells: Array[Vector2i] = []
## The line being redrawn (Line tool in redraw mode), or null when creating a new line.
var redraw_target: TrainLine
## The line getting a new last stop (add-stop pick mode from the Line panel), or null.
var add_stop_line: TrainLine
## Where the add-stop pick inserts the new stop (-1 = append at the end).
var add_stop_index := -1

var _redraw_paused := false
var _drag_last := NO_CELL
var _drag_mouse := Vector2.ZERO  # world position the track drag walked up to
var _drag_dir := -1               # direction of the track drag's last step (-1: none yet)
var _drag_run := 0                # steps in a row taken in _drag_dir (direction lock, see track_drag_steps)
## Steps the same way before a track drag locks onto that straight line.
const LOCK_RUN := 2
var ghost: BuildGhost
## Smoothed mouse speed in screen px/s (real time; drives brush_radius).
var mouse_speed := 0.0
var _mouse_screen := Vector2.ZERO
var _mouse_moved := 0.0   # screen px moved since the last _process
var _preview_key := ""

const CREATE_HINT := "Click the first stop, then the second, to create the line"
const CREATE_HINT_2 := "Click the second stop to create the line · right-click to undo"


func _ready() -> void:
	z_index = 3
	ghost = BuildGhost.new()
	ghost.main = main
	add_child(ghost)


func set_tool(t: int) -> void:
	tool = t
	dragging = false
	line_cells.clear()  # leaving (or re-entering) the Line tool discards an unfinished line
	_release_redraw()
	add_stop_line = null
	main.hud.set_tool(t)
	_sync_mode()
	queue_redraw()


## Toolbar buttons and number keys: turn tool t on, or off (back to SELECT) if it is
## already the active tool.
func toggle_tool(t: int) -> void:
	set_tool(Tool.SELECT if tool == t else t)


## Redraw mode for `line` (the Line panel's "Redraw"): the Line tool, but finishing replaces
## this line's stops (Main.redraw_line) instead of creating a new line.
func begin_redraw(line: TrainLine) -> void:
	if line == null or not main.lines.has(line):
		return
	set_tool(Tool.LINE)
	redraw_target = line
	# The game is paused while redrawing and the old route is hidden; _release_redraw undoes both.
	main.push_modal_pause()
	_redraw_paused = true
	main.overlay.hidden_line = line
	main.sfx.play("select")
	_sync_mode()
	queue_redraw()


## Leave redraw mode (if on): resume the game and show the old route again. Safe to call twice.
func _release_redraw() -> void:
	if _redraw_paused:
		_redraw_paused = false
		main.pop_modal_pause()
		main.overlay.hidden_line = null
	redraw_target = null


## "+ Add stop" (Line panel): the next click on a track tile adds it as a stop of `line`, inserted
## at `index` (-1 = appended as the last stop).
func begin_add_stop(line: TrainLine, index := -1) -> void:
	if line == null or not main.lines.has(line):
		return
	set_tool(Tool.SELECT)
	add_stop_line = line
	add_stop_index = index if index >= 0 and index <= line.waypoints.size() else -1
	main.sfx.play("select")
	_sync_mode()
	queue_redraw()


## Whether create / redraw mode (Line tool) is on (the mode hint is showing).
func in_line_mode() -> bool:
	return tool == Tool.LINE


## Whether the add-stop pick mode is on.
func in_add_stop_mode() -> bool:
	return add_stop_line != null


## The mode hint's Cancel button: discards the unfinished line (a redraw keeps the old line) or
## leaves the add-stop pick mode.
func cancel_mode() -> void:
	if add_stop_line != null:
		add_stop_line = null
		_sync_mode()
		queue_redraw()
	elif tool == Tool.LINE:
		set_tool(Tool.SELECT)


## Add-stop mode click on c: append it as the last stop and leave the mode.
func _add_stop_click(c: Vector2i) -> void:
	if not Hex.in_bounds(c):
		return
	if not main.network.has(c):
		main.hud.toast("Stops must be on track.")
		main.sfx.play("error")
		return
	var line := add_stop_line
	var at := _add_index(line)
	if main.add_waypoint(line, at, c):
		add_stop_line = null
		_sync_mode()
		queue_redraw()


## The insert index of the pending add-stop (clamped; the end when appending).
func _add_index(line: TrainLine) -> int:
	if add_stop_index < 0 or add_stop_index > line.waypoints.size():
		return line.waypoints.size()
	return add_stop_index


## Show or hide the mode hint strip for the current mode, and refresh the line preview.
func _sync_mode() -> void:
	if add_stop_line != null:
		var at := _add_index(add_stop_line)
		var text := "Click track to add a stop at the end"
		if at == 0:
			text = "Click track to add a stop at the start"
		elif at < add_stop_line.waypoints.size():
			text = "Click track to add a stop between %d and %d" % [at, at + 1]
		main.hud.show_mode_hint(text, cancel_mode, Callable())
	elif tool == Tool.LINE:
		if redraw_target != null:
			main.hud.show_mode_hint("Redraw %s: click stops · Enter to finish" % redraw_target.title(), cancel_mode, finish_line)
		else:
			# A new line is created by its second click: no Done button.
			main.hud.show_mode_hint(CREATE_HINT if line_cells.is_empty() else CREATE_HINT_2, cancel_mode, Callable())
	else:
		main.hud.hide_mode_hint()
	_update_preview()


## Feed the overlay the line being created or redrawn (including the hovered cell), or clear it.
func _update_preview() -> void:
	var cells: Array[Vector2i] = []
	var col := Color(1, 1, 1, 0.9)
	var hover_ok: bool = Hex.in_bounds(hover) and main.network.has(hover)
	if tool == Tool.LINE:
		if redraw_target != null:
			col = Color(redraw_target.color.lightened(0.3), 0.95)
		cells = line_cells.duplicate()
		var closing: bool = redraw_target != null and line_cells.size() >= 2 and hover == line_cells[0]
		if hover_ok and not closing and (cells.is_empty() or cells.back() != hover):
			cells.append(hover)
	elif add_stop_line != null:
		col = Color(add_stop_line.color.lightened(0.3), 0.95)
		for w in add_stop_line.waypoints:
			cells.append(w)
		if hover_ok:
			cells.insert(_add_index(add_stop_line), hover)
	var key := "%s|%s" % [str(cells), col]
	if key == _preview_key:
		return
	_preview_key = key
	main.overlay.preview_color = col
	main.overlay.preview_waypoints = cells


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


## Track drag, one sample: the cells to lay (in order, each a neighbour of the one before,
## starting after `last`) when the mouse is at world point p.
## - Hysteresis: the next cell is taken only once p is `margin` world px nearer its centre than
##   `last`'s, so the cursor must be clearly inside it, not just past the shared edge.
## - Direction lock: once the drag has gone `LOCK_RUN`+ steps the same way (`run_len`), only
##   the straight-ahead cell is taken (when the cursor passes the midpoint to it) as long as the
##   cursor stays within `lock_tol` world px of that straight line, so a hand drifting off a
##   straight E/W (or diagonal) run doesn't zigzag; a turn needs a decisive move off the line.
##   Single steps don't lock, so vertical strokes (which must alternate SE/SW) still follow.
## - A jump of two cells (fast stroke under the hysteresis) takes the in-between cell nearer
##   the cursor; longer jumps (shouldn't happen with fine sampling) fall back to Hex.line.
static func track_drag_steps(last: Vector2i, p: Vector2, last_dir: int, run_len: int, margin: float, lock_tol: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var u := Vector2.ZERO  # the drag's current direction (zero before the first step)
	var along := 0.0       # how far the cursor is ahead of last's centre along u
	if last_dir >= 0:
		var s := Hex.neighbor(last, last_dir)
		var axis := Hex.center(s) - Hex.center(last)
		u = axis.normalized()
		var rel := p - Hex.center(last)
		along = rel.dot(u)
		if run_len >= LOCK_RUN and absf(rel.cross(u)) <= lock_tol and along >= -0.5 * axis.length():
			if along > 0.5 * axis.length() and Hex.in_bounds(s):
				out.append(s)
			return out
	var c := Hex.from_pixel(p)
	if c == last or not Hex.in_bounds(c):
		return out
	var d_last := p.distance_to(Hex.center(last))
	var far := Hex.distance(last, c) == 2
	if Hex.distance(last, c) == 1 or far:
		var best := NO_CELL
		var best_score := INF
		for m in Hex.neighbors(last):
			if far and Hex.dir_between(m, c) < 0:
				continue  # two-cell jump: only the cells between last and c
			if along > -0.5 * Hex.TILE_W and (Hex.center(m) - Hex.center(last)).dot(u) < 0.0:
				continue  # no stepping back unless the cursor is clearly behind last (not a wobble)
			var score := p.distance_to(Hex.center(m))
			if score < best_score:
				best = m
				best_score = score
		if best == NO_CELL:
			return out
		if not far and p.distance_to(Hex.center(best)) + margin >= d_last:
			return out  # not clearly inside the next cell yet
		out.append(best)
		if far and best != c:
			out.append(c)
		return out
	var line := Hex.line(last, c)
	for i in range(1, line.size()):
		out.append(line[i])
	return out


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
	if redraw_target != null and not main.lines.has(redraw_target):
		set_tool(Tool.SELECT)  # the line was deleted meanwhile
	if add_stop_line != null and not main.lines.has(add_stop_line):
		set_tool(Tool.SELECT)
	var h := Hex.from_pixel(get_global_mouse_position())
	if dragging and tool == Tool.TRACK:
		# Also walks when the camera moves under a still mouse; the highlight stays on the last cell laid.
		_drag_track_to(get_global_mouse_position())
		h = _drag_last
	elif dragging and _brushes():
		# While brushing, the highlight follows what the brush would take (or stays on the
		# last cell taken while the cursor is between centres).
		var t := drag_target(get_global_mouse_position(), brush_radius())
		h = t if t != NO_CELL else _drag_last
	if h != hover:
		hover = h
		queue_redraw()
		if in_line_mode() or add_stop_line != null:
			_update_preview()
	var preview := tool != Tool.SELECT and Hex.in_bounds(hover)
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
		if tool == Tool.TRACK:
			_drag_track_to(get_global_mouse_position())
		else:
			_on_drag(drag_target(get_global_mouse_position(), brush_radius()))
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_1: toggle_tool(Tool.TRACK)
			KEY_2: toggle_tool(Tool.STATION)
			KEY_3: toggle_tool(Tool.LINE)
			KEY_4: toggle_tool(Tool.BULLDOZE)
			KEY_ENTER, KEY_KP_ENTER:
				if tool == Tool.LINE:
					finish_line()
			KEY_F: main.toggle_finances()
			KEY_SPACE: main.toggle_pause()
			KEY_ESCAPE:
				set_tool(Tool.SELECT)
				main.deselect()


## Right-click: the Line tool removes the last waypoint (none left: puts the tool away); other
## tools are put away; with no tool it closes the open panel, or (nothing selected) turns on Bulldoze.
func on_right_click() -> void:
	dragging = false
	flush_drag_cost()
	if add_stop_line != null:
		cancel_mode()
		return
	if tool == Tool.LINE:
		if line_cells.is_empty():
			set_tool(Tool.SELECT)
		else:
			line_cells.pop_back()
			main.sfx.play("close")
			_sync_mode()
			queue_redraw()
		return
	if tool != Tool.SELECT:
		set_tool(Tool.SELECT)
	elif main.hud.info_visible():
		main.deselect()
	else:
		set_tool(Tool.BULLDOZE)


func _on_press(c: Vector2i) -> void:
	if add_stop_line != null:
		_add_stop_click(c)
		return
	match tool:
		Tool.SELECT:
			main.select_at(get_global_mouse_position(), c)
		Tool.TRACK:
			if main.place_track(c):
				dragging = true
				_drag_last = c
				_drag_mouse = get_global_mouse_position()
				_drag_dir = -1
				_drag_run = 0
			else:
				flush_drag_cost()
		Tool.STATION:
			main.place_station(c)
		Tool.LINE:
			_line_click(c)
		Tool.BULLDOZE:
			dragging = true
			_drag_last = c
			main.bulldoze(c)


## Track drag: walk the mouse's world path from where the drag last was to `to` in small steps
## (input.drag_sample_step of a cell's centre-to-edge distance) and lay each cell it crosses
## (track_drag_steps), linked to the one before. A refused tile ends the drag.
func _drag_track_to(to: Vector2) -> void:
	var from := _drag_mouse
	if from == to:
		return
	_drag_mouse = to
	var half := Hex.TILE_W * 0.5
	var step := maxf(Config.num("input.drag_sample_step") * half, 1.0)
	var margin := Config.num("input.drag_switch_margin") * half
	var lock_tol := Config.num("input.drag_lock_tolerance") * half
	var n := maxi(1, ceili(from.distance_to(to) / step))
	for i in range(1, n + 1):
		for c in track_drag_steps(_drag_last, from.lerp(to, float(i) / n), _drag_dir, _drag_run, margin, lock_tol):
			var prev := _drag_last
			if not main.place_track(c, prev):
				dragging = false
				flush_drag_cost()
				return
			var d := Hex.dir_between(prev, c)
			_drag_run = _drag_run + 1 if d == _drag_dir else 1
			_drag_dir = d
			_drag_last = c


## A Bulldoze drag reached cell c (the brush target; NO_CELL between centres does nothing).
func _on_drag(c: Vector2i) -> void:
	if c == NO_CELL or c == _drag_last or not Hex.in_bounds(c):
		return
	if tool == Tool.BULLDOZE:
		_drag_last = c
		main.bulldoze(c)


# ---------------------------------------------------------------- lines

## Line tool click on c: add a stop (refused with a toast unless it is track connected to the
## last stop). A new line is created by its second stop; a redraw finishes (without adding c)
## when c is stop 1 again and there are 2+ stops.
func _line_click(c: Vector2i) -> void:
	if not Hex.in_bounds(c):
		return
	if not main.network.has(c):
		main.hud.toast("Waypoints must be on track.")
		main.sfx.play("error")
		return
	if redraw_target != null and line_cells.size() >= 2 and c == line_cells[0]:
		finish_line()
		return
	if not line_cells.is_empty() and c == line_cells.back():
		return
	if not line_cells.is_empty() and main.network.find_path(line_cells.back(), c).is_empty():
		main.hud.toast("That track isn't connected to the last waypoint.")
		main.sfx.play("error")
		return
	line_cells.append(c)
	if redraw_target == null and line_cells.size() >= 2:
		finish_line()  # a new line is made by its second click
		return
	main.sfx.play("select")
	_sync_mode()
	queue_redraw()


## Finish the picked stops (needs 2+; the line loops back to stop 1): create the line and open
## its panel, or (redraw mode) replace the stops of redraw_target. Leaves the Line tool.
func finish_line() -> void:
	if tool != Tool.LINE:
		return
	if line_cells.size() < 2:
		main.hud.toast("A line needs at least 2 stops.")
		main.sfx.play("error")
		return
	if redraw_target != null:
		var target := redraw_target
		if not main.redraw_line(target, line_cells.duplicate()):
			return  # Main said why
		set_tool(Tool.SELECT)
		main.select_line(target)
		return
	var line: TrainLine = main.create_line(line_cells.duplicate())
	if line == null:
		# Main said why; keep the first stop so another second click can be tried.
		line_cells.resize(1)
		_sync_mode()
		queue_redraw()
		return
	set_tool(Tool.SELECT)
	main.hud.toast("Buy a train to run this line", 4.0)


# ---------------------------------------------------------------- overlay

func _hover_valid() -> bool:
	match tool:
		Tool.TRACK: return main.network.has(hover) or main.world.can_hold_track(hover)
		Tool.STATION: return not main.stations.has(hover) and (main.network.has(hover) or main.world.can_hold_track(hover))
		Tool.LINE:
			if not main.network.has(hover):
				return false
			return line_cells.is_empty() or hover == line_cells.back() \
				or not main.network.find_path(line_cells.back(), hover).is_empty()
		Tool.BULLDOZE: return main.network.has(hover) or main.stations.has(hover)
	return true


## The town under the cursor while no tool is active (its tiles glow, see _draw_town_glow).
func _hover_town() -> Town:
	if tool != Tool.SELECT or not Hex.in_bounds(hover):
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
	if not Hex.in_bounds(hover):
		return
	var center := Hex.center(hover)
	if tool == Tool.SELECT:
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
				var ext: Station = main.station_extend_target(hover)
				var town: Town = ext.town if ext else main.world.town_near(hover)
				if town:
					for tc in town.tiles:
						draw_polyline(_closed(Hex.corners(Hex.center(tc), 0.9)), Color(0.4, 0.9, 1.0), 3.0)
				if ext:
					text = "Extending " + text
					for tc in ext.tiles:
						draw_polyline(_closed(Hex.corners(Hex.center(tc), 0.86)), Color(1.0, 0.9, 0.35), 4.0)
		Tool.LINE:
			if valid:
				if redraw_target == null:
					text = "First stop" if line_cells.is_empty() else ("" if hover == line_cells[0] else "Create line")
				elif line_cells.size() >= 2 and hover == line_cells[0]:
					text = "Finish (loops back to stop 1)"
				else:
					text = "Add stop %d" % (line_cells.size() + 1)
			else:
				text = "Needs track" if not main.network.has(hover) else "Not connected"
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
	if main.network.has(c):
		for t in main.trains:
			if t.cell == c or t.next_cell == c:
				return "A train is on this track"
		return "Remove track +%s" % GameData.format_money(main._refund_of("costs.track"))
	var clear: int = main.clear_cost(c)
	if clear > 0:
		return "Clear %s -%s" % ["forest" if main.world.terrain_at(c) == GameData.Terrain.FOREST else "jungle", GameData.format_money(clear)]
	return ""


func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	pts.append(pts[0])
	return pts

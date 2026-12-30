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
## Dragging Bulldoze walks the same mouse path and bulldozes every cell it crosses (a refusal
## doesn't end the drag; a confirm question does).
## Line tool (create mode): click the first stop, then the second: the line is created at once
## (Main.create_line, it loops back to stop 1); more stops are added from the Line panel.
## Right-click removes the picked first stop (none: puts the tool away).
## Redraw (begin_redraw, from the Line panel): the Line tool for an existing line (redraw_target):
## click any number of stops, then Enter, Done or stop 1 again (2+ stops) calls Main.redraw_line.
## Right-click otherwise: puts a tool away; with no tool, closes an open panel, or else turns on
## Bulldoze.
## Station outlines: while a station's or town's panel is open (StationPanel), or the Station tool
## hovers a tile that would join a station (Main.station_extend_target), every tile of that station
## is outlined, even tiles that don't touch. highlight_town (the year-start choice card clicked, set
## by Main) glows like a hovered town, also while input is locked.
## Extension arrows (v0.2.9): while a station's or town's panel is open (no tool or the Station tool),
## a pulsing yellow arrow sits on every tile the station can be extended to (extend_targets:
## Main.station_extend_target is that station, track allowed), pointing away from the nearest station
## or town tile, with big "EXTEND STATION" text; for a town without a station the same arrows (where
## Main.station_town_at is the town) read "BUILD STATION". Dashed connectors run from the station's
## label tile to each of its other tiles (also on the Station tool's hover), so tiles that don't touch
## read as one station. With no tool, hovering an arrow shows its cost and clicking it builds there
## (Main.place_station).
## Add-stop hint: with no tool, resting the mouse on the SELECTED line (LineOverlay.nearest_line_point)
## for ui.add_stop_hint_delay s fades in a "+" in the line's colour; holding the button on it for
## ui.add_stop_hold_seconds (a ring fills) places a stop there in that leg (Main.add_waypoint);
## a shorter click selects like any click there.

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
## The town of the year-start choice card last clicked (Main.focus_choice): it pulses and is ringed
## like a hovered town until the choice ends (null = none).
var highlight_town: Town:
	set(v):
		highlight_town = v
		queue_redraw()
## The town that will need the clicked upgrade card's product (Main.focus_choice): ringed in the
## contract colour (BUYER_GLOW) until the choice ends (null = none).
var highlight_buyer: Town:
	set(v):
		highlight_buyer = v
		queue_redraw()
## Fill / ring colour of highlight_buyer (ChoicePanel.CONTRACT_COLOR).
const BUYER_GLOW := Color(1.0, 0.45, 0.3)
## Outline colour of every tile of the selected or joined station.
const STATION_OUTLINE := Color(1.0, 0.9, 0.35)

var _redraw_paused := false
## extend_targets cache: {cell: the station/town tile its arrow points away from}, and its key.
var _ext_targets := {}
var _ext_key := ""
var _drag_last := NO_CELL
var _drag_mouse := Vector2.ZERO  # world position the track drag walked up to
var _drag_dir := -1               # direction of the track drag's last step (-1: none yet)
var _drag_run := 0                # steps in a row taken in _drag_dir (direction lock, see track_drag_steps)
## Steps the same way before a track drag locks onto that straight line.
const LOCK_RUN := 2
var ghost: BuildGhost
var _preview_key := ""
## Add-stop hint state (see _update_add_stop_hint): the line under the mouse, how long (real s)
## it has stayed there, the hint's opacity 0..1, and where / which leg it points at.
var _hint_line: TrainLine
var _hint_hold := 0.0
var _hint_alpha := 0.0
var _hint_point := Vector2.ZERO
var _hint_leg := -1
var _hint_cell := Vector2i.ZERO   # the track cell under the snap point (where a hold places the stop)
## The hint's mouse icon (Icons8, black outline: drawn on a small white rounded backing).
const HINT_CLICK_ICON := preload("res://assets/icons/icons8/icons8_left_click.png")
var _hint_icon_box: StyleBoxFlat
## The hint's "+" circle radius and click radius (world px).
const HINT_RADIUS := 15.0
const HINT_CLICK_RADIUS := 26.0
## Hold on the "+" (ui.add_stop_hold_seconds): whether the button is held on it, for how long (real
## s) and where the press was (a hold released early is a plain click there).
var _holding := false
var _hold_time := 0.0
var _hold_press_pos := Vector2.ZERO
var _hold_press_cell := Vector2i.ZERO
## Last add-stop hint query (_hint_query): where, for which line, its result and its age (real s).
const HINT_REQUERY_SECONDS := 0.1
var _hint_query_pos := Vector2(INF, INF)
var _hint_query_line: TrainLine
var _hint_query_result := {}
var _hint_query_age := 0.0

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


## Track (and Bulldoze) drag, one sample: the cells to lay (in order, each a neighbour of the one before,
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


## Whether the active tool drags along the mouse path (track_drag_steps).
func _walks() -> bool:
	return tool == Tool.TRACK or tool == Tool.BULLDOZE


func _process(delta: float) -> void:
	if highlight_town != null or highlight_buyer != null or not _panel_station_tiles().is_empty() \
			or not extend_targets().is_empty():
		queue_redraw()  # the town glow and the extension arrows pulse; the station's tiles may change
	if main.input_locked():
		_lock_input()
		return
	_update_add_stop_hint(delta)
	if redraw_target != null and not main.lines.has(redraw_target):
		set_tool(Tool.SELECT)  # the line was deleted meanwhile
	if add_stop_line != null and not main.lines.has(add_stop_line):
		set_tool(Tool.SELECT)
	var h := Hex.from_pixel(get_global_mouse_position())
	if dragging and _walks():
		# Also walks when the camera moves under a still mouse; the highlight stays on the walker's last cell.
		_drag_walk_to(get_global_mouse_position())
		h = _drag_last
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


## A showcase runs (Main.input_locked): drop any hold, drag, add-stop hint, hover highlight and
## build preview, so nothing on the map reacts until it ends.
func _lock_input() -> void:
	if _holding:
		_cancel_hold()
	if dragging:
		dragging = false
		flush_drag_cost()
	if _hint_line != null or _hint_alpha > 0.0:
		_hint_line = null
		_hint_alpha = 0.0
		_hint_hold = 0.0
		queue_redraw()
	if Hex.in_bounds(hover):
		hover = Vector2i(-1, -1)  # out of bounds: no highlight, town glow or tool text
		queue_redraw()
	if ghost.visible:
		ghost.update_for(Tool.SELECT, hover, false)
		queue_redraw()


## Tab cycles the game speed. Handled here, before the GUI, so it never moves keyboard focus
## between HUD buttons (ui_focus_next) even when a button has focus. Swallowed (no speed change)
## while a showcase runs (Main.input_locked).
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_TAB:
		get_viewport().set_input_as_handled()
		if not main.input_locked():
			main.cycle_speed()


func _unhandled_input(event: InputEvent) -> void:
	if main.input_locked():
		return  # a showcase runs: no clicks, drags or hotkeys on the map (Hud's InputBlocker skips banners)
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_on_press(Hex.from_pixel(get_global_mouse_position()))
			else:
				dragging = false
				flush_drag_cost()
				_on_release()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			on_right_click()
	elif event is InputEventMouseMotion and dragging and _walks():
		_drag_walk_to(get_global_mouse_position())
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
			if extend_targets().has(c):
				_build_from_arrow(c)
				return
			if _hint_pressed(c):
				return  # selects on release if the hold doesn't finish (_on_release)
			main.select_at(get_global_mouse_position(), c)
		Tool.TRACK:
			if main.place_track(c):
				_start_walk(c)
			else:
				flush_drag_cost()
		Tool.STATION:
			main.place_station(c)
		Tool.LINE:
			_line_click(c)
		Tool.BULLDOZE:
			_start_walk(c)
			main.bulldoze(c)  # a confirm question clears `dragging` (Main.bulldoze)


## A Track or Bulldoze drag starts on cell c.
func _start_walk(c: Vector2i) -> void:
	dragging = true
	_drag_last = c
	_drag_mouse = get_global_mouse_position()
	_drag_dir = -1
	_drag_run = 0


## Track / Bulldoze drag: walk the mouse's world path from where the drag last was to `to` in small
## steps (input.drag_sample_step of a cell's centre-to-edge distance) and act on each cell it
## crosses (track_drag_steps). Track lays each cell linked to the one before; a refused tile ends
## the drag. Bulldoze removes each cell (no linking); refusals don't end it, a confirm question does.
func _drag_walk_to(to: Vector2) -> void:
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
			if tool == Tool.TRACK:
				if not main.place_track(c, prev):
					dragging = false
					flush_drag_cost()
					return
			var d := Hex.dir_between(prev, c)
			_drag_run = _drag_run + 1 if d == _drag_dir else 1
			_drag_dir = d
			_drag_last = c
			if tool == Tool.BULLDOZE:
				main.bulldoze(c)
				if not dragging:
					return  # a confirm question opened


# ---------------------------------------------------------------- add-stop hint

## Real-time update of the "+ Add stop" hint: shown only for the SELECTED line, with no tool and no
## line/add-stop mode, when the mouse isn't over the UI, a station or a train. The mouse must stay
## within ui.add_stop_hint_snap of a tile from that line for ui.add_stop_hint_delay s, then the hint
## fades in over ui.add_stop_hint_fade s, following the snap point; it fades out when the mouse
## leaves. While the button is held on the "+" (_holding) the hint stays put and the hold ring fills
## over ui.add_stop_hold_seconds; full starts the add-stop pick, leaving the "+" cancels.
func _update_add_stop_hint(delta: float) -> void:
	if _holding:
		_update_hold(delta)
		return
	var found := {}
	var sel: TrainLine = main.selected_line
	if sel != null and tool == Tool.SELECT and add_stop_line == null and main.setup_line == null \
			and not dragging and get_viewport().gui_get_hovered_control() == null:
		var pos := get_global_mouse_position()
		var c := Hex.from_pixel(pos)
		if not main.stations.has(c) and not _train_near(pos):
			found = _hint_query(pos, sel, delta)
	var fade := maxf(Config.num("ui.add_stop_hint_fade"), 0.01)
	var before := [_hint_alpha, _hint_point]
	if found.is_empty() or not main.lines.has(found["line"]):
		_hint_hold = 0.0
		_hint_alpha = maxf(0.0, _hint_alpha - delta / fade)
		if _hint_alpha <= 0.0:
			_hint_line = null
	else:
		if found["line"] != _hint_line:
			_hint_line = found["line"]
			_hint_hold = 0.0
			_hint_alpha = 0.0
		_hint_hold += delta
		_hint_point = found["point"]
		_hint_leg = int(found["leg"])
		_hint_cell = found["cell"]
		if _hint_hold >= Config.num("ui.add_stop_hint_delay"):
			_hint_alpha = minf(1.0, _hint_alpha + delta / fade)
	if before != [_hint_alpha, _hint_point]:
		queue_redraw()


## LineOverlay.nearest_line_point for the hint, re-run only when the mouse's world position or the
## selected line changed since the last query, or every HINT_REQUERY_SECONDS otherwise (the line
## may have been redrawn under a still mouse); else the last result is reused.
func _hint_query(pos: Vector2, sel: TrainLine, delta: float) -> Dictionary:
	_hint_query_age += delta
	if pos != _hint_query_pos or sel != _hint_query_line or _hint_query_age >= HINT_REQUERY_SECONDS:
		var snap := Config.num("ui.add_stop_hint_snap") * Hex.TILE_W * 0.5
		_hint_query_result = main.overlay.nearest_line_point(pos, snap, sel)
		_hint_query_pos = pos
		_hint_query_line = sel
		_hint_query_age = 0.0
	return _hint_query_result


## Whether a train is within select_at's pick distance of world point pos.
func _train_near(pos: Vector2) -> bool:
	for t in main.trains:
		if t.position.distance_to(pos + Vector2(0, 14)) < 45.0:
			return true
	return false


## Whether the hint is shown (mostly faded in) under the mouse.
func add_stop_hint_visible() -> bool:
	return _hint_line != null and _hint_alpha > 0.5


## A no-tool press: when it hits the shown "+", start holding (the ring fills in _update_hold) and
## remember the press so a short click can still select on release. True if a hold started.
func _hint_pressed(c: Vector2i) -> bool:
	if not add_stop_hint_visible() or not main.lines.has(_hint_line):
		return false
	if get_global_mouse_position().distance_to(_hint_point) > HINT_CLICK_RADIUS:
		return false
	_holding = true
	_hold_time = 0.0
	_hold_press_pos = get_global_mouse_position()
	_hold_press_cell = c
	queue_redraw()
	return true


## The hold on the "+" (real time): fills the ring; full = place a stop right there: Main.add_waypoint
## on the snapped track cell, inserted after the hinted leg's first stop (leg + 1; the last leg
## appends at the end). The line stays selected; a refusal is toasted by Main. The mouse leaving the
## "+", the line going away or another mode starting cancels the hold (and the click that started it).
func _update_hold(delta: float) -> void:
	var line := _hint_line
	if line == null or not main.lines.has(line) or tool != Tool.SELECT or add_stop_line != null \
			or get_global_mouse_position().distance_to(_hint_point) > HINT_CLICK_RADIUS:
		_cancel_hold()
		return
	_hold_time += delta
	queue_redraw()
	if _hold_time < maxf(Config.num("ui.add_stop_hold_seconds"), 0.01):
		return
	var at := clampi(_hint_leg + 1, 0, line.waypoints.size())
	var cell := _hint_cell
	_cancel_hold()
	_hint_line = null
	_hint_alpha = 0.0
	_hint_hold = 0.0
	_hint_query_pos = Vector2(INF, INF)  # query again next frame (the line just changed)
	main.select_line(line)
	main.add_waypoint(line, at, cell)


## End the hold (finished or abandoned): the coming release then does nothing.
func _cancel_hold() -> void:
	_holding = false
	_hold_time = 0.0
	queue_redraw()


## Left button released. A hold released before the ring filled was a plain click: it selects
## (and cycles) like any no-tool click on that spot.
func _on_release() -> void:
	if _holding:
		_cancel_hold()
		main.select_at(_hold_press_pos, _hold_press_cell)


## The hint: a "+" circle in the line's colour on the snap point, and above it a left-click mouse
## icon (on a white rounded backing) beside "Hold to add stop"; all fade with the hint.
func _draw_add_stop_hint() -> void:
	if _hint_line == null or _hint_alpha <= 0.0:
		return
	var a := _hint_alpha
	var col := Color(_hint_line.color, a)
	draw_circle(_hint_point, HINT_RADIUS + 2.5, Color(0, 0, 0, 0.6 * a))
	draw_circle(_hint_point, HINT_RADIUS, col)
	var arm := HINT_RADIUS * 0.55
	var white := Color(1, 1, 1, a)
	draw_line(_hint_point - Vector2(arm, 0), _hint_point + Vector2(arm, 0), white, 3.5)
	draw_line(_hint_point - Vector2(0, arm), _hint_point + Vector2(0, arm), white, 3.5)
	if _holding:
		# Hold ring: fills clockwise from the top over ui.add_stop_hold_seconds.
		var k := clampf(_hold_time / maxf(Config.num("ui.add_stop_hold_seconds"), 0.01), 0.0, 1.0)
		var r := HINT_RADIUS + 7.0
		draw_arc(_hint_point, r, 0.0, TAU, 40, Color(0, 0, 0, 0.55 * a), 6.0, true)
		if k > 0.0:
			draw_arc(_hint_point, r, -PI * 0.5, -PI * 0.5 + TAU * k, maxi(4, int(40 * k)), white, 4.0, true)
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(14)
	var text := "Hold to add stop"
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var icon := HINT_RADIUS * 2.0           # icon square ~ the "+" diameter
	var pad := 3.0
	var gap := 6.0
	var row_w := icon + pad * 2.0 + gap + w
	var bottom := _hint_point.y - HINT_RADIUS - 10.0
	var box := Rect2(Vector2(_hint_point.x - row_w * 0.5, bottom - icon - pad * 2.0), Vector2(icon + pad * 2.0, icon + pad * 2.0))
	if _hint_icon_box == null:
		_hint_icon_box = StyleBoxFlat.new()
		_hint_icon_box.set_corner_radius_all(6)
	_hint_icon_box.bg_color = Color(1, 1, 1, 0.92 * a)
	draw_style_box(_hint_icon_box, box)
	draw_texture_rect(HINT_CLICK_ICON, Rect2(box.position + Vector2(pad, pad), Vector2(icon, icon)), false, Color(1, 1, 1, a))
	var pos := Vector2(box.end.x + gap, box.get_center().y + fs * 0.35)
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, a))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, white)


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
	if not Config.value("line.start_with_train"):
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
func _draw_town_glow(town: Town, tint := Color(1.0, 0.92, 0.55)) -> void:
	var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.006)
	var fill := Color(tint.lightened(0.1), lerpf(0.10, 0.28, pulse))
	var ring := Color(tint, lerpf(0.7, 1.0, pulse))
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


## The tiles to outline for the open info panel: a StationPanel's station, or for a town's panel
## every tile of the town's station(s). Empty when no such panel shows.
func _panel_station_tiles() -> Array:
	if main.hud == null:
		return []
	var p = main.hud.info_content
	if not (p is StationPanel):
		return []
	var st = p.station
	if st != null and is_instance_valid(st):
		return st.tiles
	if p.town == null:
		return []
	var out: Array = []
	for s in main.station_list():
		if s.town == p.town:
			out.append_array(s.tiles)
	return out


## The station whose extension arrows show: the open StationPanel's station, or its town's station.
## Null when no such panel shows (or the town has none yet: see _panel_town_without_station).
func _panel_station() -> Station:
	if main.hud == null:
		return null
	var p = main.hud.info_content
	if not (p is StationPanel):
		return null
	var st = p.station
	if st != null and is_instance_valid(st):
		return st
	if p.town == null:
		return null
	for s in main.station_list():
		if s.town == p.town:
			return s
	return null


## The open StationPanel's town when it has no station yet (its arrows read BUILD STATION), else null.
func _panel_town_without_station() -> Town:
	if main.hud == null:
		return null
	var p = main.hud.info_content
	if not (p is StationPanel) or p.town == null or (p.station != null and is_instance_valid(p.station)):
		return null
	return p.town if _panel_station() == null else null


## Every tile the selected station could be extended to (or, for a selected town without a station,
## built on), {cell: the neighbouring station or town tile its arrow points away from}. Empty when no
## StationPanel shows, with a tool other than Station, or while input is locked. Cached until the
## selection, the stations, the track or any town's tiles / level change (a level-up builds houses).
func extend_targets() -> Dictionary:
	if main.hud == null or main.input_locked() or (tool != Tool.SELECT and tool != Tool.STATION) \
			or main.setup_line != null:
		return {}
	var st := _panel_station()
	var town: Town = st.town if st != null else _panel_town_without_station()
	if st == null and town == null:
		return {}
	# Town state too: a level-up adds houses (town tiles), which moves the ring of free tiles and what
	# station_town_at / can_hold_track answer, for this town and any town near the station.
	var town_tiles := 0
	var town_levels := 0
	for t in main.world.towns:
		town_tiles += t.tiles.size()
		town_levels += t.level
	var key := "%d|%d|%d|%d|%d|%d|%d|%d" % [st.get_instance_id() if st else 0, town.get_instance_id() if town else 0,
		main.stations.size(), main.network.tile_count(), Station.tiles_stamp, main.world.towns.size(), town_tiles, town_levels]
	if key == _ext_key:
		return _ext_targets
	_ext_key = key
	_ext_targets = {}
	var cand := {}
	if town != null:
		for tc in town.tiles:
			for n in Hex.neighbors(tc):
				cand[n] = true
	if st != null:
		for tc in st.tiles:
			for n in Hex.neighbors(tc):
				cand[n] = true
	for c in cand:
		if not Hex.in_bounds(c) or main.stations.has(c) or main.world.town_at.has(c):
			continue
		if not (main.network.has(c) or main.world.can_hold_track(c)):
			continue
		if st != null:
			if main.station_extend_target(c) != st:
				continue
		elif main.station_town_at(c) != town:
			continue
		_ext_targets[c] = _arrow_origin(c, st, town)
	return _ext_targets


## The tile c's arrow points away from: a neighbouring tile of the station, else of the town, else
## the nearest station tile.
func _arrow_origin(c: Vector2i, st: Station, town: Town) -> Vector2i:
	for n in Hex.neighbors(c):
		if st != null and st.tiles.has(n):
			return n
	for n in Hex.neighbors(c):
		if town != null and main.world.town_at.get(n) == town:
			return n
	if st != null:
		return st.nearest_tile(c)
	return town.center if town != null else c


## A click on an extension arrow: build the station tile there (Main.place_station: same checks and
## cost as the Station tool). A town that had no station shows its new station's panel.
func _build_from_arrow(c: Vector2i) -> void:
	var had_station := _panel_station() != null
	var st = main.place_station(c)
	if st != null and not had_station:
		main.select_station_or_town(st.town, st)
	queue_redraw()


## Dashed connectors from the station's label tile to each of its other tiles.
func _draw_connectors(st: Station, col: Color) -> void:
	if st == null or not is_instance_valid(st) or st.tiles.size() < 2:
		return
	var from := Hex.center(st.label_tile())
	for tc in st.tiles:
		if tc != st.label_tile():
			draw_dashed_line(from, Hex.center(tc), col, 4.0, 14.0)
			draw_circle(Hex.center(tc), 6.0, col)
	draw_circle(from, 8.0, col)


## The pulsing extension arrows, the connectors and the big EXTEND / BUILD STATION text.
func _draw_extend() -> void:
	var targets := extend_targets()
	var st := _panel_station()
	var period := maxf(0.1, Config.num("ui.extend_arrow_pulse_seconds"))
	var k := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.001 / period * TAU)
	if st != null and (tool == Tool.SELECT or tool == Tool.STATION):
		_draw_connectors(st, Color(STATION_OUTLINE, lerpf(0.55, 0.9, k)))
	if targets.is_empty():
		return
	var size := Config.num("ui.extend_arrow_size")
	var col := STATION_OUTLINE.lightened(lerpf(0.0, 0.35, k))  # solid; the pulse moves and brightens it
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for c in targets:
		var p := Hex.center(c)
		lo = lo.min(p)
		hi = hi.max(p)
		var d := (p - Hex.center(targets[c])).normalized()
		if d == Vector2.ZERO:
			d = Vector2.UP
		var tip := p + d * (size * 0.55 + k * size * 0.2)
		var side := d.orthogonal() * size * 0.45
		var back := tip - d * size * 0.6
		draw_polyline(_closed(Hex.corners(p, 0.8)), Color(STATION_OUTLINE, 0.35), 2.0)
		draw_line(p - d * size * 0.55 + d * k * size * 0.2, back, Color(0, 0, 0, 0.7), 9.0)
		draw_colored_polygon(PackedVector2Array([tip + d * 2.5, back + side * 1.2 - d * 1.5, back - side * 1.2 - d * 1.5]), Color(0, 0, 0, 0.7))
		draw_line(p - d * size * 0.55 + d * k * size * 0.2, back, col, 6.0)
		draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]), col)
	# Big text under the arrows (the town label sits above the town), scaled like the town labels.
	var text := "EXTEND STATION" if st != null else "BUILD STATION"
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(26)
	var zs := clampf(0.8 / main.camera.zoom.x, 1.0, 4.0) if main.camera else 1.0
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var at := Vector2((lo.x + hi.x) * 0.5, hi.y + Hex.ROW_H * 0.9)
	draw_set_transform(at, 0.0, Vector2.ONE * zs)
	draw_string_outline(font, Vector2(-w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 8, Color.BLACK)
	draw_string(font, Vector2(-w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, STATION_OUTLINE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Outline each tile of a station (they need not touch).
func _draw_station_tiles(tiles: Array, col: Color, width := 4.0, k := 0.86) -> void:
	for tc in tiles:
		draw_polyline(_closed(Hex.corners(Hex.center(tc), k)), col, width)


func _draw() -> void:
	var font := ThemeDB.fallback_font
	if highlight_town != null and is_instance_valid(highlight_town):
		_draw_town_glow(highlight_town)
	if highlight_buyer != null and is_instance_valid(highlight_buyer):
		_draw_town_glow(highlight_buyer, BUYER_GLOW)
	var glow := _hover_town()
	if glow and glow != highlight_town and glow != highlight_buyer:
		_draw_town_glow(glow)
	var panel_tiles := _panel_station_tiles()
	if not panel_tiles.is_empty():
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.004)
		_draw_station_tiles(panel_tiles, Color(STATION_OUTLINE, lerpf(0.65, 1.0, pulse)))
	_draw_extend()
	_draw_add_stop_hint()
	if not Hex.in_bounds(hover):
		return
	var center := Hex.center(hover)
	if tool == Tool.SELECT:
		var targets := extend_targets()
		if targets.has(hover):
			# An extension arrow: its cost; a click builds the station tile here.
			var ok: bool = main.economy.money >= main.station_cost(hover)
			var hc := Color(0.3, 1.0, 0.4) if ok else Color(1.0, 0.3, 0.3)
			draw_colored_polygon(Hex.corners(center, 0.94), Color(hc, 0.22))
			draw_polyline(_closed(Hex.corners(center, 0.94)), hc, 3.0)
			var t := ("Extend station " if _panel_station() != null else "Build station ") + station_cost_text(hover)
			var p := center + Vector2(-60, -52)
			draw_string_outline(font, p, t, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(22), 6, Color.BLACK)
			draw_string(font, p, t, HORIZONTAL_ALIGNMENT_LEFT, -1, UiKit.size(22), Color.WHITE)
			return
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
					# Every tile of the station it joins (a town station's tiles need not touch),
					# with connectors to the new tile.
					_draw_station_tiles(ext.tiles, STATION_OUTLINE)
					_draw_connectors(ext, Color(STATION_OUTLINE, 0.8))
					draw_dashed_line(Hex.center(ext.label_tile()), center, Color(0.3, 1.0, 0.4, 0.9), 4.0, 14.0)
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
		return "Remove track +%s" % GameData.format_money(main.track_refund(c))
	var clear: int = main.clear_cost(c)
	if clear > 0:
		return "Clear %s -%s" % ["forest" if main.world.terrain_at(c) == GameData.Terrain.FOREST else "jungle", GameData.format_money(clear)]
	return ""


func _closed(pts: PackedVector2Array) -> PackedVector2Array:
	pts.append(pts[0])
	return pts

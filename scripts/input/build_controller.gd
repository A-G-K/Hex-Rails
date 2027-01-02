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
## Line tool (create and redraw mode, v0.2.10: continuous): each click adds a routing point
## (Main.line_point_for: a track tile, a platform, or a station building = one of its platforms)
## until the first or the last point is clicked again (2+ points; v0.2.11 _is_last_point: the last
## point's tile, the same platform or its station's building), Enter, or the mode hint's Confirm (shown from
## 2 points) finishes: Main.create_line (it loops back to point 1) or, in redraw mode (begin_redraw,
## redraw_target), Main.redraw_line. Right-click also finishes with 2+ points (1: removes it; none:
## puts the tool away); Backspace undoes the last point (undo_point). With 2+ points a small
## "Right-click to finish" tag follows the mouse (_draw_finish_tag; hidden over screen UI).
## Preview (follow-up 5): one LinePreview (`preview`) shows exactly the resulting line for the Line
## tool, Redraw (the line's colour, its old route hidden) and "+ Add stop" (the hovered point inserted
## at the pending index): legs from Main.preview_legs, the legs touching the hovered point dotted,
## the straight dotted tail to the mouse off track, and the stretch tick. _update_projection only
## picks the mode's waypoints, insert index and colour.
## New lines (follow-up 5): toggle_tool refuses the Line tool while Main.new_line_problem() isn't ""
## (toast + error sound); begin_redraw and "+ Add stop" are not affected.
## Right-click otherwise: puts a tool away; with no tool, closes an open panel, or else turns on
## Bulldoze.
## Station outlines: while a station's or town's panel is open (StationPanel), the station's building
## and platforms (or every station of the town) are outlined. highlight_town (the year-start choice
## card clicked, set by Main) glows like a hovered town, also while input is locked.
## Platform arrows (v0.2.10): while a station's panel is open (no tool or the Station tool), a pulsing
## yellow arrow sits on every tile a platform can go (Main.platform_targets), pointing away from the
## neighbouring building or platform, with big "ADD PLATFORM" text. Dashed connectors run from the
## building to each platform. Hovering an arrow shows its cost (Main.platform_cost); clicking it adds
## the platform (Main.place_platform). The Station tool places a building where Main.station_problem
## is "" (else the hover says why).
## Platform hints (v0.2.11, _draw_platform_hints): while a station has no platform, the selected one
## (its arrows showing) gets a pulsing pill above its building with the left-click icon and "Click a
## yellow arrow to build a platform" (ui.platform_hint_pulse_seconds); every other one a small red
## "No platform" pill. Each arrow carries a small left-click icon at its tail.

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
## The line preview (Line tool, Redraw, "+ Add stop"): see _update_projection.
var preview: LinePreview

const CREATE_HINT := "Click stations or track to pick the line's routing points"
const CREATE_HINT_2 := "Keep clicking to add points · Backspace to undo"
const CREATE_HINT_3 := "Add more points · right-click, point 1, the last point again or Confirm to finish · Backspace to undo"
## The "Right-click to finish" tag that follows the mouse once 2+ points are picked: its text,
## design font size and offset below-right of the cursor (screen px).
const FINISH_TAG := "Right-click to finish"
const FINISH_TAG_FONT := 15
const FINISH_TAG_OFFSET := Vector2(18, 22)
var _tag_box: StyleBoxFlat
var _tag_shown := false
## Platform hints (v0.2.11): the left-click icon on the "build a platform" pill and on each ADD
## PLATFORM arrow (kept in a const: a texture loaded inside _draw would be freed).
const LEFT_CLICK_ICON := preload("res://assets/icons/icons8/icons8_left_click.png")
const PLATFORM_HINT := "Click a yellow arrow to build a platform"
const NO_PLATFORM_TEXT := "No platform"
const NO_PLATFORM_COLOR := Color(1.0, 0.3, 0.25)
var _hint_box: StyleBoxFlat
var _warn_box: StyleBoxFlat


func _ready() -> void:
	z_index = 3
	ghost = BuildGhost.new()
	ghost.main = main
	add_child(ghost)
	preview = LinePreview.new(main)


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
## already the active tool. Turning on the Line tool for a new line is refused while
## Main.new_line_problem() says why (e.g. no money for its first train): toast, error sound, and the
## tool stays as it was. (begin_redraw calls set_tool directly, so Redraw is never blocked.)
func toggle_tool(t: int) -> void:
	if t == Tool.LINE and tool != Tool.LINE:
		var why: String = main.new_line_problem()
		if why != "":
			main.hud.toast(why)
			main.sfx.play("error")
			main.hud.set_tool(tool)  # re-light the real tool (the toolbar button toggled itself)
			return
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
	var line := add_stop_line
	var at := _add_index(line)
	var p: Vector2i = main.line_point_for(c, line.waypoints[at - 1] if at > 0 and at <= line.waypoints.size() else NO_CELL)
	if p == NO_CELL:
		main.hud.toast(_no_point_reason(c))
		main.sfx.play("error")
		return
	if main.add_waypoint(line, at, p):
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
		# Confirm shows only once 2+ points are picked (a line needs 2).
		var done := Callable(self, "finish_line") if line_cells.size() >= 2 else Callable()
		if redraw_target != null:
			main.hud.show_mode_hint("Redraw %s: click its routing points · right-click, point 1, the last point again or Confirm to finish · Backspace to undo" % redraw_target.title(), cancel_mode, done)
		else:
			var text := CREATE_HINT
			if line_cells.size() == 1:
				text = CREATE_HINT_2
			elif line_cells.size() >= 2:
				text = CREATE_HINT_3
			main.hud.show_mode_hint(text, cancel_mode, done)
	else:
		main.hud.hide_mode_hint()
	_update_preview()


## Rebuild the line preview (forced): see _update_projection.
func _update_preview() -> void:
	_update_projection(true)


## The mode logic of the line preview; LinePreview does the rest. Line tool (white) and Redraw (the
## line's colour; its old route stays hidden) preview line_cells with the hovered point appended;
## "+ Add stop" previews the line's waypoints with it inserted at _add_index. Anything else (or input
## locked) clears it. Called every frame in those modes (cheap: LinePreview caches) and forced when
## the points change.
func _update_projection(force := false) -> void:
	if preview == null:
		return
	if main.input_locked():
		preview.clear()
	elif tool == Tool.LINE:
		var col := Color(1, 1, 1, 0.9)
		if redraw_target != null:
			col = Color(redraw_target.color.lightened(0.3), 0.95)
		preview.update(line_cells, line_cells.size(), hover, col, true, force)
	elif add_stop_line != null:
		preview.update(add_stop_line.waypoints, _add_index(add_stop_line), hover,
			Color(add_stop_line.color.lightened(0.3), 0.95), false, force)
	else:
		preview.clear()


## Why a Line-tool click on c gives no routing point (Main.line_point_for was (-1, -1)).
func _no_point_reason(c: Vector2i) -> String:
	var st = main.station_buildings.get(c)
	if st != null:
		return "Add a platform to %s first." % st.display_name
	return "Routing points must be on track or a station."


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


func _process(_delta: float) -> void:
	if highlight_town != null or highlight_buyer != null or not _panel_station_tiles().is_empty() \
			or not extend_targets().is_empty() or not _no_platform_stations().is_empty():
		queue_redraw()  # the town glow, the extension arrows and platform hints pulse; the station's tiles may change
	if main.input_locked():
		_lock_input()
		return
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
			_update_projection()  # LinePreview recomputes the legs for the new hovered cell
	elif in_line_mode():
		_update_projection()  # the straight projection follows the mouse within a cell
	# The "Right-click to finish" tag follows the mouse (redrawn every frame while shown).
	var tag := in_line_mode() and line_cells.size() >= 2 and not _over_screen_ui()
	if tag or tag != _tag_shown:
		_tag_shown = tag
		queue_redraw()
	var show_ghost := tool != Tool.SELECT and Hex.in_bounds(hover)
	var was_shown := ghost.visible
	ghost.update_for(tool if show_ghost else Tool.SELECT, hover, show_ghost and _hover_valid(), drag_from())
	if ghost.visible != was_shown:
		queue_redraw()


## A showcase runs (Main.input_locked): drop any drag, the line projection, hover highlight and
## build preview, so nothing on the map reacts until it ends.
func _lock_input() -> void:
	if dragging:
		dragging = false
		flush_drag_cost()
	if preview != null:
		preview.clear()  # no line preview while locked (cheap when already clear)
	if _tag_shown:
		_tag_shown = false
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
			KEY_BACKSPACE:
				undo_point()
			KEY_F: main.toggle_finances()
			KEY_SPACE: main.toggle_pause()
			KEY_ESCAPE:
				set_tool(Tool.SELECT)
				main.deselect()


## Line tool (create / redraw): remove the last picked point (Backspace; right-click with 1 point).
func undo_point() -> void:
	if tool != Tool.LINE or line_cells.is_empty():
		return
	line_cells.pop_back()
	main.sfx.play("close")
	_sync_mode()
	queue_redraw()


## Right-click: the Line tool finishes the line with 2+ points (finish_line), removes the only point,
## or with none puts the tool away; other tools are put away; with no tool it closes the open panel,
## or (nothing selected) turns on Bulldoze.
func on_right_click() -> void:
	dragging = false
	flush_drag_cost()
	if add_stop_line != null:
		cancel_mode()
		return
	if tool == Tool.LINE:
		# 2+ points: finish (like Confirm / Enter); 1: remove it; none: put the tool away.
		if line_cells.size() >= 2:
			finish_line()
		elif line_cells.is_empty():
			set_tool(Tool.SELECT)
		else:
			undo_point()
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
			main.select_at(get_global_mouse_position(), c)
		Tool.TRACK:
			if main.place_track(c):
				_start_walk(c)
			else:
				flush_drag_cost()
		Tool.STATION:
			if extend_targets().has(c):
				_build_from_arrow(c)  # the selected station's platform arrows work with the Station tool too
			elif main.place_station(c) != null:
				# Back to no tool, keeping the new station selected: its ADD PLATFORM arrows show and
				# the next clicks add platforms (set_tool doesn't deselect).
				set_tool(Tool.SELECT)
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


# ---------------------------------------------------------------- lines

## Line tool click on c: add the routing point Main.line_point_for(c, last) (exactly the projected
## target; refused with a toast when there is none or it isn't connected to the last point).
## Clicking point 1 again with 2+ points finishes the line (create and redraw alike), and so does
## clicking the last point again (its tile, the same platform or its station's building, v0.2.11);
## a different platform of the same station still adds a repeat stop. With 1 point it does nothing.
func _line_click(c: Vector2i) -> void:
	if not Hex.in_bounds(c):
		return
	var last: Vector2i = line_cells.back() if not line_cells.is_empty() else NO_CELL
	var p: Vector2i = main.line_point_for(c, last)
	if p == NO_CELL:
		main.hud.toast(_no_point_reason(c))
		main.sfx.play("error")
		return
	if line_cells.size() >= 2 and (p == line_cells[0] or c == line_cells[0] or _is_last_point(c, p)):
		finish_line()
		return
	if p == last:
		return
	if last != NO_CELL and main.network.find_path(last, p).is_empty():
		main.hud.toast("That track isn't connected to the last point.")
		main.sfx.play("error")
		return
	line_cells.append(p)
	main.sfx.play("select")  # the snap of a placed point
	_sync_mode()
	queue_redraw()


## Whether clicking c (mapped to routing point p) means the last picked point again: its own tile
## (track or the same platform), or the building of the station that platform belongs to.
func _is_last_point(c: Vector2i, p: Vector2i) -> bool:
	if line_cells.is_empty():
		return false
	var last: Vector2i = line_cells.back()
	if c == last or p == last:
		return true
	var st: Station = main.station_buildings.get(c)
	return st != null and st == main.stations.get(last)


## Finish the picked points (needs 2+; the line loops back to point 1): create the line and open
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
		return  # Main said why; the picked points stay so they can be fixed (right-click undoes)
	set_tool(Tool.SELECT)
	if not Config.value("line.start_with_train"):
		main.hud.toast("Buy a train to run this line", 4.0)


# ---------------------------------------------------------------- overlay

func _hover_valid() -> bool:
	match tool:
		Tool.TRACK: return main.network.has(hover) or main.world.can_hold_track(hover)
		Tool.STATION: return extend_targets().has(hover) or main.station_problem(hover) == ""
		Tool.LINE:
			var last: Vector2i = line_cells.back() if not line_cells.is_empty() else NO_CELL
			var p: Vector2i = main.line_point_for(hover, last)
			if p == NO_CELL:
				return false
			return last == NO_CELL or p == last or not main.network.find_path(last, p).is_empty()
		Tool.BULLDOZE: return main.network.has(hover) or main.station_at(hover) != null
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


## The tiles to outline for the open info panel: a StationPanel's station (building + platforms), or
## for a town's panel every station of the town. Empty when no such panel shows.
func _panel_station_tiles() -> Array:
	if main.hud == null:
		return []
	var p = main.hud.info_content
	if not (p is StationPanel):
		return []
	var st = p.station
	if st != null and is_instance_valid(st):
		return st.all_cells()
	if p.town == null:
		return []
	var out: Array = []
	for s in main.station_list():
		if s.town == p.town:
			out.append_array(s.all_cells())
	return out


## The station whose platform arrows show: the open StationPanel's station. Null when no station's
## panel shows (a town's own panel has no arrows, v0.2.10).
func _panel_station() -> Station:
	if main.hud == null:
		return null
	var p = main.hud.info_content
	if not (p is StationPanel):
		return null
	var st = p.station
	if st != null and is_instance_valid(st):
		return st
	return null


## Every tile a platform of the selected station can go (Main.platform_targets), {cell: the
## neighbouring building or platform its arrow points away from}. Empty when no station's panel shows,
## with a tool other than Station, or while input is locked. Cached until the selection, the stations,
## the track or any town's tiles / level change (a level-up builds houses).
func extend_targets() -> Dictionary:
	if main.hud == null or main.input_locked() or (tool != Tool.SELECT and tool != Tool.STATION) \
			or main.setup_line != null:
		return {}
	var st := _panel_station()
	if st == null:
		return {}
	var town_tiles := 0
	var town_levels := 0
	for t in main.world.towns:
		town_tiles += t.tiles.size()
		town_levels += t.level
	var key := "%d|%d|%d|%d|%d|%d|%d|%d" % [st.get_instance_id(), main.stations.size(), main.station_buildings.size(),
		main.network.tile_count(), Station.tiles_stamp, main.world.towns.size(), town_tiles, town_levels]
	if key == _ext_key:
		return _ext_targets
	_ext_key = key
	_ext_targets = {}
	for c in main.platform_targets(st):
		_ext_targets[c] = _arrow_origin(c, st)
	return _ext_targets


## The tile c's arrow points away from: a neighbouring building or platform of the station, else
## its nearest platform (or the building).
func _arrow_origin(c: Vector2i, st: Station) -> Vector2i:
	for n in Hex.neighbors(c):
		if n == st.building:
			return n
	for n in Hex.neighbors(c):
		if st.tiles.has(n):
			return n
	return st.nearest_tile(c)


## A click on a platform arrow: add a platform there (Main.place_platform: checks, cost, sound).
func _build_from_arrow(c: Vector2i) -> void:
	var st := _panel_station()
	if st != null:
		main.place_platform(st, c)
	queue_redraw()


## Dashed connectors from the station's building to each of its platforms.
func _draw_connectors(st: Station, col: Color) -> void:
	if st == null or not is_instance_valid(st) or st.tiles.is_empty():
		return
	var from := Hex.center(st.label_tile())
	for tc in st.tiles:
		draw_dashed_line(from, Hex.center(tc), col, 4.0, 14.0)
		draw_circle(Hex.center(tc), 6.0, col)
	draw_circle(from, 8.0, col)


## The pulsing platform arrows, the connectors and the big ADD PLATFORM text.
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
		# A small left-click icon at the arrow's tail: "click here".
		var isz := size * 0.7
		var ic := p - d * (size * 0.55 + isz * 0.45)
		draw_circle(ic, isz * 0.62, Color(0, 0, 0, 0.7))
		draw_circle(ic, isz * 0.56, Color(1, 1, 1, 0.95))  # the icon is black: a light disc behind it
		draw_texture_rect(LEFT_CLICK_ICON, Rect2(ic - Vector2.ONE * isz * 0.5, Vector2.ONE * isz), false)
	# Big text under the arrows (the town label sits above the town), scaled like the town labels.
	var text := "ADD PLATFORM"
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(26)
	var zs := clampf(0.8 / main.camera.zoom.x, 1.0, 4.0) if main.camera else 1.0
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var at := Vector2((lo.x + hi.x) * 0.5, hi.y + Hex.ROW_H * 0.9)
	draw_set_transform(at, 0.0, Vector2.ONE * zs)
	draw_string_outline(font, Vector2(-w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 8, Color.BLACK)
	draw_string(font, Vector2(-w * 0.5, 0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, STATION_OUTLINE)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Every station (unique, Main.station_list) with no platform yet.
func _no_platform_stations() -> Array[Station]:
	var out: Array[Station] = []
	if main == null:
		return out
	for st in main.station_list():
		if st.tiles.is_empty():
			out.append(st)
	return out


## Platform hints (v0.2.11), while a station has no platform: the station whose ADD PLATFORM arrows
## show gets a pulsing pill above its building (left-click icon + PLATFORM_HINT); every other one a
## small red "No platform" pill. Scaled like the ADD PLATFORM text so they stay readable zoomed out.
func _draw_platform_hints() -> void:
	var list := _no_platform_stations()
	if list.is_empty():
		return
	var selected: Station = _panel_station() if not extend_targets().is_empty() else null
	var period := maxf(0.1, Config.num("ui.platform_hint_pulse_seconds"))
	var k := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.001 / period * TAU)
	var zs := clampf(0.8 / main.camera.zoom.x, 1.0, 4.0) if main.camera else 1.0
	if _hint_box == null:
		_hint_box = StyleBoxFlat.new()
		_hint_box.bg_color = Color(0.08, 0.1, 0.14, 0.92)
		_hint_box.set_border_width_all(3)
		_hint_box.set_corner_radius_all(999)
		_warn_box = StyleBoxFlat.new()
		_warn_box.bg_color = Color(0.25, 0.04, 0.04, 0.88)
		_warn_box.border_color = NO_PLATFORM_COLOR
		_warn_box.set_border_width_all(2)
		_warn_box.set_corner_radius_all(999)
	for st in list:
		var top := Hex.center(st.building) - Vector2(0, Hex.TILE_H * 0.5)
		if st == selected:
			_hint_box.border_color = STATION_OUTLINE.lightened(lerpf(0.0, 0.4, k))
			# Pulse: the pill bobs up a little and grows slightly.
			_draw_pill(top - Vector2(0, k * UiKit.gap(6)), PLATFORM_HINT, UiKit.size(20), Color.WHITE,
				_hint_box, true, zs * lerpf(1.0, 1.06, k))
		else:
			_draw_pill(top, NO_PLATFORM_TEXT, UiKit.size(15), Color(1.0, 0.85, 0.82), _warn_box, false, zs)


## A rounded pill whose bottom centre sits at `at` (world), drawn at scale s: optional left-click
## icon (on a light disc, it is black) then the text.
func _draw_pill(at: Vector2, text: String, fs: int, col: Color, box: StyleBox, icon: bool, s: float) -> void:
	var font := ThemeDB.fallback_font
	var ts := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(UiKit.gap(10), UiKit.gap(5))
	var isz := ts.y * 1.15 if icon else 0.0
	var igap := float(UiKit.gap(6)) if icon else 0.0
	var inner := Vector2(isz + igap + ts.x, maxf(ts.y, isz))
	var size := inner + pad * 2.0
	draw_set_transform(at, 0.0, Vector2.ONE * s)
	var r := Rect2(Vector2(-size.x * 0.5, -size.y), size)
	draw_style_box(box, r)
	var x := r.position.x + pad.x
	if icon:
		var ic := Vector2(x + isz * 0.5, r.position.y + size.y * 0.5)
		draw_circle(ic, isz * 0.55, Color(1, 1, 1, 0.95))
		draw_texture_rect(LEFT_CLICK_ICON, Rect2(ic - Vector2.ONE * isz * 0.4, Vector2.ONE * isz * 0.8), false)
		x += isz + igap
	var base := Vector2(x, r.position.y + (size.y - ts.y) * 0.5 + font.get_ascent(fs))
	draw_string_outline(font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color.BLACK)
	draw_string(font, base, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## Whether the mouse is over screen UI (a hovered control under a CanvasLayer: the Hud, dialogs);
## world-space controls such as TownLabel don't count.
func _over_screen_ui() -> bool:
	var n: Node = get_viewport().gui_get_hovered_control()
	while n != null:
		if n is CanvasLayer:
			return true
		n = n.get_parent()
	return false


## "Right-click to finish": a dark rounded pill just below-right of the cursor, drawn in world space
## but scaled by UiKit.ui_scale() / camera zoom so it keeps the HUD's size on screen.
func _draw_finish_tag() -> void:
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(FINISH_TAG_FONT)
	var zoom: float = main.camera.zoom.x if main.camera else 1.0
	var s := UiKit.ui_scale() / maxf(zoom, 0.01)
	var text_size := font.get_string_size(FINISH_TAG, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	var pad := Vector2(UiKit.gap(8), UiKit.gap(4))
	var box := Rect2(FINISH_TAG_OFFSET, text_size + pad * 2.0)
	if _tag_box == null:
		_tag_box = StyleBoxFlat.new()
		_tag_box.bg_color = Color(0.08, 0.1, 0.14, 0.9)
		_tag_box.border_color = Color(ModeHint.CONFIRM_COLOR, 0.9)
		_tag_box.set_border_width_all(1)
		_tag_box.set_corner_radius_all(999)
	draw_set_transform(get_global_mouse_position(), 0.0, Vector2.ONE * s)
	draw_style_box(_tag_box, box)
	var base := box.position + Vector2(pad.x, pad.y + font.get_ascent(fs))
	draw_string(font, base, FINISH_TAG, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.85, 1.0, 0.85))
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
	_draw_platform_hints()
	if _tag_shown:
		_draw_finish_tag()
	if not Hex.in_bounds(hover):
		return
	var center := Hex.center(hover)
	if tool == Tool.SELECT or (tool == Tool.STATION and extend_targets().has(hover)):
		var targets := extend_targets()
		if targets.has(hover):
			# A platform arrow: its cost; a click adds the platform here.
			var cost: int = main.platform_cost(hover)
			var ok: bool = main.economy.money >= cost
			var hc := Color(0.3, 1.0, 0.4) if ok else Color(1.0, 0.3, 0.3)
			draw_colored_polygon(Hex.corners(center, 0.94), Color(hc, 0.22))
			draw_polyline(_closed(Hex.corners(center, 0.94)), hc, 3.0)
			var t := "Add platform " + ("(free)" if cost <= 0 else "$%d" % cost)
			var joins: Town = main.platform_new_town(_panel_station(), hover)
			if joins != null:
				t += " · serves " + joins.name  # this platform connects the depot to the town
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
				var town: Town = main.world.town_near(hover)
				if town:
					text += " · serves " + town.name
					for tc in town.tiles:
						draw_polyline(_closed(Hex.corners(Hex.center(tc), 0.9)), Color(0.4, 0.9, 1.0), 3.0)
				else:
					text += " · depot"
			else:
				text = main.station_problem(hover)
		Tool.LINE:
			var p: Vector2i = main.line_point_for(hover, line_cells.back() if not line_cells.is_empty() else NO_CELL)
			if valid:
				if line_cells.is_empty():
					text = "First point"
				elif line_cells.size() >= 2 and (p == line_cells[0] or hover == line_cells[0]):
					text = "Finish (loops back to point 1)"
				elif line_cells.size() >= 2 and _is_last_point(hover, p):
					text = "Finish line"
				elif p == line_cells.back():
					text = ""
				else:
					text = "Add point %d" % (line_cells.size() + 1)
			elif main.station_buildings.has(hover):
				text = "No platforms yet"
			else:
				text = "Needs track" if p == NO_CELL else "Not connected"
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


## Station tool hover cost: "Station $Y" (a building has no track, v0.2.10).
func station_cost_text(_c: Vector2i) -> String:
	return "Station $%d" % Config.integer("costs.station")


## What bulldozing c would do, in the order Main.bulldoze removes things.
func bulldoze_text(c: Vector2i) -> String:
	if main.station_buildings.has(c):
		return "Remove station +%s" % GameData.format_money(main._refund_of("costs.station"))
	if main.stations.has(c):
		for t in main.trains:
			if t.cell == c or t.next_cell == c:
				return "A train is on this track"
		return "Remove platform and track +%s" % GameData.format_money(main.track_refund(c))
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

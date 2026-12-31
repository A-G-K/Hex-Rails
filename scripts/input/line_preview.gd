class_name LinePreview
extends RefCounted
## The exact line preview (v0.2.10 follow-up 5), shared by the Line tool, Redraw and "+ Add stop":
## update() inserts the hovered routing point (Main.line_point_for(hover, the point before it)) into
## `waypoints` at `insert_at` (the end for the Line tool / Redraw, a middle index for Add stop) and
## builds the legs with Main.preview_legs, the same route code as a real line (trunks, departure and
## arrival branches to every platform), into LineOverlay.preview_legs. The legs touching the hovered
## point are dotted (LineOverlay.preview_dotted): previous -> new and new -> next (for the end, that
## is the leg into it and the loop-back to point 1); every other leg is solid. With `can_close` (an
## unfinished line: Line tool / Redraw) hovering point 1 with 2+ points shows the loop-back dotted
## (what a click there makes), and with no hovered point the loop-back is dotted too.
## No valid or reachable point: the given legs only, plus (inserting at the end) a straight dotted
## line from the last point to the mouse (LineOverlay.preview_tail_point), following it every frame.
## Legs are recomputed only when (hover, waypoints, insert_at, track count) change, or `force`.
## As the projection grows or shrinks by a tile a soft "stretch" tick plays, pitch rising with its
## length (audio.stretch_*). clear() empties the overlay's preview.

const NO_CELL := Vector2i(-1, -1)
## Tiles of projection at which the stretch tick reaches audio.stretch_pitch_max.
const STRETCH_FULL_TILES := 20.0

var main
var _key := ""
var _target := NO_CELL   # the inserted point (NO_CELL: none, the straight tail may show)
var _trunk := 0          # tiles in the trunk of the leg into _target
var _tail := false       # the straight dotted tail to the mouse shows
var _tail_from := NO_CELL
var _len := -1           # the projection's length in tiles at the last tick check (-1: just started)
var _stretch_ms := 0


func _init(m) -> void:
	main = m


## Rebuild the preview for `waypoints` with the hovered point inserted at `insert_at` (see the class doc).
func update(waypoints: Array[Vector2i], insert_at: int, hover: Vector2i, color: Color, can_close: bool, force := false) -> void:
	var ov = main.overlay
	if waypoints.is_empty():
		clear()
		return
	var m := waypoints.size()
	var at := clampi(insert_at, 0, m)
	if ov.preview_color != color:
		ov.preview_color = color
	var key := "%s|%s|%d|%d|%s" % [hover, str(waypoints), at, main.network.tile_count(), can_close]
	if force or key != _key:
		_key = key
		_rebuild(waypoints, at, hover, can_close)
	var n := 0
	if _target != NO_CELL:
		n = _trunk
	elif _tail:
		var mouse: Vector2 = main.get_global_mouse_position()
		if ov.preview_tail_point != mouse:
			ov.preview_tail_point = mouse
		var from: Vector2 = main.network.anchor(_tail_from) if main.network.has(_tail_from) else Hex.center(_tail_from)
		n = int(from.distance_to(mouse) / Hex.TILE_W)
	if n != _len:
		if _len >= 0:
			_stretch_tick(n)
		_len = n


## Empty the overlay's preview (points, legs, dotted legs and the straight tail).
func clear() -> void:
	_key = ""
	_target = NO_CELL
	_trunk = 0
	_tail = false
	_len = -1
	var ov = main.overlay
	if not ov.preview_waypoints.is_empty():
		var none: Array[Vector2i] = []
		ov.preview_waypoints = none
	_set_legs([], [])
	if ov.preview_tail_point.is_finite():
		ov.preview_tail_point = Vector2(INF, INF)


## The point inserted at `at`, or NO_CELL.
func target() -> Vector2i:
	return _target


func _rebuild(waypoints: Array[Vector2i], at: int, hover: Vector2i, can_close: bool) -> void:
	var ov = main.overlay
	var m := waypoints.size()
	_target = NO_CELL
	_trunk = 0
	var prev: Vector2i = waypoints[(at - 1 + m) % m]
	var next: Vector2i = waypoints[at % m]
	var p: Vector2i = main.line_point_for(hover, prev) if Hex.in_bounds(hover) else NO_CELL
	var cells: Array[Vector2i] = waypoints.duplicate()
	var legs: Array = []
	var dotted: Array[int] = []
	if p != NO_CELL and can_close and at == m and m >= 2 and p == waypoints[0]:
		# Closing on point 1: the loop-back from the last point is what a click makes.
		legs = main.preview_legs(cells)
		var back: Array = legs[m - 1].get("trunk", []) if legs.size() >= m else []
		if not back.is_empty():
			_target = p
			_trunk = back.size() - 1
	elif p != NO_CELL and p != prev and not (at < m and p == next):
		cells.insert(at, p)
		var mm := cells.size()
		legs = main.preview_legs(cells)
		var i_in := (at - 1 + mm) % mm
		var into: Array = legs[i_in].get("trunk", []) if legs.size() > i_in else []
		if into.is_empty():
			cells = waypoints.duplicate()  # unreachable: no projected point
			legs = []
		else:
			_target = p
			_trunk = into.size() - 1
			dotted.append(i_in)
			if at != i_in:
				dotted.append(at % mm)  # new -> next (the loop-back for the end)
	if legs.is_empty() and cells.size() >= 2:
		legs = main.preview_legs(cells)
	if can_close and dotted.is_empty() and cells.size() >= 2:
		dotted.append(cells.size() - 1)  # an unfinished line's loop-back follows the mouse
	ov.preview_waypoints = cells
	_set_legs(legs, dotted)
	# The straight tail to the mouse: no point to project, inserting at the end (Line tool / Redraw).
	_tail = _target == NO_CELL and at == m
	_tail_from = waypoints[m - 1]
	if not _tail and ov.preview_tail_point.is_finite():
		ov.preview_tail_point = Vector2(INF, INF)


func _set_legs(legs: Array, dotted: Array[int]) -> void:
	var ov = main.overlay
	if ov.preview_legs != legs:
		ov.preview_legs = legs
	if ov.preview_dotted != dotted:
		ov.preview_dotted = dotted


## The tape-measure tick: rate-limited (audio.stretch_min_interval, real time), pitch from
## audio.stretch_pitch_min to _max as the projection grows to STRETCH_FULL_TILES tiles.
func _stretch_tick(tiles: int) -> void:
	var now := Time.get_ticks_msec()
	if now - _stretch_ms < int(Config.num("audio.stretch_min_interval") * 1000.0):
		return
	_stretch_ms = now
	var k := clampf(tiles / STRETCH_FULL_TILES, 0.0, 1.0)
	main.sfx.play_pitched("stretch", lerpf(Config.num("audio.stretch_pitch_min"), Config.num("audio.stretch_pitch_max"), k))

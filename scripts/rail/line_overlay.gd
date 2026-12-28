class_name LineOverlay
extends Node2D
## Draws every train line along its route (TrainLine.legs: each leg's trunk plus the branches to
## the other tiles of multi-tile stations), through tile anchors and edge midpoints like the
## trains drive. Lines sharing track are drawn side by side as a ribbon: on each track edge the
## lines using it are ordered by line number and line j of k is shifted sideways by
## (j - (k-1)/2) × (ui.line_ribbon_width + ui.line_ribbon_gap) (lane_step). Edges are oriented consistently along runs of plain track
## (TrackNetwork chains between junctions), so a line keeps its lane while the set of lines
## doesn't change. The selected line (Main.selected_line) is drawn wider on top; the others stay
## fully visible. Direction arrows (v0.2.6 look: big on the selected line, small and faded on the
## others) sit on each line's lane; the selected line gets numbered stop
## dots. `preview_waypoints` shows a line being created or edited (not yet in Main.lines), unshifted.
##
## Usage: Main adds one (`overlay.main = self`, `overlay.network = network`); the UI sets
## `preview_waypoints` (cells) and `preview_color` while the player picks waypoints, and clears it
## with an empty array. `nearest_line_point` finds the drawn line under the mouse.

const WAYPOINT_RADIUS := 11.0
const PREVIEW_WIDTH := 7.0
const SELECTED_SCALE := 1.6     # selected line width = ribbon width × this
const OUTLINE := 2.0            # dark edge around each lane (px each side)
const OUTLINE_COLOR := Color(0.04, 0.05, 0.08, 0.6)
## Arrow look as in v0.2.6: the head size follows these widths (× ui.line_arrow_size); the
## selected line's arrows are big and solid, the other lines' small and faded.
const ARROW_WIDTH_SELECTED := 9.0
const ARROW_WIDTH_OTHER := 3.5
const ARROW_ALPHA_OTHER := 0.4

var main  # Main (untyped back-reference): lines, selected_line
var network: TrackNetwork
## Cells of a line being created or edited; drawn as a polyline in `preview_color` (>= 1 cell shows dots).
var preview_waypoints: Array[Vector2i] = []:
	set(v):
		preview_waypoints = v
		queue_redraw()
var preview_color := Color(1, 1, 1, 0.9):
	set(v):
		preview_color = v
		queue_redraw()

## A line that is not drawn (e.g. while it is being redrawn; only the preview shows). Null = none.
var hidden_line: TrainLine = null:
	set(v):
		if v != hidden_line:
			_hidden_stamp += 1
		hidden_line = v
		queue_redraw()

## What the drawing depends on, checked every frame without building strings: (network.version,
## Main.lines_stamp, Station.tiles_stamp, _hidden_stamp). See _current_key.
var _hidden_stamp := 0
var _key := Vector4i(-1, -1, -1, -1)
var _geom_key := Vector4i(-2, -2, -2, -2)
## One entry per drawn line: {line: TrainLine, paths: Array of {pts: PackedVector2Array,
## cells: Array[Vector2i] (cells[m] = track cell of segment pts[m] -> pts[m+1]), leg: int},
## arrows: Array of [position, direction, two_way]}.
var _geom: Array = []


func _ready() -> void:
	z_index = 1


func _process(_delta: float) -> void:
	var key := _current_key()
	if key != _key:
		_key = key
		queue_redraw()


## The redraw / geometry key: the track version, Main.lines_stamp (bumped on selection, colour,
## train and waypoint changes), Station.tiles_stamp and the hidden line. Cheap to build per frame.
func _current_key() -> Vector4i:
	return Vector4i(network.version if network else 0, main.lines_stamp if main else 0,
		Station.tiles_stamp, _hidden_stamp)


# ---------------------------------------------------------------- picking

## The nearest drawn line within max_dist of world_pos (any line, or only `only` when given):
## {line: TrainLine, point: Vector2 (on the drawn ribbon, lane offset included), cell: Vector2i
## (the track cell there), leg: int (the earliest leg whose route has that cell, see
## TrainLine.leg_of)}, or {} if none.
func nearest_line_point(world_pos: Vector2, max_dist: float, only: TrainLine = null) -> Dictionary:
	if main == null or network == null:
		return {}
	_ensure_geometry()
	var best := {}
	var best_d := max_dist
	for g in _geom:
		if only != null and g["line"] != only:
			continue
		for path in g["paths"]:
			var pts: PackedVector2Array = path["pts"]
			for m in pts.size() - 1:
				var q := Geometry2D.get_closest_point_to_segment(world_pos, pts[m], pts[m + 1])
				var d := q.distance_to(world_pos)
				if d <= best_d:
					best_d = d
					best = {"line": g["line"], "point": q, "cell": path["cells"][m], "leg": path["leg"]}
	if not best.is_empty():
		var line: TrainLine = best["line"]
		var leg := line.leg_of(best["cell"], network)
		if leg >= 0:
			best["leg"] = leg
	return best


# ---------------------------------------------------------------- geometry

func _ensure_geometry() -> void:
	var key := _current_key()
	if key == _geom_key:
		return
	_geom_key = key
	_geom = []
	var lane := lane_step()
	var every := maxi(1, Config.integer("ui.line_arrow_every_tiles"))
	var lines: Array = []
	for line: TrainLine in main.lines:
		if line != hidden_line:
			lines.append(line)
	lines.sort_custom(func(a, b): return a.number < b.number)
	# Which lines use each track edge, and every path to draw per line.
	var edge_lines := {}   # edge key -> Array of lines (by number)
	var edge_cells := {}   # edge key -> [a, b]
	var line_paths := {}   # line -> Array of [path, leg, is_trunk]
	for line: TrainLine in lines:
		var paths: Array = []
		var legs := line.legs(network)
		for i in legs.size():
			var trunk: Array[Vector2i] = legs[i]["trunk"]
			if trunk.size() >= 2:
				paths.append([trunk, i, true])
			for br in legs[i]["branches"]:
				if br.size() >= 2:
					paths.append([br, i, false])
		line_paths[line] = paths
		for entry in paths:
			var p: Array = entry[0]
			for k in range(1, p.size()):
				var ek := _edge_key(p[k - 1], p[k])
				if not edge_lines.has(ek):
					edge_lines[ek] = []
					edge_cells[ek] = [p[k - 1], p[k]]
				if not edge_lines[ek].has(line):
					edge_lines[ek].append(line)
	for ek in edge_lines:
		edge_lines[ek].sort_custom(func(a, b): return a.number < b.number)
	var orient := _orient_edges(edge_cells)
	for line: TrainLine in lines:
		var g := {"line": line, "paths": [], "arrows": []}
		var trunks: Array = []   # [path, built]
		for entry in line_paths[line]:
			var p: Array = entry[0]
			var offs: Array[float] = []
			for k in range(1, p.size()):
				var ek := _edge_key(p[k - 1], p[k])
				var on: Array = edge_lines[ek]
				var o: float = (on.find(line) - (on.size() - 1) * 0.5) * lane
				offs.append(o if orient[ek] == p[k - 1] else -o)
			var built := _build_path(p, offs)
			built["leg"] = entry[1]
			g["paths"].append(built)
			if entry[2]:
				trunks.append([p, built])
		g["arrows"] = _arrows(trunks, every)
		_geom.append(g)


## Sideways distance between neighbouring lanes of a ribbon: the lane width (ui.line_ribbon_width)
## plus the gap between lanes (ui.line_ribbon_gap).
static func lane_step() -> float:
	return Config.num("ui.line_ribbon_width") + Config.num("ui.line_ribbon_gap")


## Undirected key of the track edge between neighbouring cells a and b.
func _edge_key(a: Vector2i, b: Vector2i) -> String:
	var x := Hex.id(a)
	var y := Hex.id(b)
	return "%d_%d" % [mini(x, y), maxi(x, y)]


## For every edge (key -> [a, b]) the cell it is oriented FROM, so that along a run of cells with
## exactly two drawn edges every edge points the same way (lanes then stay on the same side).
func _orient_edges(edge_cells: Dictionary) -> Dictionary:
	var adj := {}   # cell -> Array of neighbouring cells (over drawn edges)
	for ek in edge_cells:
		var ab: Array = edge_cells[ek]
		for z in 2:
			var c: Vector2i = ab[z]
			if not adj.has(c):
				adj[c] = []
			adj[c].append(ab[1 - z])
	var out := {}
	for ek in edge_cells:
		if out.has(ek):
			continue
		var u: Vector2i = edge_cells[ek][0]
		var v: Vector2i = edge_cells[ek][1]
		if Hex.id(u) > Hex.id(v):
			var t := u
			u = v
			v = t
		# Walk back to the start of the run (a cell that isn't a plain two-edge cell).
		var guard := edge_cells.size() + 2
		while adj[u].size() == 2 and guard > 0:
			guard -= 1
			var w: Vector2i = adj[u][0] if adj[u][0] != v else adj[u][1]
			if out.has(_edge_key(w, u)) or _edge_key(w, u) == ek:
				break
			v = u
			u = w
		# Walk forward, orienting each edge u -> v.
		guard = edge_cells.size() + 2
		while guard > 0:
			guard -= 1
			var k := _edge_key(u, v)
			if out.has(k):
				break
			out[k] = u
			if adj[v].size() != 2:
				break
			var w: Vector2i = adj[v][0] if adj[v][0] != u else adj[v][1]
			u = v
			v = w
	return out


## Left normal of travel direction d (zero for a zero vector).
static func _left(d: Vector2) -> Vector2:
	return Vector2(-d.y, d.x).normalized()


## The drawn polyline of `p` (cells) with edge k shifted sideways by offs[k] (left of travel from
## p[k] to p[k+1]): through each anchor and shared edge midpoint, with mitred corners where the
## offset stays the same and a short jog at an anchor where it changes.
## Returns {pts, cells (cell of each segment), mids (index in pts of each edge's midpoint)}.
func _build_path(p: Array, offs: Array[float]) -> Dictionary:
	var verts := PackedVector2Array()
	for k in p.size():
		if k > 0:
			verts.append(TrackNetwork.edge_mid(p[k - 1], p[k]))
		verts.append(network.anchor(p[k]) if network.has(p[k]) else Hex.center(p[k]))
	var pts := PackedVector2Array()
	var cells: Array[Vector2i] = []
	var mids: Array[int] = []
	var last := verts.size() - 1
	for vi in verts.size():
		var v := verts[vi]
		var cell_here: Vector2i = p[vi / 2] if vi % 2 == 0 else p[(vi + 1) / 2]  # segment leaving v
		var s_in := 0.0
		var s_out := 0.0
		var n_in := Vector2.ZERO
		var n_out := Vector2.ZERO
		if vi > 0:
			s_in = offs[(vi - 1) / 2]
			n_in = _left(v - verts[vi - 1])
		if vi < last:
			s_out = offs[vi / 2]
			n_out = _left(verts[vi + 1] - v)
		if vi % 2 == 1:
			mids.append(pts.size())
		if vi == 0:
			pts.append(v + n_out * s_out)
		elif vi == last:
			pts.append(v + n_in * s_in)
		elif is_equal_approx(s_in, s_out):
			var m := n_in + n_out
			if m.length() < 0.1:
				pts.append(v + n_in * s_in)
			else:
				m = m.normalized()
				pts.append(v + m * s_in / maxf(m.dot(n_in), 0.35))
		else:
			# The lane changes here (the set of lines changes at this tile): a short jog.
			pts.append(v + n_in * s_in)
			cells.append(cell_here)
			pts.append(v + n_out * s_out)
		if vi < last:
			cells.append(cell_here)
	return {"pts": pts, "cells": cells, "mids": mids}


## Direction arrows along a line's trunks: one every `every` tiles, on the lane. A stretch the line
## drives both ways gets a two-way pair; a leg the counter skipped gets one in its middle.
func _arrows(trunks: Array, every: int) -> Array:
	var used := {}   # directed steps the line drives
	for entry in trunks:
		var p: Array = entry[0]
		for k in range(1, p.size()):
			used[_step_key(p[k - 1], p[k])] = true
	var out: Array = []
	var done := {}   # undirected edges that already got their arrows
	var tiles := 0
	for entry in trunks:
		var p: Array = entry[0]
		var built: Dictionary = entry[1]
		var placed := 0
		for k in p.size() - 1:
			tiles += 1
			if tiles % every != 0:
				continue
			var ek := _edge_key(p[k], p[k + 1])
			if done.has(ek):
				continue
			done[ek] = true
			out.append(_arrow_at(built, k, used.has(_step_key(p[k + 1], p[k]))))
			placed += 1
		if placed == 0 and p.size() >= 2:
			var two_way_done := false
			for k in p.size() - 1:
				if done.has(_edge_key(p[k], p[k + 1])) and used.has(_step_key(p[k + 1], p[k])):
					two_way_done = true
					break
			if not two_way_done:
				var km: int = (p.size() - 1) / 2
				done[_edge_key(p[km], p[km + 1])] = true
				out.append(_arrow_at(built, km, used.has(_step_key(p[km + 1], p[km]))))
	return out


func _arrow_at(built: Dictionary, k: int, two_way: bool) -> Array:
	var pts: PackedVector2Array = built["pts"]
	var i: int = built["mids"][k]
	var d := pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]
	return [pts[i], d.normalized() if d.length() > 0.1 else Vector2.RIGHT, two_way]


func _step_key(a: Vector2i, b: Vector2i) -> String:
	return "%d,%d>%d,%d" % [a.x, a.y, b.x, b.y]


# ---------------------------------------------------------------- drawing

func _draw() -> void:
	if main == null or network == null:
		return
	_ensure_geometry()
	var lane := Config.num("ui.line_ribbon_width")
	var sel: TrainLine = main.selected_line
	var sel_g := {}
	# Outlines of every unselected line first, then their colours, so lanes sit side by side cleanly.
	for g in _geom:
		if g["line"] == sel:
			sel_g = g
			continue
		_stroke(g, OUTLINE_COLOR, lane + OUTLINE * 2.0)
	for g in _geom:
		if g["line"] != sel:
			_stroke(g, g["line"].color, lane)
	for g in _geom:
		if g["line"] != sel:
			_draw_arrows(g["arrows"], Color(g["line"].color, ARROW_ALPHA_OTHER), ARROW_WIDTH_OTHER)
	if not sel_g.is_empty():
		var w := lane * SELECTED_SCALE
		_stroke(sel_g, Color(OUTLINE_COLOR, 0.9), w + OUTLINE * 2.0)
		_stroke(sel_g, sel.color, w)
		_draw_arrows(sel_g["arrows"], sel.color, ARROW_WIDTH_SELECTED)
		_draw_dots(sel.waypoints, sel.color)
	if not preview_waypoints.is_empty():
		_draw_preview()
	for line: TrainLine in main.lines:
		if line != hidden_line and line.trains.is_empty():
			_draw_no_trains_tag(line)


## Every path of one line's geometry as a polyline of `width` with round joins and ends.
func _stroke(g: Dictionary, col: Color, width: float) -> void:
	for path in g["paths"]:
		var pts: PackedVector2Array = path["pts"]
		if pts.size() < 2:
			continue
		draw_polyline(pts, col, width, true)
		for q in pts:
			draw_circle(q, width * 0.5, col)


## Arrowheads as in v0.2.6: size from `width` × ui.line_arrow_size, a lighter shade of the line
## colour (col.a fades them) with a dark outline. A stretch driven both ways gets a pair side by
## side, each kept right of its travel (ui.line_arrow_offset px beyond the head's half-width) and
## staggered ui.line_arrow_gap px along it. One-way arrows sit centred on the lane.
func _draw_arrows(arrows: Array, col: Color, width: float) -> void:
	var head := (width * 1.1 + 4.0) * Config.num("ui.line_arrow_size")
	var offset := Config.num("ui.line_arrow_offset")
	var gap := Config.num("ui.line_arrow_gap")
	var arrow_col := Color(col.lightened(0.5), col.a)
	var outline_col := Color(0.04, 0.05, 0.08, col.a)
	# Stem behind the head (ui.line_arrow_stem_*, multiples of the head size; length 0 = none). Its
	# width is kept below the head's base (1.6 × head) so the outline never crosses itself.
	var stem_w := clampf(Config.num("ui.line_arrow_stem_width"), 0.0, 1.5) * head
	var stem_l := maxf(0.0, Config.num("ui.line_arrow_stem_length")) * head
	for ar in arrows:
		var d: Vector2 = ar[1]
		if ar[2]:
			for dd: Vector2 in [d, -d]:
				var side := Vector2(-dd.y, dd.x)
				_arrow_head(ar[0] + side * (head * 0.7 + offset) + dd * gap, dd, head, stem_w, stem_l,
						arrow_col, outline_col)
		else:
			_arrow_head(ar[0], d, head, stem_w, stem_l, arrow_col, outline_col)


## One arrow at p pointing along d: a triangular head and, when stem_l > 0 and stem_w > 0, a stem
## stem_w wide reaching stem_l behind the head's base, drawn as one outlined shape.
func _arrow_head(p: Vector2, d: Vector2, head: float, stem_w: float, stem_l: float,
		fill: Color, outline: Color) -> void:
	var side := Vector2(-d.y, d.x)
	var base := p - d * head * 0.6
	var poly: PackedVector2Array
	if stem_l > 0.0 and stem_w > 0.0:
		var hw := stem_w * 0.5
		var tail := base - d * stem_l
		poly = PackedVector2Array([p + d * head, base + side * head * 0.8, base + side * hw,
			tail + side * hw, tail - side * hw, base - side * hw, base - side * head * 0.8])
	else:
		poly = PackedVector2Array([p + d * head, base + side * head * 0.8, base - side * head * 0.8])
	draw_colored_polygon(poly, fill)
	poly.append(poly[0])
	draw_polyline(poly, outline, maxf(1.5, head * 0.12), true)


## The line being created or edited: unshifted, on top, with arrows and numbered dots.
func _draw_preview() -> void:
	var cells := preview_waypoints
	var n := cells.size()
	var trunks: Array = []
	var g := {"paths": []}
	if n >= 2:
		for i in n:
			var p: Array[Vector2i] = network.find_path(cells[i], cells[(i + 1) % n])
			if p.size() < 2:
				continue
			var offs: Array[float] = []
			offs.resize(p.size() - 1)
			offs.fill(0.0)
			var built := _build_path(p, offs)
			g["paths"].append(built)
			trunks.append([p, built])
	_stroke(g, preview_color, PREVIEW_WIDTH)
	_draw_arrows(_arrows(trunks, maxi(1, Config.integer("ui.line_arrow_every_tiles"))), preview_color, PREVIEW_WIDTH)
	_draw_dots(cells, preview_color)


## A numbered dot on each waypoint.
func _draw_dots(cells: Array[Vector2i], col: Color) -> void:
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(15)
	for i in cells.size():
		var c := cells[i]
		var p := network.anchor(c) if network.has(c) else Hex.center(c)
		draw_circle(p, WAYPOINT_RADIUS, Color(0.08, 0.1, 0.14, 0.9))
		draw_circle(p, WAYPOINT_RADIUS - 3.0, col)
		var txt := str(i + 1)
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var tp := p + Vector2(-w * 0.5, fs * 0.35)
		draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 5, Color(0.05, 0.07, 0.1))
		draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)


## A static red "No trains" tag above the line's first stop (no pulse, no icon).
func _draw_no_trains_tag(line: TrainLine) -> void:
	if line.waypoints.is_empty():
		return
	var c := line.waypoints[0]
	var p := network.anchor(c) if network.has(c) else Hex.center(c)
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(16)
	var txt := "No trains"
	var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var tp := p + Vector2(-w * 0.5, -WAYPOINT_RADIUS - 14.0)
	draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 6, Color(0.05, 0.07, 0.1))
	draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1.0, 0.3, 0.3))

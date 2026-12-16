class_name LineOverlay
extends Node2D
## Draws every train line as a coloured polyline along the track (the shortest path between
## consecutive waypoints, through tile anchors and edge midpoints like the trains drive), with a
## dot on each waypoint. The line Main has selected is thick and opaque, the others thin and
## faded. `preview_waypoints` shows a line being created or edited (not yet in Main.lines).
##
## Usage: Main adds one (`overlay.main = self`, `overlay.network = network`); the UI sets
## `preview_waypoints` (cells) and `preview_color` while the player picks waypoints, and clears it
## with an empty array.

const WIDTH_SELECTED := 9.0
const WIDTH_OTHER := 3.5
const ALPHA_OTHER := 0.4
const WAYPOINT_RADIUS := 11.0
const PREVIEW_WIDTH := 7.0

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
		hidden_line = v
		queue_redraw()

var _key := ""


func _ready() -> void:
	z_index = 1


func _process(_delta: float) -> void:
	var key := "%d|%s" % [network.version if network else 0, str(_signature())]
	if key != _key:
		_key = key
		queue_redraw()


func _signature() -> Array:
	var out := []
	if main == null:
		return out
	for line: TrainLine in main.lines:
		var tiles := []
		for s in line.stops:
			var st = s.get("station")
			tiles.append(st.tiles.duplicate() if st != null else [])
		out.append([line.number, line.waypoints, line == main.selected_line, line.color, tiles,
			line == hidden_line, line.trains.is_empty()])
	return out


func _draw() -> void:
	if main == null or network == null:
		return
	# Unselected lines first so the selected one lies on top.
	for line: TrainLine in main.lines:
		if line != main.selected_line and line != hidden_line:
			_draw_line(line.waypoints, Color(line.color, ALPHA_OTHER), WIDTH_OTHER, false, line)
	var sel: TrainLine = main.selected_line
	if sel != null and sel != hidden_line and main.lines.has(sel):
		_draw_line(sel.waypoints, Color(sel.color, 1.0), WIDTH_SELECTED, true, sel)
	if not preview_waypoints.is_empty():
		_draw_line(preview_waypoints, preview_color, PREVIEW_WIDTH, true)
	for line: TrainLine in main.lines:
		if line != hidden_line and line.trains.is_empty():
			_draw_no_trains_tag(line)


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


func _step_key(a: Vector2i, b: Vector2i) -> String:
	return "%d,%d>%d,%d" % [a.x, a.y, b.x, b.y]


## Whether some step of `path` already got its arrows from an earlier leg (shared two-way track),
## so the leg needs no fallback arrow.
func _leg_has_two_way_arrows(path: Array, done: Dictionary) -> bool:
	for k in range(1, path.size()):
		var f := _step_key(path[k - 1], path[k])
		var r := _step_key(path[k], path[k - 1])
		if done.has(f) or done.has(r):
			return true
	return false


## Polyline of the loop through `cells` (the loop closes when there are 2+ cells), with direction
## arrowheads every few tiles (a stretch driven both ways gets an arrow each way, side by side);
## `dots` adds a numbered dot on each waypoint. `line` (optional) adds stubs to a multi-tile
## station's other tiles.
func _draw_line(cells: Array[Vector2i], col: Color, width: float, dots: bool, line: TrainLine = null) -> void:
	var pts := PackedVector2Array()
	var n := cells.size()
	var legs := n if n >= 2 else 0  # every leg, including the last stop back to stop 1
	var every := maxi(1, Config.integer("ui.line_arrow_every_tiles"))
	var paths: Array = []
	var used := {}  # directed tile steps "ax,ay>bx,by" the line drives
	for i in legs:
		var path := network.find_path(cells[i], cells[(i + 1) % n])
		paths.append(path)
		for k in range(1, path.size()):
			used[_step_key(path[k - 1], path[k])] = true
	var arrows: Array = []  # [position, direction, two_way]
	var done := {}  # undirected steps that already got their arrows
	var tiles := 0
	for path in paths:
		if path.size() < 2:
			continue
		var leg_arrows := arrows.size()
		var leg_mid: int = path.size() / 2  # fallback arrow step if the every-N counter skips this leg
		for k in path.size():
			if k == path.size() - 1 and arrows.size() == leg_arrows and leg_mid >= 1 \
					and not _leg_has_two_way_arrows(path, done):
				var ma := TrackNetwork.edge_mid(path[leg_mid - 1], path[leg_mid])
				var md := network.anchor(path[leg_mid]) - network.anchor(path[leg_mid - 1])
				if md.length() > 0.1:
					var mback: bool = used.has(_step_key(path[leg_mid], path[leg_mid - 1]))
					arrows.append([ma, md.normalized(), mback])
					if mback:
						arrows.append([ma, -md.normalized(), true])
			if k > 0:
				var a := TrackNetwork.edge_mid(path[k - 1], path[k])
				if not pts.is_empty():
					tiles += 1
					var d := a - pts[pts.size() - 1]
					if tiles % every == 0 and d.length() > 0.1:
						var back: bool = used.has(_step_key(path[k], path[k - 1]))
						var ukey := _step_key(path[k - 1], path[k])
						if back and _step_key(path[k], path[k - 1]) < ukey:
							ukey = _step_key(path[k], path[k - 1])
						if not done.has(ukey):
							done[ukey] = true
							var mid := pts[pts.size() - 1].lerp(a, 0.5)
							arrows.append([mid, d.normalized(), back])
							if back:
								arrows.append([mid, -d.normalized(), true])
				pts.append(a)
			pts.append(network.anchor(path[k]))
	if pts.size() >= 2:
		draw_polyline(pts, col, width, true)
	# Multi-tile stations: a stub from the waypoint's anchor to every other tile of the station.
	if line != null:
		for i in mini(cells.size(), line.stops.size()):
			var st = line.stops[i].get("station")
			if st == null or not network.has(cells[i]):
				continue
			var from := network.anchor(cells[i])
			for t in st.tiles:
				if t != cells[i] and network.has(t):
					draw_line(from, network.anchor(t), col, width, true)
	var head := (width * 1.1 + 4.0) * Config.num("ui.line_arrow_size")
	var arrow_col := Color(col.lightened(0.5), col.a)
	var outline_col := Color(0.04, 0.05, 0.08, col.a)
	for ar in arrows:
		var d: Vector2 = ar[1]
		var side := Vector2(-d.y, d.x)
		# Two-way pairs: each keeps right of its travel, 8 px further apart, staggered 3 px along travel.
		var p: Vector2 = ar[0] + ((side * (head * 0.7 + 4.0) + d * 3.0) if ar[2] else Vector2.ZERO)
		var poly := PackedVector2Array([p + d * head, p - d * head * 0.6 + side * head * 0.8,
			p - d * head * 0.6 - side * head * 0.8])
		draw_colored_polygon(poly, arrow_col)
		poly.append(poly[0])
		draw_polyline(poly, outline_col, maxf(1.5, head * 0.12), true)
	if dots:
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

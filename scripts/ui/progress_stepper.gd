class_name ProgressStepper
extends Control
## Top-of-screen stepper for the goal: one dot per year 1..goal.win_year, years already paid
## filled, the current year ringed, the last step drawn as a star (the win). Once the player
## keeps playing past the goal (Main.endless) every step shows as done. Drawn with _draw().

const DOT_R := 7.0
const STAR_R := 12.0
const SPACING := 32.0
const DONE_COLOR := Color(0.55, 1.0, 0.55)
const TODO_COLOR := Color(0.45, 0.5, 0.6)
const NOW_COLOR := Color(1.0, 0.85, 0.2)
const STAR_COLOR := Color(1.0, 0.85, 0.25)

var year := 1
var endless := false
var _steps := 10


func _init() -> void:
	name = "ProgressStepper"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_steps = maxi(1, Config.integer("goal.win_year"))
	_update_size()


func _update_size() -> void:
	custom_minimum_size = Vector2(SPACING * (_steps - 1) + STAR_R * 2 + 8, UiKit.size(12) + STAR_R * 2 + 6)


## Set the shown year (1-based) and whether the game is endless; redraws only on change.
func set_state(y: int, is_endless: bool) -> void:
	if y != year or is_endless != endless:
		year = y
		endless = is_endless
		queue_redraw()


func _draw() -> void:
	var font := ThemeDB.fallback_font
	var fs := UiKit.size(12)
	var x0 := (size.x - SPACING * (_steps - 1)) * 0.5
	var cy := STAR_R + 3.0
	for i in _steps:
		var n := i + 1
		var c := Vector2(x0 + SPACING * i, cy)
		var col := TODO_COLOR
		if endless or n < year:
			col = DONE_COLOR
		elif n == year:
			col = NOW_COLOR
		if i > 0:
			var prev := Vector2(c.x - SPACING, cy)
			var lc := DONE_COLOR if (endless or n <= year) else TODO_COLOR
			draw_line(prev + Vector2(DOT_R + 2, 0), c - Vector2(DOT_R + 2 if n < _steps else STAR_R + 1, 0), lc, 2.0)
		if n == _steps:
			_draw_star(c, STAR_R, col if (endless or n <= year) else TODO_COLOR, n == year and not endless)
		else:
			draw_circle(c, DOT_R, col if (endless or n <= year) else TODO_COLOR)
			if n == year and not endless:
				draw_arc(c, DOT_R + 3.0, 0.0, TAU, 24, NOW_COLOR, 2.0)
		var txt := str(n)
		var w := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, Vector2(c.x - w * 0.5, cy + STAR_R + fs * 0.9), txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs,
			NOW_COLOR if n == year and not endless else UiKit.TEXT_2)


func _draw_star(c: Vector2, r: float, col: Color, ringed: bool) -> void:
	var pts := PackedVector2Array()
	for k in 10:
		var rad := r if k % 2 == 0 else r * 0.45
		var a := -PI / 2.0 + k * PI / 5.0
		pts.append(c + Vector2(cos(a), sin(a)) * rad)
	draw_colored_polygon(pts, col)
	draw_polyline(pts + PackedVector2Array([pts[0]]), STAR_COLOR if col != TODO_COLOR else TODO_COLOR.lightened(0.2), 1.5)
	if ringed:
		draw_arc(c, r + 3.0, 0.0, TAU, 28, NOW_COLOR, 2.0)

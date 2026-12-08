class_name TrackTile
extends Node2D
## Draws the rails on one hex tile and bobs when a train rolls over it.
## Tiles on rivers are drawn as wooden bridges, tiles on open water as piers.

enum Base { GROUND, RIVER, WATER }

const BALLAST := Color(0.45, 0.42, 0.38)
const SLEEPER := Color(0.42, 0.27, 0.15)
const RAIL := Color(0.82, 0.84, 0.88)
const DECK := Color(0.55, 0.38, 0.22)
const DECK_EDGE := Color(0.33, 0.22, 0.12)
const PILE := Color(0.25, 0.17, 0.1)
const BOB_DEPTH := 4.0

var cell: Vector2i
var mask := 0
var base := Base.GROUND
var _rest_y := 0.0
var _tween: Tween


func setup(c: Vector2i, on: Base) -> void:
	cell = c
	base = on
	position = Hex.center(c)
	_rest_y = position.y


func set_mask(m: int) -> void:
	mask = m
	queue_redraw()


## Dip slightly under the weight of a passing train.
func bob() -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(self, "position:y", _rest_y + BOB_DEPTH, 0.07).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "position:y", _rest_y, 0.3).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_ELASTIC)


func is_bobbing() -> bool:
	return _tween != null and _tween.is_valid() and _tween.is_running()


func _draw() -> void:
	var halves := []
	if mask == 0:
		# Lone tile: a short east-west stub so it reads as track.
		halves.append([Vector2(-30, 0), Vector2(30, 0)])
	for d in 6:
		if (mask >> d) & 1 == 1:
			halves.append([Vector2.ZERO, (Hex.center(Hex.neighbor(cell, d)) - Hex.center(cell)) * 0.5])
	var bridge := base != Base.GROUND
	if bridge:
		for h in halves:
			draw_line(h[0], h[1], DECK_EDGE, 36.0)
		draw_circle(Vector2.ZERO, 18.0, DECK_EDGE)
		draw_circle(Vector2.ZERO, 14.0, DECK)
		if base == Base.WATER:
			for h in halves:
				var dir: Vector2 = (h[1] - h[0]).normalized()
				var perp := Vector2(-dir.y, dir.x)
				var mid: Vector2 = (h[0] + h[1]) * 0.5
				draw_circle(mid + perp * 16.0, 5.0, PILE)
				draw_circle(mid - perp * 16.0, 5.0, PILE)
	else:
		draw_circle(Vector2.ZERO, 12.0, BALLAST)
	for h in halves:
		draw_line(h[0], h[1], DECK if bridge else BALLAST, 28.0 if bridge else 24.0)
	for h in halves:
		var dir: Vector2 = (h[1] - h[0]).normalized()
		var perp := Vector2(-dir.y, dir.x)
		var length: float = h[0].distance_to(h[1])
		var s := 6.0
		while s < length:
			var p: Vector2 = h[0] + dir * s
			draw_line(p - perp * 12.0, p + perp * 12.0, SLEEPER, 4.0)
			s += 12.0
	for h in halves:
		var dir: Vector2 = (h[1] - h[0]).normalized()
		var perp := Vector2(-dir.y, dir.x)
		for side in [-6.0, 6.0]:
			draw_line(h[0] + perp * side - dir * 2.0, h[1] + perp * side, RAIL, 3.0)

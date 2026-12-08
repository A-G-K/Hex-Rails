class_name TrackSign
extends Node2D
## One-way sign on a track tile: an arrow showing the only direction trains may leave.

const BG := Color(0.1, 0.1, 0.12, 0.85)
const RING := Color(1.0, 0.85, 0.2)
const TEXTURE := "res://assets/icons/arrow.png"
const SCALE := 0.42

var cell: Vector2i
var dir := 0
var _arrow: Sprite2D


func setup(c: Vector2i) -> void:
	cell = c
	position = Hex.center(c)
	z_index = 2
	_arrow = Sprite2D.new()
	_arrow.texture = load(TEXTURE)
	_arrow.scale = Vector2(SCALE, SCALE)
	_arrow.modulate = RING
	add_child(_arrow)


func set_dir(d: int) -> void:
	dir = d
	var v := Hex.center(Hex.neighbor(cell, d)) - Hex.center(cell)
	_arrow.rotation = v.angle()
	# Sit a little toward the exit edge so it doesn't hide under the train.
	_arrow.position = v.normalized() * 22.0
	queue_redraw()
	var tw := create_tween()
	_arrow.scale = Vector2(0.55, 0.55)
	tw.tween_property(_arrow, "scale", Vector2(SCALE, SCALE), 0.15)


func _draw() -> void:
	var p := _arrow.position if _arrow else Vector2.ZERO
	draw_circle(p, 16.0, BG)
	draw_arc(p, 16.0, 0, TAU, 24, RING, 2.0)

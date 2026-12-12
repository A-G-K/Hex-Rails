class_name TrackSign
extends Node2D
## One-way sign on a track tile, drawn as a railway signal: a post with a dark signal
## head whose lit green lamp holds an arrow showing the only direction trains may leave,
## above a dim red "no entry" lamp. draw_signal() is shared with the toolbar icon and the
## build hologram so all three look the same.

const BG := Color(0.1, 0.1, 0.12, 0.92)     # signal head
const RING := Color(1.0, 0.85, 0.2)          # head outline
const POST := Color(0.55, 0.56, 0.6)
const LAMP_GO := Color(0.3, 1.0, 0.45)
const LAMP_STOP := Color(0.55, 0.12, 0.1)
const ARROW_TINT := Color(0.05, 0.15, 0.07)
const TEXTURE := "res://assets/icons/arrow.png"
const ARROW := preload("res://assets/icons/arrow.png")
const SCALE := 0.42      # arrow sprite scale of the old disc sign (kept for compatibility)
const OFFSET := 22.0     # how far toward the exit edge the signal stands
# Shape, in pixels at k = 1, with (0, 0) at the foot of the post.
const POST_H := 28.0
const HEAD_W := 26.0
const HEAD_H := 42.0
const LAMP_R := 9.0
const ARROW_SIDE := 15.0
const HEIGHT := POST_H + HEAD_H  # total height above the foot

var cell: Vector2i
var dir := 0
var _angle := 0.0
var _foot := Vector2.ZERO
var _pop := 1.0:
	set(v):
		_pop = v
		queue_redraw()


func setup(c: Vector2i) -> void:
	cell = c
	position = Hex.center(c)
	z_index = 2


func set_dir(d: int) -> void:
	dir = d
	var v := Hex.center(Hex.neighbor(cell, d)) - Hex.center(cell)
	_angle = v.angle()
	# Stand a little toward the exit edge so it doesn't hide under the train.
	_foot = v.normalized() * OFFSET
	_pop = 1.3
	create_tween().tween_property(self, "_pop", 1.0, 0.15)


## The angle the arrow in the green lamp points at (toward the exit neighbour).
func arrow_angle() -> float:
	return _angle


func _draw() -> void:
	draw_signal(self, _foot, Vector2.from_angle(_angle), _pop)


## Draw the signal with its foot at `at`, the green lamp's arrow pointing along `dir_vec`,
## scaled by `k` and multiplied by `tint`. Only the arrow turns; post and head stay upright.
static func draw_signal(ci: CanvasItem, at: Vector2, dir_vec: Vector2, k := 1.0, tint := Color.WHITE) -> void:
	ci.draw_set_transform(at, 0.0, Vector2(k, k))
	# Base plate and post.
	ci.draw_rect(Rect2(-9, -3, 18, 5), BG * tint)
	ci.draw_line(Vector2(0, 0), Vector2(0, -POST_H - 2), Color(0, 0, 0, 0.5) * tint, 6.0)
	ci.draw_line(Vector2(0, 0), Vector2(0, -POST_H - 2), POST * tint, 4.0)
	# Head: a capsule (rect + two half circles) with a thin outline.
	var r := HEAD_W * 0.5
	var top := -POST_H - HEAD_H + r       # centre of the upper round end
	var bot := -POST_H - r                # centre of the lower round end
	ci.draw_circle(Vector2(0, top), r + 1.5, RING * tint)
	ci.draw_circle(Vector2(0, bot), r + 1.5, RING * tint)
	ci.draw_rect(Rect2(-r - 1.5, top, HEAD_W + 3, bot - top), RING * tint)
	ci.draw_circle(Vector2(0, top), r, BG * tint)
	ci.draw_circle(Vector2(0, bot), r, BG * tint)
	ci.draw_rect(Rect2(-r, top, HEAD_W, bot - top), BG * tint)
	# Lit green lamp with a soft glow, holding the arrow.
	var go := Vector2(0, top)
	ci.draw_circle(go, LAMP_R + 3.0, Color(LAMP_GO, 0.3) * tint)
	ci.draw_circle(go, LAMP_R, LAMP_GO * tint)
	# Dim red lamp below.
	ci.draw_circle(Vector2(0, bot), LAMP_R, LAMP_STOP * tint)
	ci.draw_circle(Vector2(0, bot), LAMP_R * 0.45, Color(0.8, 0.25, 0.2, 0.35) * tint)
	# The arrow, rotated to the exit direction.
	ci.draw_set_transform(at + go * k, dir_vec.angle(), Vector2(k, k))
	var sz := Vector2(ARROW_SIDE, ARROW_SIDE)
	ci.draw_texture_rect(ARROW, Rect2(-sz * 0.5, sz), false, ARROW_TINT * tint)
	ci.draw_set_transform(Vector2.ZERO)

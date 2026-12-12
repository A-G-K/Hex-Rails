class_name BuildGhost
extends CanvasGroup
## Hologram preview of what the active build tool would do on the hovered tile: the new
## track tile with the link it would make (only to the tile a drag came from; a click
## lays an unlinked tile), or an existing tile a drag would join, plus the neighbour it
## links to as it will look, a station, a train, the sign direction the next click sets, or, for
## Bulldoze, a red hologram of what would be removed. Drawn as a CanvasGroup so
## overlapping pieces blend as one shape, then recoloured by hologram.gdshader.
## BuildController calls update_for() every frame; it only redraws when something changed.

enum Kind { NONE, TRACK, STATION, TRAIN, SIGN, REMOVE_STATION, REMOVE_SIGN, REMOVE_TRACK }

const SHADER := preload("res://scripts/input/hologram.gdshader")
const BUILD_TINT := Color(0.86, 0.95, 1.0)
const REMOVE_TINT := Color(1.0, 0.42, 0.38)

var main
var kind := Kind.NONE
var cell := Vector2i(-1, -1)
## Directions of the previewed tile's rails (TRACK and REMOVE_TRACK).
var dirs: Array[int] = []
## Direction the previewed sign points (SIGN, REMOVE_SIGN).
var sign_dir := -1

var _shape: Node2D
# Kept for the node's lifetime: a texture loaded inside a draw callback is freed when
# the callback returns (draw calls hold no reference) and renders as a white box.
var _station_tex: Texture2D
var _train_tex: Texture2D
var _key := ""
var _mat: ShaderMaterial


func _ready() -> void:
	_station_tex = load(Station.TEXTURE)
	_train_tex = load(Train.SPRITES[0])
	_mat = ShaderMaterial.new()
	_mat.shader = SHADER
	material = _mat
	_shape = Node2D.new()
	_shape.draw.connect(_draw_shape)
	add_child(_shape)
	visible = false


## Work out the preview for `tool` on cell `c` (valid = the tool may act there).
## from = the tile a track drag came from (BuildController.drag_from), or (-1, -1).
func update_for(tool: int, c: Vector2i, valid: bool, from := Vector2i(-1, -1)) -> void:
	var k := Kind.NONE
	var d: Array[int] = []
	var sd := -1
	if valid and Hex.in_bounds(c):
		var net: TrackNetwork = main.network
		match tool:
			BuildController.Tool.TRACK:
				var joins := net.has(c) and net.has(from) and Hex.dir_between(c, from) >= 0 \
					and not net.has_edge(c, from)
				if not net.has(c) or joins:
					k = Kind.TRACK
					d = TrackTile.mask_dirs(net.predict_mask(c, from))
			BuildController.Tool.STATION:
				k = Kind.STATION
				if not net.has(c):
					d = TrackTile.mask_dirs(net.predict_mask(c))  # the unlinked track laid with it
			BuildController.Tool.TRAIN:
				k = Kind.TRAIN
				d = net.connected_dirs(c)
			BuildController.Tool.SIGN:
				k = Kind.SIGN
				sd = net.next_sign_dir(c)
			BuildController.Tool.BULLDOZE:
				# Same order as Main.bulldoze: station, then sign, then track.
				if main.stations.has(c):
					k = Kind.REMOVE_STATION
				elif net.signs.has(c):
					k = Kind.REMOVE_SIGN
					sd = net.signs[c]
				elif net.has(c):
					k = Kind.REMOVE_TRACK
					d = net.connected_dirs(c)
	var key := "%d|%s|%s|%d" % [k, c, d, sd]
	if key == _key:
		return
	_key = key
	kind = k
	cell = c
	dirs = d
	sign_dir = sd
	visible = k != Kind.NONE
	var removing := k in [Kind.REMOVE_STATION, Kind.REMOVE_SIGN, Kind.REMOVE_TRACK]
	_mat.set_shader_parameter("tint", REMOVE_TINT if removing else BUILD_TINT)
	_shape.queue_redraw()


func _draw_shape() -> void:
	if kind == Kind.NONE:
		return
	var at := Hex.center(cell)
	match kind:
		Kind.TRACK, Kind.REMOVE_TRACK:
			var base := TrackTile.base_for(main.world.terrain_at(cell))
			TrackTile.draw_rails(_shape, at, dirs, base)
			if kind == Kind.TRACK:
				# The neighbour it newly links to, as it will look (a run may straighten
				# into a chord), so the join is visible before releasing.
				for d in dirs:
					var n := Hex.neighbor(cell, d)
					if main.network.has_edge(cell, n):
						continue  # already linked: drawn as it is
					var nb: TrackTile.Base = main.network.tile(n).base if main.network.tile(n) else TrackTile.Base.GROUND
					var nm: int = main.network.masks.get(n, 0) | (1 << ((d + 3) % 6))
					TrackTile.draw_rails(_shape, Hex.center(n), TrackTile.mask_dirs(nm), nb)
		Kind.STATION, Kind.REMOVE_STATION:
			if kind == Kind.STATION and not main.network.has(cell):
				TrackTile.draw_rails(_shape, at, dirs, TrackTile.base_for(main.world.terrain_at(cell)))
			var tex := _station_tex
			var size := tex.get_size() * Station.SPRITE_SCALE
			_shape.draw_texture_rect(tex, Rect2(at + Station.SPRITE_OFFSET - size * 0.5, size), false)
		Kind.TRAIN:
			var heading := TrackTile.dir_offset(dirs[0]) if not dirs.is_empty() else Vector2(-1, 0)
			if TrainViews.has_views(Train.SPRITES[0]):
				# 3D model frame facing along the track (see TrainViews).
				var ft := TrainViews.frame(Train.SPRITES[0], heading)
				var fs := ft.get_size() * Train.SPRITE_SCALE
				_shape.draw_texture_rect(ft, Rect2(at + TrainViews.OFFSET * Train.SPRITE_SCALE - fs * 0.5, fs), false)
				return
			var tex := _train_tex
			var size := tex.get_size() * Train.SPRITE_SCALE
			# Face along the track like a real train (the art faces left; mirror to face right).
			var flip := not dirs.is_empty() and TrackTile.dir_offset(dirs[0]).x > 0.01
			_shape.draw_set_transform(at, 0.0, Vector2(-1 if flip else 1, 1))
			_shape.draw_texture_rect(tex, Rect2(Train.SPRITE_OFFSET * Train.SPRITE_SCALE - size * 0.5, size), false)
			_shape.draw_set_transform(Vector2.ZERO)
		Kind.SIGN, Kind.REMOVE_SIGN:
			if sign_dir < 0:
				return
			var v := TrackTile.dir_offset(sign_dir)
			TrackSign.draw_signal(_shape, at + v.normalized() * TrackSign.OFFSET, v)

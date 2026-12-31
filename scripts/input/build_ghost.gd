class_name BuildGhost
extends CanvasGroup
## Hologram preview of what the active build tool would do on the hovered tile: the new
## track tile with the link it would make (only to the tile a drag came from; a click
## lays an unlinked tile), or an existing tile a drag would join, plus the neighbour it
## links to as it will look, a station building (v0.2.10: no track, on a concrete plate), or, for
## Bulldoze, a red hologram of what would be removed (a building, a platform with its track, or track). Drawn as a CanvasGroup so
## overlapping pieces blend as one shape, then recoloured by hologram.gdshader.
## BuildController calls update_for() every frame; it only redraws when something changed.

enum Kind { NONE, TRACK, STATION, REMOVE_STATION, REMOVE_TRACK, REMOVE_PLATFORM }

const SHADER := preload("res://scripts/input/hologram.gdshader")
const BUILD_TINT := Color(0.86, 0.95, 1.0)
const REMOVE_TINT := Color(1.0, 0.42, 0.38)

var main
var kind := Kind.NONE
var cell := Vector2i(-1, -1)
## Directions of the previewed tile's rails (TRACK and REMOVE_TRACK).
var dirs: Array[int] = []

var _shape: Node2D
# Kept for the node's lifetime: a texture loaded inside a draw callback is freed when
# the callback returns (draw calls hold no reference) and renders as a white box.
var _station_tex: Texture2D
var _key := ""
var _mat: ShaderMaterial


func _ready() -> void:
	_station_tex = load(Station.TEXTURE)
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
				k = Kind.STATION  # the building only (no track, v0.2.10)
			BuildController.Tool.BULLDOZE:
				# Same order as Main.bulldoze: a station building, a platform (back to plain track), then track.
				if main.station_buildings.has(c):
					k = Kind.REMOVE_STATION
				elif main.stations.has(c):
					k = Kind.REMOVE_PLATFORM
					d = net.connected_dirs(c)
				elif net.has(c):
					k = Kind.REMOVE_TRACK
					d = net.connected_dirs(c)
	var key := "%d|%s|%s" % [k, c, d]
	if key == _key:
		return
	_key = key
	kind = k
	cell = c
	dirs = d
	visible = k != Kind.NONE
	var removing := k in [Kind.REMOVE_STATION, Kind.REMOVE_TRACK, Kind.REMOVE_PLATFORM]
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
					var nm: int = main.network.mask_after_link(n, (d + 3) % 6)
					TrackTile.draw_rails(_shape, Hex.center(n), TrackTile.mask_dirs(nm), nb)
		Kind.REMOVE_PLATFORM:
			# The platform slab and its track both go: a hex plate under the rails, all red.
			_shape.draw_colored_polygon(Hex.corners(at, 0.78), Color(1, 1, 1, 0.85))
			var tt: TrackTile = main.network.tile(cell)
			TrackTile.draw_rails(_shape, at, dirs, TrackTile.base_for(main.world.terrain_at(cell)), true,
				tt.lone_axis if tt else 0)
		Kind.STATION, Kind.REMOVE_STATION:
			if kind == Kind.STATION:
				_shape.draw_colored_polygon(Hex.corners(at, 0.92), Color(1, 1, 1, 0.55))  # the concrete it stands on
			var tex := _station_tex
			var size := tex.get_size() * Station.SPRITE_SCALE
			_shape.draw_texture_rect(tex, Rect2(at + Station.SPRITE_OFFSET - size * 0.5, size), false)

class_name TrackNetwork
extends Node2D
## All track on the map: which tiles connect to which, one-way signs, and routing.
## Tiles never link up on their own: a new tile links only to the tile it was dragged from,
## so track can run side by side; link() joins two existing tiles.
## Owns a TrackTile node per tile and a TrackSign per sign. The tiles sit in a CanvasGroup
## with track_bob.gdshader, so the rails sag under trains and spring back behind them.

const BOB_SHADER := preload("res://scripts/rail/track_bob.gdshader")
const MAX_CARS := 64   # must match MAX_CARS in the shader
const MAX_WAKES := 32  # must match MAX_WAKES in the shader
const NO_CELL := Vector2i(-1, -1)

var map: WorldMap
## Set by the owner: returns a PackedVector2Array of world positions of every locomotive
## and visible carriage (where the rails should sag).
var train_points: Callable = func() -> PackedVector2Array: return PackedVector2Array()
var masks := {}   # Vector2i -> bitmask of connected directions (Hex direction order)
var signs := {}   # Vector2i -> the one direction trains may leave that tile by
var version := 0  # bumps on every change; invalidates cached paths

var _tiles := {}       # Vector2i -> TrackTile
var _sign_nodes := {}  # Vector2i -> TrackSign
var _tile_layer: CanvasGroup
var _sign_layer: Node2D
var _bob_mat: ShaderMaterial
var _bob := {"depth": 6.0, "radius": 44.0, "wake_duration": 0.5, "wobbles": 2.5}  # shader defaults
var _wakes: Array[Dictionary] = []  # {pos: world Vector2, age: float}
var _path_cache := {}
var _cache_version := -1


func _ready() -> void:
	_tile_layer = CanvasGroup.new()
	_bob_mat = ShaderMaterial.new()
	_bob_mat.shader = BOB_SHADER
	_tile_layer.material = _bob_mat
	add_child(_tile_layer)
	for key in _bob:
		var v = RenderingServer.shader_get_parameter_default(BOB_SHADER.get_rid(), key)
		if v != null:
			_bob[key] = float(v)
	_sign_layer = Node2D.new()
	add_child(_sign_layer)


func has(c: Vector2i) -> bool:
	return masks.has(c)


func tile_count() -> int:
	return masks.size()


func tile(c: Vector2i) -> TrackTile:
	return _tiles.get(c)


## Add track to a tile (already paid for). It links only to `from` (the tile the player
## dragged from) when that is a neighbouring track tile; otherwise it has no links.
func add_tile(c: Vector2i, from := NO_CELL) -> void:
	if masks.has(c):
		return
	map.clear_forest(c)
	var base := TrackTile.base_for(map.terrain_at(c))
	var t := TrackTile.new()
	t.setup(c, base)
	_tile_layer.add_child(t)
	_tiles[c] = t
	masks[c] = 0
	var d := Hex.dir_between(c, from)
	if d >= 0 and masks.has(from):
		masks[c] |= 1 << d
		masks[from] |= 1 << ((d + 3) % 6)
		_tiles[from].set_mask(masks[from])
	t.set_mask(masks[c])
	_touch()


## Link two neighbouring track tiles both ways. False if either has no track, they
## aren't neighbours, or they are already linked.
func link(a: Vector2i, b: Vector2i) -> bool:
	var d := Hex.dir_between(a, b)
	if d < 0 or not masks.has(a) or not masks.has(b) or has_edge(a, b):
		return false
	masks[a] |= 1 << d
	masks[b] |= 1 << ((d + 3) % 6)
	_tiles[a].set_mask(masks[a])
	_tiles[b].set_mask(masks[b])
	_touch()
	return true


func remove_tile(c: Vector2i) -> void:
	if not masks.has(c):
		return
	for d in 6:
		if (masks[c] >> d) & 1 == 1:
			var n := Hex.neighbor(c, d)
			masks[n] &= ~(1 << ((d + 3) % 6))
			_tiles[n].set_mask(masks[n])
			_repair_sign(n)
	remove_sign(c)
	masks.erase(c)
	_tiles[c].queue_free()
	_tiles.erase(c)
	_touch()


func connected_dirs(c: Vector2i) -> Array[int]:
	var out: Array[int] = []
	for d in 6:
		if (masks.get(c, 0) >> d) & 1 == 1:
			out.append(d)
	return out


func has_edge(a: Vector2i, b: Vector2i) -> bool:
	var d := Hex.dir_between(a, b)
	return d >= 0 and (masks.get(a, 0) >> d) & 1 == 1


## Whether a train may leave tile c in direction d (track exists and no sign forbids it).
func can_exit(c: Vector2i, d: int) -> bool:
	if (masks.get(c, 0) >> d) & 1 == 0:
		return false
	return not signs.has(c) or signs[c] == d


func can_move(a: Vector2i, b: Vector2i) -> bool:
	var d := Hex.dir_between(a, b)
	return d >= 0 and can_exit(a, d)


## Shortest route from a to b obeying one-way signs. Empty if unreachable.
func find_path(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not masks.has(a) or not masks.has(b):
		return out
	if _cache_version != version or _path_cache.size() > 4000:
		_path_cache.clear()
		_cache_version = version
	var key := Hex.id(a) * Hex.W * Hex.H + Hex.id(b)
	if _path_cache.has(key):
		return _path_cache[key]
	var prev := {a: a}
	var queue: Array[Vector2i] = [a]
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		if c == b:
			break
		for d in 6:
			if not can_exit(c, d):
				continue
			var n := Hex.neighbor(c, d)
			if not prev.has(n):
				prev[n] = c
				queue.append(n)
	if prev.has(b):
		var c := b
		while c != a:
			out.push_front(c)
			c = prev[c]
		out.push_front(a)
	_path_cache[key] = out
	return out


# ---------------------------------------------------------------- signs

## Place a sign, or turn an existing one to the tile's next track direction.
## Returns the new direction, or -1 if the tile has no track to point along.
func cycle_sign(c: Vector2i) -> int:
	var d := next_sign_dir(c)
	if d < 0:
		return -1
	_set_sign(c, d)
	return d


## Where trains pass through tile c (its centre, or the middle of a straight chord;
## see TrackTile.is_chord). Uses the tile's current connections.
func anchor(c: Vector2i) -> Vector2:
	return Hex.center(c) + TrackTile.anchor_offset(masks.get(c, 0))


## Midpoint of the edge shared by neighbouring tiles a and b (where their rails meet).
static func edge_mid(a: Vector2i, b: Vector2i) -> Vector2:
	return (Hex.center(a) + Hex.center(b)) * 0.5


## The direction cycle_sign would set on c: the first track direction for a new sign,
## else the next one round. -1 when c has no connected track.
func next_sign_dir(c: Vector2i) -> int:
	var dirs := connected_dirs(c)
	if dirs.is_empty():
		return -1
	if signs.has(c):
		return dirs[(dirs.find(signs[c]) + 1) % dirs.size()]
	return dirs[0]


## The connection mask c would have after add_tile(c, from) or, for an existing tile,
## after link(from, c): only the link to `from` (a neighbouring track tile) is added.
func predict_mask(c: Vector2i, from := NO_CELL) -> int:
	var m: int = masks.get(c, 0)
	var d := Hex.dir_between(c, from)
	if d >= 0 and masks.has(from):
		m |= 1 << d
	return m


func _set_sign(c: Vector2i, d: int) -> void:
	signs[c] = d
	if not _sign_nodes.has(c):
		var s := TrackSign.new()
		_sign_layer.add_child(s)
		s.setup(c)
		_sign_nodes[c] = s
	_sign_nodes[c].set_dir(d)
	_touch()


func remove_sign(c: Vector2i) -> bool:
	if not signs.has(c):
		return false
	signs.erase(c)
	_sign_nodes[c].queue_free()
	_sign_nodes.erase(c)
	_touch()
	return true


## After a neighbour is removed, point the sign at a remaining track or drop it.
func _repair_sign(c: Vector2i) -> void:
	if signs.has(c) and (masks[c] >> signs[c]) & 1 == 0:
		var dirs := connected_dirs(c)
		if dirs.is_empty():
			remove_sign(c)
		else:
			_set_sign(c, dirs[0])


# ---------------------------------------------------------------- effects

## A spring-back pulse on the rails at a world position (left behind a passing train).
func add_wake(world_pos: Vector2) -> void:
	if _wakes.size() >= MAX_WAKES:
		_wakes.pop_front()
	_wakes.append({"pos": world_pos, "age": 0.0})


func wake_count() -> int:
	return _wakes.size()


## How far the rails at world_pos are pushed down right now, as a fraction of the shader's
## depth (0 = at rest, 1 = full sag, negative = springing up). Same maths as the shader,
## in world pixels; for tests and gameplay checks.
func track_bob_at(world_pos: Vector2) -> float:
	var r: float = _bob["radius"]
	var sag := 0.0
	for p in train_points.call():
		sag = maxf(sag, 1.0 - smoothstep(0.0, r, world_pos.distance_to(p)))
	var wake := 0.0
	for w in _wakes:
		var k: float = w["age"] / _bob["wake_duration"]
		if k >= 1.0:
			continue
		var falloff := 1.0 - smoothstep(0.0, r, world_pos.distance_to(w["pos"]))
		wake += falloff * (1.0 - k) * (1.0 - k) * cos(k * PI * _bob["wobbles"])
	return clampf(sag + wake, -1.0, 1.0)


func _process(delta: float) -> void:
	for w in _wakes:
		w["age"] += delta
	_wakes = _wakes.filter(func(w): return w["age"] < _bob["wake_duration"])
	_update_bob()


## Feed the shader this frame's car points and wakes, in viewport pixels.
func _update_bob() -> void:
	var xf := get_viewport().get_canvas_transform()
	var cars: PackedVector2Array = train_points.call()
	var n := mini(cars.size(), MAX_CARS)
	var car_px := PackedVector2Array()
	car_px.resize(MAX_CARS)
	for i in n:
		car_px[i] = xf * cars[i]
	var wake_px := PackedVector2Array()
	var wake_age := PackedFloat32Array()
	wake_px.resize(MAX_WAKES)
	wake_age.resize(MAX_WAKES)
	for i in _wakes.size():
		wake_px[i] = xf * (_wakes[i]["pos"] as Vector2)
		wake_age[i] = _wakes[i]["age"]
	_bob_mat.set_shader_parameter("car_pos", car_px)
	_bob_mat.set_shader_parameter("car_count", n)
	_bob_mat.set_shader_parameter("wake_pos", wake_px)
	_bob_mat.set_shader_parameter("wake_age", wake_age)
	_bob_mat.set_shader_parameter("wake_count", _wakes.size())
	_bob_mat.set_shader_parameter("zoom", xf.get_scale().x)


func _touch() -> void:
	version += 1

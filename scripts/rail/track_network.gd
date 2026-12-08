class_name TrackNetwork
extends Node2D
## All track on the map: which tiles connect to which, one-way signs, and routing.
## Owns a TrackTile node per tile (drawing + bob) and a TrackSign per sign.

var map: WorldMap
var masks := {}   # Vector2i -> bitmask of connected directions (Hex direction order)
var signs := {}   # Vector2i -> the one direction trains may leave that tile by
var version := 0  # bumps on every change; invalidates cached paths

var _tiles := {}       # Vector2i -> TrackTile
var _sign_nodes := {}  # Vector2i -> TrackSign
var _tile_layer: Node2D
var _sign_layer: Node2D
var _path_cache := {}
var _cache_version := -1


func _ready() -> void:
	_tile_layer = Node2D.new()
	add_child(_tile_layer)
	_sign_layer = Node2D.new()
	add_child(_sign_layer)


func has(c: Vector2i) -> bool:
	return masks.has(c)


func tile_count() -> int:
	return masks.size()


func tile(c: Vector2i) -> TrackTile:
	return _tiles.get(c)


## Add track to a tile (already paid for) and link it to every neighbouring track tile.
func add_tile(c: Vector2i) -> void:
	if masks.has(c):
		return
	map.clear_forest(c)
	var base := TrackTile.base_for(map.terrain_at(c))
	var t := TrackTile.new()
	t.setup(c, base)
	_tile_layer.add_child(t)
	_tiles[c] = t
	masks[c] = 0
	for d in 6:
		var n := Hex.neighbor(c, d)
		if masks.has(n):
			masks[c] |= 1 << d
			masks[n] |= 1 << ((d + 3) % 6)
			_tiles[n].set_mask(masks[n])
	t.set_mask(masks[c])
	_touch()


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


## The direction cycle_sign would set on c: the first track direction for a new sign,
## else the next one round. -1 when c has no connected track.
func next_sign_dir(c: Vector2i) -> int:
	var dirs := connected_dirs(c)
	if dirs.is_empty():
		return -1
	if signs.has(c):
		return dirs[(dirs.find(signs[c]) + 1) % dirs.size()]
	return dirs[0]


## The connection mask a new tile at c would get from add_tile (one bit per neighbouring
## track tile). For an existing tile, its current mask.
func predict_mask(c: Vector2i) -> int:
	if masks.has(c):
		return masks[c]
	var m := 0
	for d in 6:
		if masks.has(Hex.neighbor(c, d)):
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

func bump(c: Vector2i) -> void:
	if _tiles.has(c):
		_tiles[c].bob()


func _touch() -> void:
	version += 1

class_name TrackNetwork
extends Node2D
## All track on the map: which tiles connect to which, and routing.
## Tiles never link up on their own: a new tile links only to the tile it was dragged from,
## so track can run side by side; link() joins two existing tiles.
## Owns a TrackTile node per tile (drawing + bob).

const NO_CELL := Vector2i(-1, -1)

var map: WorldMap
## Whether neighbouring tiles a and b may be linked (add_tile's `from` link and link() ask it).
## Main injects "not two platforms of the same station" (v0.2.10), so side-by-side platforms stay apart.
var can_link: Callable = func(_a: Vector2i, _b: Vector2i) -> bool: return true
## Whether tile c is a platform (Main injects it). A platform holds at most 2 links, and a second link
## must be straight across (d+3) or a gentle bend (d+2 / d+4) from the first, never a sharp one
## (d+1 / d+5): a new link that doesn't fit reorients it (_platform_keep), see add_tile / link / predict_mask.
var platform_rule: Callable = func(_c: Vector2i) -> bool: return false
var masks := {}   # Vector2i -> bitmask of connected directions (Hex direction order)
var version := 0  # bumps on every change; invalidates cached paths

var _tiles := {}       # Vector2i -> TrackTile
var _tile_layer: Node2D
var _path_cache := {}
var _cache_version := -1


func _ready() -> void:
	_tile_layer = Node2D.new()
	add_child(_tile_layer)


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
	if d >= 0 and masks.has(from) and can_link.call(c, from):
		_make_room(c, d)
		_make_room(from, (d + 3) % 6)
		masks[c] |= 1 << d
		masks[from] |= 1 << ((d + 3) % 6)
		_tiles[from].set_mask(masks[from])
	t.set_mask(masks[c])
	_touch()


## Link two neighbouring track tiles both ways. False if either has no track, they
## aren't neighbours, they are already linked, or can_link refuses.
func link(a: Vector2i, b: Vector2i) -> bool:
	var d := Hex.dir_between(a, b)
	if d < 0 or not masks.has(a) or not masks.has(b) or has_edge(a, b) or not can_link.call(a, b):
		return false
	_make_room(a, d)
	_make_room(b, (d + 3) % 6)
	masks[a] |= 1 << d
	masks[b] |= 1 << ((d + 3) % 6)
	_tiles[a].set_mask(masks[a])
	_tiles[b].set_mask(masks[b])
	_touch()
	return true


## Whether two links of a platform at directions d1 and d2 may stay together: straight (d+3) or a
## gentle bend (d+2 / d+4).
static func platform_pair_ok(d1: int, d2: int) -> bool:
	var k := posmod(d2 - d1, 6)
	return k >= 2 and k <= 4


## The mask platform tile c would have after gaining a link at direction d: d plus the one existing
## link that pairs with it (straight preferred, then a gentle bend); the other links are dropped.
## Not a platform (platform_rule): mask | d.
func _platform_keep(c: Vector2i, mask: int, d: int) -> int:
	if not platform_rule.call(c):
		return mask | (1 << d)
	var keep := -1
	for e in 6:
		if e == d or (mask >> e) & 1 == 0 or not platform_pair_ok(d, e):
			continue
		if keep < 0 or posmod(e - d, 6) == 3:
			keep = e
	return (1 << d) | ((1 << keep) if keep >= 0 else 0)


## The mask c would have after gaining a link at direction d (the platform rule applied, see
## _platform_keep); c without track: just that link. The build ghost previews neighbours with it.
func mask_after_link(c: Vector2i, d: int) -> int:
	if not masks.has(c):
		return 1 << d
	return _platform_keep(c, masks[c], d)


## Before platform c gains a link at d: cut its links that _platform_keep drops (both sides).
func _make_room(c: Vector2i, d: int) -> void:
	if not masks.has(c) or not platform_rule.call(c):
		return
	var keep := _platform_keep(c, masks[c], d)
	for e in 6:
		if e != d and (masks[c] >> e) & 1 == 1 and (keep >> e) & 1 == 0:
			unlink(c, Hex.neighbor(c, e))


## Platform c (just made one, Main.place_platform): keep at most a valid pair of its links (straight
## first, then a gentle bend; ties: the axis pointing most along `away`, the direction from the
## station building), else the single link pointing most along `away`; cut the rest.
func reorient_platform(c: Vector2i, away: Vector2) -> void:
	var dirs := connected_dirs(c)
	if dirs.size() <= 1 or (dirs.size() == 2 and platform_pair_ok(dirs[0], dirs[1])):
		return
	var keep: Array[int] = []
	var best := -INF
	for i in dirs.size():
		for j in range(i + 1, dirs.size()):
			if not platform_pair_ok(dirs[i], dirs[j]):
				continue
			var axis := edge_mid(c, Hex.neighbor(c, dirs[j])) - edge_mid(c, Hex.neighbor(c, dirs[i]))
			var score := absf(axis.normalized().dot(away)) + (10.0 if posmod(dirs[j] - dirs[i], 6) == 3 else 0.0)
			if score > best:
				best = score
				keep = [dirs[i], dirs[j]]
	if keep.is_empty():
		for d in dirs:
			var score := (Hex.center(Hex.neighbor(c, d)) - Hex.center(c)).normalized().dot(away)
			if score > best:
				best = score
				keep = [d]
	for d in dirs:
		if not keep.has(d):
			unlink(c, Hex.neighbor(c, d))


## Cut the link between neighbouring tiles a and b (both keep their track). False if not linked.
func unlink(a: Vector2i, b: Vector2i) -> bool:
	if not has_edge(a, b):
		return false
	var d := Hex.dir_between(a, b)
	masks[a] &= ~(1 << d)
	masks[b] &= ~(1 << ((d + 3) % 6))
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
	masks.erase(c)
	_tiles[c].queue_free()
	_tiles.erase(c)
	_touch()


## A junction: a track tile with more than two links (see Traffic's junction clusters).
func is_junction(c: Vector2i) -> bool:
	var m: int = masks.get(c, 0)
	var n := 0
	for d in 6:
		n += (m >> d) & 1
	return n > 2


func connected_dirs(c: Vector2i) -> Array[int]:
	var out: Array[int] = []
	for d in 6:
		if (masks.get(c, 0) >> d) & 1 == 1:
			out.append(d)
	return out


func has_edge(a: Vector2i, b: Vector2i) -> bool:
	var d := Hex.dir_between(a, b)
	return d >= 0 and (masks.get(a, 0) >> d) & 1 == 1


## Whether a train may leave tile c in direction d (there is track that way).
func can_exit(c: Vector2i, d: int) -> bool:
	return (masks.get(c, 0) >> d) & 1 == 1


## Quickest route from a to b over the links (Dijkstra on estimated travel time, see _search).
## Empty if unreachable. A->B and B->A always use the same tiles: the search runs from the
## lower-id end and the other direction is its reverse. The result is cached per network
## version; do not modify it.
## `avoid` (cell -> anything): tiles the route may not enter (a detour around other trains, see
## Traffic). Such searches run a -> b, aren't cached, and are empty if b itself is avoided.
## `allowed` (cell -> anything): when not empty, the route may use only these cells (plus a and
## b), e.g. a line's covered cells (TrainLine.covered_cells). Cached per allowed set: by
## `allowed_key` when given (non-zero, e.g. TrainLine.covered_key), else by allowed.hash().
func find_path(a: Vector2i, b: Vector2i, avoid := {}, allowed := {}, allowed_key := 0) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not masks.has(a) or not masks.has(b):
		return out
	if _cache_version != version or _path_cache.size() > 4000:
		_path_cache.clear()
		_cache_version = version
		_build_cost_tables()
	if not avoid.is_empty():
		return out if avoid.has(b) else _search(a, b, avoid, allowed)
	var key: Variant = Hex.id(a) * Hex.W * Hex.H + Hex.id(b)
	if not allowed.is_empty():
		# allowed_key (e.g. TrainLine.covered_key, hashed once per route rebuild) saves hashing the set.
		key = "%d|%d|%d" % [key, allowed.size(), allowed_key if allowed_key != 0 else allowed.hash()]
	if _path_cache.has(key):
		return _path_cache[key]
	var forward := Hex.id(a) <= Hex.id(b)
	var path := _search(a, b, {}, allowed) if forward else _search(b, a, {}, allowed)
	if not forward:
		path.reverse()
	_path_cache[key] = path
	return path


## For a leg with no route (find_path(from, to) empty): the route from `from` to the tile reachable
## over the links that is nearest `to` on screen (ties: fewer tiles away). [from] when nothing nearer
## is reachable; empty when `from` has no track. Draw-only (LineOverlay's unreachable legs).
func closest_reachable_path(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not masks.has(from):
		return out
	var goal := Hex.center(to)
	var hops := {from: 0}
	var queue: Array[Vector2i] = [from]
	var best := from
	var best_d := Hex.center(from).distance_to(goal)
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		var dd := Hex.center(c).distance_to(goal)
		if dd < best_d - 0.01 or (absf(dd - best_d) <= 0.01 and hops[c] < hops[best]):
			best = c
			best_d = dd
		for d in connected_dirs(c):
			var n := Hex.neighbor(c, d)
			if not hops.has(n) and masks.has(n):
				hops[n] = hops[c] + 1
				queue.append(n)
	if best == from:
		out.append(from)
		return out
	return find_path(from, best)


# ---------------------------------------------------------------- route cost

const _TIME_UNIT := 10000.0   # path costs are whole 1/10000 s, so equal routes tie exactly
const _STATE_BITS := 26       # heap entry = cost << _STATE_BITS | state

var _max_speed := 260.0
var _accel := 180.0
var _brake := 300.0
var _corner_curve: Array = []   # [[angle degrees, speed factor], ...] sorted by angle
var _terrain_factor := {}       # GameData.Terrain value -> speed factor


func _build_cost_tables() -> void:
	_max_speed = Config.num("train.max_speed")
	_accel = Config.num("train.acceleration")
	_brake = Config.num("train.braking")
	_corner_curve = []
	var cf: Dictionary = Config.value("train.corner_speed_factor")
	for k in cf:
		_corner_curve.append([float(k), float(cf[k])])
	_corner_curve.sort_custom(func(x, y): return x[0] < y[0])
	_terrain_factor = {}
	var names := GameData.Terrain.keys()
	var ts: Dictionary = Config.value("train.terrain_speed")
	for k in ts:
		var idx := names.find(str(k).to_upper())
		if idx >= 0:
			_terrain_factor[GameData.Terrain[names[idx]]] = float(ts[k])


func _terrain_speed(c: Vector2i) -> float:
	return _terrain_factor.get(map.terrain_at(c), 1.0)


## Speed fraction for a turn of `deg` degrees (same curve as Train._corner_factor).
func _corner_factor(deg: float) -> float:
	if _corner_curve.is_empty():
		return 1.0
	var prev: Array = _corner_curve[0]
	if deg <= prev[0]:
		return prev[1]
	for pt in _corner_curve:
		if deg <= pt[0]:
			return lerpf(prev[1], pt[1], (deg - prev[0]) / maxf(pt[0] - prev[0], 0.001))
		prev = pt
	return prev[1]


## Seconds lost taking a corner of the angle between vectors u and v at top speed `top`: braking
## from top to the corner speed and accelerating back, minus the time the same distance would
## take at top speed.
func _corner_cost(u: Vector2, v: Vector2, top: float) -> float:
	if u.length_squared() < 0.01 or v.length_squared() < 0.01:
		return 0.0
	var cv := minf(top, _max_speed * _corner_factor(rad_to_deg(absf(u.angle_to(v)))))
	var dv := top - cv
	return dv * dv / (2.0 * top) * (1.0 / _brake + 1.0 / _accel)


## Dijkstra from a to b over states (tile, direction we entered it by), so corners can be priced.
## Step cost: length (anchor -> edge midpoint -> anchor) / allowed speed (terrain of both tiles)
## plus the corner losses at the edge midpoint and at the anchor we leave. Ties go to the
## lower state (tile id, entry direction), so the result is deterministic. Tiles in `avoid` are
## never entered; when `allowed` isn't empty, only its tiles (and b) are.
func _search(a: Vector2i, b: Vector2i, avoid := {}, allowed := {}) -> Array[Vector2i]:
	var limited := not allowed.is_empty()
	var out: Array[Vector2i] = []
	var anchors := {}
	var start := Hex.id(a) * 7 + 6
	var best := {start: 0}
	var prev := {start: -1}
	var heap := PackedInt64Array([start])   # cost 0
	var goal := -1
	while not heap.is_empty():
		var top := heap[0]
		var last: int = heap[heap.size() - 1]
		heap.resize(heap.size() - 1)
		if not heap.is_empty():
			heap[0] = last
			_sift_down(heap, 0)
		var s: int = top & ((1 << _STATE_BITS) - 1)
		var cost: int = top >> _STATE_BITS
		if cost > best[s]:
			continue
		var c := Hex.cell(s / 7)
		if c == b:
			goal = s
			break
		var came := s % 7
		var ca: Vector2 = _anchor_cached(anchors, c)
		var tc := _terrain_speed(c)
		for d in 6:
			if not can_exit(c, d):
				continue
			var n := Hex.neighbor(c, d)
			if avoid.has(n) or (limited and n != b and not allowed.has(n)):
				continue
			var na: Vector2 = _anchor_cached(anchors, n)
			var mid := edge_mid(c, n)
			var top_speed := _max_speed * minf(tc, _terrain_speed(n))
			var t := (ca.distance_to(mid) + mid.distance_to(na)) / top_speed
			t += _corner_cost(mid - ca, na - mid, top_speed)
			if came < 6:
				var pc := Hex.neighbor(c, (came + 3) % 6)   # the tile we came from
				t += _corner_cost(ca - edge_mid(pc, c), mid - ca, top_speed)
			var ncost := cost + int(round(t * _TIME_UNIT))
			var ns := Hex.id(n) * 7 + d
			if not best.has(ns) or ncost < best[ns] or (ncost == best[ns] and s < prev[ns]):
				best[ns] = ncost
				prev[ns] = s
				heap.append((ncost << _STATE_BITS) | ns)
				_sift_up(heap, heap.size() - 1)
	if goal < 0:
		return out
	var st := goal
	while st >= 0:
		out.push_front(Hex.cell(st / 7))
		st = prev[st]
	return out


func _anchor_cached(cache: Dictionary, c: Vector2i) -> Vector2:
	if not cache.has(c):
		cache[c] = anchor(c)
	return cache[c]


func _sift_up(h: PackedInt64Array, i: int) -> void:
	var v := h[i]
	while i > 0:
		var p := (i - 1) >> 1
		if h[p] <= v:
			break
		h[i] = h[p]
		i = p
	h[i] = v


func _sift_down(h: PackedInt64Array, i: int) -> void:
	var n := h.size()
	var v := h[i]
	while true:
		var l := 2 * i + 1
		if l >= n:
			break
		if l + 1 < n and h[l + 1] < h[l]:
			l += 1
		if h[l] >= v:
			break
		h[i] = h[l]
		i = l
	h[i] = v


## Where trains pass through tile c (its centre, or the middle of a straight chord;
## see TrackTile.is_chord). Uses the tile's current connections.
func anchor(c: Vector2i) -> Vector2:
	return Hex.center(c) + TrackTile.anchor_offset(masks.get(c, 0))


## Midpoint of the edge shared by neighbouring tiles a and b (where their rails meet).
static func edge_mid(a: Vector2i, b: Vector2i) -> Vector2:
	return (Hex.center(a) + Hex.center(b)) * 0.5


## The connection mask c would have after add_tile(c, from) or, for an existing tile,
## after link(from, c): only the link to `from` (a neighbouring track tile) is added, when can_link
## allows it; a platform drops the links platform_rule says it must (_platform_keep).
func predict_mask(c: Vector2i, from := NO_CELL) -> int:
	var m: int = masks.get(c, 0)
	var d := Hex.dir_between(c, from)
	if d >= 0 and masks.has(from) and (m >> d) & 1 == 0 and can_link.call(c, from):
		m = _platform_keep(c, m, d) if masks.has(c) else m | (1 << d)
	return m


# ---------------------------------------------------------------- effects

## Dip the track tile on c under a train that just reached it (it springs back).
func bob_tile(c: Vector2i) -> void:
	if _tiles.has(c):
		_tiles[c].bob()


func _touch() -> void:
	version += 1

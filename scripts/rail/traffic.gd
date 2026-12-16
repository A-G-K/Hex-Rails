class_name Traffic
extends Node
## Train congestion: one train per track tile. Main creates it before the train layer, so its
## _process (update) runs before the trains move each frame.
##
## Occupancy: a train occupies the tile of its locomotive (`cell`), the tile it is entering
## (`next_cell`, claimed before it enters) and the tile under each DRAWN carriage (one per kind of
## cargo aboard; an empty train is just the locomotive). Each occupied tile has one holder: the
## train that got there first (claim()) keeps it until it has left. Other trains may not enter a
## held tile (blocker()); they stop at the end of their segment and wait (Train.State.WAITING), so
## followers queue up. Station tiles follow the same rule (Train._target_cell picks a free one).
## Blocked trains try a detour first (Train._detour, TrackNetwork.find_path with an avoid set).
##
## Junctions: a track tile with more than two links (TrackNetwork.is_junction). Linked junction
## tiles form one cluster (recomputed when network.version changes). A train enters a cluster only
## after reserving every tile of its route through it plus the first tile after it (try_enter);
## none of these may be held or reserved by another train. Reservations are released as soon as
## the train has left a tile (or changed plans and no longer heads for it).
##
## Passing: two trains in a pass pair (allow_pass) ignore each other's tiles and slow down to
## train.passing_speed_factor near each other (Train.conflict_distance). Trains pair up when there
## is no way around the blocking train, on a deadlock, or after waiting train.block_timeout. A pair
## is dropped once the two trains have shared a tile and separated again (or never met for
## 3 × block_timeout).

const NO_CELL := Vector2i(-1, -1)

var main  # Main: trains, network, sim_delta()

var _holder := {}       # cell -> Train holding it
var _occ := {}          # Train -> {cell: true}: tiles it occupies (this frame, plus live claims)
var _res := {}          # cell -> Train: junction cluster reservations
var _pairs := {}        # "id_id" -> {a: Train, b: Train, met: bool, age: float}
var _waits := {}        # Train -> Train it waits for
var _cluster := {}      # junction cell -> cluster id
var _clusters: Array = []   # cluster id -> Array[Vector2i]
var _cluster_version := -1


func _process(real_delta: float) -> void:
	if main == null:
		return
	update(main.sim_delta(real_delta))


## Recompute occupancy and holders from where every train is now, drop finished reservations,
## pass pairs and stale waits. `delta` is game time (ages unmet pass pairs).
func update(delta := 0.0) -> void:
	_ensure_clusters()
	var occ := {}
	for t in main.trains:
		if is_instance_valid(t):
			occ[t] = tiles_of(t)
	var holder := {}
	for c in _holder:
		var h = _holder[c]
		if is_instance_valid(h) and occ.has(h) and occ[h].has(c):
			holder[c] = h
	for t in main.trains:  # in purchase order: on a tie the older train holds the tile
		if not occ.has(t):
			continue
		for c in occ[t]:
			if not holder.has(c):
				holder[c] = t
	_holder = holder
	_occ = occ
	for c in _res.keys():
		var t = _res[c]
		if not is_instance_valid(t) or not occ.has(t) or not (occ[t].has(c) or t.upcoming(c)):
			_res.erase(c)
	for k in _pairs.keys():
		var p: Dictionary = _pairs[k]
		if not occ.has(p["a"]) or not occ.has(p["b"]):
			_pairs.erase(k)
			continue
		if _shares(occ[p["a"]], occ[p["b"]]):
			p["met"] = true
		elif p["met"]:
			_pairs.erase(k)
		else:
			p["age"] += delta
			if p["age"] > 3.0 * Config.num("train.block_timeout"):
				_pairs.erase(k)
	for t in _waits.keys():
		if not occ.has(t) or not is_instance_valid(_waits[t]):
			_waits.erase(t)


## The tiles train t occupies now: its locomotive's tile, the tile it is entering, and the tiles
## under its drawn carriages.
func tiles_of(t: Train) -> Dictionary:
	var out := {t.cell: true}
	if t.next_cell != NO_CELL:
		out[t.next_cell] = true
	for p in t.car_points():
		var c := Hex.from_pixel(p)
		if main.network.has(c):
			out[c] = true
	return out


func _shares(a: Dictionary, b: Dictionary) -> bool:
	for c in a:
		if b.has(c):
			return true
	return false


## The train holding tile c (standing on it, entering it or with a carriage on it), or null.
func holder(c: Vector2i) -> Train:
	var h = _holder.get(c)
	return h if is_instance_valid(h) else null


## Train t takes tile c as it heads in (or arrives). Doesn't take it from another holder.
func claim(t: Train, c: Vector2i) -> void:
	if holder(c) == null:
		_holder[c] = t
	if not _occ.has(t):
		_occ[t] = {}
	_occ[t][c] = true


## The train that keeps t out of tile c (holds or reserved it, and isn't passing t), or null.
func blocker(t: Train, c: Vector2i) -> Train:
	var h := holder(c)
	if h != null and h != t and not passing(t, h):
		return h
	var r = _res.get(c)
	if is_instance_valid(r) and r != t and not passing(t, r):
		return r
	return null


## Can t enter path[i] now? Returns the blocking train, or null. When path[i] starts a junction
## cluster, the whole route through the cluster plus the first tile after it must be free; it is
## then reserved for t.
func try_enter(t: Train, path: Array[Vector2i], i: int) -> Train:
	if i >= path.size():
		return null
	var c := path[i]
	var tiles: Array[Vector2i] = [c]
	var cid := cluster_id(c)
	var entering := cid >= 0 and (i == 0 or cluster_id(path[i - 1]) != cid)
	if entering:
		var j := i + 1
		while j < path.size() and cluster_id(path[j]) == cid:
			tiles.append(path[j])
			j += 1
		if j < path.size():
			tiles.append(path[j])  # the first exit tile
	for x in tiles:
		var b := blocker(t, x)
		if b != null:
			return b
	if entering:
		for x in tiles:
			_res[x] = t
	return null


## Every tile held or reserved by a train other than t (and not passing t), except t's own tile:
## what a detour must avoid.
func avoid_set(t: Train) -> Dictionary:
	var out := {}
	for c in _holder:
		if blocker(t, c) != null:
			out[c] = true
	for c in _res:
		if blocker(t, c) != null:
			out[c] = true
	out.erase(t.cell)
	return out


## The tiles train b occupies or has reserved (to look for a route around it).
func tiles_held_by(b: Train) -> Dictionary:
	var out: Dictionary = _occ.get(b, {}).duplicate()
	for c in _res:
		if _res[c] == b:
			out[c] = true
	return out


# ---------------------------------------------------------------- passing and waiting

func _key(a: Train, b: Train) -> String:
	var x := a.get_instance_id()
	var y := b.get_instance_id()
	return "%d_%d" % [mini(x, y), maxi(x, y)]


## Trains a and b are passing through each other: the one-train-per-tile rule is lifted between them.
func passing(a: Train, b: Train) -> bool:
	return _pairs.has(_key(a, b))


func allow_pass(a: Train, b: Train) -> void:
	var k := _key(a, b)
	if not _pairs.has(k):
		_pairs[k] = {"a": a, "b": b, "met": false, "age": 0.0}
	_waits.erase(a)
	if _waits.get(b) == a:
		_waits.erase(b)


func set_waiting(t: Train, on: Train) -> void:
	_waits[t] = on


func clear_waiting(t: Train) -> void:
	_waits.erase(t)


## Whether t waiting for `on` closes a cycle of trains waiting for each other.
func deadlocked(t: Train, on: Train) -> bool:
	var x = on
	for i in 64:
		if x == t:
			return true
		x = _waits.get(x)
		if x == null or not is_instance_valid(x):
			return false
	return false


## Train t is gone or idle: drop its reservations, waits and claims.
func release(t: Train) -> void:
	for c in _res.keys():
		if _res[c] == t:
			_res.erase(c)
	for c in _holder.keys():
		if _holder[c] == t:
			_holder.erase(c)
	_waits.erase(t)
	_occ.erase(t)


## Tile c was bulldozed: nobody holds or reserves it any more.
func forget(c: Vector2i) -> void:
	_holder.erase(c)
	_res.erase(c)


# ---------------------------------------------------------------- junction clusters

## The junction cluster of tile c (-1 if c isn't a junction).
func cluster_id(c: Vector2i) -> int:
	_ensure_clusters()
	return _cluster.get(c, -1)


## The tiles of cluster id (see cluster_id).
func cluster_tiles(id: int) -> Array:
	_ensure_clusters()
	return _clusters[id] if id >= 0 and id < _clusters.size() else []


func _ensure_clusters() -> void:
	var net: TrackNetwork = main.network
	if _cluster_version == net.version:
		return
	_cluster_version = net.version
	_cluster = {}
	_clusters = []
	for c: Vector2i in net.masks:
		if _cluster.has(c) or not net.is_junction(c):
			continue
		var id := _clusters.size()
		var tiles: Array[Vector2i] = []
		var todo: Array[Vector2i] = [c]
		_cluster[c] = id
		while not todo.is_empty():
			var x: Vector2i = todo.pop_back()
			tiles.append(x)
			for d in net.connected_dirs(x):
				var n := Hex.neighbor(x, d)
				if not _cluster.has(n) and net.is_junction(n):
					_cluster[n] = id
					todo.append(n)
		_clusters.append(tiles)

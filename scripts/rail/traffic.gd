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
## train.passing_speed_factor once the partner is on their next tiles (Train.conflict_distance).
## Trains pair up only when waiting can never resolve the block (Train._should_pass): on a deadlock
## (head-on trains on single track meet one) - a follower queued behind a train that isn't coming
## toward it (Train._queues_behind) only on a deadlock made entirely of such follows - or after
## waiting train.block_timeout for a blocker stuck for good (no route / idle). A pair is dropped as
## soon as the two trains share no tile and their upcoming tiles (occupied tiles +
## Train.upcoming_tiles) no longer overlap, once they have shared a tile and separated again, after
## 3 × block_timeout without meeting, or - before they meet - once they run the same way along shared
## track (_runs_same_way; e.g. one re-planned after a head-on pair formed), so the rear train queues
## instead of driving through the one ahead. Pairs made for an all-same-way deadlock
## (allow_pass(..., same_way = true)) are kept, since they exist to let a follower through. The first time a pair actually shares a tile, both trains keep passing speed for at
## least train.passing_min_seconds (begin_pass_slow, pass_slow).

const NO_CELL := Vector2i(-1, -1)

var main  # Main: trains, network, sim_delta()

var _holder := {}       # cell -> Train holding it
var _occ := {}          # Train -> {cell: true}: tiles it occupies (this frame, plus live claims)
var _res := {}          # cell -> Train: junction cluster reservations
var _pairs := {}        # "id_id" -> {a: Train, b: Train, met: bool, age: float}
var _waits := {}        # Train -> Train it waits for
var _same_way := {}     # Train -> true: its wait is a same-way follow (set_waiting)
var _slow := {}         # Train -> game seconds it must still keep passing speed (begin_pass_slow)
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
			begin_pass_slow(p["a"], p["b"])
		elif p["met"] or not _shares(_ahead(p["a"], occ[p["a"]]), _ahead(p["b"], occ[p["b"]])):
			_pairs.erase(k)  # separated again, or no longer on course to meet
		elif not p.get("same_way", false) and _runs_same_way(p["a"], p["b"]):
			_pairs.erase(k)  # now one behind the other going the same way: queue, don't pass
		else:
			p["age"] += delta
			if p["age"] > 3.0 * Config.num("train.block_timeout"):
				_pairs.erase(k)
	for t in _waits.keys():
		if not occ.has(t) or not is_instance_valid(_waits[t]):
			_waits.erase(t)
	for t in _slow.keys():
		_slow[t] -= delta
		if _slow[t] <= 0.0 or not occ.has(t):
			_slow.erase(t)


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


## The tiles train t occupies (`occupied`, from tiles_of) plus its upcoming tiles
## (Train.upcoming_tiles): where a pass partner could still meet it.
func _ahead(t: Train, occupied: Dictionary) -> Dictionary:
	var out := occupied.duplicate()
	for c in t.upcoming_tiles():
		out[c] = true
	return out


## Whether trains a and b run the same way over shared track: at least 2 tiles lie on both
## trains' upcoming tiles (Train.upcoming_tiles: own tile, heading, plan ahead), reached in the same
## order by both. Head-on trains reach the shared tiles in opposite orders.
func _runs_same_way(a: Train, b: Train) -> bool:
	var ua := a.upcoming_tiles()
	var ub := b.upcoming_tiles()
	var first := -1  # index in ub of the first shared tile (in a's order)
	for c in ua:
		var j := ub.find(c)
		if j < 0:
			continue
		if first < 0:
			first = j
		elif j != first:
			return j > first
	return false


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


## `same_way`: the pass breaks an all-same-way deadlock (a follower passing the train ahead), so
## update() must not drop it for running the same way.
func allow_pass(a: Train, b: Train, same_way := false) -> void:
	var k := _key(a, b)
	if not _pairs.has(k):
		_pairs[k] = {"a": a, "b": b, "met": false, "age": 0.0, "same_way": same_way}
	_waits.erase(a)
	if _waits.get(b) == a:
		_waits.erase(b)


## Trains a and b (a pass pair) share a tile (update): the first time this happens for the pair,
## both must keep passing speed for train.passing_min_seconds of game time.
func begin_pass_slow(a: Train, b: Train) -> void:
	var p: Dictionary = _pairs.get(_key(a, b), {})
	if p.is_empty() or p.get("slowed", false):
		return
	p["slowed"] = true
	var secs := Config.num("train.passing_min_seconds")
	_slow[a] = maxf(_slow.get(a, 0.0), secs)
	_slow[b] = maxf(_slow.get(b, 0.0), secs)


## Whether t must still keep passing speed (see begin_pass_slow).
func pass_slow(t: Train) -> bool:
	return _slow.get(t, 0.0) > 0.0


## Train t waits for `on`. `same_way`: `on` runs ahead of t the same way (t just queues behind it).
func set_waiting(t: Train, on: Train, same_way := false) -> void:
	_waits[t] = on
	if same_way:
		_same_way[t] = true
	else:
		_same_way.erase(t)


func clear_waiting(t: Train) -> void:
	_waits.erase(t)
	_same_way.erase(t)


## Whether t waiting for `on` closes a cycle of trains waiting for each other. `only_same_way`:
## count the cycle only if every other wait in it is a same-way follow too (set_waiting), i.e. a
## loop of track packed with trains queued behind each other (the caller's own t -> on link is
## taken as same-way).
func deadlocked(t: Train, on: Train, only_same_way := false) -> bool:
	var x = on
	for i in 64:
		if x == t:
			return true
		if only_same_way and not _same_way.has(x):
			return false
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
	_same_way.erase(t)
	_slow.erase(t)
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

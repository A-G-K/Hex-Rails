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
##
## Blocks (v0.2.9, only while train.passthrough is false; passing is then never allowed): all
## track is split into blocks: each station tile, each junction cluster, and each run of plain track
## between them (a run every line drives one way only is split tile by tile, kind "oneway"; any
## other run stays one block). A block is occupied while a train has a tile in it (locomotive or
## carriage) or has reserved it (block_holder). Before moving into the next block a train reserves
## the chain of blocks ahead up to its next safe stop (Train._block_chain); if any is taken it
## reserves nothing and waits where it is (never on a junction). A reservation lasts while the train
## has a tile in the block or still heads for its entry tile. Two trains each waiting for the other
## with no way out are forced on (force_pair): they ignore each other's tiles and blocks until their
## locomotives meet, then collide (Train._collide; note_collision plays the clank once per pair).
## In the adapt window after a feasible line edit (v0.2.11, Train.begin_adapt, LineConflicts) such a
## pair is soft: the two pass through each other slowly instead (soft_forced, passing).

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
var _block := {}        # track cell -> block id
var _blocks: Array = [] # block id -> {tiles: Array[Vector2i], kind: String} (see block_kind)
var _block_key := ""    # network version + station tiles + lines the blocks were built for
var _bres := {}         # block id -> {Train: {entry: Vector2i}}: reservations
var _forced := {}       # "id_id" -> {a: Train, b: Train, age: float}: forced pairs (force_pair)
var _crashes := {}      # "id_id" -> {a: Train, b: Train}: collision pairs (clank once)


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
	if not _bres.is_empty():
		_ensure_blocks()
		for id in _bres.keys():
			var by: Dictionary = _bres[id]
			for t in by.keys():
				if not is_instance_valid(t) or not occ.has(t) \
						or not (_has_tile_in_block(occ[t], id) or t.heads_for(by[t]["entry"])):
					by.erase(t)
			if by.is_empty():
				_bres.erase(id)
	for k in _forced.keys():
		var f: Dictionary = _forced[k]
		var fa = f["a"]
		var fb = f["b"]
		if not occ.has(fa) or not occ.has(fb):
			_forced.erase(k)
			continue
		f["age"] += delta
		if f.get("soft", false) and _shares(occ[fa], occ[fb]) and not f.get("slowed", false):
			# Adapt-window pass: like a pass pair, both keep passing speed for passing_min_seconds.
			f["slowed"] = true
			var secs := Config.num("train.passing_min_seconds")
			_slow[fa] = maxf(_slow.get(fa, 0.0), secs)
			_slow[fb] = maxf(_slow.get(fb, 0.0), secs)
		# Dropped once the two no longer touch or head into each other (e.g. one got away).
		if f["age"] > 1.0 and not _shares(occ[fa], occ[fb]) \
				and not fa.heads_for_any(occ[fb]) and not fb.heads_for_any(occ[fa]):
			_forced.erase(k)
	for k in _crashes.keys():
		var p: Dictionary = _crashes[k]
		if not (is_instance_valid(p["a"]) and is_instance_valid(p["b"]) \
				and (p["a"].collided_with() == p["b"] or p["b"].collided_with() == p["a"])):
			_crashes.erase(k)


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
	if h != null and h != t and not passing(t, h) and not forced(t, h):
		return h
	var r = _res.get(c)
	if is_instance_valid(r) and r != t and not passing(t, r) and not forced(t, r):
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


## Trains a and b are passing through each other: the one-train-per-tile rule is lifted between them
## (a pass pair, or a soft forced pair in the adapt window, see force_pair).
func passing(a: Train, b: Train) -> bool:
	return _pairs.has(_key(a, b)) or soft_forced(a, b)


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


## The train t waits for (set_waiting), or null.
func waiting_on(t: Train) -> Train:
	var w = _waits.get(t)
	return w if is_instance_valid(w) else null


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
	for id in _bres.keys():
		_bres[id].erase(t)
		if _bres[id].is_empty():
			_bres.erase(id)
	end_force(t)


## Train t's route changed (Train.line_changed): drop what it reserved ahead along the old route
## (junction cluster tiles and blocks it has no tile in), its wait and any forced pair, keeping only
## what it physically stands on.
func release_ahead(t: Train) -> void:
	var here := tiles_of(t)
	for c in _res.keys():
		if _res[c] == t and not here.has(c):
			_res.erase(c)
	for id in _bres.keys():
		if _bres[id].has(t) and not _has_tile_in_block(here, id):
			_bres[id].erase(t)
			if _bres[id].is_empty():
				_bres.erase(id)
	clear_waiting(t)
	_slow.erase(t)
	end_force(t)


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


# ---------------------------------------------------------------- blocks (passthrough off)

## The block of track tile c (-1: no track). See the header.
func block_id(c: Vector2i) -> int:
	_ensure_blocks()
	return _block.get(c, -1)


## The tiles of block id.
func block_tiles(id: int) -> Array:
	_ensure_blocks()
	return _blocks[id]["tiles"] if id >= 0 and id < _blocks.size() else []


## The kind of block id: "junction" (a junction cluster), "station" (one station tile), "plain"
## (a whole run of plain track some line drives both ways, or no line uses) or "oneway" (one tile
## of a plain run every line drives one way only); "" if there is no such block.
func block_kind(id: int) -> String:
	_ensure_blocks()
	return _blocks[id]["kind"] if id >= 0 and id < _blocks.size() else ""


## The train other than t (and not t's forced partner) that occupies block id (its locomotive or a
## carriage is on a tile of it) or has reserved it, or null when the block is free for t.
func block_holder(t: Train, id: int) -> Train:
	_ensure_blocks()
	if id < 0:
		return null
	var by: Dictionary = _bres.get(id, {})
	for u in by:
		if u != t and is_instance_valid(u) and not forced(t, u):
			return u
	for u in _occ:
		if u != t and is_instance_valid(u) and not forced(t, u) and _has_tile_in_block(_occ[u], id):
			return u
	return null


## Train t reserves block id, entering it at tile `entry` (kept while t is in the block or still
## heads for `entry`, see update()).
func reserve(t: Train, id: int, entry: Vector2i) -> void:
	if id < 0:
		return
	if not _bres.has(id):
		_bres[id] = {}
	_bres[id][t] = {"entry": entry}


## Whether train t stands in block id (a tile of it under t) or has reserved it.
func owns_block(t: Train, id: int) -> bool:
	if id < 0:
		return false
	_ensure_blocks()
	if _bres.has(id) and _bres[id].has(t):
		return true
	return _occ.has(t) and _has_tile_in_block(_occ[t], id)


func _has_tile_in_block(tiles: Dictionary, id: int) -> bool:
	for c in tiles:
		if _block.get(c, -1) == id:
			return true
	return false


# ---------------------------------------------------------------- forced pairs and collisions

## Trains a and b are deadlocked with no way out: both drive on, ignoring each other's tiles and
## blocks (only each other's), until their locomotives meet (Train._move) and they collide.
## Adapt window (v0.2.11): when a or b is adapting after a feasible line edit (Train.is_adapting),
## the pair is "soft": it ignores each other the same way, but passes through slowly (passing() is
## true, Train._move doesn't collide) instead of colliding. The flag is fixed when the pair forms.
func force_pair(a: Train, b: Train) -> bool:
	var k := _key(a, b)
	if not _forced.has(k):
		_forced[k] = {"a": a, "b": b, "age": 0.0, "soft": a.is_adapting() or b.is_adapting()}
	_waits.erase(a)
	if _waits.get(b) == a:
		_waits.erase(b)
	return true


func forced(a: Train, b: Train) -> bool:
	return not _forced.is_empty() and _forced.has(_key(a, b))


## Whether a and b are a soft forced pair (force_pair in the adapt window): they pass, not collide.
func soft_forced(a: Train, b: Train) -> bool:
	if _forced.is_empty():
		return false
	var f: Dictionary = _forced.get(_key(a, b), {})
	return f.get("soft", false)


## The train t is forced on with (force_pair), or null.
func forced_partner(t: Train) -> Train:
	for k in _forced:
		var p: Dictionary = _forced[k]
		if p["a"] == t and is_instance_valid(p["b"]):
			return p["b"]
		if p["b"] == t and is_instance_valid(p["a"]):
			return p["a"]
	return null


## Drop t's forced pair (it collided, arrived or is gone).
func end_force(t: Train) -> void:
	for k in _forced.keys():
		if _forced[k]["a"] == t or _forced[k]["b"] == t:
			_forced.erase(k)


## Trains a and b just collided: true the first time for the pair (play the clank once); the pair
## is forgotten when neither is collided with the other any more (update).
func note_collision(a: Train, b: Train) -> bool:
	var k := _key(a, b)
	if _crashes.has(k):
		return false
	_crashes[k] = {"a": a, "b": b}
	return true


# ---------------------------------------------------------------- building the blocks

var _block_frame := -1
var _block_version := -1

## Rebuild the blocks when the track, the station tiles or the lines changed (station tiles and
## lines are compared once per frame), and carry the reservations over to the new block ids.
func _ensure_blocks() -> void:
	var net: TrackNetwork = main.network
	var frame := Engine.get_process_frames()
	if frame == _block_frame and net.version == _block_version:
		return
	_block_frame = frame
	_block_version = net.version
	var stations: Dictionary = main.stations
	var lkey := []
	for l in main.lines:
		lkey.append([l.covered_key, l.waypoints.hash()])
	var key := "%d|%d|%d|%d" % [net.version, stations.size(), stations.keys().hash(), lkey.hash()]
	if key == _block_key:
		return
	_block_key = key
	_block = {}
	_blocks = []
	# Directed steps the lines drive (to tell one-way runs from two-way ones).
	var steps := {}
	for l in main.lines:
		for leg in l.legs(net):
			var runs: Array = [leg["trunk"]]
			runs.append_array(leg["branches"])
			for r: Array in runs:
				for k in r.size() - 1:
					var a: Vector2i = r[k]
					var b: Vector2i = r[k + 1]
					steps[Vector4i(a.x, a.y, b.x, b.y)] = true
	for c: Vector2i in net.masks:
		if stations.has(c):
			_block[c] = _blocks.size()
			_blocks.append({"tiles": [c] as Array[Vector2i], "kind": "station"})
	for c: Vector2i in net.masks:
		if _block.has(c) or not net.is_junction(c):
			continue
		var id := _blocks.size()
		var tiles: Array[Vector2i] = []
		var todo: Array[Vector2i] = [c]
		_block[c] = id
		while not todo.is_empty():
			var x: Vector2i = todo.pop_back()
			tiles.append(x)
			for d in net.connected_dirs(x):
				var n := Hex.neighbor(x, d)
				if not _block.has(n) and net.is_junction(n) and not stations.has(n):
					_block[n] = id
					todo.append(n)
		_blocks.append({"tiles": tiles, "kind": "junction"})
	for c: Vector2i in net.masks:
		if _block.has(c) or not _is_plain(c):
			continue
		var id := _blocks.size()
		_block[c] = id
		var nbrs: Array[Vector2i] = []
		for d in net.connected_dirs(c):
			var n := Hex.neighbor(c, d)
			if net.masks.has(n):
				nbrs.append(n)
		var left: Array = _walk(c, nbrs[0], id) if nbrs.size() > 0 else [[], NO_CELL]
		var right: Array = _walk(c, nbrs[1], id) if nbrs.size() > 1 else [[], NO_CELL]
		var tiles: Array[Vector2i] = []
		var l: Array = left[0]
		for i in range(l.size() - 1, -1, -1):
			tiles.append(l[i])
		tiles.append(c)
		tiles.append_array(right[0])
		# One-way: every step along the run (and onto its end tiles) is driven, in one direction only.
		var run: Array[Vector2i] = []
		if left[1] != NO_CELL:
			run.append(left[1])
		run.append_array(tiles)
		if right[1] != NO_CELL:
			run.append(right[1])
		var one_way := run.size() >= 2
		for k in run.size() - 1:
			var a := run[k]
			var b := run[k + 1]
			var fwd := steps.has(Vector4i(a.x, a.y, b.x, b.y))
			var back := steps.has(Vector4i(b.x, b.y, a.x, a.y))
			if fwd == back:
				one_way = false
				break
		if not one_way:
			_blocks.append({"tiles": tiles, "kind": "plain"})
			continue
		# Split tile by tile, so a queue of trains on one-way track can run close together.
		for k in tiles.size():
			_block[tiles[k]] = id + k
			_blocks.append({"tiles": [tiles[k]] as Array[Vector2i], "kind": "oneway"})
	var old := _bres
	_bres = {}
	for oid in old:
		for t in old[oid]:
			var r: Dictionary = old[oid][t]
			var nid: int = _block.get(r["entry"], -1)
			if nid < 0:
				continue
			if not _bres.has(nid):
				_bres[nid] = {}
			_bres[nid][t] = r


## Plain track: a track tile that is neither a junction nor a station tile.
func _is_plain(c: Vector2i) -> bool:
	var net: TrackNetwork = main.network
	return net.masks.has(c) and not net.is_junction(c) and not main.stations.has(c)


## Walk plain tiles from `start` (block id's tile) through `first` until a non-plain tile.
## Returns [tiles walked (Array[Vector2i], from start outward), the tile it stopped at (a junction
## or station tile; NO_CELL for a dead end or a closed ring)].
func _walk(start: Vector2i, first: Vector2i, id: int) -> Array:
	var net: TrackNetwork = main.network
	var chain: Array[Vector2i] = []
	var prev := start
	var cur := first
	while true:
		if cur == start or _block.has(cur):
			return [chain, NO_CELL]
		if not _is_plain(cur):
			return [chain, cur]
		_block[cur] = id
		chain.append(cur)
		var nxt := NO_CELL
		for d in net.connected_dirs(cur):
			var n := Hex.neighbor(cur, d)
			if n != prev and net.masks.has(n):
				nxt = n
				break
		if nxt == NO_CELL:
			return [chain, NO_CELL]
		prev = cur
		cur = nxt
	return [chain, NO_CELL]

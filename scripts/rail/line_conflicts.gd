class_name LineConflicts
extends RefCounted
## Ahead-of-time collision check for train lines (v0.2.11). Held by Main (`line_conflicts`) and run
## once per edit: check(line, main) after a line's route changed, check_all(main) after track or
## station edits. Normal running doesn't use it; it only decides what happens right after an edit
## (Train.line_changed): feasible -> the line's trains adapt (Train.begin_adapt: a deadlock in the
## adapt window is resolved by the slow pass-through, Traffic.force_pair); infeasible -> forced
## collisions as before, and Main warns the player ("fix the line").
##
## The question per pair of lines sharing track (and per line with itself when it has 2+ trains):
## could one train of each keep running its loop forever, given perfect waiting? Model:
## - A loop is the line's trunk legs (waypoint to waypoint, as the overlay draws them) joined into
##   a cyclic list of cells. A train is train.conflict_train_tiles tiles long: at position i it
##   holds cells i, i-1, ... of its loop. At a station stop whose station has 2+ platforms on the
##   line it holds no real cell (it could stand on another platform; a stop reached from another
##   platform of the same station holds its exact platform).
## - Positions whose cells the other loop never touches are "free"; runs of them are compressed to
##   one step (a train there never meets the other).
## - Joint states (position A, position B) whose cells don't overlap; from each, one train moves
##   one step while the other waits. A strongly connected part with steps of both trains inside it
##   is "good" (both keep completing loops).
## - Feasible when every "clear" state (at least one train on a free position) can reach a good
##   part; with no clear states at all (the loops share every cell), when a good part exists. States
##   with both trains on the shared track are where an edit may leave them; the adapt window's
##   pass-through sorts those out, so they don't make a layout infeasible.
## Limits (first version): pairs only; branches to other platforms are only modelled as "a stop
## with a platform choice"; more than train.conflict_max_states joint states is taken as feasible.

const NO_CELL := Vector2i(-1, -1)

## "idA_idB" (sorted instance ids) -> {a: TrainLine, b: TrainLine, key: Array, ok: bool, where, near}
var _pairs := {}


## Check `line` against every other line sharing track with it (and itself with 2+ trains): the
## conflicts touching `line` now, each {line (= `line`), other, where: Vector2, near: String,
## new: bool (the pair wasn't in conflict before this check)}. Empty = feasible.
func check(line: TrainLine, main) -> Array:
	_prune(main)
	var out: Array = []
	if line == null or not main.lines.has(line):
		return out
	for other: TrainLine in main.lines:
		var c := _check_pair(line, other, main)
		if not c.is_empty():
			out.append(c)
	return out


## Re-check every line (after track or station edits that may change routes). Returns only the
## conflicts that are new (one entry per pair).
func check_all(main) -> Array:
	_prune(main)
	var out: Array = []
	var seen := {}
	for line: TrainLine in main.lines:
		for c in check(line, main):
			var k := _key(c["line"], c["other"])
			if c["new"] and not seen.has(k):
				seen[k] = true
				out.append(c)
	return out


## The last result for `line`: every conflict touching it, normalised so c.line == `line` and
## c.other is the line it meets. Empty = feasible (or not checked yet).
func conflicts_of(line: TrainLine) -> Array:
	var out: Array = []
	for k in _pairs:
		var p: Dictionary = _pairs[k]
		if p["ok"] or not _has_trains(p["a"], p["b"]):
			continue  # (a sold or deleted line's trains are gone: no longer a conflict)
		if p["a"] == line or p["b"] == line:
			out.append(_conflict(line, p["b"] if p["a"] == line else p["a"], p, false))
	return out


## Forget everything (new game).
func clear() -> void:
	_pairs.clear()


# ---------------------------------------------------------------- pairs

func _key(a: TrainLine, b: TrainLine) -> String:
	var x := a.get_instance_id()
	var y := b.get_instance_id()
	return "%d_%d" % [mini(x, y), maxi(x, y)]


func _prune(main) -> void:
	for k in _pairs.keys():
		var p: Dictionary = _pairs[k]
		if not main.lines.has(p["a"]) or not main.lines.has(p["b"]):
			_pairs.erase(k)


## Whether the pair has trains to check: one on each line, two when a == b.
static func _has_trains(a: TrainLine, b: TrainLine) -> bool:
	var need := 2 if a == b else 1
	return a.trains.size() >= need and b.trains.size() >= need


static func _conflict(line: TrainLine, other: TrainLine, p: Dictionary, is_new: bool) -> Dictionary:
	return {"line": line, "other": other, "where": p["where"], "near": p["near"], "new": is_new}


## Check (or take from the cache) one pair; returns its conflict for `a` ({} when feasible or not
## checked: a line without trains, or two lines that share no track).
func _check_pair(a: TrainLine, b: TrainLine, main) -> Dictionary:
	var k := _key(a, b)
	var net: TrackNetwork = main.network
	if not _has_trains(a, b):
		_pairs.erase(k)
		return {}
	# Keyed on the routes themselves (covered_key changes when a track or platform edit changes
	# them), so edits elsewhere on the map reuse the cached result.
	a.covered_cells(net)
	b.covered_cells(net)
	var key := [a.covered_key, a.route_stamp(), b.covered_key, b.route_stamp()]
	var old: Dictionary = _pairs.get(k, {})
	if not old.is_empty() and old["key"] == key:
		return {} if old["ok"] else _conflict(a, b if old["a"] == a else old["a"], old, false)
	var res := _feasible(a, b, net)
	var p := {"a": a, "b": b, "key": key, "ok": res["ok"], "where": res["where"], "near": ""}
	if not p["ok"]:
		var t = main.world.nearest_town(Hex.from_pixel(p["where"])) if main.world != null else null
		p["near"] = t.name if t != null else "here"
	_pairs[k] = p
	if p["ok"]:
		return {}
	return _conflict(a, b, p, old.is_empty() or old["ok"])


# ---------------------------------------------------------------- the model

## A line's loop: {cells: Array[Vector2i] (cyclic, no repeat of the start), stops: {position: waypoint
## index}}; empty when a leg has no route.
static func _loop(line: TrainLine, net: TrackNetwork) -> Dictionary:
	var cells: Array[Vector2i] = []
	var stops := {}
	var legs := line.legs(net)
	if legs.size() < 2:
		return {}
	for i in legs.size():
		var trunk: Array = legs[i]["trunk"]
		if trunk.is_empty():
			return {}
		var start := 0
		if not cells.is_empty() and cells.back() == trunk[0]:
			start = 1
			stops[cells.size() - 1] = i
		else:
			stops[cells.size()] = i
		for j in range(start, trunk.size()):
			cells.append(trunk[j])
	if cells.size() > 1 and cells.back() == cells[0]:
		cells.pop_back()
	if cells.size() < 2:
		return {}
	return {"cells": cells, "stops": stops}


## The cells a train of `line` holds at each position of `loop` (Array of Dictionaries cell -> true).
## `slot` (0 or 1) keeps the two trains' stand-in cells for platform-choice stops apart.
static func _occupancy(line: TrainLine, loop: Dictionary, net: TrackNetwork, slot: int, tiles: int) -> Array:
	var cells: Array = loop["cells"]
	var n := cells.size()
	var covered := line.covered_cells(net)
	var out: Array = []
	for i in n:
		var occ := {}
		var wp: int = loop["stops"].get(i, -1)
		var st: Station = line.station_at(wp) if wp >= 0 else null
		if st != null and is_instance_valid(st) and not line._same_station_leg((wp - 1 + line.size()) % line.size()):
			var reach := 0
			for tc in st.tiles:
				if covered.has(tc):
					reach += 1
			if reach >= 2:
				occ[Vector2i(-2 - slot, -2 - i)] = true  # stands on one of several platforms
				out.append(occ)
				continue
		for m in mini(tiles, n):
			occ[cells[posmod(i - m, n)]] = true
		out.append(occ)
	return out


## Compressed positions: [{occ: Dictionary, free: bool}], in loop order, starting at a position that
## touches `other_cells`; runs of free positions (holding nothing of other_cells) become one node.
## Empty when no position touches other_cells.
static func _nodes(occ: Array, other_cells: Dictionary) -> Array:
	var n := occ.size()
	var touches := []
	var first := -1
	for i in n:
		var t := false
		for c in occ[i]:
			if other_cells.has(c):
				t = true
				break
		touches.append(t)
		if t and first < 0:
			first = i
	var out: Array = []
	if first < 0:
		return out
	for s in n:
		var i := (first + s) % n
		if touches[i]:
			out.append({"occ": occ[i], "free": false})
		elif out.is_empty() or not out.back()["free"]:
			out.append({"occ": {}, "free": true})
	return out


static func _overlap(x: Dictionary, y: Dictionary) -> bool:
	if x.size() > y.size():
		var t := x
		x = y
		y = t
	for c in x:
		if y.has(c):
			return true
	return false


## {ok: bool, where: Vector2}: can one train of a and one of b (two of a when a == b) run forever?
static func _feasible(a: TrainLine, b: TrainLine, net: TrackNetwork) -> Dictionary:
	var ok := {"ok": true, "where": Vector2.ZERO}
	var la := _loop(a, net)
	var lb := _loop(b, net)
	if la.is_empty() or lb.is_empty():
		return ok
	var tiles := maxi(1, Config.integer("train.conflict_train_tiles"))
	if a == b:
		# Two trains of one line: a loop that never visits a cell twice is a plain circle, where
		# trains just follow each other (if it is long enough for both).
		var seen := {}
		for c in la["cells"]:
			seen[c] = true
		if seen.size() == la["cells"].size() and la["cells"].size() >= 2 * tiles:
			return ok
	return solve(_occupancy(a, la, net, 0, tiles), _occupancy(b, lb, net, 1, tiles), la["cells"], lb["cells"],
		Config.integer("train.conflict_max_states"))


## The model on plain data (also used to test it): occ_x[i] = the cells (Dictionary) train x holds
## at position i of its cyclic loop `loop_x` (Array of cells). {ok, where: Vector2}.
static func solve(occ_a: Array, occ_b: Array, loop_a: Array, loop_b: Array, max_states: int) -> Dictionary:
	var ok := {"ok": true, "where": Vector2.ZERO}
	var cells_a := {}
	for c in loop_a:
		cells_a[c] = true
	var cells_b := {}
	for c in loop_b:
		cells_b[c] = true
	var na := _nodes(occ_a, cells_b)
	var nb := _nodes(occ_b, cells_a)
	if na.is_empty() or nb.is_empty():
		return ok  # they share no track
	var n1 := na.size()
	var n2 := nb.size()
	if n1 * n2 > max_states:
		return ok  # too big to check: assume it runs
	var total := n1 * n2
	var valid := PackedByteArray()
	valid.resize(total)
	for i in n1:
		for j in n2:
			valid[i * n2 + j] = 0 if _overlap(na[i]["occ"], nb[j]["occ"]) else 1
	# Successors: A moves (i+1, j) or B moves (i, j+1).
	var succ_a := PackedInt32Array()
	var succ_b := PackedInt32Array()
	succ_a.resize(total)
	succ_b.resize(total)
	for i in n1:
		for j in n2:
			var s := i * n2 + j
			var sa := ((i + 1) % n1) * n2 + j
			var sb := i * n2 + (j + 1) % n2
			succ_a[s] = sa if valid[s] == 1 and valid[sa] == 1 else -1
			succ_b[s] = sb if valid[s] == 1 and valid[sb] == 1 else -1
	var comp := _scc(total, valid, succ_a, succ_b)
	# Good components: an A step and a B step both inside.
	var has_a := {}
	var has_b := {}
	for s in total:
		if valid[s] == 0:
			continue
		if succ_a[s] >= 0 and comp[succ_a[s]] == comp[s]:
			has_a[comp[s]] = true
		if succ_b[s] >= 0 and comp[succ_b[s]] == comp[s]:
			has_b[comp[s]] = true
	# Backwards search from every state of a good component.
	var pred: Array = []
	pred.resize(total)
	for s in total:
		pred[s] = PackedInt32Array()
	for s in total:
		for t in [succ_a[s], succ_b[s]]:
			if t >= 0:
				pred[t].append(s)
	var reach := PackedByteArray()
	reach.resize(total)
	var todo := PackedInt32Array()
	for s in total:
		if valid[s] == 1 and has_a.has(comp[s]) and has_b.has(comp[s]):
			reach[s] = 1
			todo.append(s)
	var any_good := not todo.is_empty()
	var head := 0
	while head < todo.size():
		var s := todo[head]
		head += 1
		for p in pred[s]:
			if reach[p] == 0:
				reach[p] = 1
				todo.append(p)
	var clear := 0
	var bad := -1
	for s in total:
		if valid[s] == 0:
			continue
		var i := s / n2
		var j := s % n2
		if not (na[i]["free"] or nb[j]["free"]):
			continue
		clear += 1
		if reach[s] == 0 and (bad < 0 or (succ_a[s] < 0 and succ_b[s] < 0)):
			bad = s  # prefer a state where neither can move (the meeting point)
	var feasible := bad < 0 if clear > 0 else any_good
	if feasible:
		return ok
	return {"ok": false, "where": _where(na, nb, n2, bad, cells_a, cells_b, loop_a)}


## A world point for the warning: the middle of the cells the two trains hold in the stuck state
## `bad` (real cells only), else the middle of the shared track.
static func _where(na: Array, nb: Array, n2: int, bad: int, cells_a: Dictionary, cells_b: Dictionary,
		loop_a: Array) -> Vector2:
	var pts: Array[Vector2] = []
	if bad >= 0:
		for c: Vector2i in na[bad / n2]["occ"].keys() + nb[bad % n2]["occ"].keys():
			if c.x >= 0 and c.y >= 0 and cells_a.has(c) and cells_b.has(c):
				pts.append(Hex.center(c))
		if pts.is_empty():
			for c: Vector2i in na[bad / n2]["occ"].keys() + nb[bad % n2]["occ"].keys():
				if c.x >= 0 and c.y >= 0:
					pts.append(Hex.center(c))
	if pts.is_empty():
		var shared: Array[Vector2i] = []
		for c in loop_a:
			if cells_b.has(c):
				shared.append(c)
		if not shared.is_empty():
			return Hex.center(shared[shared.size() / 2])
		return Hex.center(loop_a[0])
	var sum := Vector2.ZERO
	for p in pts:
		sum += p
	return sum / pts.size()


## Strongly connected components of the valid states (iterative Tarjan); comp[s] = component id
## (-1 for invalid states).
static func _scc(total: int, valid: PackedByteArray, succ_a: PackedInt32Array, succ_b: PackedInt32Array) -> PackedInt32Array:
	var index := PackedInt32Array()
	var low := PackedInt32Array()
	var comp := PackedInt32Array()
	var on_stack := PackedByteArray()
	index.resize(total)
	low.resize(total)
	comp.resize(total)
	on_stack.resize(total)
	index.fill(-1)
	comp.fill(-1)
	var stack := PackedInt32Array()
	var counter := 0
	var ncomp := 0
	var call_v := PackedInt32Array()   # DFS frames: state, next edge (0 = A, 1 = B, 2 = done)
	var call_e := PackedInt32Array()
	for root in total:
		if valid[root] == 0 or index[root] >= 0:
			continue
		call_v.append(root)
		call_e.append(0)
		index[root] = counter
		low[root] = counter
		counter += 1
		stack.append(root)
		on_stack[root] = 1
		while not call_v.is_empty():
			var top := call_v.size() - 1
			var v := call_v[top]
			var e := call_e[top]
			if e < 2:
				call_e[top] = e + 1
				var w := succ_a[v] if e == 0 else succ_b[v]
				if w < 0:
					continue
				if index[w] < 0:
					index[w] = counter
					low[w] = counter
					counter += 1
					stack.append(w)
					on_stack[w] = 1
					call_v.append(w)
					call_e.append(0)
				elif on_stack[w] == 1:
					low[v] = mini(low[v], index[w])
				continue
			# v done
			if low[v] == index[v]:
				while true:
					var x := stack[stack.size() - 1]
					stack.remove_at(stack.size() - 1)
					on_stack[x] = 0
					comp[x] = ncomp
					if x == v:
						break
				ncomp += 1
			call_v.remove_at(top)
			call_e.remove_at(top)
			if top > 0:
				var parent := call_v[top - 1]
				low[parent] = mini(low[parent], low[v])
	return comp

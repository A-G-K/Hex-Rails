class_name TrainLine
extends RefCounted
## A train line: an ordered loop of waypoints (track cells, at least 2) that its trains run
## A -> B -> C -> A. A waypoint on a station tile is a STOP: the train unloads, then loads, using
## that stop's two resource lists; a waypoint on plain track is a pass-through point (no cargo).
## Every stop has two lists:
##   pickup  - what to load here (only if a later stop will take it)
##   dropoff - what to unload here (stored in the station / town inventory up to its cap)
## New stops start empty: a line carries nothing until the player chooses goods.
## Lines are created and edited only through Main's actions (create_line, add_waypoint, ...);
## trains are bought per line (Main.buy_line_train) and read their stops from here.

const PICKUP := "pickup"
const DROPOFF := "dropoff"
const NO_CELL := Vector2i(-1, -1)

## 1, 2, 3... in creation order (never reused); `created_order` is the same monotonic counter.
var number := 0
var created_order := 0
var color := Color.WHITE
## Track cells in loop order. `stops[i]` belongs to `waypoints[i]`.
var waypoints: Array[Vector2i] = []
## One per waypoint: {station: Station or null, pickup: {res: true}, dropoff: {res: true}}.
## `station` is the station standing on that cell (kept in step by sync_stations).
var stops: Array[Dictionary] = []
var trains: Array = []   # Train nodes running this line, oldest first
## Yearly stats, reset at year end (Main._finish_year): units of this line's goods sold to towns
## and the income from them (credited by Logistics to the line whose train dropped the lot off).
var year_units := 0
var year_profit := 0
## The same two numbers for the year that just ended (copied in Main._finish_year).
var last_year_units := 0
var last_year_profit := 0
## Per-resource breakdown of the same stats: res (int) -> {"units": int, "profit": int}. Credited
## by Logistics next to year_units/year_profit; Main._finish_year copies it to last_year_by_res.
var year_by_res := {}
var last_year_by_res := {}

## Route cache (see _ensure_routes): rebuilt only when the network version, this line's waypoint
## stamp (_route_stamp, bumped by invalidate_routes) or Station.tiles_stamp differ from the build.
var _route_stamp := 0
var _built := Vector3i(-1, -1, -1)   # (network.version, _route_stamp, Station.tiles_stamp) of the build
var _path_cells := {}    # covered_cells
## Hash of covered_cells, computed once per rebuild (TrackNetwork.find_path's allowed_key).
var covered_key := 0
var _legs: Array = []    # legs()
var _net: TrackNetwork   # the network the routes were last built with (for leg_of)
## Edges the line drives both ways (is_two_way): Vector4i(a.x, a.y, b.x, b.y) -> true, stored for
## both directions. Rebuilt with the routes.
var _two_way := {}


func _init(order := 0, line_color := Color.WHITE) -> void:
	number = order
	created_order = order
	color = line_color


func title() -> String:
	return "Line %d" % number


func size() -> int:
	return waypoints.size()


# ---------------------------------------------------------------- colour

## A random bright colour whose hue is as far as possible from the hues of `existing` lines
## (best of several random tries), so every line looks different.
static func pick_color(existing: Array) -> Color:
	var best := Color.WHITE
	var best_gap := -1.0
	for k in 24:
		var h := randf()
		var gap := 1.0
		for line: TrainLine in existing:
			var d := absf(h - line.color.h)
			gap = minf(gap, minf(d, 1.0 - d))
		if gap > best_gap:
			best_gap = gap
			best = Color.from_hsv(h, randf_range(0.65, 0.9), randf_range(0.85, 1.0))
	return best


# ---------------------------------------------------------------- waypoints

## Stop dictionary for a waypoint on `cell` (stations: Main.stations, cell -> Station).
static func make_stop(cell: Vector2i, stations: Dictionary) -> Dictionary:
	return {"station": stations.get(cell), "pickup": {}, "dropoff": {}}


## Re-read which station stands on each waypoint (after a station was built, extended or bulldozed).
func sync_stations(stations: Dictionary) -> void:
	for i in waypoints.size():
		var st = stations.get(waypoints[i])
		if stops[i]["station"] != st:
			stops[i]["station"] = st
			_route_stamp += 1


## Insert a waypoint so it becomes waypoints[i] (0..size). Trains keep heading for the same waypoint.
func insert_waypoint(i: int, cell: Vector2i, stations: Dictionary) -> void:
	i = clampi(i, 0, waypoints.size())
	waypoints.insert(i, cell)
	stops.insert(i, make_stop(cell, stations))
	for t in trains:
		if i <= t.stop_index and waypoints.size() > 1:
			t.stop_index += 1
	_route_stamp += 1


## Remove waypoint i. A train heading for it heads for the next one instead.
func remove_waypoint(i: int) -> void:
	if i < 0 or i >= waypoints.size():
		return
	waypoints.remove_at(i)
	stops.remove_at(i)
	for t in trains:
		if i < t.stop_index:
			t.stop_index -= 1
		elif i == t.stop_index and (t.state == Train.State.LOADING or t.state == Train.State.UNLOADING):
			t.stop_index -= 1  # it is working at the removed stop: moving on advances to its successor
		if waypoints.is_empty():
			t.stop_index = 0
		else:
			t.stop_index = posmod(t.stop_index, waypoints.size())
	_route_stamp += 1


## Put waypoint i on another cell. Its cargo lists are kept only if the station stays the same.
func set_waypoint(i: int, cell: Vector2i, stations: Dictionary) -> void:
	var fresh := make_stop(cell, stations)
	if fresh["station"] != null and fresh["station"] == stops[i]["station"]:
		fresh = stops[i]
	waypoints[i] = cell
	stops[i] = fresh
	_route_stamp += 1


## Swap waypoint i with its neighbour i + dir (dir -1 or +1); trains keep their target. False if out of range.
func swap_waypoint(i: int, dir: int) -> bool:
	var j := i + dir
	if absi(dir) != 1 or i < 0 or j < 0 or i >= waypoints.size() or j >= waypoints.size():
		return false
	var c := waypoints[i]
	waypoints[i] = waypoints[j]
	waypoints[j] = c
	var s := stops[i]
	stops[i] = stops[j]
	stops[j] = s
	for t in trains:
		if t.stop_index == i:
			t.stop_index = j
		elif t.stop_index == j:
			t.stop_index = i
	_route_stamp += 1
	return true


## Index of the first waypoint that has a station (where bought trains start), or 0.
func first_station_index() -> int:
	for i in stops.size():
		if stops[i]["station"] != null:
			return i
	return 0


func has_station(st: Station) -> bool:
	for s in stops:
		if s["station"] == st:
			return true
	return false


func station_at(i: int) -> Station:
	return stops[i]["station"] if i >= 0 and i < stops.size() else null


# ---------------------------------------------------------------- track covered

## The line's route, one entry per leg i (waypoint i -> i+1, the last leg back to waypoint 0):
## {trunk: Array[Vector2i], branches: Array (of Array[Vector2i]), cells: {cell: true}}.
##   trunk    - the fastest path between the two waypoints (empty: no route)
##   branches - multi-tile stations: at the destination, the part of the path to each other tile
##              of the station after it leaves the trunk (starting at the split cell); at the
##              origin, the path from each other tile of the station up to where it joins the trunk.
##              Only tiles whose path is at most station.branch_max_extra tiles longer than the
##              trunk get a branch (a departure branch also when trains can arrive on that tile).
##              A leg between two platforms of one station has none (_same_station_leg).
## Cached until the track, the waypoints or a stop's station tiles change. Don't modify it.
func legs(network: TrackNetwork) -> Array:
	_ensure_routes(network)
	return _legs


## Every cell the line runs over: every leg's trunk and branches, plus the waypoints. Trains plan
## only over these cells (TrackNetwork.find_path's `allowed`). Cached like legs().
func covered_cells(network: TrackNetwork) -> Dictionary:
	_ensure_routes(network)
	return _path_cells


func covers(network: TrackNetwork, c: Vector2i) -> bool:
	return covered_cells(network).has(c)


## The earliest leg (waypoint i -> i+1) whose route (trunk or branches) runs over `cell`, -1 if
## none. Uses `network`, or the one the routes were last built with.
func leg_of(cell: Vector2i, network: TrackNetwork = null) -> int:
	if network == null:
		network = _net
	if network == null:
		return -1
	_ensure_routes(network)
	for i in _legs.size():
		if _legs[i]["cells"].has(cell):
			return i
	return -1


## Bumped on every waypoint or stop-station change (with network.version and Station.tiles_stamp it
## keys anything cached on the line's route, e.g. LineConflicts).
func route_stamp() -> int:
	return _route_stamp


## Force the routes to be rebuilt on next use (waypoints or their stations changed).
func invalidate_routes() -> void:
	_route_stamp += 1


func _ensure_routes(network: TrackNetwork) -> void:
	_net = network
	var key := Vector3i(network.version, _route_stamp, Station.tiles_stamp)
	if key == _built:
		return
	_built = key
	_path_cells = {}
	covered_key = 0
	_legs = []
	_two_way = {}
	for c in waypoints:
		_path_cells[c] = true
	var n := waypoints.size()
	if n < 2:
		covered_key = _path_cells.hash()
		return
	var extra := Config.integer("station.branch_max_extra")
	var trunks: Array = []
	for i in n:
		trunks.append(network.find_path(waypoints[i], waypoints[(i + 1) % n]))
	# Arrival branches first (leg i arrives at stop i+1): to every other tile of the destination
	# station whose path is at most station.branch_max_extra tiles longer than the trunk, so trains
	# never drive round a town to a far tile. `reach[j]`: the tiles of stop j a train can end up on
	# (the waypoint, station tiles on the trunk, kept arrival branches).
	var arrivals: Array = []
	var reach: Array = []
	reach.resize(n)
	for j in n:
		reach[j] = {}
	for i in n:
		var j := (i + 1) % n
		var from := waypoints[i]
		var to := waypoints[j]
		var trunk: Array[Vector2i] = trunks[i]
		var st_to: Station = stops[j]["station"] if j < stops.size() else null
		if _same_station_leg(i):
			st_to = null  # platform -> platform in one station: exactly the trunk, no branches
		arrivals.append(arrival_branches(network, from, to, trunk, st_to, extra, reach[j]))
	for i in n:
		var from := waypoints[i]
		var to := waypoints[(i + 1) % n]
		var trunk: Array[Vector2i] = trunks[i]
		var leg := {"trunk": trunk, "branches": arrivals[i], "cells": {}}
		if not trunk.is_empty() and not _same_station_leg(i):
			var on_trunk := {}
			for c in trunk:
				on_trunk[c] = true
			# Departure branches: from the other tiles of the origin station to the trunk, if at most
			# station.branch_max_extra tiles longer than the trunk, or if trains can arrive on that
			# tile (reach), so a train standing there always has a way back onto the line.
			var st_from: Station = stops[i]["station"] if i < stops.size() else null
			if st_from != null and is_instance_valid(st_from):
				for t in st_from.tiles:
					if t == from or on_trunk.has(t) or not network.has(t):
						continue
					var p: Array[Vector2i] = network.find_path(t, to)
					if p.is_empty() or (p.size() - trunk.size() > extra and not reach[i].has(t)):
						continue
					var k := 0
					while k < p.size() and not on_trunk.has(p[k]):
						k += 1
					leg["branches"].append(p.slice(0, mini(k + 1, p.size())))
		for c in trunk:
			leg["cells"][c] = true
		for b in leg["branches"]:
			for c in b:
				leg["cells"][c] = true
		_path_cells.merge(leg["cells"])
		_legs.append(leg)
	covered_key = _path_cells.hash()
	_build_two_way()


## Whether leg i (waypoint i -> i+1) runs between two different platforms of one station (v0.2.10):
## it gets no departure or arrival branches, and trains drive to that exact platform (Train._same_station_leg).
func _same_station_leg(i: int) -> bool:
	var n := waypoints.size()
	if n < 2 or i < 0 or i >= n or stops.size() != n:
		return false
	var j := (i + 1) % n
	var st = stops[i]["station"]
	return st != null and stops[j]["station"] == st and waypoints[i] != waypoints[j]


## The arrival branches of a leg `from` -> `to` whose route is `trunk` (network.find_path(from, to)),
## arriving at station `st_to` (null: none): for every other platform of st_to whose path from `from`
## is at most `extra` (station.branch_max_extra) tiles longer than the trunk, the part of that path
## after it leaves the trunk (starting at the split cell). `reach` (optional) gets every tile of the
## stop a train can end up on: `to`, station tiles on the trunk and kept branch ends. Empty when the
## trunk is. Used by the line's routes (_ensure_routes) and the line tool's projection
## (Main.preview_legs, through a temporary line), so both draw the same.
static func arrival_branches(network: TrackNetwork, from: Vector2i, to: Vector2i, trunk: Array[Vector2i],
		st_to: Station, extra: int, reach: Dictionary = {}) -> Array:
	var branches: Array = []
	if trunk.is_empty():
		return branches
	reach[to] = true
	if st_to == null or not is_instance_valid(st_to):
		return branches
	var on_trunk := {}
	for c in trunk:
		on_trunk[c] = true
	for t in st_to.tiles:
		if on_trunk.has(t):
			reach[t] = true
		if t == to or on_trunk.has(t) or not network.has(t):
			continue
		var p: Array[Vector2i] = network.find_path(from, t)
		if p.is_empty() or p.size() - trunk.size() > extra:
			continue
		reach[t] = true
		var k := 0
		while k + 1 < p.size() and k + 1 < trunk.size() and p[k + 1] == trunk[k + 1]:
			k += 1
		branches.append(p.slice(k))
	return branches


## Fills _two_way: every step a -> b of any leg (trunk or branch) whose reverse b -> a is also a
## step somewhere in the line.
func _build_two_way() -> void:
	var steps := {}
	for leg in _legs:
		var runs: Array = [leg["trunk"]]
		runs.append_array(leg["branches"])
		for p: Array in runs:
			for k in p.size() - 1:
				var a: Vector2i = p[k]
				var b: Vector2i = p[k + 1]
				steps[Vector4i(a.x, a.y, b.x, b.y)] = true
	for s: Vector4i in steps:
		if steps.has(Vector4i(s.z, s.w, s.x, s.y)):
			_two_way[s] = true


## Whether the line drives the edge between neighbouring tiles a and b both ways (one leg or
## branch steps a -> b and another b -> a). Cached with the routes.
func is_two_way(a: Vector2i, b: Vector2i, network: TrackNetwork) -> bool:
	_ensure_routes(network)
	return _two_way.has(Vector4i(a.x, a.y, b.x, b.y))


# ---------------------------------------------------------------- cargo lists

## Resources stop i picks up / drops off right now (kind is PICKUP or DROPOFF).
func stop_resources(i: int, kind: String) -> Array:
	return stops[i][kind].keys()


## True when no stop picks anything up (the trains will run empty).
func picks_up_nothing() -> bool:
	for i in stops.size():
		if not stop_resources(i, PICKUP).is_empty():
			return false
	return true


## Goods some stop of this line picks up that no stop of the line drops off (the trains would
## carry them round for ever), sorted by resource index. The Line panel warns about these.
func undropped_pickups() -> Array[int]:
	var dropped := {}
	for i in stops.size():
		for r in stop_resources(i, DROPOFF):
			dropped[r] = true
	var out: Array[int] = []
	for i in stops.size():
		for r in stop_resources(i, PICKUP):
			if not dropped.has(r) and not out.has(r):
				out.append(r)
	out.sort()
	return out


## Add or remove one resource on stop i's pick-up or drop-off list. Only station stops carry cargo.
func toggle_stop_resource(i: int, kind: String, r: int) -> void:
	if i < 0 or i >= stops.size():
		return
	var stop: Dictionary = stops[i]
	if stop[kind].has(r):
		stop[kind].erase(r)
	else:
		stop[kind][r] = true


## Goods stop i can load: its town's products (and process outputs), goods stored at its station, goods any other stop
## (of any line in `lines`) drops off at that station, plus whatever is already on its pick-up list.
func pickup_options(i: int, lines: Array) -> Array:
	var stop: Dictionary = stops[i]
	var out := {}
	var st: Station = stop["station"]
	if st != null:
		if st.town:
			for r in st.town.production:
				out[r] = true
			for r in st.town.process_outputs():
				out[r] = true
		for lot in st.storage:
			out[lot["res"]] = true
		for line: TrainLine in lines:
			for j in line.stops.size():
				if line.stops[j]["station"] == st and not (line == self and j == i):
					for r in line.stop_resources(j, DROPOFF):
						out[r] = true
	for r in stop[PICKUP]:
		out[r] = true
	return _sorted_keys(out)


## Goods the line's trains can unload at stop i: what they pick up at the other stops or have on
## board, plus whatever is already on the stop's drop-off list.
func dropoff_options(i: int) -> Array:
	var stop: Dictionary = stops[i]
	var out := {}
	for j in stops.size():
		if j != i:
			for r in stop_resources(j, PICKUP):
				out[r] = true
	for t in trains:
		for lot in t.cargo:
			out[lot["res"]] = true
	for r in stop[DROPOFF]:
		out[r] = true
	return _sorted_keys(out)


## Goods a station "has": what its town makes or wants (process inputs and outputs too), and what is stored there.
static func station_goods(st: Station) -> Dictionary:
	var out := {}
	if st.town:
		for r in st.town.production:
			out[r] = true
		for r in st.town.demand:
			out[r] = true
		for r in st.town.process_inputs() + st.town.process_outputs():
			out[r] = true
	for lot in st.storage:
		out[lot["res"]] = true
	return out


## The goods the cargo lists show for stop i: those this station has (made, wanted or stored) that
## another station on the line also has, plus anything already ticked here or aboard.
func shared_goods(i: int) -> Array:
	var here: Station = stops[i]["station"]
	var out := {}
	if here != null:
		var mine := station_goods(here)
		var others := {}
		for j in stops.size():
			var other: Station = stops[j]["station"]
			if other != null and other != here:
				others.merge(station_goods(other))
		for r in mine:
			if others.has(r):
				out[r] = true
	for kind in [PICKUP, DROPOFF]:
		for r in stops[i][kind]:
			out[r] = true
	for t in trains:
		for lot in t.cargo:
			out[lot["res"]] = true
	return _sorted_keys(out)


## Every good the cargo list shows for stop i (pick-up options + drop-off options).
func cargo_options(i: int, lines: Array) -> Array:
	var out := {}
	for r in pickup_options(i, lines) + dropoff_options(i):
		out[r] = true
	return _sorted_keys(out)


static func _sorted_keys(d: Dictionary) -> Array:
	var k := d.keys()
	k.sort()
	return k

extends SceneTree
## Rail features: auto-connect, ocean track, one-way signs, track sag shader & station bob,
## straight chord track on vertical/30° runs, train facing,
## cargo lists, supply+demand loading, stopovers, multi-stop routes, interchanges
## (profit from the original pickup), and trains slowing when they pass.
## Run: godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd

const U := preload("res://tests/test_util.gd")
const T := GameData.Terrain

var main


func _initialize() -> void:
	main = U.start_game(self)
	await process_frame
	main.economy.money = 1000000
	main.economy.year_time = -1.0e6  # keep the tax popup out of these tests
	_track_checks()
	await _sign_checks()
	await _route_checks()
	await _interchange_checks()
	_drop_semantics_checks()
	await _passing_checks()
	await _chord_checks()
	_facing_checks()
	U.finish(self)


func _track_checks() -> void:
	var line: Array = U.straight_land(main, 3)
	for c in line:
		var predicted: int = main.network.predict_mask(c)
		main.place_track(c)
		U.check(main.network.masks[c] == predicted, "predict_mask (build preview) matches the links the tile got")
	U.check(main.network.predict_mask(line[1]) == main.network.masks[line[1]], "predict_mask of an existing tile is its mask")
	# The sign preview direction is the one placing/flipping actually sets.
	for i in 3:
		var want: int = main.network.next_sign_dir(line[1])
		main.place_sign(line[1])
		U.check(main.network.signs.get(line[1], -1) == want, "next_sign_dir (sign preview) matches click %d" % (i + 1))
	main.bulldoze(line[1])
	U.check(not main.network.signs.has(line[1]) and main.network.has(line[1]), "bulldoze removed the test sign only")
	U.check(main.network.next_sign_dir(Vector2i(-4, -4)) == -1, "no sign direction off track")
	U.check(main.network.has_edge(line[0], line[1]) and main.network.has_edge(line[1], line[2]) \
		and main.network.has_edge(line[1], line[0]), "clicked tiles auto-connect to neighbouring track both ways")
	# Ocean track
	var shore := Vector2i(-1, -1)
	var sea := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		var c := Hex.cell(i)
		if main.world.terrain_at(c) != T.WATER or main.network.has(c):
			continue
		for n in Hex.neighbors(c):
			if main.world.is_land(n) and not main.network.has(n) and main.world.town_near(n) == null:
				shore = n
				sea = c
		if shore.x >= 0:
			break
	main.place_track(shore)
	var m: int = main.economy.money
	U.check(main.place_track(sea), "track can be built on ocean")
	U.check(m - main.economy.money == Config.integer("costs.track") + Config.integer("costs.ocean_track"),
		"ocean track costs extra (%s)" % GameData.format_money(m - main.economy.money))
	U.check(main.network.tile(sea).base == TrackTile.Base.WATER and main.network.has_edge(shore, sea), "ocean tile is drawn as a pier and connects")
	var mtn := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		if main.world.terrain[i] == T.MOUNTAIN:
			mtn = Hex.cell(i)
			break
	m = main.economy.money
	U.check(not main.place_track(mtn) and main.economy.money == m, "mountains still refuse track")


func _sign_checks() -> void:
	var ring: Array = U.find_ring(main)
	U.check(ring.size() == 6, "found space for a loop")
	for c in ring:
		main.place_track(c)
	var r0: Vector2i = ring[0]
	# Two connections: clicking flips between them.
	var m: int = main.economy.money
	main.place_sign(r0)
	U.check(m - main.economy.money == Config.integer("costs.sign"), "placing a sign costs %d" % Config.integer("costs.sign"))
	var d1: int = main.network.signs[r0]
	main.place_sign(r0)
	var d2: int = main.network.signs[r0]
	main.place_sign(r0)
	U.check(d1 != d2 and main.network.signs[r0] == d1, "with 2 tracks, clicking flips between them")
	U.check(main.economy.money == m - Config.integer("costs.sign"), "flipping a sign is free")
	# Add a spur so r0 has three directions: clicking cycles through all of them.
	var spur := Vector2i(-1, -1)
	for n in Hex.neighbors(r0):
		if n not in ring and main.world.is_land(n) and Hex.distance(n, ring[3]) == 3:
			spur = n
			break
	main.place_track(spur)
	var seen := {}
	for i in 3:
		main.place_sign(r0)
		seen[main.network.signs[r0]] = true
	main.place_sign(r0)
	U.check(seen.size() == 3, "with 3 tracks, clicking cycles through all 3 directions")
	# Routing obeys the sign: point r0 away from ring[1] -> path goes the long way round.
	var to_r5 := Hex.dir_between(r0, ring[5])
	while main.network.signs[r0] != to_r5:
		main.place_sign(r0)
	var path: Array[Vector2i] = main.network.find_path(r0, ring[1])
	U.check(path.size() == 6 and path[1] == ring[5], "route from a signed tile leaves only by the arrow (%d tiles)" % path.size())
	var back: Array[Vector2i] = main.network.find_path(ring[1], r0)
	U.check(back.size() == 2, "trains may still enter the signed tile from other sides")
	# Pointing into the dead-end spur makes the rest of the loop unreachable from r0.
	var to_spur := Hex.dir_between(r0, spur)
	while main.network.signs[r0] != to_spur:
		main.place_sign(r0)
	U.check(main.network.find_path(r0, ring[2]).is_empty(), "a sign into a dead end blocks the route")
	# A train obeys it too.
	while main.network.signs[r0] != to_r5:
		main.place_sign(r0)
	var st: Station = main.place_station(ring[1])
	var t: Train = main.place_train(r0)
	main.controller.cancel_pick()
	main.add_stop(t, st)
	var visited: Array[Vector2i] = []
	await U.run_until(self, func():
		if visited.is_empty() or visited[-1] != t.cell:
			visited.append(t.cell)
		return t.state == Train.State.LOADING, 60 * 30)
	U.check(t.state == Train.State.LOADING and ring[5] in visited, "train drove the long way round to respect the sign: %s" % str(visited.map(func(c): return ring.find(c))))
	# Track bob (shader): the rails sag under the train, not far from it, and spring back.
	main.add_stop(t, main.place_station(ring[4]))
	var sag := [0.0, 0.0, 0]  # max sag under the loco, max sag 400 px away, max wakes
	await U.run_until(self, func():
		if t.state == Train.State.MOVING:
			sag[0] = maxf(sag[0], main.network.track_bob_at(t.position))
			sag[1] = maxf(sag[1], absf(main.network.track_bob_at(t.position + Vector2(400, 0))))
			sag[2] = maxi(sag[2], main.network.wake_count())
		return t.state == Train.State.LOADING and t.stop_index == 1, 60 * 30, 1.0)
	U.check(sag[0] > 0.99, "rails sag fully under the locomotive (%.2f)" % sag[0])
	U.check(sag[1] < 0.01, "rails far from the train stay at rest (%.2f)" % sag[1])
	U.check(sag[2] > 0, "a passing train leaves spring-back wakes on the rails (%d)" % sag[2])
	var pts: PackedVector2Array = t.car_points()
	U.check(pts.size() == 1 + t._cars.filter(func(c): return c.visible).size(), "train reports its locomotive and each visible carriage to the track bob")
	U.check(main.network.train_points.call().size() >= pts.size(), "Main feeds every train's cars to the track bob")
	# Removing the spur re-points the sign at remaining track; bulldoze removes the sign.
	while main.network.signs[r0] != to_spur:
		main.place_sign(r0)
	main.sell_train(t)
	await U.run_until(self, func(): return main.network.wake_count() == 0, 120, 1.0)
	var still := 0.0
	for c in ring:
		still = maxf(still, absf(main.network.track_bob_at(Hex.center(c))))
	U.check(main.network.wake_count() == 0 and still < 0.001, "with no train the rails settle back to rest (%.3f)" % still)
	main.bulldoze(spur)
	U.check(main.network.signs.has(r0) and main.network.signs[r0] != to_spur, "sign re-points when its track is removed")
	main.bulldoze(r0)
	U.check(not main.network.signs.has(r0) and main.network.has(r0), "bulldoze removes the sign before the track")


func _route_checks() -> void:
	var route: Dictionary = U.find_trade_route(main, 16, 7)
	U.check(not route.is_empty(), "found a trade route")
	var path: Array = route["path"]
	var r: int = route["res"]
	var a: Town = route["from"]
	var b: Town = route["to"]
	U.build_path(main, path)
	var sa: Station = main.place_station(path[0])
	var sb: Station = main.place_station(path[-1])
	var mid: Vector2i = path[path.size() / 2]
	var sw: Station = main.place_station(mid)
	U.check(sa.town == a and sb.town == b, "stations serve the two towns")
	# Placing a train starts stop picking for A then B.
	var t: Train = main.place_train(path[1])
	U.check(main.controller.pick_train == t and main.controller.picks_left == 2, "placing a train asks for stops A and B")
	main.controller._pick_station(sa.cell)
	main.controller._pick_station(sb.cell)
	U.check(t.stops.size() == 2 and main.controller.pick_train == null, "two station clicks set A and B, then picking ends")
	U.check(not main.add_stop(t, sb), "the same station can't be the next stop")
	# Waypoint in the middle: insert as a stopover by rebuilding the list A, W, B.
	main.remove_stop(t, 1)
	main.add_stop(t, sw)
	main.add_stop(t, sb)
	while t.stops[1]["mode"] != Train.StopMode.PASS:
		main.cycle_stop_mode(t, 1)
	U.check(t.stops.size() == 3 and t.stops[1]["mode"] == Train.StopMode.PASS, "route A -> waypoint (pass through) -> B")
	# Nothing is set up automatically: new stops start with empty lists.
	U.check(t.stop_resources(0, Train.PICKUP).is_empty() and t.stop_resources(2, Train.DROPOFF).is_empty() and t.picks_up_nothing(),
		"new stops start with empty pick-up and drop-off lists")
	U.check(t.stop_resources(1, Train.PICKUP).is_empty(), "a pass-through stop has no cargo lists")
	# The cargo list only offers goods that make sense (Train.pickup_options / dropoff_options).
	U.check(a.production.keys().all(func(x): return x in t.pickup_options(0)) and r in t.cargo_options(0),
		"stop A offers every good its town makes for pick up")
	U.check(t.dropoff_options(2).is_empty(), "with nothing picked up anywhere, stop B offers nothing to drop off")
	U.check(t.pickup_options(1).is_empty() and t.cargo_options(1).is_empty(), "a pass-through stop offers no cargo")
	a.stock[r] = 60.0
	b.demand[r] = 25.0
	b.demand_cap[r] = 200.0
	await U.run_until(self, func(): return t.state == Train.State.LOADING and t.cell == sa.cell, 60 * 60)
	U.check(t.cargo_count() == 0, "with nothing chosen the train carries nothing, despite supply and demand")
	# Pick up r at A but drop it nowhere: still nothing (no later stop takes it).
	main.toggle_stop_resource(t, 0, Train.PICKUP, r)
	U.check(t.stop_resources(0, Train.PICKUP) == [r], "player chose to pick up %s at A" % GameData.res_name(r))
	U.check(t.dropoff_options(2) == [r], "once A picks up %s, B offers exactly that to drop off" % GameData.res_name(r))
	U.check(r not in t.dropoff_options(0), "A doesn't offer to drop off what only A itself picks up")
	t.stop_index = 0
	t.state = Train.State.MOVING
	await U.run_until(self, func(): return t.state == Train.State.LOADING and t.cell == sa.cell, 60 * 5)
	U.check(t.cargo_count() == 0, "no load until a later stop drops it off")
	# Drop it off at B, but B wants none: still no load.
	main.toggle_stop_resource(t, 2, Train.DROPOFF, r)
	b.demand[r] = 0.0
	b.demand_rate[r] = 0.0
	t.stop_index = 0
	t.state = Train.State.MOVING
	await U.run_until(self, func(): return t.state == Train.State.LOADING and t.cell == sa.cell, 60 * 5)
	U.check(t.cargo_count() == 0, "no load when the drop-off town doesn't want it")
	b.demand[r] = 20.0
	a.stock[r] = 60.0
	t.stop_index = 0
	t.state = Train.State.MOVING
	await U.run_until(self, func(): return t.state == Train.State.LOADING and t.cell == sa.cell, 60 * 5)
	var loaded := Cargo.total(t.cargo, r)
	U.check(loaded == 20 and t.cargo_count() == 20, "loads only the chosen %s, exactly what B wants (%d)" % [GameData.res_name(r), loaded])
	U.check(sa.is_bobbing(), "station bobs when goods are picked up")
	U.check(t.badge_resources() == [r], "the train's cargo badge shows %s" % GameData.res_name(r))
	U.check(t.badge_entries() == [[r, 20]], "the badge counts the load: %s" % str(t.badge_entries()))
	# Goods another train drops off at a station are offered for pick up there.
	var t2: Train = main.place_train(path[2])
	main.controller.cancel_pick()
	main.add_stop(t2, sb)
	main.add_stop(t2, sa)
	U.check(r in t2.pickup_options(0) and not (r in t2.dropoff_options(0)),
		"a second train can pick up at B what the first one drops off there")
	main.sell_train(t2)
	# Passes the waypoint without stopping, then sells at B for the distance bonus.
	var stopped_at_w := [false]
	var min_speed_at_w := [INF]
	var income0: int = main.economy.totals["income"]
	await U.run_until(self, func():
		if t.cell == sw.cell and t.state == Train.State.LOADING:
			stopped_at_w[0] = true
		if t.position.distance_to(sw.position) < 20.0:
			min_speed_at_w[0] = minf(min_speed_at_w[0], t.speed)
		return t.state == Train.State.LOADING and t.cell == sb.cell, 60 * 60)
	U.check(not stopped_at_w[0] and min_speed_at_w[0] > 20.0, "train passes the stopover without stopping (min speed %.0f)" % min_speed_at_w[0])
	var earned: int = main.economy.totals["income"] - income0
	var expect := int(round(loaded * GameData.price(r) * GameData.distance_bonus(sa.cell, sb.cell)))
	U.check(earned == expect, "sale pays price x distance bonus (%d, expected %d)" % [earned, expect])
	U.check(sb.is_bobbing(), "station bobs when goods are dropped off")
	# Deleting stops
	main.remove_stop(t, 1)
	U.check(t.stops.size() == 2 and t.stops[1]["station"] == sb, "deleting a stop keeps the rest in order")
	main.remove_stop(t, 0)
	main.remove_stop(t, 0)
	await process_frame
	U.check(t.stops.is_empty() and t.state == Train.State.IDLE, "deleting every stop leaves the train idle")
	main.sell_train(t)
	route["sa"] = sa
	route["sb"] = sb
	_route = route


var _route := {}


func _interchange_checks() -> void:
	var sa: Station = _route["sa"]
	var sb: Station = _route["sb"]
	var r: int = _route["res"]
	var a: Town = _route["from"]
	var b: Town = _route["to"]
	# Build a depot off the main line, away from any town.
	var path: Array = _route["path"]
	var depot_cell := Vector2i(-1, -1)
	for c in path:
		if main.world.town_near(c) == null and not main.stations.has(c):
			depot_cell = c
			break
	if depot_cell.x < 0:
		# Branch off the middle until we're out of town range.
		var c: Vector2i = path[path.size() / 2]
		for i in 8:
			var nxt := Vector2i(-1, -1)
			for n in Hex.neighbors(c):
				if main.world.is_land(n) and not main.network.has(n) and Hex.distance(n, a.center) >= Hex.distance(c, a.center) \
						and Hex.distance(n, b.center) >= Hex.distance(c, b.center):
					nxt = n
					break
			if nxt.x < 0:
				break
			main.place_track(nxt)
			c = nxt
			if main.world.town_near(c) == null:
				depot_cell = c
				break
	U.check(depot_cell.x >= 0, "found a spot for a depot away from towns")
	var depot: Station = main.place_station(depot_cell)
	U.check(depot.town == null, "depot station has no town")
	var t1: Train = main.place_train(sa.cell)
	main.controller.cancel_pick()
	main.add_stop(t1, sa)
	main.add_stop(t1, depot)
	U.check(t1.stops[1]["mode"] == Train.StopMode.PASS, "stations away from towns default to Pass through")
	main.cycle_stop_mode(t1, 1)
	U.check(t1.stops[1]["mode"] == Train.StopMode.STOP, "mode button switches it to Stop")
	U.check(t1.stop_resources(1, Train.DROPOFF).is_empty(), "the depot stop's drop-off list starts empty")
	main.toggle_stop_resource(t1, 1, Train.DROPOFF, r)
	U.check(t1.stop_resources(1, Train.DROPOFF) == [r], "chose to drop off %s at the depot" % GameData.res_name(r))
	_only(t1, 0, Train.PICKUP, [r])
	a.stock[r] = 100.0
	b.demand[r] = 0.0
	await U.run_until(self, func(): return depot.storage_total() > 0, 60 * 60)
	var stored := depot.storage_total()
	U.check(stored > 0 and Cargo.total(depot.storage, r) == stored, "train 1 dropped %d %s at the depot" % [stored, GameData.res_name(r)])
	U.check(depot.storage.all(func(l): return l["origin"] == sa.cell), "stored goods remember where they were picked up")
	U.check(depot.shown_contents().get(r, 0) == stored, "the depot shows what's inside on the map")
	main.sell_train(t1)
	# Train 2 collects from the depot and delivers to B, once the player says so.
	var t2: Train = main.place_train(depot_cell)
	main.controller.cancel_pick()
	main.add_stop(t2, depot)
	main.add_stop(t2, sb)
	main.cycle_stop_mode(t2, 0)
	U.check(t2.stops[0]["mode"] == Train.StopMode.STOP and t2.stop_resources(0, Train.PICKUP).is_empty(), "collector's depot stop starts with nothing to pick up")
	main.toggle_stop_resource(t2, 0, Train.PICKUP, r)
	main.toggle_stop_resource(t2, 1, Train.DROPOFF, r)
	main.cycle_stop_mode(t2, 0)
	main.cycle_stop_mode(t2, 0)
	U.check(t2.stops[0]["mode"] == Train.StopMode.STOP, "mode toggles Stop <-> Pass through")
	b.demand[r] = float(stored)
	b.demand_cap[r] = 500.0
	b.demand_rate[r] = 0.0
	var income0: int = main.economy.totals["income"]
	await U.run_until(self, func(): return main.economy.totals["income"] > income0, 60 * 60)
	var carried := stored - depot.storage_total()
	var earned: int = main.economy.totals["income"] - income0
	var from_origin := int(round(carried * GameData.price(r) * GameData.distance_bonus(sa.cell, sb.cell)))
	var from_depot := int(round(carried * GameData.price(r) * GameData.distance_bonus(depot.cell, sb.cell)))
	U.check(carried > 0 and earned == from_origin, "interchange delivery pays from the original pickup: %d (from depot would be %d)" % [earned, from_depot])
	main.sell_train(t2)


## Use the panel's actions to make a stop's list exactly `want`.
func _only(t: Train, i: int, kind: String, want: Array) -> void:
	for x in GameData.res_count():
		if (x in want) != (x in t.stop_resources(i, kind)):
			main.toggle_stop_resource(t, i, kind, x)
	U.check(t.stop_resources(i, kind).size() == want.size() and want.all(func(x): return x in t.stop_resources(i, kind)),
		"%s list set to %s" % [kind, str(want.map(GameData.res_name))])


func _drop_semantics_checks() -> void:
	var sa: Station = _route["sa"]
	var sb: Station = _route["sb"]
	var r: int = _route["res"]
	var b: Town = _route["to"]
	var t: Train = main.place_train(sb.cell)
	main.controller.cancel_pick()
	main.add_stop(t, sb)
	main.add_stop(t, sa)
	# Drop-off at a town: sell what it wants, keep the rest aboard (nothing stored there).
	main.toggle_stop_resource(t, 0, Train.DROPOFF, r)
	b.demand[r] = 10.0
	b.demand_rate[r] = 0.0
	t.cargo = [{"res": r, "n": 25, "origin": sa.cell}]
	var stored_before := Cargo.total(sb.storage, r)
	main.logistics.handle_stop(t, 0)
	U.check(Cargo.total(t.cargo, r) == 15 and Cargo.total(sb.storage, r) == stored_before, "drop-off at a town sells 10 and keeps the unsold 15 aboard")
	# Not on this stop's drop-off list (only on the other stop's): kept, even though the town wants it.
	main.toggle_stop_resource(t, 0, Train.DROPOFF, r)
	main.toggle_stop_resource(t, 1, Train.DROPOFF, r)
	b.demand[r] = 10.0
	main.logistics.handle_stop(t, 0)
	U.check(Cargo.total(t.cargo, r) == 15, "a resource not on the drop-off list isn't sold, even if the town wants it")
	main.sell_train(t)


func _passing_checks() -> void:
	var line: Array = U.straight_land(main, 12)
	U.check(line.size() == 12, "found a straight line for the passing test")
	for c in line:
		main.place_track(c)
	var s0: Station = main.place_station(line[0])
	var s1: Station = main.place_station(line[-1])
	var x: Train = main.place_train(line[1])
	main.controller.cancel_pick()
	main.add_stop(x, s1)
	main.add_stop(x, s0)
	var y: Train = main.place_train(line[-2])
	main.controller.cancel_pick()
	main.add_stop(y, s0)
	main.add_stop(y, s1)
	var cap := Config.num("train.max_speed") * Config.num("train.passing_speed_factor")
	var dist := Config.num("train.passing_distance")
	var max_near := [0.0]
	var max_far := [0.0]
	var met := [false]
	await U.run_until(self, func():
		var d: float = x.position.distance_to(y.position)
		if d < dist:
			met[0] = true
			max_near[0] = maxf(max_near[0], maxf(x.speed, y.speed))
		elif d > dist * 3:
			max_far[0] = maxf(max_far[0], maxf(x.speed, y.speed))
		return met[0] and d > dist * 2, 60 * 40)
	U.check(met[0], "the two trains met")
	U.check(max_near[0] <= cap + 1.0, "trains slow to <= %.0f when passing (max seen %.0f)" % [cap, max_near[0]])
	U.check(max_far[0] > cap + 20.0, "trains run faster when apart (%.0f)" % max_far[0])


## Straight chords: a 2-connection tile whose links are 120° apart is drawn as one straight
## line between edge midpoints, and trains follow it.
func _chord_checks() -> void:
	# Geometry rules, from masks alone.
	var bit := func(dirs: Array) -> int:
		var m := 0
		for d in dirs:
			m |= 1 << d
		return m
	U.check(TrackTile.is_chord([2, 4]) and TrackTile.is_chord([0, 2]) and TrackTile.is_chord([1, 5]), "links 120° apart are chords")
	U.check(not TrackTile.is_chord([0, 3]) and not TrackTile.is_chord([0, 1]) and not TrackTile.is_chord([0, 2, 4]) and not TrackTile.is_chord([3]),
		"straights, sharp bends, junctions and dead ends are not")
	U.check(TrackTile.anchor_offset(bit.call([0, 1])) == Vector2.ZERO and TrackTile.anchor_offset(bit.call([2, 4, 0])) == Vector2.ZERO,
		"sharp bends and junctions pass through the centre")
	var off: Vector2 = TrackTile.anchor_offset(bit.call([2, 4]))
	U.check(off.is_equal_approx(Vector2(-30, 0)), "NW+SW chord passes left of centre, through the edge midpoints' line (%s)" % str(off))

	# A vertical run: SE, SW, SE, ... lines its anchors up on one x, and a train keeps to it.
	var v: Array = U.find_run(main, [5, 4], 8)
	U.check(v.size() == 8, "found a free vertical run")
	if v.size() != 8:
		return
	for c in v:
		main.place_track(c)
	var xs := []
	for c in v.slice(1, v.size() - 1):
		xs.append(main.network.anchor(c).x)
	U.check(xs.all(func(x): return absf(x - xs[0]) < 0.01), "vertical run's rails form one straight line: x = %s" % str(xs))
	var sa: Station = main.place_station(v[0])
	var sb: Station = main.place_station(v[-1])
	var t: Train = main.place_train(v[2])
	main.controller.cancel_pick()
	main.add_stop(t, sb)
	main.add_stop(t, sa)
	# Stations away from towns default to PASS; make them real stops so the train halts there.
	for i in t.stops.size():
		if t.stops[i]["mode"] != Train.StopMode.STOP:
			main.cycle_stop_mode(t, i)
	var drift := [0.0]
	var reached := await U.run_until(self, func():
		var i := v.find(t.cell)
		var j := v.find(t.next_cell)
		if i >= 1 and j >= 1 and i <= v.size() - 2 and j <= v.size() - 2:
			drift[0] = maxf(drift[0], absf(t.position.x - xs[0]))
		return t.state == Train.State.LOADING and t.cell == sb.cell, 60 * 30)
	U.check(reached, "train on a vertical run reaches its stop")
	U.check(drift[0] <= 1.0, "train runs straight down the vertical run (x drifts %.2f px)" % drift[0])
	main.sell_train(t)

	# A 30° run (E, NE, E, NE...) is one straight line too.
	var d: Array = U.find_run(main, [0, 1], 9)
	if d.size() == 9:
		for c in d:
			main.place_track(c)
		var a: Vector2 = main.network.anchor(d[1])
		var b: Vector2 = main.network.anchor(d[-2])
		var n := (b - a).orthogonal().normalized()
		var dev := 0.0
		for c in d.slice(1, d.size() - 1):
			dev = maxf(dev, absf((main.network.anchor(c) - a).dot(n)))
		U.check(dev < 0.01, "30° run's rails form one straight line (off by %.3f px)" % dev)

	# Carriages line up with NE / NW track (they used to stay mirrored the wrong way).
	for dirs in [[1], [2]]:
		var r: Array = U.find_run(main, dirs, 7)
		if r.size() != 7:
			continue
		for c in r:
			main.place_track(c)
		var s0: Station = main.place_station(r[0])
		var s1: Station = main.place_station(r[-1])
		var tr: Train = main.place_train(r[1])
		main.controller.cancel_pick()
		main.add_stop(tr, s1)
		main.add_stop(tr, s0)
		# Stations away from towns default to PASS; make them real stops so the train halts there.
		for k in tr.stops.size():
			if tr.stops[k]["mode"] != Train.StopMode.STOP:
				main.cycle_stop_mode(tr, k)
		var want: bool = dirs[0] == 2  # NW lies along the mirrored diagonal; NE along "/" -> as drawn
		var bad := [0, 0]
		await U.run_until(self, func():
			if tr.state == Train.State.MOVING and r.find(tr.cell) >= 3 and r.find(tr.cell) <= 4:
				bad[1] += 1
				if tr._sprite.flip_h != want or tr._cars.any(func(c): return c.visible and c.flip_h != want):
					bad[0] += 1
			return tr.state == Train.State.LOADING and tr.cell == s1.cell, 60 * 30)
		U.check(bad[1] > 0 and bad[0] == 0, "train and carriages line up with %s track (%d of %d frames wrong)" % ["NE" if dirs[0] == 1 else "NW", bad[0], bad[1]])
		main.sell_train(tr)


## Train.face: 3D model frames by direction (TrainViews), else (headless) the 2D art by diagonal.
func _facing_checks() -> void:
	# TrainViews maths and files (the frames themselves are baked only with a renderer: test_input).
	var missing := TrainViews.all_sprites().filter(func(p): return not ResourceLoader.exists(TrainViews.model_path(p)))
	U.check(missing.is_empty(), "every train sprite has its 3D model: missing %s" % str(missing))
	var want := {Vector2(1, 0): 0, Vector2(0, 1): 6, Vector2(-1, 0): 12, Vector2(0, -1): 18}
	for d in 6:
		var a := TrackTile.dir_offset(d).angle()
		want[TrackTile.dir_offset(d)] = posmod(roundi(rad_to_deg(a) / 15.0), 24)
	var wrong := []
	for v in want:
		if TrainViews.frame_index(v) != want[v]:
			wrong.append([v, TrainViews.frame_index(v), want[v]])
	U.check(wrong.is_empty(), "frames: one exact frame per hex direction and straight up/down: %s" % str(wrong))
	U.check(TrainViews.frame_index(TrackTile.dir_offset(1)) == 20 and TrainViews.frame_index(TrackTile.dir_offset(2)) == 16,
		"NE and NW have their own frames (front first going north)")
	U.check(is_equal_approx(TrainViews.yaw_for(0.0), PI / 2) and is_zero_approx(TrainViews.yaw_for(PI / 2)),
		"model yaw: east turns the front (+Z) to +X, south faces the camera")
	U.check(not TrainViews.baked and not TrainViews.has_views(Train.SPRITES[0]) and TrainViews.frame(Train.SPRITES[0], Vector2.RIGHT) == null,
		"headless: no frames, trains use the 2D fallback")
	var spr := Sprite2D.new()
	var cases := [
		[Hex.center(Vector2i(5, 4)) - Hex.center(Vector2i(4, 4)), true, "E"],
		[Hex.center(Vector2i(3, 4)) - Hex.center(Vector2i(4, 4)), false, "W"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 1)) - Hex.center(Vector2i(4, 4)), false, "NE"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 4)) - Hex.center(Vector2i(4, 4)), false, "SW"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 2)) - Hex.center(Vector2i(4, 4)), true, "NW"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 5)) - Hex.center(Vector2i(4, 4)), true, "SE"],
	]
	for c in cases:
		spr.flip_h = not c[1]
		Train.face(spr, c[0])
		U.check(spr.flip_h == c[1] and not spr.flip_v, "heading %s: art %s" % [c[2], "mirrored" if c[1] else "as drawn"])
	for prev in [true, false]:
		spr.flip_h = prev
		Train.face(spr, Vector2(0, -50))
		U.check(spr.flip_h == prev, "straight up keeps the previous look (%s)" % str(prev))
	spr.free()

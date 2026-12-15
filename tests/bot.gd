extends RefCounted
## A scripted player used by the balance play-test and the all-features test.
## It builds the best-value affordable town-to-town route whenever it can keep enough
## cash for the coming tax bill, using the same actions a human would (place_track,
## place_station, place_train, add_stop, toggle_stop_resource).

var main
var land := AStar2D.new()
var town_station := {}   # Town -> Station
var routes := []         # [{a, b, train}]


func setup(m) -> void:
	main = m
	for i in main.world.terrain.size():
		var c := Hex.cell(i)
		if main.world.is_land(c) or main.world.terrain_at(c) == GameData.Terrain.RIVER:
			var w := 1.0
			match main.world.terrain_at(c):
				GameData.Terrain.FOREST: w = 4.0
				GameData.Terrain.RIVER: w = 8.5
			land.add_point(i, Hex.center(c), w)
	for i in main.world.terrain.size():
		if not land.has_point(i):
			continue
		for n in Hex.neighbors(Hex.cell(i)):
			var j := Hex.id(n)
			if j > i and land.has_point(j):
				land.connect_points(i, j)


func reserve() -> int:
	return main.economy.tax() + main.upkeep_now() + Config.integer("upkeep.train") + 2 * Config.integer("upkeep.station") + 200


func _station_tile(t: Town, toward: Vector2i) -> Vector2i:
	if town_station.has(t):
		return town_station[t].cell
	var best := Vector2i(-1, -1)
	for tc in t.tiles:
		for n in Hex.neighbors(tc):
			if land.has_point(Hex.id(n)) and main.world.town_near(n) == t and not main.stations.has(n):
				if best.x < 0 or Hex.distance(n, toward) < Hex.distance(best, toward):
					best = n
	return best


func _value_per_min(a: Town, b: Town, legs_per_min: float, bonus: float) -> float:
	var v := 0.0
	var cap_total := Config.integer("train.capacity")
	var year_min := Config.num("year_seconds") / 60.0  # yearly units -> units per minute
	for pair in [[a, b], [b, a]]:
		var src: Town = pair[0]
		var dst: Town = pair[1]
		var cap := cap_total * legs_per_min * 0.5
		var items := []
		for r in src.production:
			if dst.demand.has(r):
				items.append([GameData.price(r), minf(src.production[r], dst.demand_year[r]) / year_min])
		items.sort_custom(func(x, y): return x[0] > y[0])
		for it in items:
			var n := minf(it[1], cap)
			cap -= n
			v += n * it[0] * bonus
	return v


## Build the best affordable new route. Returns true if something was built.
func build_best_route() -> bool:
	var budget: int = main.economy.money - reserve()
	if budget < Config.integer("costs.train") + 2 * Config.integer("costs.track"):
		return false
	var existing := {}
	for r in routes:
		existing[[r["a"], r["b"]]] = true
	var speed := Config.num("train.max_speed")
	var cands := []
	for a: Town in main.world.towns:
		for b: Town in main.world.towns:
			if a.get_instance_id() >= b.get_instance_id() or existing.has([a, b]) or existing.has([b, a]):
				continue
			var d := Hex.distance(a.center, b.center)
			if d < 6 or d > 22:
				continue
			var est := _value_per_min(a, b, 60.0 / (2.0 * (d * 0.8 + 2.0)), GameData.distance_bonus(a.center, b.center))
			if est > 0:
				cands.append([est / d, a, b])
	cands.sort_custom(func(x, y): return x[0] > y[0])
	var best := {}
	for c in cands.slice(0, 8):
		var a: Town = c[1]
		var b: Town = c[2]
		var sa := _station_tile(a, b.center)
		var sb := _station_tile(b, a.center)
		if sa.x < 0 or sb.x < 0:
			continue
		var ids := land.get_id_path(Hex.id(sa), Hex.id(sb))
		if ids.is_empty():
			continue
		var path: Array[Vector2i] = []
		var cost := 0
		for i in ids:
			var cell := Hex.cell(i)
			path.append(cell)
			cost += 0 if main.network.has(cell) else main.world.track_cost(cell)
		cost += Config.integer("costs.train")
		for t in [a, b]:
			if not town_station.has(t):
				cost += Config.integer("costs.station")
		var leg_s := path.size() * 115.0 / speed + Config.num("train.load_seconds") + 1.5
		var value := _value_per_min(a, b, 60.0 / leg_s, GameData.distance_bonus(sa, sb))
		var roi := value * 4.0 / cost
		if cost <= budget and (best.is_empty() or roi > best["roi"]):
			best = {"a": a, "b": b, "path": path, "roi": roi}
	if best.is_empty():
		return false
	var path: Array[Vector2i] = best["path"]
	var prev := TrackNetwork.NO_CELL
	for c in path:
		if not main.place_track(c, prev):  # linked to the tile before, like a drag
			return false
		prev = c
		land.set_point_weight_scale(Hex.id(c), 0.05)
	main.controller.flush_drag_cost()
	for t: Town in [best["a"], best["b"]]:
		if not town_station.has(t):
			var cell: Vector2i = path[0] if t == best["a"] else path[-1]
			town_station[t] = main.place_station(cell)
	var tr: Train = main.place_train(path[0])
	main.controller.cancel_pick()
	main.add_stop(tr, town_station[best["a"]])
	main.add_stop(tr, town_station[best["b"]])
	set_cargo(tr, best["a"], best["b"])
	routes.append({"a": best["a"], "b": best["b"], "train": tr})
	main.deselect()
	return true


## Choose cargo like a player would: at each end pick up what that town makes and the
## other town wants, and drop it off at the other end. (A snapshot: like a player who
## never revisits the lists, routes lose value as demands change.)
func set_cargo(tr: Train, a: Town, b: Town) -> void:
	for pair in [[0, 1, a, b], [1, 0, b, a]]:
		for r in pair[2].production:
			if pair[3].demand.has(r):
				main.toggle_stop_resource(tr, pair[0], Train.PICKUP, r)
				main.toggle_stop_resource(tr, pair[1], Train.DROPOFF, r)


## Close the year-end dialog like a player pressing Continue. Returns false if bankrupt.
func handle_year_end() -> bool:
	if main.economy.game_over:
		return false
	main.continue_after_year()
	if main.hud.new_towns_dialog:
		main.close_new_towns()
	if main.hud.resource_changes_dialog:
		main.close_resource_changes()
	if main.awaiting_year_start:
		main.set_speed(float(Config.value("speed.steps")[0]))  # every year starts paused
	return true

class_name WorldGen
## Procedural generation (settings in data/mapgen.json): the gradient fields (GradientMaps), noise
## terrain with a coastline, downhill meandering rivers with momentum, marsh, then the starting towns near
## the centre. add_towns places more towns later (at year ends).

const T := GameData.Terrain
const NAME_PREFIX := ["Ash", "Bright", "Cold", "Deep", "East", "Fair", "Green", "High", "Iron", "Kings", "Lake", "Mill",
	"North", "Oak", "Pine", "Red", "Rock", "Silver", "Stone", "West", "White", "Wolf", "Elm", "Gold", "Frost", "Raven"]
const NAME_SUFFIX := ["ford", "ton", "field", "bury", "wood", "dale", "port", "ham", "ville", "brook", "ridge", "haven",
	"stead", "gate", "moor", "wick"]


static func generate(map: WorldMap) -> void:
	map.gradients = GradientMaps.new()
	_terrain(map)
	_rivers(map)
	_marsh(map)
	_start_towns(map)
	map.redraw_rivers()


## Terrain from the fields of map.gradients that mapgen.json "terrain" names (elevation_field and
## mountain_field by raw value, jungle_field and forest_field by 0..1 value; thresholds there).
## map.elevation holds the raw elevation field (rivers and marsh read it).
static func _terrain(map: WorldMap) -> void:
	var g := map.gradients
	var water := Config.num("mapgen.terrain.water_below")
	var sand := Config.num("mapgen.terrain.sand_below")
	var mountain_e := Config.num("mapgen.terrain.mountain_elevation")
	var jungle_above := Config.num("mapgen.terrain.jungle_above")
	var forest_above := Config.num("mapgen.terrain.forest_above")
	var elev_key := str(Config.value("mapgen.terrain.elevation_field"))
	var mount_key := str(Config.value("mapgen.terrain.mountain_field"))
	var jungle_key := str(Config.value("mapgen.terrain.jungle_field"))
	var forest_key := str(Config.value("mapgen.terrain.forest_field"))
	for y in Hex.H:
		for x in Hex.W:
			var c := Vector2i(x, y)
			var e := g.raw(elev_key, c)
			map.elevation[Hex.id(c)] = e
			var t: int
			if e < water:
				t = T.WATER
			elif e < sand:
				t = T.SAND
			elif g.raw(mount_key, c) > mountain_e:
				t = T.MOUNTAIN
			elif g.value(jungle_key, c) > jungle_above:
				t = T.JUNGLE
			elif g.value(forest_key, c) > forest_above:
				t = T.FOREST
			else:
				t = T.GRASS
			map.set_terrain(c, t)


## Rivers start on high, wet land and flow downhill with momentum (a smoothed heading, turns of
## at most rivers.max_turn_deg, never folding back onto themselves) until they reach water or
## another river. Settings in mapgen.json "rivers".
static func _rivers(map: WorldMap) -> void:
	var src_e := Config.num("mapgen.rivers.source_elevation")
	var src_h := Config.num("mapgen.rivers.source_hydration")
	var hyd_key := str(Config.value("mapgen.terrain.hydration_field"))
	var sources: Array[Vector2i] = []
	for i in map.terrain.size():
		var c := Hex.cell(i)
		if map.terrain[i] != T.WATER and map.terrain[i] != T.MOUNTAIN and map.elevation[i] > src_e \
				and map.gradients.value(hyd_key, c) > src_h:
			sources.append(c)
	sources.shuffle()
	var count := Config.integer("mapgen.rivers.count")
	var spacing := Config.integer("mapgen.rivers.min_spacing")
	var min_len := Config.integer("mapgen.rivers.min_length")
	var made := 0
	for src in sources:
		if made >= count:
			break
		if map.rivers.keys().any(func(r: Vector2i) -> bool: return Hex.distance(r, src) < spacing):
			continue
		var path := _river_path(map, src)
		if path.size() < min_len:
			continue
		for i in path.size() - 1:
			var d := Hex.dir_between(path[i], path[i + 1])
			map.rivers[path[i]] = map.rivers.get(path[i], 0) | (1 << d)
			if map.terrain_at(path[i + 1]) != T.WATER:
				map.rivers[path[i + 1]] = map.rivers.get(path[i + 1], 0) | (1 << ((d + 3) % 6))
		for p in path:
			if map.terrain_at(p) != T.WATER:
				map.set_terrain(p, T.RIVER)
		map.river_paths.append(path)
		made += 1


## One river's cells from `src` to the water or river cell it ends in (included), or [] when it
## gets stuck or runs past rivers.max_length steps. The river meanders: its target heading is its
## slow flow direction (smoothed by rivers.meander_flow_smoothing) rotated by meander_amplitude_deg × meander_factor ×
## sin(phase), the phase starting random and growing by 2π / wavelength each step. Both the swing and
## meander_strength are scaled per step by a meander amount; the amount and the wavelength vary along
## the river: random-length sections (rivers.meander_section_length steps), each with a random amount
## (rivers.meander_amount) and wavelength (rivers.meander_wavelength), smoothstep-blended into the next. Each step picks, among the neighbours within
## rivers.max_turn_deg of the previous step's direction, the lowest elevation - straightness × cos(turn)
## - meander_strength × cos(angle to the target) + random wiggle; cells closer than
## rivers.no_fold_distance to the river's own earlier cells
## (other than the one it steps from) and mountains are never taken.
static func _river_path(map: WorldMap, src: Vector2i) -> Array[Vector2i]:
	var max_len := Config.integer("mapgen.rivers.max_length")
	var max_turn := deg_to_rad(Config.num("mapgen.rivers.max_turn_deg")) + 0.01
	var straight := Config.num("mapgen.rivers.straightness")
	var wiggle := Config.num("mapgen.rivers.wiggle")
	var smoothing := clampf(Config.num("mapgen.rivers.heading_smoothing"), 0.0, 1.0)
	var no_fold := Config.integer("mapgen.rivers.no_fold_distance")
	var amp := deg_to_rad(Config.num("mapgen.rivers.meander_amplitude_deg")) \
		* clampf(Config.num("mapgen.rivers.meander_factor"), 0.0, 1.0)
	var wl_span: Array = Config.value("mapgen.rivers.meander_wavelength")
	var phase := randf() * TAU  # accumulated each step by TAU / the blended wavelength
	var meander_w := Config.num("mapgen.rivers.meander_strength")
	var flow_smoothing := clampf(Config.num("mapgen.rivers.meander_flow_smoothing"), 0.0, 1.0)
	# Meander amount and wavelength by section: random-length sections (meander_section_length steps),
	# each with a random amount (meander_amount) and wavelength (meander_wavelength), blended smoothly
	# from one section's values to the next.
	var sec_span: Array = Config.value("mapgen.rivers.meander_section_length")
	var amt_span: Array = Config.value("mapgen.rivers.meander_amount")
	var sec_start := 0
	var sec_end := maxi(1, randi_range(int(sec_span[0]), int(sec_span[1])))
	var amt_from := randf_range(float(amt_span[0]), float(amt_span[1]))
	var amt_to := randf_range(float(amt_span[0]), float(amt_span[1]))
	var wl_from := maxf(1.0, randf_range(float(wl_span[0]), float(wl_span[1])))
	var wl_to := maxf(1.0, randf_range(float(wl_span[0]), float(wl_span[1])))
	var path: Array[Vector2i] = [src]
	# Start towards the lowest neighbour.
	var heading := Vector2.ZERO
	var low := INF
	for n in Hex.neighbors(src):
		if Hex.in_bounds(n) and map.elevation[Hex.id(n)] < low:
			low = map.elevation[Hex.id(n)]
			heading = (Hex.center(n) - Hex.center(src)).normalized()
	if heading == Vector2.ZERO:
		return []
	# The slow general flow direction the meander swings around (follows the steps much more
	# slowly than `heading`, so the S-bends don't drag it along).
	var flow := heading
	var last_dir := heading  # the previous step's direction; max_turn_deg is measured from it
	var c := src
	for step in max_len:
		var best := Vector2i(-1, -1)
		var best_score := INF
		var best_dir := Vector2.ZERO
		if step >= sec_end:
			sec_start = sec_end
			sec_end += maxi(1, randi_range(int(sec_span[0]), int(sec_span[1])))
			amt_from = amt_to
			amt_to = randf_range(float(amt_span[0]), float(amt_span[1]))
			wl_from = wl_to
			wl_to = maxf(1.0, randf_range(float(wl_span[0]), float(wl_span[1])))
		var blend := smoothstep(0.0, 1.0, float(step - sec_start) / float(sec_end - sec_start))
		var amount := lerpf(amt_from, amt_to, blend)
		var target := flow.rotated(amp * amount * sin(phase))
		phase += TAU / lerpf(wl_from, wl_to, blend)  # accumulated, so a changing wavelength never jumps
		for n in Hex.neighbors(c):
			if not Hex.in_bounds(n) or map.terrain_at(n) == T.MOUNTAIN:
				continue
			var dir := (Hex.center(n) - Hex.center(c)).normalized()
			if absf(last_dir.angle_to(dir)) > max_turn:
				continue
			var folds := false
			for i in path.size() - 1:
				if Hex.distance(n, path[i]) < no_fold:
					folds = true
					break
			if folds:
				continue
			var score := map.elevation[Hex.id(n)] - straight * dir.dot(heading) \
				- meander_w * amount * dir.dot(target) + randf() * wiggle
			if score < best_score:
				best_score = score
				best = n
				best_dir = dir
		if best.x < 0:
			return []
		path.append(best)
		if map.terrain_at(best) == T.WATER or map.rivers.has(best):
			return path
		last_dir = best_dir
		heading = heading.lerp(best_dir, smoothing).normalized()
		if heading == Vector2.ZERO:
			heading = best_dir
		flow = flow.lerp(best_dir, flow_smoothing).normalized()
		if flow == Vector2.ZERO:
			flow = best_dir
		c = best
	return []


## Marsh: low cells near a river (mapgen.json "marsh": field (raw value), max_elevation,
## river_distance, chance).
## Water, mountains and river cells stay as they are.
static func _marsh(map: WorldMap) -> void:
	var reach := Config.integer("mapgen.marsh.river_distance")
	var near := {}  # cell -> true within `reach` hexes of a river cell
	var frontier: Array[Vector2i] = []
	for c in map.rivers:
		near[c] = true
		frontier.append(c)
	for step in reach:
		var next: Array[Vector2i] = []
		for c in frontier:
			for n in Hex.neighbors(c):
				if Hex.in_bounds(n) and not near.has(n):
					near[n] = true
					next.append(n)
		frontier = next
	var max_e := Config.num("mapgen.marsh.max_elevation")
	var field := str(Config.value("mapgen.marsh.field"))
	var chance := Config.num("mapgen.marsh.chance")
	for c in near:
		var t := map.terrain_at(c)
		if t == T.WATER or t == T.MOUNTAIN or t == T.RIVER or t == T.TOWN or map.gradients.raw(field, c) > max_e:
			continue
		if randf() < chance:
			map.set_terrain(c, T.MARSH)


## How the last _start_towns went (for checks and the log): economy rolls tried in all, whether it
## fell back to the best candidate, and the starter route it settled on (_starter_route).
static var last_start_attempts := 0
static var last_start_fallback := false
static var last_starter_route := {}

const _INF := 1 << 30


## The starting towns: towns.start_count of them within towns.start_radius of the map centre
## (_pick_start_sites), with a starter route (_starter_route: a make/want pair cheap enough to
## connect and worth enough in a year; v0.2.11 follow-up 1). Without one the archetypes and
## economies are re-rolled (towns.start_economy_attempts), then new sites are picked
## (towns.start_site_attempts); if nothing passes, the best candidate found is rebuilt and kept,
## with a warning.
static func _start_towns(map: WorldMap) -> void:
	var count := Config.integer("towns.start_count")
	var econ_tries := maxi(1, Config.integer("towns.start_economy_attempts"))
	var site_tries := maxi(1, Config.integer("towns.start_site_attempts"))
	var ensure := bool(Config.value("town.ensure_makes_wanted"))
	var old_terrain := map.terrain.duplicate()
	var best := {}  # {route, tiles: [Array[Vector2i] per town], econ: [snapshot per town]}
	var made: Array[Town] = []
	last_start_attempts = 0
	last_start_fallback = false
	for site_try in site_tries:
		for t in made:
			map.remove_town(t, old_terrain)
		made.clear()
		for c in _pick_start_sites(map, count):
			made.append(_make_town(map, c))
		var costs := _pair_costs(map, made)  # once per site set: economies don't change the track
		for econ_try in econ_tries:
			last_start_attempts += 1
			_roll_start_economy(map, made)
			var route := _starter_route(made, costs)
			if route.get("ok", false) and (not ensure or map.unmet_makes().is_empty()):
				last_starter_route = route
				return
			if best.is_empty() or _better_route(route, best["route"]):
				var tiles := []
				var econ := []
				for t in made:
					tiles.append(t.tiles.duplicate())
					econ.append(_econ_snapshot(t))
				best = {"route": route, "tiles": tiles, "econ": econ}
	# Nothing passed: rebuild the best candidate (same tiles and goods; names and flags re-rolled).
	last_start_fallback = true
	last_starter_route = best.get("route", {})
	push_warning("WorldGen: no starter route passed after %d economy rolls; keeping the best candidate %s" % [
		last_start_attempts, str(last_starter_route)])
	for t in made:
		map.remove_town(t, old_terrain)
	made.clear()
	for i in best["tiles"].size():
		var tiles: Array = best["tiles"][i]
		var t := _make_town(map, tiles[0], tiles)
		_econ_restore(t, best["econ"][i])
		made.append(t)


## Archetypes (start_allowed ones) and economies for the starting towns, then
## WorldMap.ensure_makes_wanted.
static func _roll_start_economy(map: WorldMap, made: Array[Town]) -> void:
	var archs := []
	for t in made:
		archs.append(pick_archetype(map, t, true))
	_roll_economies(map, made, archs)
	map.ensure_makes_wanted()


## The best starter route among `towns` (costs from _pair_costs): for every pair where town a
## makes r (or turns it out of a process) and town b wants r (or processes it): {ok, cheap, a, b,
## res, cost, tiles, value, need}. cost = track (cheapest path) + 2 × costs.station + 2 ×
## costs.platform + costs.train; cheap = cost <= towns.start_budget_share × the smallest start
## money (config and difficulty presets). value = min(a's yearly batch, b's yearly want) × price
## (smallest trade.price_multiplier) × distance bonus × b's sale multiplier; need =
## towns.start_min_income_factor × (the highest year 1 tax + the route's year 1 upkeep). ok = cheap
## and value >= need. {} when no pair trades at all.
static func _starter_route(towns: Array[Town], costs: Dictionary) -> Dictionary:
	var budget: float = Config.num("towns.start_budget_share") * float(_preset_values("start_money").min())
	var fixed := 2 * Config.integer("costs.station") + 2 * Config.integer("costs.platform") + Config.integer("costs.train")
	var tax: float = _preset_values("tax.base").max()
	var price_mult: float = _preset_values("trade.price_multiplier").min()
	var factor := Config.num("towns.start_min_income_factor")
	var best := {}
	for i in towns.size():
		var a := towns[i]
		var makes := _yearly_makes(a)
		for j in towns.size():
			if i == j:
				continue
			var b := towns[j]
			var wants := _yearly_wants(b)
			var pc: Dictionary = costs.get(Vector2i(mini(i, j), maxi(i, j)), {"cost": _INF, "tiles": 0})
			for r: int in makes:
				if not wants.has(r):
					continue
				var reachable: bool = int(pc["cost"]) < _INF
				var cost: int = int(pc["cost"]) + fixed if reachable else _INF
				var upkeep := Config.num("upkeep.train") + 2 * Config.num("upkeep.station") \
						+ int(pc["tiles"]) * Config.num("upkeep.track_tile")
				var value := mini(int(makes[r]), int(wants[r])) * float(Config.resources[r]["price"]) * price_mult \
						* GameData.distance_bonus(a.center, b.center) * b.income_multiplier()
				var need := factor * (tax + upkeep)
				var cheap: bool = reachable and cost <= budget
				var route := {"ok": cheap and value >= need, "cheap": cheap, "a": a.name, "b": b.name,
					"res": GameData.res_name(r), "cost": cost, "tiles": int(pc["tiles"]),
					"value": roundi(value), "need": roundi(need), "budget": roundi(budget)}
				if best.is_empty() or _better_route(route, best):
					best = route
	return best


## Whether starter route x beats y: passing first, then cheap enough, then more value per cost.
static func _better_route(x: Dictionary, y: Dictionary) -> bool:
	if x.is_empty():
		return false
	if y.is_empty():
		return true
	for key in ["ok", "cheap"]:
		if bool(x.get(key, false)) != bool(y.get(key, false)):
			return bool(x.get(key, false))
	return float(x["value"]) / maxf(1.0, float(x["cost"])) > float(y["value"]) / maxf(1.0, float(y["cost"]))


## res -> units per year the town makes (products and process outputs).
static func _yearly_makes(t: Town) -> Dictionary:
	var out := t.production.duplicate()
	for p: Dictionary in t.processes:
		out[int(p["output"])] = int(out.get(int(p["output"]), 0)) + int(p["per_year"])
	return out


## res -> units per year the town takes (yearly wants and process inputs).
static func _yearly_wants(t: Town) -> Dictionary:
	var out := t.demand_cap.duplicate()
	for p: Dictionary in t.processes:
		for r: int in p["inputs"]:
			out[r] = int(out.get(r, 0)) + int(p["per_year"])
	return out


## The values of config key `key` in the config files (as loaded now) and in every difficulty preset
## that overrides it.
static func _preset_values(key: String) -> Array:
	var out := [Config.num(key)]
	var presets: Dictionary = Config.difficulty_data().get("presets", {})
	for p: Dictionary in presets.values():
		var ov: Dictionary = p.get("overrides", {})
		if ov.has(key):
			out.append(float(ov[key]))
	return out


## Cheapest buildable track between every pair of `towns`: Vector2i(i, j) (i < j) -> {cost (sum of
## WorldMap.track_cost over the path; _INF when unreachable), tiles (path length)}, from a tile next
## to town i to a tile next to town j (_town_edge). One Dijkstra per town, cut off at the track
## budget of a starter route (_starter_route: budget minus stations, platforms and train), so pairs
## farther than that count as unreachable.
static func _pair_costs(map: WorldMap, towns: Array[Town]) -> Dictionary:
	var out := {}
	var budget: float = Config.num("towns.start_budget_share") * float(_preset_values("start_money").min())
	var max_track := int(budget) - 2 * Config.integer("costs.station") - 2 * Config.integer("costs.platform") \
			- Config.integer("costs.train")
	for i in towns.size() - 1:
		var d := _track_dijkstra(map, towns[i], maxi(0, max_track))
		var dist: PackedInt32Array = d["dist"]
		var steps: PackedInt32Array = d["steps"]
		for j in range(i + 1, towns.size()):
			var best := {"cost": _INF, "tiles": 0}
			for c in _town_edge(map, towns[j]):
				var id := Hex.id(c)
				if dist[id] < int(best["cost"]):
					best = {"cost": dist[id], "tiles": steps[id]}
			out[Vector2i(i, j)] = best
	return out


## Land tiles next to town t that can hold track (where its station and first track would go).
static func _town_edge(map: WorldMap, t: Town) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for tc in t.tiles:
		for n in Hex.neighbors(tc):
			if n not in out and Hex.in_bounds(n) and not map.town_at.has(n) and map.is_land(n) and map.can_hold_track(n):
				out.append(n)
	return out


## Dijkstra over every tile that can hold track, starting on the tiles next to `src` (_town_edge),
## a tile costing WorldMap.track_cost: {dist: PackedInt32Array (cell id -> path cost, _INF if
## unreachable), steps: PackedInt32Array (tiles on that path)}. Stops once paths cost more than
## `max_cost` (farther cells stay _INF, i.e. too expensive for a starter route).
static func _track_dijkstra(map: WorldMap, src: Town, max_cost := _INF) -> Dictionary:
	var n := Hex.W * Hex.H
	var dist := PackedInt32Array()
	dist.resize(n)
	dist.fill(_INF)
	var steps := PackedInt32Array()
	steps.resize(n)
	var heap: Array[Vector2i] = []  # (cost, cell id), a binary min-heap on x
	for c in _town_edge(map, src):
		var id := Hex.id(c)
		var w := map.track_cost(c)
		if w < dist[id]:
			dist[id] = w
			steps[id] = 1
			_heap_push(heap, Vector2i(w, id))
	while not heap.is_empty():
		var top := _heap_pop(heap)
		if top.x > max_cost:
			break  # everything left costs more than any route that could pass
		if top.x > dist[top.y]:
			continue
		for nb in Hex.neighbors(Hex.cell(top.y)):
			if not map.can_hold_track(nb):
				continue
			var nid := Hex.id(nb)
			var nd := top.x + map.track_cost(nb)
			if nd < dist[nid]:
				dist[nid] = nd
				steps[nid] = steps[top.y] + 1
				_heap_push(heap, Vector2i(nd, nid))
	return {"dist": dist, "steps": steps}


static func _heap_push(heap: Array[Vector2i], v: Vector2i) -> void:
	heap.append(v)
	var i := heap.size() - 1
	while i > 0:
		var p := (i - 1) >> 1
		if heap[p].x <= heap[i].x:
			break
		var tmp := heap[p]
		heap[p] = heap[i]
		heap[i] = tmp
		i = p


static func _heap_pop(heap: Array[Vector2i]) -> Vector2i:
	var top := heap[0]
	var last: Vector2i = heap.pop_back()
	if heap.is_empty():
		return top
	heap[0] = last
	var i := 0
	var size := heap.size()
	while true:
		var l := 2 * i + 1
		var r := l + 1
		var m := i
		if l < size and heap[l].x < heap[m].x:
			m = l
		if r < size and heap[r].x < heap[m].x:
			m = r
		if m == i:
			break
		var tmp := heap[m]
		heap[m] = heap[i]
		heap[i] = tmp
		i = m
	return top


## A copy of the town's rolled economy (archetype, shape, goods, processes) for _econ_restore.
static func _econ_snapshot(t: Town) -> Dictionary:
	return {"archetype": t.archetype, "shape": t.shape, "production": t.production.duplicate(),
		"stock": t.stock.duplicate(), "demand": t.demand.duplicate(), "demand_year": t.demand_year.duplicate(),
		"demand_cap": t.demand_cap.duplicate(), "permanent": t.permanent.duplicate(),
		"base_production": t.base_production.duplicate(), "processes": t.processes.duplicate(true)}


static func _econ_restore(t: Town, s: Dictionary) -> void:
	t.archetype = s["archetype"]
	t.shape = s["shape"]
	t.production = s["production"]
	t.stock = s["stock"]
	t.demand = s["demand"]
	t.demand_year = s["demand_year"]
	t.demand_cap = s["demand_cap"]
	t.permanent = s["permanent"]
	t.base_production = s["base_production"]
	t.processes = s["processes"]


## count town sites within towns.start_radius of the map centre (the radius widens if the centre is
## mostly water), at least towns.min_spacing apart (random: each call may give other sites).
static func _pick_start_sites(map: WorldMap, count: int) -> Array[Vector2i]:
	var mid := Vector2i(Hex.W / 2, Hex.H / 2)
	var spacing := Config.integer("towns.min_spacing")
	var picked: Array[Vector2i] = []
	var radius := Config.integer("towns.start_radius")
	while radius <= maxi(Hex.W, Hex.H):
		var cands: Array[Vector2i] = []
		for y in range(mid.y - radius, mid.y + radius + 1):
			for x in range(mid.x - radius, mid.x + radius + 1):
				var c := Vector2i(x, y)
				if Hex.distance(c, mid) <= radius and _site_ok(map, c):
					cands.append(c)
		# Greedy picks can paint themselves into a corner: try a few shuffles.
		for attempt in 20:
			cands.shuffle()
			picked.clear()
			for c in cands:
				if picked.size() >= count:
					break
				if picked.all(func(o: Vector2i) -> bool: return Hex.distance(c, o) >= spacing):
					picked.append(c)
			if picked.size() >= count:
				break
		if picked.size() >= count:
			break
		radius += 4
	return picked


## An archetype id for `town` (config town_archetypes), drawn by weight among the enabled ones it
## qualifies for: min_year <= map.year, start_allowed when `start`, the nearest other town at least
## spawn_min_distance hexes away, and for a factory (shape "process") a recipe it could run
## (Town.factory_options). "normal" when none qualifies.
static func pick_archetype(map: WorldMap, town: Town, start := false) -> String:
	var ids: Array[String] = []
	var weights: Array[float] = []
	var near := map.nearest_town(town.center, town)
	var near_d := Hex.distance(near.center, town.center) if near != null else 1 << 20
	for id in Town.archetype_ids():
		var c := Town.archetype_cfg(id)
		if not bool(c.get("enabled", true)) or float(c.get("weight", 1.0)) <= 0.0:
			continue
		if map.year < int(c.get("min_year", 1)) or (start and not bool(c.get("start_allowed", true))):
			continue
		if near_d < int(c.get("spawn_min_distance", 0)):
			continue
		if str(c.get("shape", "any")) == "process" and Town.factory_options(map).is_empty():
			continue
		ids.append(id)
		weights.append(float(c.get("weight", 1.0)))
	if ids.is_empty():
		return "normal"
	return ids[Upgrades._pick(weights)]


## Two-pass economy roll for a batch of freshly placed towns. Pass 1 rolls every town's start shape
## and products for its archetype (archs[i]; "" keeps the town's current one), and a factory's
## process (a factory with no recipe left becomes "normal"). Pass 2 rolls the wants from the goods
## that may be wanted (map.wantable_goods); `forced_want` goes to the first town only. Retries the
## batch up to 10 times until every town whose shape has wants got at least one, then accepts.
static func _roll_economies(map: WorldMap, towns: Array[Town], archs: Array, forced_want := -1, new_towns := false) -> void:
	for attempt in 10:
		for i in towns.size():
			towns[i].roll_makes(str(archs[i]) if i < archs.size() else "")
		for t in towns:
			if t.is_factory() and not t.roll_process(Town.factory_options(map)):
				t.roll_makes("normal")
		var available := map.wantable_goods()
		for i in towns.size():
			towns[i].roll_wants(available, forced_want if i == 0 else -1, new_towns)
		if towns.all(func(t: Town) -> bool: return t.base_wants() == 0 or not t.demand.is_empty()):
			break


## True if some town makes a good that another town wants.
static func has_trade_pair(towns: Array) -> bool:
	for a: Town in towns:
		for b: Town in towns:
			if a != b and a.production.keys().any(func(r) -> bool: return b.demand.has(r)):
				return true
	return false


## Adds up to n towns, each about GameData.town_distance hexes from its nearest town (usually
## close), at least towns.min_spacing from every town and towns.station_clearance from the
## given station cells, never on track or stations. `year` (> 0) is the game year the towns appear
## in (stored in map.year; it decides the archetypes and wantable goods). Each gets an archetype
## (pick_archetype: outposts only where the nearest town is far, factories from their min_year).
## Returns the towns made (fewer than n if the map has no room left).
static func add_towns(map: WorldMap, n: int, stations: Array = [], year := -1) -> Array[Town]:
	var made: Array[Town] = []
	if year > 0:
		map.year = year
	if n <= 0:
		return made
	var spacing := Config.integer("towns.min_spacing")
	var clearance := Config.integer("towns.station_clearance")
	var sites: Array[Vector2i] = []
	var near := PackedInt32Array()  # distance from each site to its nearest town centre
	for i in map.terrain.size():
		var c := Hex.cell(i)
		if not _site_ok(map, c) or stations.any(func(s: Vector2i) -> bool: return Hex.distance(c, s) < clearance):
			continue
		var d := 1 << 30
		for t in map.towns:
			d = mini(d, Hex.distance(c, t.center))
		sites.append(c)
		near.append(d)
	for k in n:
		var want := GameData.town_distance(randf())
		var chosen := Vector2i(-1, -1)
		# Look within 1 hex of the wanted distance, widening until something fits.
		for tol in [1, 3, 6, 12, 1 << 20]:
			var fits: Array[int] = []
			for i in sites.size():
				if near[i] >= spacing and absi(near[i] - want) <= tol:
					fits.append(i)
			if not fits.is_empty():
				chosen = sites[fits.pick_random()]
				break
		if chosen.x < 0 or not _site_ok(map, chosen):
			break
		made.append(_make_town(map, chosen))
		for i in sites.size():
			near[i] = mini(near[i], Hex.distance(sites[i], chosen))
	if not made.is_empty():
		var archs := []
		for t in made:
			archs.append(pick_archetype(map, t))
		# The first new town must want the product the first tier 2 town gained (kept if no site fits).
		_roll_economies(map, made, archs, map.pending_want, true)
		map.pending_want = -1
		map.ensure_makes_wanted(made)
	return made


## A town centre can go here: inland land (5+ land neighbours), away from the map edge,
## not a town tile and free of track and stations.
static func _site_ok(map: WorldMap, c: Vector2i) -> bool:
	if c.x < 4 or c.y < 4 or c.x >= Hex.W - 4 or c.y >= Hex.H - 4:
		return false
	if not map.is_land(c) or map.town_at.has(c) or not map.is_tile_free.call(c):
		return false
	var land := 0
	for nb in Hex.neighbors(c):
		if map.is_land(nb):
			land += 1
	return land >= 5


## Builds a town on c plus 2-4 free land neighbours (or exactly `given` tiles, c first, when set:
## rebuilding a kept candidate) and rolls its flag. The economy is rolled afterwards for the whole
## batch (_roll_economies).
static func _make_town(map: WorldMap, c: Vector2i, given: Array = []) -> Town:
	var town := Town.new()
	town.center = c
	town.name = _unique_name(map.used_names)
	town.flag = TownFlag.roll(map.used_flags)
	var tiles: Array[Vector2i] = [c]
	if not given.is_empty():
		tiles.assign(given)
	else:
		var ns := Hex.neighbors(c)
		ns.shuffle()
		var extra := 2 + randi() % 3
		for nb in ns:
			if extra == 0:
				break
			if map.is_land(nb) and not map.town_at.has(nb) and map.is_tile_free.call(nb):
				tiles.append(nb)
				extra -= 1
	map.add_town(town, tiles, WorldMap.SRC_TOWN_CENTER.pick_random())
	return town


static func _unique_name(used: Dictionary) -> String:
	for i in 50:
		var n: String = NAME_PREFIX.pick_random() + NAME_SUFFIX.pick_random()
		if not used.has(n):
			used[n] = true
			return n
	return "Town %d" % (used.size() + 1)

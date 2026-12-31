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


## The starting towns: towns.start_count of them within towns.start_radius of the map centre
## (the radius widens if the centre is mostly water), with at least one trade pair.
static func _start_towns(map: WorldMap) -> void:
	var mid := Vector2i(Hex.W / 2, Hex.H / 2)
	var count := Config.integer("towns.start_count")
	var spacing := Config.integer("map.town_min_spacing")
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
	# Roles: rolled per town, but the start always has at least one consumer and one producer.
	var roles: Array[int] = []
	for c in picked:
		roles.append(Town.Role.PRODUCER if randf() < Config.num("town.producer_chance") else Town.Role.CONSUMER)
	if roles.size() >= 2:
		if roles.all(func(r: int) -> bool: return r == roles[0]):
			var flip := randi() % roles.size()
			roles[flip] = Town.Role.CONSUMER if roles[0] == Town.Role.PRODUCER else Town.Role.PRODUCER
	var made: Array[Town] = []
	for i in picked.size():
		made.append(_make_town(map, picked[i]))
	# Re-roll the whole batch until every made good is wanted by another town.
	for attempt in 30:
		_roll_economies(map, made, roles)
		map.ensure_makes_wanted()
		if map.unmet_makes().is_empty() or not Config.value("town.ensure_makes_wanted"):
			break
	map.ensure_makes_wanted()


## Two-pass economy roll for a batch of freshly placed towns. Pass 1 rolls every town's
## products (roles[i], or a random role if roles[i] < 0). Pass 2 rolls the wants from the goods
## that exist (map.wantable_goods); `forced_want` goes to the first town only. Retries the batch
## (same roles) up to 10 times until every town has at least one want, then accepts.
static func _roll_economies(map: WorldMap, towns: Array[Town], roles: Array, forced_want := -1, new_towns := false) -> void:
	for attempt in 10:
		for i in towns.size():
			towns[i].roll_makes(int(roles[i]) if i < roles.size() else -1)
		var available := map.wantable_goods()
		for i in towns.size():
			towns[i].roll_wants(available, forced_want if i == 0 else -1, new_towns)
		if new_towns or towns.all(func(t: Town) -> bool: return not t.demand.is_empty()):
			break


## True if some town makes a good that another town wants.
static func has_trade_pair(towns: Array) -> bool:
	for a: Town in towns:
		for b: Town in towns:
			if a != b and a.production.keys().any(func(r) -> bool: return b.demand.has(r)):
				return true
	return false


## Adds up to n towns, each about GameData.town_distance hexes from its nearest town (usually
## close), at least map.town_min_spacing from every town and towns.station_clearance from the
## given station cells, never on track or stations. Returns the towns made (fewer than n if the
## map has no room left).
static func add_towns(map: WorldMap, n: int, stations: Array = []) -> Array[Town]:
	var made: Array[Town] = []
	if n <= 0:
		return made
	var spacing := Config.integer("map.town_min_spacing")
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
		# The first new town must want the product the first tier 2 town gained (kept if no site fits).
		_roll_economies(map, made, [], map.pending_want, true)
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


## Builds a town on c plus 2-4 free land neighbours and rolls its flag. The economy is rolled
## afterwards for the whole batch (_roll_economies).
static func _make_town(map: WorldMap, c: Vector2i) -> Town:
	var town := Town.new()
	town.center = c
	town.name = _unique_name(map.used_names)
	town.flag = TownFlag.roll(map.used_flags)
	var tiles: Array[Vector2i] = [c]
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

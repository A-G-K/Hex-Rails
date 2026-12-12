class_name WorldGen
## Procedural generation: noise terrain with a coastline, downhill rivers, then the starting
## towns near the centre. add_towns places more towns later (at year ends).

const T := GameData.Terrain
const NAME_PREFIX := ["Ash", "Bright", "Cold", "Deep", "East", "Fair", "Green", "High", "Iron", "Kings", "Lake", "Mill",
	"North", "Oak", "Pine", "Red", "Rock", "Silver", "Stone", "West", "White", "Wolf", "Elm", "Gold", "Frost", "Raven"]
const NAME_SUFFIX := ["ford", "ton", "field", "bury", "wood", "dale", "port", "ham", "ville", "brook", "ridge", "haven",
	"stead", "gate", "moor", "wick"]


static func generate(map: WorldMap) -> void:
	_terrain(map)
	_rivers(map)
	_start_towns(map)
	map.redraw_rivers()


static func _terrain(map: WorldMap) -> void:
	var elev := FastNoiseLite.new()
	elev.seed = randi()
	elev.frequency = 0.045
	elev.fractal_octaves = 4
	var moist := FastNoiseLite.new()
	moist.seed = randi()
	moist.frequency = 0.08
	moist.fractal_octaves = 3
	for y in Hex.H:
		for x in Hex.W:
			var c := Vector2i(x, y)
			var p := Hex.center(c) / Hex.TILE_W
			var e := elev.get_noise_2d(p.x, p.y)
			var edge := maxf(absf(x / (Hex.W - 1.0) * 2.0 - 1.0), absf(y / (Hex.H - 1.0) * 2.0 - 1.0))
			e -= smoothstep(0.78, 1.0, edge) * 0.7
			map.elevation[Hex.id(c)] = e
			var t: int
			if e < -0.28:
				t = T.WATER
			elif e < -0.23:
				t = T.SAND
			elif e > 0.3:
				t = T.MOUNTAIN
			elif moist.get_noise_2d(p.x, p.y) > 0.1:
				t = T.FOREST
			else:
				t = T.GRASS
			map.set_terrain(c, t)


## Rivers start in the hills and flow downhill until they reach water or another river.
static func _rivers(map: WorldMap) -> void:
	var sources: Array[Vector2i] = []
	for i in map.terrain.size():
		if map.terrain[i] != T.WATER and map.terrain[i] != T.MOUNTAIN and map.elevation[i] > 0.17:
			sources.append(Hex.cell(i))
	sources.shuffle()
	var made := 0
	for src in sources:
		if made >= Config.integer("map.river_count"):
			break
		var near := false
		for r in map.rivers:
			if Hex.distance(r, src) < 6:
				near = true
				break
		if near:
			continue
		var path: Array[Vector2i] = [src]
		var seen := {src: true}
		var reached := false
		var c := src
		for step in 90:
			var best := Vector2i(-1, -1)
			var best_e := INF
			for n in Hex.neighbors(c):
				if seen.has(n) or map.terrain_at(n) == T.MOUNTAIN:
					continue
				var e := map.elevation[Hex.id(n)] + randf() * 0.03
				if e < best_e:
					best_e = e
					best = n
			if best.x < 0:
				break
			path.append(best)
			seen[best] = true
			if map.terrain_at(best) == T.WATER or map.rivers.has(best):
				reached = true
				break
			c = best
		if not reached or path.size() < 8:
			continue
		for i in path.size() - 1:
			var d := Hex.dir_between(path[i], path[i + 1])
			map.rivers[path[i]] = map.rivers.get(path[i], 0) | (1 << d)
			if map.terrain_at(path[i + 1]) != T.WATER:
				map.rivers[path[i + 1]] = map.rivers.get(path[i + 1], 0) | (1 << ((d + 3) % 6))
		for p in path:
			if map.terrain_at(p) != T.WATER:
				map.set_terrain(p, T.RIVER)
		made += 1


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
	var made: Array[Town] = []
	for c in picked:
		made.append(_make_town(map, c))
	for attempt in 30:
		if has_trade_pair(made):
			break
		for t in made:
			t.setup_economy()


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
		var town := _make_town(map, chosen)
		made.append(town)
		for i in sites.size():
			near[i] = mini(near[i], Hex.distance(sites[i], chosen))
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


## Builds a town on c plus 2-4 free land neighbours and rolls its tier 1 economy.
static func _make_town(map: WorldMap, c: Vector2i) -> Town:
	var town := Town.new()
	town.center = c
	town.name = _unique_name(map.used_names)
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
	town.setup_economy()
	return town


static func _unique_name(used: Dictionary) -> String:
	for i in 50:
		var n: String = NAME_PREFIX.pick_random() + NAME_SUFFIX.pick_random()
		if not used.has(n):
			used[n] = true
			return n
	return "Town %d" % (used.size() + 1)

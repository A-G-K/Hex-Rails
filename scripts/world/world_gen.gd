class_name WorldGen
## Procedural generation: noise terrain with a coastline, downhill rivers, then towns.

const T := GameData.Terrain
const NAME_PREFIX := ["Ash", "Bright", "Cold", "Deep", "East", "Fair", "Green", "High", "Iron", "Kings", "Lake", "Mill",
	"North", "Oak", "Pine", "Red", "Rock", "Silver", "Stone", "West", "White", "Wolf", "Elm", "Gold", "Frost", "Raven"]
const NAME_SUFFIX := ["ford", "ton", "field", "bury", "wood", "dale", "port", "ham", "ville", "brook", "ridge", "haven",
	"stead", "gate", "moor", "wick"]


static func generate(map: WorldMap) -> void:
	_terrain(map)
	_rivers(map)
	_towns(map)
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


static func _towns(map: WorldMap) -> void:
	var candidates: Array[Vector2i] = []
	for y in range(4, Hex.H - 4):
		for x in range(4, Hex.W - 4):
			var c := Vector2i(x, y)
			if not map.is_land(c):
				continue
			var land := 0
			for n in Hex.neighbors(c):
				if map.is_land(n):
					land += 1
			if land >= 5:
				candidates.append(c)
	candidates.shuffle()
	var used_names := {}
	var spacing := Config.integer("map.town_min_spacing")
	for c in candidates:
		if map.towns.size() >= Config.integer("map.town_count"):
			break
		var ok := true
		for other in map.towns:
			if Hex.distance(c, other.center) < spacing:
				ok = false
				break
		if not ok:
			continue
		var town := Town.new()
		town.center = c
		town.name = _unique_name(used_names)
		var tiles: Array[Vector2i] = [c]
		var ns := Hex.neighbors(c)
		ns.shuffle()
		var extra := 2 + randi() % 3
		for n in ns:
			if extra == 0:
				break
			if map.is_land(n):
				tiles.append(n)
				extra -= 1
		map.add_town(town, tiles, WorldMap.SRC_TOWN_CENTER.pick_random())
		town.setup_economy()


static func _unique_name(used: Dictionary) -> String:
	for i in 50:
		var n: String = NAME_PREFIX.pick_random() + NAME_SUFFIX.pick_random()
		if not used.has(n):
			used[n] = true
			return n
	return "Town %d" % (used.size() + 1)

class_name WorldMap
extends Node2D
## The map the railway is built on: terrain tiles, elevation, rivers and towns.
## Generation lives in WorldGen; this node stores the result and answers map queries.

const T := GameData.Terrain

# TileSet source ids
const SRC_GRASS := 0
const SRC_SAND := 1
const SRC_FOREST := [2, 3]
const SRC_MOUNTAIN := [4, 5]
const SRC_WATER := 6
const SRC_MARSH := 7      # grass_05 tinted with mapgen.terrain.marsh_tint
const SRC_JUNGLE := [8, 9]  # the forest tiles tinted with mapgen.terrain.jungle_tint
const SRC_TOWN_CENTER := [10, 11, 12]
const SRC_TOWN_HOUSE := [13, 14, 15, 16, 17]
const TILE_TEXTURES := {
	0: "grass_05", 1: "sand_07", 2: "grass_12", 3: "grass_13", 4: "grass_14", 5: "dirt_18", 6: "stone_07",
	7: "grass_05", 8: "grass_12", 9: "grass_13",
	10: "modern_skyscraper", 11: "modern_oldBuilding", 12: "modern_largeBuilding",
	13: "modern_house", 14: "modern_houseSmall", 15: "modern_shop", 16: "modern_cornerShop", 17: "modern_villa",
}

const RIVER_WATER := Color(0.224, 0.424, 0.686)
const RIVER_BANK := Color(0.86, 0.8, 0.6)

var terrain := PackedByteArray()
var elevation := PackedFloat32Array()
## The elevation, hydration and per-product gradient fields (built by WorldGen.generate; null
## before that). Product picks (Town.roll_makes, growth) and the debug maps read it.
var gradients: GradientMaps
var rivers := {}      # Vector2i -> bitmask of river flow directions
var towns: Array[Town] = []
var town_at := {}     # Vector2i -> Town
var used_names := {}  # town name -> true, so towns added later get new names
var used_flags := {}  # flag signature -> true, so every town's flag is unique (see TownFlag)
## A resource the next new town must want (set when the first town reaches tier 2 and gains
## a new product; WorldGen.add_towns uses it and clears it). -1 = none.
var pending_want := -1
var first_tier2_claimed := false
var layer: TileMapLayer
## Set by the owner: returns false for tiles that hold track or a station (towns won't grow there).
var is_tile_free: Callable = func(_c: Vector2i) -> bool: return true

var _river_draw: Node2D


func setup() -> void:
	Hex.W = Config.integer("map.width")
	Hex.H = Config.integer("map.height")
	terrain.resize(Hex.W * Hex.H)
	elevation.resize(Hex.W * Hex.H)
	layer = TileMapLayer.new()
	layer.tile_set = _build_tileset()
	add_child(layer)
	_river_draw = Node2D.new()
	_river_draw.draw.connect(_draw_rivers)
	add_child(_river_draw)


func _build_tileset() -> TileSet:
	var ts := TileSet.new()
	ts.tile_shape = TileSet.TILE_SHAPE_HEXAGON
	ts.tile_layout = TileSet.TILE_LAYOUT_STACKED
	ts.tile_offset_axis = TileSet.TILE_OFFSET_AXIS_HORIZONTAL
	ts.tile_size = Vector2i(int(Hex.TILE_W), int(Hex.TILE_H))
	for src_id in TILE_TEXTURES:
		var src := TileSetAtlasSource.new()
		src.texture = load("res://assets/tiles/%s.png" % TILE_TEXTURES[src_id])
		src.texture_region_size = Vector2i(int(Hex.TILE_W), int(Hex.TILE_H))
		src.create_tile(Vector2i.ZERO)
		if src_id == SRC_WATER:
			# The hexagon pack has no water tile; tint a flat stone tile blue.
			src.get_tile_data(Vector2i.ZERO, 0).modulate = Color(0.35, 0.62, 1.0)
		elif src_id == SRC_MARSH:
			src.get_tile_data(Vector2i.ZERO, 0).modulate = Color.html(str(Config.value("mapgen.terrain.marsh_tint")))
		elif src_id in SRC_JUNGLE:
			src.get_tile_data(Vector2i.ZERO, 0).modulate = Color.html(str(Config.value("mapgen.terrain.jungle_tint")))
		ts.add_source(src, src_id)
	return ts


# ---------------------------------------------------------------- terrain

func set_terrain(c: Vector2i, t: int, src: int = -1) -> void:
	terrain[Hex.id(c)] = t
	if src < 0:
		match t:
			T.GRASS, T.RIVER: src = SRC_GRASS
			T.SAND: src = SRC_SAND
			T.FOREST: src = SRC_FOREST.pick_random()
			T.MARSH: src = SRC_MARSH
			T.JUNGLE: src = SRC_JUNGLE.pick_random()
			T.MOUNTAIN: src = SRC_MOUNTAIN.pick_random()
			T.WATER: src = SRC_WATER
			T.TOWN: src = SRC_TOWN_HOUSE.pick_random()
	layer.set_cell(c, src, Vector2i.ZERO)


func terrain_at(c: Vector2i) -> int:
	return terrain[Hex.id(c)]


func is_land(c: Vector2i) -> bool:
	var t := terrain_at(c)
	return t == T.GRASS or t == T.SAND or t == T.FOREST or t == T.MARSH or t == T.JUNGLE


## Track can go anywhere except mountains and towns (water and rivers need bridges).
func can_hold_track(c: Vector2i) -> bool:
	if not Hex.in_bounds(c):
		return false
	var t := terrain_at(c)
	return t != T.MOUNTAIN and t != T.TOWN


## Cost of laying track on a bare tile.
func track_cost(c: Vector2i) -> int:
	var cost := Config.integer("costs.track") + clear_cost(c)
	match terrain_at(c):
		T.MARSH: cost += Config.integer("costs.marsh_build")
		T.RIVER: cost += Config.integer("costs.river_bridge")
		T.WATER: cost += Config.integer("costs.ocean_track")
	return cost


## What clearing the terrain on c costs: forest and jungle (what laying track, or bulldozing, clears
## to grass); 0 for anything else. track_cost includes it.
func clear_cost(c: Vector2i) -> int:
	match terrain_at(c):
		T.FOREST: return Config.integer("costs.forest_clear")
		T.JUNGLE: return Config.integer("costs.jungle_clear")
	return 0


## Track clears forest and jungle to grass (marsh stays marsh).
func clear_forest(c: Vector2i) -> void:
	if terrain_at(c) == T.FOREST or terrain_at(c) == T.JUNGLE:
		set_terrain(c, T.GRASS)


## True once, for the first town in the game that reaches tier 2 (it gains a new product).
func claim_first_tier2() -> bool:
	if first_tier2_claimed:
		return false
	first_tier2_claimed = true
	return true


# ---------------------------------------------------------------- towns

## Nearest town with a tile within the station catchment radius of c.
func town_near(c: Vector2i) -> Town:
	var radius := Config.integer("trade.station_town_radius")
	var best: Town = null
	var best_d := 1 << 30
	for t in towns:
		for tc in t.tiles:
			var d := Hex.distance(c, tc)
			if d <= radius and d < best_d:
				best = t
				best_d = d
	return best


## The town whose centre is closest to c (ignoring `except`), or null.
func nearest_town(c: Vector2i, except: Town = null) -> Town:
	var best: Town = null
	var best_d := 1 << 30
	for t in towns:
		var d := Hex.distance(c, t.center)
		if t != except and d < best_d:
			best = t
			best_d = d
	return best


func add_town(town: Town, tiles: Array[Vector2i], center_src: int) -> void:
	town.map = self
	for i in tiles.size():
		town.tiles.append(tiles[i])
		town_at[tiles[i]] = town
		set_terrain(tiles[i], T.TOWN, center_src if i == 0 else SRC_TOWN_HOUSE.pick_random())
	towns.append(town)
	town.grew.connect(_on_town_grew.bind(town))


## A grown town builds new houses on free land next to it.
func _on_town_grew(step: Dictionary, town: Town) -> void:
	var wanted := int(step.get("new_buildings", 2))
	var candidates: Array[Vector2i] = []
	for tc in town.tiles:
		for n in Hex.neighbors(tc):
			if is_land(n) and not town_at.has(n) and n not in candidates and is_tile_free.call(n):
				candidates.append(n)
	candidates.shuffle()
	for n in candidates.slice(0, wanted):
		town.tiles.append(n)
		town_at[n] = town
		set_terrain(n, T.TOWN, SRC_TOWN_HOUSE.pick_random())
	# Growth may have added a product nobody wants; the repair also covers pending_want.
	ensure_makes_wanted()
	if pending_want >= 0 and towns.any(func(t: Town) -> bool: return t.demand.has(pending_want)):
		pending_want = -1


## Goods a town may be given as a want. With config town.wants_only_existing on, only goods
## some town makes right now; off, every good of the tier. `tier` > 0 restricts to that tier;
## 0 means any tier (when the switch is off that is tier 1, the starting goods).
func wantable_goods(tier := 0) -> Array[int]:
	var out: Array[int] = []
	if Config.value("town.wants_only_existing"):
		for t in towns:
			for r: int in t.production:
				if r not in out and (tier <= 0 or GameData.tier(r) == tier):
					out.append(r)
		out.sort()
	else:
		out = GameData.resources_of_tier(maxi(tier, 1))
	return out


## Growth gave `producer` the new product r: a town in the farthest third (by Hex.distance from
## the producer) that neither makes nor wants r, and has room for a want (Town.can_add_want),
## gets a permanent want for it. Returns false (ensure_makes_wanted then picks the nearest town)
## when no such town exists.
func add_far_want(r: int, producer: Town) -> bool:
	var others: Array[Town] = []
	for t in towns:
		if t != producer:
			others.append(t)
	if others.is_empty():
		return false
	others.sort_custom(func(a: Town, b: Town) -> bool:
		return Hex.distance(a.center, producer.center) > Hex.distance(b.center, producer.center))
	var far := others.slice(0, maxi(1, ceili(others.size() / 3.0)))
	var cands := far.filter(func(t: Town) -> bool:
		return not t.production.has(r) and not t.demand.has(r) and t.can_add_want())
	if cands.is_empty():
		return false
	return (cands.pick_random() as Town).add_demand(r, true)


## Resources some town makes that no other town wants.
func unmet_makes() -> Array[int]:
	var out: Array[int] = []
	for t in towns:
		for r: int in t.production:
			if r not in out and not towns.any(func(o: Town) -> bool: return o != t and o.demand.has(r)):
				out.append(r)
	return out


## Makes sure every resource a town makes is wanted by at least one other town (config
## town.ensure_makes_wanted). For each unmet resource, a town that neither makes nor wants it
## and has room for a want (Town.can_add_want) gets a permanent want: first a town in `prefer` (e.g. a new town), then one with a free want
## slot, then the nearest to a producer. Returns how many wants were added.
## Towns are never removed; if removal is ever added, call this after it.
func ensure_makes_wanted(prefer: Array = []) -> int:
	if not Config.value("town.ensure_makes_wanted"):
		return 0
	var added := 0
	for r in unmet_makes():
		var producers: Array[Town] = []
		var cands: Array[Town] = []
		for t in towns:
			if t.production.has(r):
				producers.append(t)
			elif not t.demand.has(r) and t.can_add_want():
				cands.append(t)
		if cands.is_empty():
			push_warning("No town can take a want for resource %d" % r)
			continue
		var pool: Array = cands.filter(func(t: Town) -> bool: return t in prefer)
		if pool.is_empty():
			pool = cands.filter(func(t: Town) -> bool: return t.want_slots_free() > 0)
		if pool.is_empty():
			pool = cands
		var best: Town = null
		var best_d := 1 << 30
		for t in pool:
			for p in producers:
				var d := Hex.distance(t.center, p.center)
				if d < best_d:
					best_d = d
					best = t
		if best.add_demand(r, true):
			added += 1
	return added


# ---------------------------------------------------------------- rivers

func redraw_rivers() -> void:
	_river_draw.queue_redraw()


func _draw_rivers() -> void:
	var halves := []
	for c in rivers:
		var a := Hex.center(c)
		for d in 6:
			if (rivers[c] >> d) & 1 == 1:
				halves.append([a, (a + Hex.center(Hex.neighbor(c, d))) * 0.5])
	for c in rivers:
		_river_draw.draw_circle(Hex.center(c), 19.0, RIVER_BANK)
	for h in halves:
		_river_draw.draw_line(h[0], h[1], RIVER_BANK, 38.0)
	for c in rivers:
		_river_draw.draw_circle(Hex.center(c), 14.0, RIVER_WATER)
	for h in halves:
		_river_draw.draw_line(h[0], h[1], RIVER_WATER, 28.0)

class_name WorldMap
extends Node2D
## The map the railway is built on: terrain tiles, elevation, rivers and towns.
## Generation lives in WorldGen; this node stores the result and answers map queries.
## Children, bottom to top: the terrain TileMapLayer, the rivers (smooth curves through each
## river's cells), the paved ground under stations (set_paved), then for every town whose level
## bar is full (Town.can_level_up; config ui.level_up_glow_*) a pulsing additive gold wash over its
## tiles and the pulsing gold glow ring round its outer edge. The
## track network is a later sibling, so it draws above all of them.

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
## Paved ground under town stations: the grey and orange-brown rim of the town tiles' ground.
const PAVED_FILL := Color("#a3a6aa")
const PAVED_RIM := Color("#b0703a")
const PAVED_SEAM := Color(0.36, 0.37, 0.39, 0.35)
const PAVED_RIM_WIDTH := 4.0
## Points per river cell on the smooth river curve.
const RIVER_CURVE_STEPS := 6

var terrain := PackedByteArray()
var elevation := PackedFloat32Array()
## The elevation, hydration and per-product gradient fields (built by WorldGen.generate; null
## before that). Product picks (Town.roll_makes, Upgrades) and the debug maps read it.
var gradients: GradientMaps
var rivers := {}      # Vector2i -> bitmask of river flow directions
## Each river's cells in flow order, source first, ending in the water or river cell it joins
## (WorldGen._rivers). _draw_rivers draws a smooth curve through them.
var river_paths: Array = []
## Cells drawn as paved concrete (set_paved): every station building and platform (v0.2.10).
var paved := {}
var towns: Array[Town] = []
var town_at := {}     # Vector2i -> Town
var used_names := {}  # town name -> true, so towns added later get new names
var used_flags := {}  # flag signature -> true, so every town's flag is unique (see TownFlag)
## A resource the next new town must want (set when the first town reaches tier 2 and gains
## a new product; WorldGen.add_towns uses it and clears it). -1 = none.
var pending_want := -1
var first_tier2_claimed := false
## The current game year (Main keeps it in step: WorldGen.add_towns sets it for the year the new
## towns appear in, Main._finish_year after each year start). Decides which goods may be wanted
## (wantable_goods) and which archetypes may appear (min_year).
var year := 1
var layer: TileMapLayer
## Set by the owner: returns false for tiles that hold track or a station (towns won't grow there).
var is_tile_free: Callable = func(_c: Vector2i) -> bool: return true

var _river_draw: Node2D
var _paved_draw: Node2D
var _glow_fill_draw: Node2D
var _glow_draw: Node2D
var _glow_t := 0.0
var _glow_on := false  # whether the last glow frame drew anything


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
	_paved_draw = Node2D.new()
	_paved_draw.draw.connect(_draw_paved)
	add_child(_paved_draw)
	_glow_fill_draw = Node2D.new()
	var add_mat := CanvasItemMaterial.new()
	add_mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
	_glow_fill_draw.material = add_mat
	_glow_fill_draw.draw.connect(_draw_level_glow_fill)
	add_child(_glow_fill_draw)
	_glow_draw = Node2D.new()
	_glow_draw.draw.connect(_draw_level_glow)
	add_child(_glow_draw)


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


## Takes `town` off the map again (only during generation, before anything refers to it: WorldGen
## re-picking the starting sites): its tiles get their terrain from `old_terrain` (a copy of
## `terrain` taken before the town was added) and its name and flag become free again.
func remove_town(town: Town, old_terrain: PackedByteArray) -> void:
	for c in town.tiles:
		town_at.erase(c)
		set_terrain(c, old_terrain[Hex.id(c)])
	towns.erase(town)
	used_names.erase(town.name)
	used_flags.erase(TownFlag.signature(town.flag))
	for conn: Dictionary in town.grew.get_connections():
		town.grew.disconnect(conn["callable"])
	town.map = null


## A grown town builds new houses on free land next to it.
func _on_town_grew(step: Dictionary, town: Town) -> void:
	var wanted := int(step.get("new_buildings", 2))
	var candidates: Array[Vector2i] = []
	for tc in town.tiles:
		for n in Hex.neighbors(tc):
			if is_land(n) and not town_at.has(n) and not paved.has(n) and n not in candidates \
					and is_tile_free.call(n):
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


## Goods some town makes or turns out of a process (each once, sorted).
func supplied_goods() -> Array[int]:
	var out: Array[int] = []
	for t in towns:
		for r: int in t.production.keys() + t.process_outputs():
			if r not in out:
				out.append(r)
	out.sort()
	return out


## Goods a town may be given as a want (v0.2.11 rules). Tier 1: with config
## town.wants_only_existing on, only goods some town makes right now; off, every tier 1 good.
## From `year` 2 also tier 2 goods some town makes or processes, or could process (some town wants
## its input); and tier 3 goods once at least town.tier3_min_tier2_towns towns make or process tier 2
## goods and both of its inputs are supplied (made or processed). `tier` > 0 restricts to that tier;
## 0 means any tier.
func wantable_goods(tier := 0) -> Array[int]:
	var out: Array[int] = []
	var supplied := supplied_goods()
	if Config.value("town.wants_only_existing"):
		for r in supplied:
			if GameData.tier(r) == 1:
				out.append(r)
	else:
		out = GameData.resources_of_tier(1)
	if year >= 2:
		var wanted_inputs := {}
		var tier2_towns := 0
		for t in towns:
			for r: int in t.demand:
				wanted_inputs[r] = true
			if (t.production.keys() + t.process_outputs()).any(func(r: int) -> bool: return GameData.tier(r) == 2):
				tier2_towns += 1
		for g in GameData.resources_of_tier(2):
			if g in supplied or GameData.inputs(g).any(func(i: int) -> bool: return wanted_inputs.has(i)):
				out.append(g)
		if tier2_towns >= Config.integer("town.tier3_min_tier2_towns"):
			for g in GameData.resources_of_tier(3):
				var ins := GameData.inputs(g)
				if g in supplied or (not ins.is_empty() and ins.all(func(i: int) -> bool: return i in supplied)):
					out.append(g)
	var result: Array[int] = []
	for r in out:
		if tier <= 0 or GameData.tier(r) == tier:
			result.append(r)
	result.sort()
	return result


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
		return r not in t.own_goods() and t.can_add_want())
	if cands.is_empty():
		return false
	return (cands.pick_random() as Town).add_demand(r, true)


## The town that will need product r once `producer` starts making it (was used by the pre-v0.2.9
## yearly upgrade card; kept as a helper): the nearest other town (by Hex.distance of centres) that already wants r;
## else, among other towns that neither make nor want r and have room for a want (Town.can_add_want),
## with chance town.growth_far_want_chance a random one in the farthest third (like add_far_want),
## otherwise the nearest, preferring towns with a free want slot (like ensure_makes_wanted).
## Null when no town qualifies.
func pick_buyer(r: int, producer: Town) -> Town:
	var others: Array[Town] = []
	for t in towns:
		if t != producer:
			others.append(t)
	var by_dist := func(a: Town, b: Town) -> bool:
		return Hex.distance(a.center, producer.center) < Hex.distance(b.center, producer.center)
	others.sort_custom(by_dist)
	for t in others:
		if t.demand.has(r):
			return t
	var cands := others.filter(func(t: Town) -> bool:
		return not _makes(t, r) and t.can_add_want())
	if cands.is_empty():
		return null
	if randf() < Config.num("town.growth_far_want_chance"):
		# The farthest third of all other towns (as add_far_want), among the candidates.
		var far := others.slice(others.size() - maxi(1, ceili(others.size() / 3.0)))
		var far_cands := cands.filter(func(t: Town) -> bool: return t in far)
		if not far_cands.is_empty():
			return far_cands.pick_random()
	for t in cands:
		if t.want_slots_free() > 0:
			return t
	return cands[0]


## How many towns that don't make r must want it while some town makes r: config
## town.makes_wanted_min for r's tier (keyed "1", "2", "3"; 1 when the tier is missing).
static func makes_wanted_min(r: int) -> int:
	var mins: Dictionary = Config.value("town.makes_wanted_min")
	return maxi(1, int(mins.get(str(GameData.tier(r)), 1)))


## How many towns want r (or take it into a process) without making it (or turning it out of one).
func wanted_by_count(r: int) -> int:
	var n := 0
	for t in towns:
		if (t.demand.has(r) or t.has_process_input(r)) and not _makes(t, r):
			n += 1
	return n


## Whether t makes r or turns it out of a process.
static func _makes(t: Town, r: int) -> bool:
	return t.production.has(r) or r in t.process_outputs()


## Resources some town makes (or processes into) that fewer than makes_wanted_min(r) other towns
## want (or process).
func unmet_makes() -> Array[int]:
	var out: Array[int] = []
	for r in supplied_goods():
		if wanted_by_count(r) < makes_wanted_min(r):
			out.append(r)
	return out


## Makes sure every resource a town makes is wanted by at least makes_wanted_min(r) other towns
## (config town.makes_wanted_min per tier; town.ensure_makes_wanted switches it on). For each
## short resource, towns that neither make nor want it and have room for a want
## (Town.can_add_want) get a permanent want, one at a time until the minimum is met: first a town
## in `prefer` (e.g. a new town), then one with a free want slot, then the nearest to a producer.
## Returns how many wants were added. Towns are never removed; if removal is ever added, call
## this after it.
func ensure_makes_wanted(prefer: Array = []) -> int:
	if not Config.value("town.ensure_makes_wanted"):
		return 0
	var added := 0
	for r in unmet_makes():
		var missing := makes_wanted_min(r) - wanted_by_count(r)
		while missing > 0:
			if not _add_one_want(r, prefer):
				break
			added += 1
			missing -= 1
	return added


## Gives one more town a permanent want for r (see ensure_makes_wanted). False when no town can.
func _add_one_want(r: int, prefer: Array) -> bool:
	var producers: Array[Town] = []
	var cands: Array[Town] = []
	for t in towns:
		if _makes(t, r):
			producers.append(t)
		elif r not in t.own_goods() and t.can_add_want():
			cands.append(t)
	if cands.is_empty():
		push_warning("No town can take a want for resource %d" % r)
		return false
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
	if best == null:
		best = pool[0]
	return best.add_demand(r, true)


# ---------------------------------------------------------------- level-up glow

## Pulses the glow wash and ring (real time) while any town's level bar is full; one last redraw
## of both clears them.
func _process(delta: float) -> void:
	if _glow_draw == null:
		return
	var any := towns.any(func(t: Town) -> bool: return t.can_level_up())
	if any:
		_glow_t += delta
	if any or _glow_on:
		_glow_fill_draw.queue_redraw()
		_glow_draw.queue_redraw()


## The glow pulse, 0..1 (sine over config ui.level_up_glow_pulse_seconds, real time).
func _glow_pulse() -> float:
	var period := maxf(0.1, Config.num("ui.level_up_glow_pulse_seconds"))
	return 0.5 + 0.5 * sin(_glow_t / period * TAU)


## An additive gold wash over every tile of each ready town (Town.can_level_up), pulsing between
## 35% and 100% of config ui.level_up_glow_fill opacity, in ui.level_up_glow_color. Drawn on
## _glow_fill_draw (BLEND_MODE_ADD), under the ring.
func _draw_level_glow_fill() -> void:
	var col := Color(str(Config.value("ui.level_up_glow_color")))
	var fill := clampf(Config.num("ui.level_up_glow_fill"), 0.0, 1.0)
	var k := _glow_pulse()
	for t in towns:
		if not t.can_level_up():
			continue
		for c in t.tiles:
			_glow_fill_draw.draw_colored_polygon(Hex.corners(Hex.center(c)), Color(col, fill * lerpf(0.35, 1.0, k)))


## A pulsing gold ring along the outer edges of every ready town's tiles (sides that don't face
## another tile of the same town): a wide soft band under a narrow bright line. Colour, width,
## strength and pulse period from config ui.level_up_glow_*. Sets _glow_on, which keeps both glow
## nodes redrawing once more after the last town stops being ready.
func _draw_level_glow() -> void:
	_glow_on = false
	var col := Color(str(Config.value("ui.level_up_glow_color")))
	var width := Config.num("ui.level_up_glow_width")
	var strength := clampf(Config.num("ui.level_up_glow_strength"), 0.0, 1.0)
	var k := _glow_pulse()
	var w := width * (1.0 + Config.num("ui.level_up_glow_size_pulse") * k)
	for t in towns:
		if not t.can_level_up():
			continue
		_glow_on = true
		for c in t.tiles:
			var pts := Hex.corners(Hex.center(c))
			for d in 6:
				if town_at.get(Hex.neighbor(c, d)) == t:
					continue
				# Side facing direction d runs between corners (7 - d) % 6 and the next (as _draw_paved).
				var a := (7 - d) % 6
				var p0 := pts[a]
				var p1 := pts[(a + 1) % 6]
				_glow_draw.draw_line(p0, p1, Color(col, strength * lerpf(0.25, 0.45, k)), w * 2.2)
				_glow_draw.draw_line(p0, p1, Color(col, strength * lerpf(0.7, 1.0, k)), w)
				_glow_draw.draw_circle(p0, w * 0.5, Color(col, strength * lerpf(0.7, 1.0, k)))


# ---------------------------------------------------------------- paved ground

## Concrete ground under `cells` (cell -> true; Station.paved_cells: every station building and
## platform), replacing the previous set. Redraws only when the set changed. Towns don't grow
## onto paved cells.
func set_paved(cells: Dictionary) -> void:
	if cells.size() == paved.size() and cells.keys().all(func(c: Vector2i) -> bool: return paved.has(c)):
		return
	paved = cells.duplicate()
	if _paved_draw != null:
		_paved_draw.queue_redraw()


## Each paved cell: a grey hex (PAVED_FILL) with faint paving seams (the three diagonals through
## the centre plus an inner ring) and an orange-brown rim (PAVED_RIM) on the
## sides that don't face another paved cell or a town tile.
func _draw_paved() -> void:
	for c: Vector2i in paved:
		var ctr := Hex.center(c)
		var pts := Hex.corners(ctr)
		_paved_draw.draw_colored_polygon(pts, PAVED_FILL)
		# Paving seams: the three corner-to-corner diagonals (six triangular slabs), cut by a ring.
		for k in 3:
			_paved_draw.draw_line(pts[k].lerp(ctr, 0.08), pts[k + 3].lerp(ctr, 0.08), PAVED_SEAM, 1.5)
		var inner := PackedVector2Array()
		for p in pts:
			inner.append(ctr.lerp(p, 0.55))
		inner.append(inner[0])
		_paved_draw.draw_polyline(inner, PAVED_SEAM, 1.5)
		for d in 6:
			var n := Hex.neighbor(c, d)
			if paved.has(n) or town_at.has(n):
				continue
			# Side facing direction d (E, NE, NW, W, SW, SE) runs between corners (7 - d) % 6 and the next.
			var a := (7 - d) % 6
			_paved_draw.draw_line(pts[a], pts[(a + 1) % 6], PAVED_RIM, PAVED_RIM_WIDTH)


# ---------------------------------------------------------------- rivers

func redraw_rivers() -> void:
	_river_draw.queue_redraw()


## Every river as a smooth curve (Catmull-Rom through its cell centres, river_curve): a sandy
## bank, then the water on top. A river flowing into water stops on the shore (the middle of the
## edge between its last land cell and the water cell) with no cap there, so it never paints onto
## the sea; a river joining another river ends at that cell's centre. The source, and the end of a
## river joining another, get round caps so joins look clean.
func _draw_rivers() -> void:
	var curves: Array[PackedVector2Array] = []
	var capped: Array[bool] = []  # whether the curve's end gets a round cap
	for path: Array in river_paths:
		curves.append(river_curve(path))
		capped.append(not _river_ends_in_water(path))
	for i in curves.size():
		var pts := curves[i]
		_river_draw.draw_polyline(pts, RIVER_BANK, 38.0, true)
		_river_draw.draw_circle(pts[0], 19.0, RIVER_BANK)
		if capped[i]:
			_river_draw.draw_circle(pts[-1], 19.0, RIVER_BANK)
	for i in curves.size():
		var pts := curves[i]
		_river_draw.draw_polyline(pts, RIVER_WATER, 28.0, true)
		_river_draw.draw_circle(pts[0], 14.0, RIVER_WATER)
		if capped[i]:
			_river_draw.draw_circle(pts[-1], 14.0, RIVER_WATER)


## The drawn curve of one river path (cells from source to end): Catmull-Rom through the cell
## centres; when the path ends in a water cell, its last point is moved to the shore (the middle
## of the edge shared with the last land cell).
func river_curve(path: Array) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for c: Vector2i in path:
		pts.append(Hex.center(c))
	if _river_ends_in_water(path):
		pts[-1] = Hex.center(path[-2]).lerp(Hex.center(path[-1]), 0.5)
	return _smooth(pts)


func _river_ends_in_water(path: Array) -> bool:
	return path.size() >= 2 and terrain_at(path[-1]) == T.WATER


## A Catmull-Rom spline through `pts` (centripetal-free uniform form), RIVER_CURVE_STEPS points
## per segment, passing through every point.
static func _smooth(pts: PackedVector2Array) -> PackedVector2Array:
	if pts.size() < 3:
		return pts
	var out := PackedVector2Array()
	for i in pts.size() - 1:
		var p0 := pts[maxi(i - 1, 0)]
		var p1 := pts[i]
		var p2 := pts[i + 1]
		var p3 := pts[mini(i + 2, pts.size() - 1)]
		for k in RIVER_CURVE_STEPS:
			var t := float(k) / RIVER_CURVE_STEPS
			var t2 := t * t
			var t3 := t2 * t
			out.append(0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
				+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3))
	out.append(pts[-1])
	return out

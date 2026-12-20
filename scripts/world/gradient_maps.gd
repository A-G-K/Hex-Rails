class_name GradientMaps
extends RefCounted
## Gradient fields over the whole map, one value per cell: "elevation" and "hydration" (the noise
## the terrain is made from) and one product field per resource id (where that good is likely to
## be made). Built once per map by WorldGen.generate (settings in data/mapgen.json) and held as
## WorldMap.gradients. value() is 0..1 for every key; raw() gives the un-normalised terrain noise
## that the terrain thresholds use (for products: the 0..1 noise before the cut-off, with
## threshold()). Product picks weight goods by the field at the town (pick_product).

var _keys: Array[String] = []
var _raw := {}    # key -> PackedFloat32Array: terrain raw noise / product normalised noise, per Hex.id
var _value := {}  # key -> PackedFloat32Array: 0..1 per Hex.id
var _threshold := {}  # product key -> its cut-off on the normalised noise


func _init() -> void:
	var n := Hex.W * Hex.H
	var elev := _noise(Config.value("mapgen.terrain.elevation"))
	var hyd := _noise(Config.value("mapgen.terrain.hydration"))
	var fall_start := Config.num("mapgen.terrain.edge_falloff_start")
	var fall_depth := Config.num("mapgen.terrain.edge_falloff_depth")
	var e_raw := PackedFloat32Array()
	var h_raw := PackedFloat32Array()
	e_raw.resize(n)
	h_raw.resize(n)
	for i in n:
		var c := Hex.cell(i)
		var p := Hex.center(c) / Hex.TILE_W
		var edge := maxf(absf(c.x / (Hex.W - 1.0) * 2.0 - 1.0), absf(c.y / (Hex.H - 1.0) * 2.0 - 1.0))
		e_raw[i] = elev.get_noise_2d(p.x, p.y) - smoothstep(fall_start, 1.0, edge) * fall_depth
		h_raw[i] = hyd.get_noise_2d(p.x, p.y)
	_add("elevation", e_raw, _normalised(e_raw))
	_add("hydration", h_raw, _normalised(h_raw))
	# Product fields: coverage from rarity unless a threshold override is given.
	var max_rarity := 0.0
	for r in Config.resources:
		max_rarity = maxf(max_rarity, r["rarity"])
	var defaults: Dictionary = Config.value("mapgen.products.defaults")
	var overrides: Dictionary = Config.value("mapgen.products.overrides")
	var th_common := Config.num("mapgen.products.threshold_common")
	var th_rare := Config.num("mapgen.products.threshold_rare")
	for r in Config.resources:
		var s: Dictionary = defaults.duplicate()
		s.merge(overrides.get(r["id"], {}), true)
		var th: float = float(s["threshold"]) if s.has("threshold") \
			else lerpf(th_common, th_rare, 1.0 - r["rarity"] / maxf(max_rarity, 0.001))
		th = clampf(th, 0.0, 0.999)
		var strength := float(s.get("strength", 1.0))
		var noise := _noise(s)
		var raw := PackedFloat32Array()
		raw.resize(n)
		for i in n:
			var p := Hex.center(Hex.cell(i)) / Hex.TILE_W
			raw[i] = noise.get_noise_2d(p.x, p.y)
		var norm := _normalised(raw)
		var v := norm.duplicate()
		for i in n:
			v[i] = clampf((v[i] - th) / (1.0 - th), 0.0, 1.0) * strength
		_add(r["id"], norm, v)
		_threshold[r["id"]] = th


## "elevation", "hydration", then every resource id in config order.
func keys() -> Array[String]:
	return _keys


## Display name: "Elevation", "Hydration", or the resource's name ("Grain").
func label(key: String) -> String:
	for r in Config.resources:
		if r["id"] == key:
			return r["name"]
	return key.capitalize()


## The field at c, 0..1 (0 for an unknown key or a cell off the map).
func value(key: String, c: Vector2i) -> float:
	if not _value.has(key) or not Hex.in_bounds(c):
		return 0.0
	return _value[key][Hex.id(c)]


## The raw noise at c: for "elevation" (with the edge falloff) and "hydration" the un-normalised
## terrain noise the mapgen.json terrain thresholds compare against; for a product the noise
## normalised to 0..1 before the cut-off (threshold()). 0 for an unknown key or a cell off the map.
func raw(key: String, c: Vector2i) -> float:
	return _raw[key][Hex.id(c)] if _raw.has(key) and Hex.in_bounds(c) else 0.0


## A product's cut-off on its normalised noise (cells below it have value 0); -1 for
## elevation, hydration or an unknown key.
func threshold(key: String) -> float:
	return _threshold.get(key, -1.0)


## True for a product field key (a resource id).
func is_product(key: String) -> bool:
	return _threshold.has(key)


## A town's value for `key`: the average over its tiles and every cell within
## mapgen.products.town_sample_radius hexes of its centre.
func town_value(key: String, town: Town) -> float:
	var cells := {}
	for t in town.tiles:
		cells[t] = true
	var rad := Config.integer("mapgen.products.town_sample_radius")
	for y in range(town.center.y - rad, town.center.y + rad + 1):
		for x in range(town.center.x - rad, town.center.x + rad + 1):
			var c := Vector2i(x, y)
			if Hex.in_bounds(c) and Hex.distance(c, town.center) <= rad:
				cells[c] = true
	if cells.is_empty():
		return 0.0
	var sum := 0.0
	for c in cells:
		sum += value(key, c)
	return sum / cells.size()


## Picks a product for `town` out of `pool` (resource indices) minus `exclude`, weighted by
## rarity × max(mapgen.products.fallback_weight, town_value). -1 when nothing is left.
func pick_product(town: Town, pool: Array, exclude: Array = []) -> int:
	var floor_w := Config.num("mapgen.products.fallback_weight")
	var cands: Array[int] = []
	var weights: Array[float] = []
	var total := 0.0
	for r: int in pool:
		if r in exclude:
			continue
		var w: float = GameData.res(r)["rarity"] * maxf(floor_w, town_value(GameData.res(r)["id"], town))
		if w <= 0.0:
			continue
		cands.append(r)
		weights.append(w)
		total += w
	if total <= 0.0:
		return -1
	var roll := randf() * total
	for i in cands.size():
		roll -= weights[i]
		if roll < 0.0:
			return cands[i]
	return cands[-1]


func _add(key: String, raw_values: PackedFloat32Array, values: PackedFloat32Array) -> void:
	_keys.append(key)
	if not raw_values.is_empty():
		_raw[key] = raw_values
	_value[key] = values


## A simplex noise (FastNoiseLite's default smooth simplex, as the terrain always used) with a
## fresh random seed and the settings' frequency / octaves.
static func _noise(s: Dictionary) -> FastNoiseLite:
	var noise := FastNoiseLite.new()
	noise.seed = randi()
	noise.frequency = float(s.get("frequency", 0.05))
	noise.fractal_octaves = int(s.get("octaves", 1))
	return noise


## The values rescaled so the map's lowest is 0 and highest is 1.
static func _normalised(values: PackedFloat32Array) -> PackedFloat32Array:
	var lo := INF
	var hi := -INF
	for v in values:
		lo = minf(lo, v)
		hi = maxf(hi, v)
	var out := values.duplicate()
	var span := maxf(hi - lo, 0.0001)
	for i in out.size():
		out[i] = (out[i] - lo) / span
	return out

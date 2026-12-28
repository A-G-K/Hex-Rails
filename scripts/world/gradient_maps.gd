class_name GradientMaps
extends RefCounted
## Gradient fields over the whole map, one value per cell, all defined in data/mapgen.json:
## - `fields`: named maps. kind "noise" (a SOURCE: simplex noise, e.g. elevation, hydration,
##   fertility), "mix" (a weighted sum / product / min / max of other fields, e.g. forestation =
##   0.6 hydration + 0.4 fertility) and "wanted_near" (LIVE, built from the towns: high near towns
##   that want given goods, e.g. planks near towns that want wood). The terrain reads fields by key
##   (mapgen.terrain.*_field).
## - `products`: every resource id -> a field key. The product field (keyed by the resource id) is
##   that field after the product cut-off: static fields get a threshold from rarity, lowered per
##   tier until every cell has mapgen.products.min_overlap goods of the tier (_lower_tier), then
##   value_power; a field that depends on a wanted_near field is used as it is (0 where no
##   matching town is in reach) and is recomputed by refresh_demand_fields.
## Built once per map by WorldGen.generate and held as WorldMap.gradients. value() is 0..1 for
## every key; raw() gives the un-normalised value (noise with the edge falloff for a source, the
## combined value before normalising for a mix, the normalised field before the cut-off for a
## product). Fields are built in dependency order (a topological sort); an unknown key, a cycle or
## a resource without a field is reported with push_error and gives a flat 0 field.

const KINDS := ["noise", "mix", "wanted_near"]
## Debug menu sections, in display order.
const GROUPS := ["Sources", "Mixes", "Tier 1", "Tier 2+"]

var _keys: Array[String] = []
var _raw := {}    # key -> PackedFloat32Array per Hex.id (see raw())
var _value := {}  # key -> PackedFloat32Array: 0..1 per Hex.id
var _threshold := {}  # product key (resource id) -> its cut-off on the normalised field
var _fields := {}     # field key -> its config Dictionary (valid fields only)
var _order: Array[String] = []  # field keys in build order (dependencies first)
var _dynamic := {}    # field or product key -> true when it depends on a wanted_near field
var _mix_noise := {}  # mix field key -> PackedFloat32Array of its own noise (-1..1), kept for refreshes
var _product_field := {}  # resource id -> field key
var _product_strength := {}  # resource id -> strength multiplier
var _groups := {}     # key -> debug menu section
var _labels := {}     # key -> display name
## wanted_near field key -> Array of {town: Town, center: Vector2i, weight: float} (set by refresh).
var _near_sources := {}


func _init() -> void:
	var n := Hex.W * Hex.H
	_load_fields()
	_order = _build_order()
	for key in _order:
		_compute_field(key, n)
	_load_products()
	_build_static_products(n)
	_refresh_dynamic_products(n)
	_sort_keys()


## Every field key (sources, mixes, live fields) and every resource id, sorted by group().
func keys() -> Array[String]:
	return _keys


## Display name: the field's `label` (else its key capitalised), or the resource's name ("Grain").
func label(key: String) -> String:
	for r in Config.resources:
		if r["id"] == key:
			return r["name"]
	return _labels.get(key, key.capitalize())


## The debug menu section of `key`: "Sources" (noise), "Mixes", "Tier 1" (tier 1 products) or
## "Tier 2+" (higher-tier products and wanted_near fields), unless the field sets its own `group`.
func group(key: String) -> String:
	return _groups.get(key, "Mixes")


## The field key a resource's product map is made from ("" for an unknown resource id).
func product_field(res_id: String) -> String:
	return _product_field.get(res_id, "")


## True when `key` changes with the towns (a wanted_near field, something built from one, or a
## product made from one): refresh_demand_fields recomputes it.
func is_live(key: String) -> bool:
	return _dynamic.has(key)


## The field at c, 0..1 (0 for an unknown key or a cell off the map).
func value(key: String, c: Vector2i) -> float:
	if not _value.has(key) or not Hex.in_bounds(c):
		return 0.0
	return _value[key][Hex.id(c)]


## The un-normalised value at c: a noise source's raw noise (roughly -1..1, elevation with its edge
## falloff; the mapgen.json terrain thresholds compare against this), a mix's combined value before
## normalising, a wanted_near field's value, or for a product the normalised field before the
## cut-off (threshold()). 0 for an unknown key or a cell off the map.
func raw(key: String, c: Vector2i) -> float:
	return _raw[key][Hex.id(c)] if _raw.has(key) and Hex.in_bounds(c) else 0.0


## A product's cut-off on its normalised field (cells below it have value 0; 0 for a live product);
## -1 for a non-product or unknown key.
func threshold(key: String) -> float:
	return _threshold.get(key, -1.0)


## True for a product field key (a resource id).
func is_product(key: String) -> bool:
	return _threshold.has(key)


## Recomputes every live field (wanted_near and what is built from it) and live product from the
## towns on `map` as they are now. Call before reading a tier 2+ product field (upgrade offers,
## the debug map).
func refresh_demand_fields(map: WorldMap) -> void:
	var n := Hex.W * Hex.H
	for key in _order:
		if not _dynamic.has(key):
			continue
		if _fields[key]["kind"] == "wanted_near":
			_compute_wanted_near(key, n, map.towns if map != null else [])
		else:
			_compute_field(key, n)
	_refresh_dynamic_products(n)


## A town's value for `key`: the average over its tiles and every cell within
## mapgen.products.town_sample_radius hexes of its centre. For a product made from a wanted_near
## field with include_self false, the town's own wants don't count.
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
	var fkey: String = _product_field.get(key, "")
	var exclude_self: bool = fkey != "" and _fields.has(fkey) and _fields[fkey]["kind"] == "wanted_near" \
		and not bool(_fields[fkey].get("include_self", true))
	var sum := 0.0
	for c in cells:
		if exclude_self:
			sum += _near_at(fkey, c, town) * float(_product_strength.get(key, 1.0))
		else:
			sum += value(key, c)
	return sum / cells.size()


## Picks a product for `town` out of `pool` (resource indices) minus `exclude`, weighted by
## rarity × max(mapgen.products.fallback_weight, town_value). Goods whose weight is below
## mapgen.products.pick_trim × the best weight are dropped before the roll, so far-off goods
## can't win by luck. -1 when nothing is left.
func pick_product(town: Town, pool: Array, exclude: Array = []) -> int:
	var floor_w := Config.num("mapgen.products.fallback_weight")
	var cands: Array[int] = []
	var weights: Array[float] = []
	var best := 0.0
	for r: int in pool:
		if r in exclude:
			continue
		var w: float = GameData.res(r)["rarity"] * maxf(floor_w, town_value(GameData.res(r)["id"], town))
		if w <= 0.0:
			continue
		cands.append(r)
		weights.append(w)
		best = maxf(best, w)
	if best <= 0.0:
		return -1
	var cut := best * Config.num("mapgen.products.pick_trim")
	var total := 0.0
	for i in range(cands.size() - 1, -1, -1):
		if weights[i] < cut:
			cands.remove_at(i)
			weights.remove_at(i)
		else:
			total += weights[i]
	var roll := randf() * total
	for i in cands.size():
		roll -= weights[i]
		if roll < 0.0:
			return cands[i]
	return cands[-1]


# ---------------------------------------------------------------- building

## Reads mapgen.fields into _fields (skipping "_notes" and invalid entries, which get a flat 0).
func _load_fields() -> void:
	var cfg: Dictionary = Config.value("mapgen.fields")
	var res_ids := {}
	for r in Config.resources:
		res_ids[r["id"]] = true
	for key: String in cfg:
		if key.begins_with("_"):
			continue
		var f: Variant = cfg[key]
		if typeof(f) != TYPE_DICTIONARY or not str(f.get("kind", "")) in KINDS:
			push_error("GradientMaps: field '%s' needs a kind (%s); using a flat 0 field" % [key, ", ".join(KINDS)])
			_flat(key, "Mixes")
			continue
		if res_ids.has(key):
			push_error("GradientMaps: field '%s' has a resource id as its name; rename it (products use the resource ids)" % key)
			continue
		_fields[key] = f
		if f.has("label"):
			_labels[key] = str(f["label"])
		var g: String = {"noise": "Sources", "mix": "Mixes", "wanted_near": "Tier 2+"}[f["kind"]]
		_groups[key] = str(f.get("group", g))


## The field keys `key` reads (mix inputs; nothing for noise and wanted_near).
func _deps(key: String) -> Array[String]:
	var out: Array[String] = []
	var f: Dictionary = _fields[key]
	if f["kind"] == "mix":
		for inp: Dictionary in f.get("inputs", []):
			out.append(str(inp.get("field", "")))
	return out


## Topological order of the valid fields (dependencies first). An unknown input key is reported
## (the input reads 0); fields on a cycle are reported and dropped (flat 0).
func _build_order() -> Array[String]:
	var order: Array[String] = []
	var state := {}  # key -> 1 visiting, 2 done
	var bad := {}
	for key: String in _fields:
		_visit(key, state, order, bad, [])
	for key: String in bad:
		_fields.erase(key)
		_flat(key, _groups.get(key, "Mixes"))
	for key in order:
		for d in _deps(key):
			if _dynamic.has(d) or (_fields.has(d) and _fields[d]["kind"] == "wanted_near"):
				_dynamic[key] = true
		if _fields[key]["kind"] == "wanted_near":
			_dynamic[key] = true
	return order


func _visit(key: String, state: Dictionary, order: Array[String], bad: Dictionary, stack: Array) -> void:
	if int(state.get(key, 0)) == 2:
		return
	if int(state.get(key, 0)) == 1:
		push_error("GradientMaps: fields form a cycle (%s); they are flat 0" % " -> ".join(stack + [key]))
		var from := stack.find(key)
		for k: String in stack.slice(maxi(from, 0)):
			bad[k] = true
		return
	state[key] = 1
	for d in _deps(key):
		if not _fields.has(d):
			if not _value.has(d):
				push_error("GradientMaps: field '%s' reads unknown field '%s' (read as 0)" % [key, d])
			continue
		_visit(d, state, order, bad, stack + [key])
	state[key] = 2
	if not bad.has(key):
		order.append(key)


func _compute_field(key: String, n: int) -> void:
	var f: Dictionary = _fields[key]
	match str(f["kind"]):
		"noise":
			var noise := _noise(f)
			var fall: Dictionary = f.get("edge_falloff", {})
			var fall_start := float(fall.get("start", 1.0))
			var fall_depth := float(fall.get("depth", 0.0))
			var raw_v := PackedFloat32Array()
			raw_v.resize(n)
			for i in n:
				var c := Hex.cell(i)
				var p := Hex.center(c) / Hex.TILE_W
				raw_v[i] = noise.get_noise_2d(p.x, p.y)
				if fall_depth != 0.0:
					var edge := maxf(absf(c.x / (Hex.W - 1.0) * 2.0 - 1.0), absf(c.y / (Hex.H - 1.0) * 2.0 - 1.0))
					raw_v[i] -= smoothstep(fall_start, 1.0, edge) * fall_depth
			_store(key, raw_v, _normalised(raw_v))
		"mix":
			_compute_mix(key, f, n)
		"wanted_near":
			_compute_wanted_near(key, n, [])


## A mix: each input's 0..1 value (1 - v when `invert`, then ^ `power`) × `weight`, combined by
## `op` (sum / multiply / min / max), plus the field's own `noise` × its weight; normalised to
## 0..1 over the map unless `normalise` is false (then clamped to 0..1).
func _compute_mix(key: String, f: Dictionary, n: int) -> void:
	var op := str(f.get("op", "sum"))
	if not op in ["sum", "multiply", "min", "max"]:
		push_error("GradientMaps: mix '%s' has unknown op '%s' (using sum)" % [key, op])
		op = "sum"
	var inputs: Array = f.get("inputs", [])
	var out := PackedFloat32Array()
	out.resize(n)
	var start: float = {"sum": 0.0, "multiply": 1.0, "min": INF, "max": -INF}[op]
	out.fill(start if not inputs.is_empty() else 0.0)
	for inp: Dictionary in inputs:
		var src: String = str(inp.get("field", ""))
		var w := float(inp.get("weight", 1.0))
		var inv := bool(inp.get("invert", false))
		var pw := float(inp.get("power", 1.0))
		var vals: PackedFloat32Array = _value.get(src, PackedFloat32Array())
		for i in n:
			var v: float = vals[i] if i < vals.size() else 0.0
			if inv:
				v = 1.0 - v
			if pw != 1.0:
				v = pow(maxf(v, 0.0), pw)
			v *= w
			match op:
				"sum": out[i] += v
				"multiply": out[i] *= v
				"min": out[i] = minf(out[i], v)
				"max": out[i] = maxf(out[i], v)
	var nz: Variant = f.get("noise", null)
	if typeof(nz) == TYPE_DICTIONARY:
		if not _mix_noise.has(key):
			var noise := _noise(nz)
			var arr := PackedFloat32Array()
			arr.resize(n)
			for i in n:
				var p := Hex.center(Hex.cell(i)) / Hex.TILE_W
				arr[i] = noise.get_noise_2d(p.x, p.y)
			_mix_noise[key] = arr
		var nw := float(nz.get("weight", 0.0))
		var arr2: PackedFloat32Array = _mix_noise[key]
		for i in n:
			out[i] += arr2[i] * nw
	var norm := out.duplicate()
	if bool(f.get("normalise", true)):
		norm = _normalised(out)
	else:
		for i in n:
			norm[i] = clampf(norm[i], 0.0, 1.0)
	_store(key, out, norm)


## A wanted_near field from `towns`: for every input {good, weight} and every town that wants the
## good (count "wants") or has bought some of it this game (count "bought"), weight × falloff of
## the hex distance to the town centre (linear: 1 - d / (radius + 1); none: 1) within `radius`;
## combined by `op` max (default) or sum, clamped to 0..1.
func _compute_wanted_near(key: String, n: int, towns: Array) -> void:
	var f: Dictionary = _fields[key]
	var sources: Array = []
	var by_bought := str(f.get("count", "wants")) == "bought"
	for inp: Dictionary in f.get("inputs", []):
		var r := _res_index(str(inp.get("good", "")))
		if r < 0:
			push_error("GradientMaps: wanted_near '%s' reads unknown good '%s'" % [key, inp.get("good", "")])
			continue
		for t: Town in towns:
			var hit: bool = int(t.bought_all.get(r, 0)) > 0 if by_bought else t.demand.has(r)
			if hit:
				sources.append({"town": t, "center": t.center, "weight": float(inp.get("weight", 1.0))})
	_near_sources[key] = sources
	var out := PackedFloat32Array()
	out.resize(n)
	var rad := int(f.get("radius", 10))
	var use_max := str(f.get("op", "max")) != "sum"
	var linear := str(f.get("falloff", "linear")) == "linear"
	for s: Dictionary in sources:
		var cc: Vector2i = s["center"]
		for y in range(cc.y - rad, cc.y + rad + 1):
			for x in range(cc.x - rad, cc.x + rad + 1):
				var c := Vector2i(x, y)
				if not Hex.in_bounds(c):
					continue
				var d := Hex.distance(c, cc)
				if d > rad:
					continue
				var v: float = float(s["weight"]) * ((1.0 - d / (rad + 1.0)) if linear else 1.0)
				var i := Hex.id(c)
				out[i] = maxf(out[i], v) if use_max else out[i] + v
	for i in n:
		out[i] = clampf(out[i], 0.0, 1.0)
	_store(key, out, out)


## A wanted_near field's value at c computed on the fly, leaving out `exclude`'s own wants.
func _near_at(key: String, c: Vector2i, exclude: Town) -> float:
	var f: Dictionary = _fields[key]
	var rad := int(f.get("radius", 10))
	var use_max := str(f.get("op", "max")) != "sum"
	var linear := str(f.get("falloff", "linear")) == "linear"
	var out := 0.0
	for s: Dictionary in _near_sources.get(key, []):
		if s["town"] == exclude:
			continue
		var d := Hex.distance(c, s["center"])
		if d > rad:
			continue
		var v: float = float(s["weight"]) * ((1.0 - d / (rad + 1.0)) if linear else 1.0)
		out = maxf(out, v) if use_max else out + v
	return clampf(out, 0.0, 1.0)


static func _res_index(id: String) -> int:
	for i in Config.resources.size():
		if Config.resources[i]["id"] == id:
			return i
	return -1


## Reads mapgen.products: resource id -> a field key, or {field, threshold?, strength?}.
func _load_products() -> void:
	var cfg: Dictionary = Config.value("mapgen.products.fields")
	for r in Config.resources:
		var id: String = r["id"]
		var e: Variant = cfg.get(id, null)
		var fkey := ""
		if typeof(e) == TYPE_STRING:
			fkey = e
		elif typeof(e) == TYPE_DICTIONARY:
			fkey = str(e.get("field", ""))
			_product_strength[id] = float(e.get("strength", 1.0))
		if fkey == "":
			push_error("GradientMaps: resource '%s' has no field in mapgen.products.fields (flat 0)" % id)
		elif not _value.has(fkey):
			push_error("GradientMaps: resource '%s' reads unknown field '%s' (flat 0)" % [id, fkey])
		_product_field[id] = fkey
		_groups[id] = "Tier 1" if int(r["tier"]) == 1 else "Tier 2+"
		if _dynamic.has(fkey):
			_dynamic[id] = true


## Static products (fields that don't depend on the towns): threshold from rarity (or the entry's
## own `threshold`), lowered per tier for min_overlap, then value_power × strength.
func _build_static_products(n: int) -> void:
	var max_rarity := 0.0
	for r in Config.resources:
		max_rarity = maxf(max_rarity, r["rarity"])
	var cfg: Dictionary = Config.value("mapgen.products.fields")
	var th_common := Config.num("mapgen.products.threshold_common")
	var th_rare := Config.num("mapgen.products.threshold_rare")
	var norms: Array[PackedFloat32Array] = []
	var ths := PackedFloat32Array()
	var tiers := {}  # tier -> Array[int] of indices into Config.resources (static goods only)
	var zero := PackedFloat32Array()
	zero.resize(n)
	for ri in Config.resources.size():
		var r: Dictionary = Config.resources[ri]
		var id: String = r["id"]
		var e: Variant = cfg.get(id, null)
		var th: float = lerpf(th_common, th_rare, 1.0 - r["rarity"] / maxf(max_rarity, 0.001))
		if typeof(e) == TYPE_DICTIONARY and e.has("threshold"):
			th = float(e["threshold"])
		ths.append(clampf(th, 0.0, 0.999))
		norms.append(_value.get(_product_field[id], zero))
		if _dynamic.has(id):
			continue
		if not tiers.has(r["tier"]):
			tiers[r["tier"]] = []
		tiers[r["tier"]].append(ri)
	var min_overlap := Config.integer("mapgen.products.min_overlap")
	if min_overlap > 0:
		var margin := Config.num("mapgen.products.overlap_margin")
		for tier in tiers:
			ths = _lower_tier(tiers[tier], norms, ths, mini(min_overlap, tiers[tier].size()), margin)
	var power := Config.num("mapgen.products.value_power")
	for tier in tiers:
		for ri: int in tiers[tier]:
			var id: String = Config.resources[ri]["id"]
			var th := ths[ri]
			var strength := float(_product_strength.get(id, 1.0))
			var v := norms[ri].duplicate()
			for i in n:
				v[i] = pow(clampf((v[i] - th) / (1.0 - th), 0.0, 1.0), power) * strength
			_store(id, norms[ri], v)
			_threshold[id] = th


## Live products: the field as it is × strength (no cut-off).
func _refresh_dynamic_products(n: int) -> void:
	for r in Config.resources:
		var id: String = r["id"]
		if not _dynamic.has(id):
			continue
		var src: PackedFloat32Array = _value.get(_product_field[id], PackedFloat32Array())
		var v := PackedFloat32Array()
		v.resize(n)
		var strength := float(_product_strength.get(id, 1.0))
		for i in mini(n, src.size()):
			v[i] = clampf(src[i] * strength, 0.0, 1.0)
		_store(id, src.duplicate() if not src.is_empty() else v, v)
		_threshold[id] = 0.0
	# Products whose field was missing get a flat 0 field.
	for r in Config.resources:
		if not _value.has(r["id"]):
			var z := PackedFloat32Array()
			z.resize(n)
			_store(r["id"], z, z)
			_threshold[r["id"]] = 0.0


## Sorts _keys by GROUPS order (stable within a group).
func _sort_keys() -> void:
	var out: Array[String] = []
	for g in GROUPS:
		for k in _keys:
			if group(k) == g:
				out.append(k)
	for k in _keys:
		if not k in out:
			out.append(k)
	_keys = out


## Lowers the thresholds `ths` of one tier's goods (`goods`: indices into Config.resources and
## `norms`) together, by the exact amount that gives every cell at least `k` of them above
## their threshold, plus `margin`: m = min over cells of the k-th largest (n - threshold);
## if m <= 0 every threshold drops by -m + margin (clamped to 0..0.999), else nothing changes.
## Returns the updated thresholds (packed arrays are passed by value).
static func _lower_tier(goods: Array, norms: Array[PackedFloat32Array], ths: PackedFloat32Array,
		k: int, margin: float) -> PackedFloat32Array:
	if k <= 0 or goods.is_empty():
		return ths
	var top := PackedFloat32Array()
	top.resize(k)
	var m := INF
	for i in norms[goods[0]].size():
		top.fill(-INF)
		for g: int in goods:
			var d := norms[g][i] - ths[g]
			if d <= top[k - 1]:
				continue
			# Insert d into the descending top-k list.
			var j := k - 1
			while j > 0 and top[j - 1] < d:
				top[j] = top[j - 1]
				j -= 1
			top[j] = d
		m = minf(m, top[k - 1])
	if m > 0.0:
		return ths
	var s := -m + margin
	for g: int in goods:
		ths[g] = clampf(ths[g] - s, 0.0, 0.999)
	return ths


func _store(key: String, raw_values: PackedFloat32Array, values: PackedFloat32Array) -> void:
	if not key in _keys:
		_keys.append(key)
	_raw[key] = raw_values
	_value[key] = values


## A flat 0 field for a broken entry.
func _flat(key: String, grp: String) -> void:
	var z := PackedFloat32Array()
	z.resize(Hex.W * Hex.H)
	_store(key, z, z)
	_groups[key] = grp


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

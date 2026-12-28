class_name GradientDebugView
extends Node2D
## Debug overlay: one GradientMaps field drawn as a translucent heatmap over every cell
## (elevation dark brown → white, hydration faint → strong blue, any other source, mix or
## wanted_near field faint → strong green). A live field (GradientMaps.is_live) is refreshed from
## the towns before it is drawn. A product field draws its patch
## (value > 0) in the resource tint, brightened with sqrt so weak edges still show, outlined in
## the tint, and every cell under the cut-off in faint grey that follows the noise, so the whole
## field is visible. ALL_KEY draws every product's patches together (overlaps blend).
## Main adds it right after WorldMap (above the terrain, below the track) and calls show_map;
## it only redraws when the key changes.

## show_map key for "every product's patches at once".
const ALL_KEY := "all"
const PATCH_ALPHA_MIN := 0.45
const PATCH_ALPHA_MAX := 0.85
const ALL_ALPHA := 0.35
const NOISE_ALPHA_MIN := 0.05
const NOISE_ALPHA_MAX := 0.3
const OUTLINE_WIDTH := 5.0

var _map: WorldMap
var _key := ""


func _init(map: WorldMap) -> void:
	_map = map
	visible = false


## Shows the field `key` (a GradientMaps key, or ALL_KEY); "" hides the overlay. Showing a live
## field (or ALL_KEY) refreshes the live fields from the towns, even when the key is unchanged.
func show_map(key: String) -> void:
	var g: GradientMaps = _map.gradients if _map != null else null
	var live := g != null and (key == ALL_KEY or g.is_live(key))
	if live:
		g.refresh_demand_fields(_map)
	if key == _key and not live:
		return
	_key = key
	visible = key != ""
	queue_redraw()


func current_key() -> String:
	return _key


## The colour a product is drawn in: its resource tint, or gold for white-tinted goods.
static func product_tint(key: String) -> Color:
	for r in Config.resources:
		if r["id"] == key:
			return r["tint"] if r["tint"] != Color.WHITE else Color(1.0, 0.85, 0.3)
	return Color(1.0, 0.85, 0.3)


func _draw() -> void:
	if _key == "" or _map == null or _map.gradients == null:
		return
	var g: GradientMaps = _map.gradients
	match _key:
		"elevation":
			for i in Hex.W * Hex.H:
				var c := Hex.cell(i)
				var v := g.value(_key, c)
				draw_colored_polygon(Hex.corners(Hex.center(c)),
					Color(0.3, 0.18, 0.06, 0.7).lerp(Color(1, 1, 1, 0.7), v))
		"hydration":
			for i in Hex.W * Hex.H:
				var c := Hex.cell(i)
				var v := g.value(_key, c)
				draw_colored_polygon(Hex.corners(Hex.center(c)),
					Color(0.05, 0.3, 1.0, lerpf(0.1, 0.8, v)))
		ALL_KEY:
			for r in Config.resources:
				var key: String = r["id"]
				if not g.is_product(key):
					continue
				_draw_patch(g, key, product_tint(key), ALL_ALPHA, ALL_ALPHA)
		_:
			if not g.is_product(_key):
				for i in Hex.W * Hex.H:
					var c := Hex.cell(i)
					var v := g.value(_key, c)
					draw_colored_polygon(Hex.corners(Hex.center(c)),
						Color(0.15, 0.75, 0.25, lerpf(0.05, 0.8, v)))
				return
			var th := g.threshold(_key)
			for i in Hex.W * Hex.H:
				var c := Hex.cell(i)
				if g.value(_key, c) <= 0.0:
					var t := clampf(g.raw(_key, c) / maxf(th, 0.001), 0.0, 1.0)
					draw_colored_polygon(Hex.corners(Hex.center(c)),
						Color(0.85, 0.85, 0.85, lerpf(NOISE_ALPHA_MIN, NOISE_ALPHA_MAX, t)))
			_draw_patch(g, _key, product_tint(_key), PATCH_ALPHA_MIN, PATCH_ALPHA_MAX)


## Fills every cell of `key`'s patch (value > 0) in `tint` (sqrt-boosted, alpha a0..a1 with the
## value), then outlines the patch edges (sides facing a 0 cell or the map edge).
func _draw_patch(g: GradientMaps, key: String, tint: Color, a0: float, a1: float) -> void:
	for i in Hex.W * Hex.H:
		var c := Hex.cell(i)
		var v := g.value(key, c)
		if v <= 0.0:
			continue
		var s := sqrt(clampf(v, 0.0, 1.0))
		var col := tint.darkened(0.55).lerp(tint, s)
		col.a = lerpf(a0, a1, s)
		draw_colored_polygon(Hex.corners(Hex.center(c)), col)
	var edge := Color(tint, 0.95)
	for i in Hex.W * Hex.H:
		var c := Hex.cell(i)
		if g.value(key, c) <= 0.0:
			continue
		var pts := Hex.corners(Hex.center(c))
		for d in 6:
			var n := Hex.neighbor(c, d)
			if Hex.in_bounds(n) and g.value(key, n) > 0.0:
				continue
			# Side facing direction d (E, NE, NW, W, SW, SE) runs between corners (7 - d) % 6 and the next.
			var a := (7 - d) % 6
			draw_line(pts[a], pts[(a + 1) % 6], edge, OUTLINE_WIDTH)

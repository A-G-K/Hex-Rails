class_name TownFlag
## Town flags, drawn entirely in code. A flag is the dictionary stored in Town.flag:
## {"pattern": String, "colors": Array[Color]} rolled by WorldGen so no two towns on a map
## share one (roll keeps a set of used signatures). TownFlag.texture(town, h) builds the
## picture as an ImageTexture (3:2) and caches it, so UI and map labels can reuse it freely.

const ASPECT := 1.5
## pattern -> [min colours, max colours]
const PATTERNS := {
	"h_stripes": [2, 3],
	"v_stripes": [2, 3],
	"diagonal": [2, 3],
	"nordic_cross": [2, 3],
	"saltire": [2, 2],
	"quarters": [2, 3],
	"disc": [2, 3],
	"hoist_triangle": [2, 3],
	"border": [2, 3],
}
const PALETTE: Array[Color] = [
	Color("#d62839"), Color("#f4c20d"), Color("#1f5fbf"), Color("#2e9d4f"), Color("#f2f2f2"),
	Color("#1c1c24"), Color("#ef7d1a"), Color("#7b3fa0"), Color("#26a6b8"), Color("#e86a9c"),
]

static var _cache := {}


## Rolls a flag whose signature is not in `used` (and records it there).
static func roll(used: Dictionary) -> Dictionary:
	var flag := {}
	for attempt in 80:
		var pattern: String = PATTERNS.keys().pick_random()
		var range_: Array = PATTERNS[pattern]
		var n := randi_range(int(range_[0]), int(range_[1]))
		var pool := PALETTE.duplicate()
		pool.shuffle()
		var colors: Array[Color] = []
		for i in n:
			colors.append(pool[i])
		flag = {"pattern": pattern, "colors": colors}
		if not used.has(signature(flag)):
			break
	used[signature(flag)] = true
	return flag


## A string that is the same for two flags exactly when they look the same.
static func signature(flag: Dictionary) -> String:
	if flag.is_empty():
		return ""
	var parts := PackedStringArray()
	for c: Color in flag["colors"]:
		parts.append(c.to_html(false))
	return "%s:%s" % [flag["pattern"], ",".join(parts)]


## The flag of `town` as a texture h pixels high (1.5 h wide). A plain grey flag if the town
## has none (or is null).
static func texture(town: Town, h: int) -> Texture2D:
	var flag: Dictionary = town.flag if town != null else {}
	var key := "%s@%d" % [signature(flag), h]
	if _cache.has(key):
		return _cache[key]
	var tex := ImageTexture.create_from_image(_render(flag, maxi(h, 4)))
	_cache[key] = tex
	return tex


static func _render(flag: Dictionary, h: int) -> Image:
	var w := int(round(h * ASPECT))
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var pattern: String = flag.get("pattern", "")
	var colors: Array = flag.get("colors", [Color(0.55, 0.55, 0.6)])
	for y in h:
		for x in w:
			var u := (x + 0.5) / w
			var v := (y + 0.5) / h
			var col: Color = colors[_color_index(pattern, colors.size(), u, v) % colors.size()]
			if x == 0 or y == 0 or x == w - 1 or y == h - 1:
				col = col.lerp(Color(0, 0, 0), 0.55)  # thin dark outline
			img.set_pixel(x, y, col)
	return img


## Which of the flag's colours covers the point (u, v), both in [0, 1].
static func _color_index(pattern: String, n: int, u: float, v: float) -> int:
	var third := 2 if n > 2 else 0
	match pattern:
		"h_stripes":
			return mini(n - 1, int(v * n))
		"v_stripes":
			return mini(n - 1, int(u * n))
		"diagonal":
			var d := v - u
			if n > 2 and absf(d) < 0.12:
				return 2
			return 0 if d < 0.0 else 1
		"nordic_cross":
			var on_v := absf(u - 0.35) < 0.09
			var on_h := absf(v - 0.5) < 0.11
			if n > 2 and (absf(u - 0.35) < 0.04 or absf(v - 0.5) < 0.05) and (on_v or on_h):
				return 2
			return 1 if on_v or on_h else 0
		"saltire":
			return 1 if absf(v - u) < 0.1 or absf(v - (1.0 - u)) < 0.1 else 0
		"quarters":
			if n > 2 and Vector2((u - 0.5) * ASPECT, v - 0.5).length() < 0.16:
				return 2
			return 1 if (u < 0.5) != (v < 0.5) else 0
		"disc":
			var r := Vector2((u - 0.5) * ASPECT, v - 0.5).length()
			if r < 0.25:
				return 1
			if n > 2 and r < 0.33:
				return 2
			return 0
		"hoist_triangle":
			if u < (1.0 - absf(2.0 * v - 1.0)) * 0.5:
				return 1
			return 0 if v < 0.5 or n < 3 else third
		"border":
			var edge := minf(minf(u * ASPECT, (1.0 - u) * ASPECT), minf(v, 1.0 - v))
			if edge < 0.12:
				return 1
			if n > 2 and Vector2((u - 0.5) * ASPECT, v - 0.5).length() < 0.2:
				return 2
			return 0
	return 0

class_name Hex
## Pointy-top hex grid helpers using "odd-r" offset coordinates
## (odd rows shifted right by half a tile), matching Godot's hexagon
## TileMapLayer with STACKED layout and HORIZONTAL offset axis.

# Map size; set from config at world creation (see WorldMap.setup).
static var W := 96
static var H := 96
const TILE_W := 120.0
const TILE_H := 140.0
const ROW_H := 105.0

# Direction order: E, NE, NW, W, SW, SE
const EVEN_DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(0, -1), Vector2i(-1, -1), Vector2i(-1, 0), Vector2i(-1, 1), Vector2i(0, 1)]
const ODD_DIRS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(1, -1), Vector2i(0, -1), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(1, 1)]


static func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < W and c.y < H


static func id(c: Vector2i) -> int:
	return c.y * W + c.x


static func cell(i: int) -> Vector2i:
	return Vector2i(i % W, i / W)


static func center(c: Vector2i) -> Vector2:
	return Vector2(TILE_W * 0.5 + c.x * TILE_W + (c.y & 1) * TILE_W * 0.5, TILE_H * 0.5 + c.y * ROW_H)


static func neighbor(c: Vector2i, d: int) -> Vector2i:
	return c + (ODD_DIRS[d] if (c.y & 1) == 1 else EVEN_DIRS[d])


static func neighbors(c: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for d in 6:
		var n := neighbor(c, d)
		if in_bounds(n):
			out.append(n)
	return out


## Direction index from a to b, or -1 when they are not adjacent.
static func dir_between(a: Vector2i, b: Vector2i) -> int:
	for d in 6:
		if neighbor(a, d) == b:
			return d
	return -1


static func to_cube(c: Vector2i) -> Vector3i:
	var q := c.x - (c.y - (c.y & 1)) / 2
	return Vector3i(q, c.y, -q - c.y)


static func from_cube(v: Vector3i) -> Vector2i:
	return Vector2i(v.x + (v.y - (v.y & 1)) / 2, v.y)


static func distance(a: Vector2i, b: Vector2i) -> int:
	var d := to_cube(a) - to_cube(b)
	return (absi(d.x) + absi(d.y) + absi(d.z)) / 2


static func cube_round(q: float, r: float) -> Vector3i:
	var s := -q - r
	var rq := roundf(q)
	var rr := roundf(r)
	var rs := roundf(s)
	var dq := absf(rq - q)
	var dr := absf(rr - r)
	var ds := absf(rs - s)
	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs
	return Vector3i(int(rq), int(rr), int(-rq - rr))


static func from_pixel(p: Vector2) -> Vector2i:
	var r := (p.y - TILE_H * 0.5) / ROW_H
	var q := (p.x - TILE_W * 0.5) / TILE_W - r * 0.5
	return from_cube(cube_round(q, r))


## Cells on a straight line from a to b, inclusive of both ends.
static func line(a: Vector2i, b: Vector2i) -> Array[Vector2i]:
	var ca := to_cube(a)
	var cb := to_cube(b)
	var n := distance(a, b)
	var out: Array[Vector2i] = [a]
	for i in range(1, n + 1):
		var t := float(i) / n
		var q := lerpf(ca.x + 1e-6, cb.x + 1e-6, t)
		var r := lerpf(ca.y + 2e-6, cb.y + 2e-6, t)
		out.append(from_cube(cube_round(q, r)))
	return out


## Compass point (E, NE, N, NW, W, SW, S, SE) from cell a toward cell b, as seen on screen.
static func compass(a: Vector2i, b: Vector2i) -> String:
	var v := center(b) - center(a)
	var i := posmod(int(round(atan2(-v.y, v.x) / (PI / 4.0))), 8)
	return ["E", "NE", "N", "NW", "W", "SW", "S", "SE"][i]


static func corners(c: Vector2, scale: float = 1.0) -> PackedVector2Array:
	var hw := TILE_W * 0.5 * scale
	var hh := TILE_H * 0.5 * scale
	return PackedVector2Array([
		c + Vector2(0, -hh), c + Vector2(hw, -hh * 0.5), c + Vector2(hw, hh * 0.5),
		c + Vector2(0, hh), c + Vector2(-hw, hh * 0.5), c + Vector2(-hw, -hh * 0.5),
	])

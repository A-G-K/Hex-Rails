extends RefCounted
## Shared helpers for the SceneTree test scripts (preload as U).

static var fails := 0


static func check(cond: bool, msg: String) -> void:
	if not cond:
		fails += 1
	print(("ok: " if cond else "FAIL: ") + msg)


## Starts a game. The real game begins with towns.start_count towns and adds more each
## year; most suites need a full map to find routes, so by default this adds towns up to
## map.town_count straight away. Pass extra_towns = 0 for the real start.
## Starts a game. The year clock is started at once (as if a train had been placed) unless
## clock_waits is true, which keeps the real start's wait for the first train.
static func start_game(tree: SceneTree, extra_towns := -1, clock_waits := false):
	var main = load("res://scenes/main.tscn").instantiate()
	main.skip_difficulty = true  # normal, without the difficulty dialog
	tree.root.add_child(main)
	tree.current_scene = main
	# Main's _ready (which creates economy and world) is deferred when a node is added from
	# SceneTree._initialize, so the setup waits for it; callers await process_frame anyway.
	var setup := func():
		if not clock_waits:
			main.economy.clock_started = true
		var n: int = extra_towns if extra_towns >= 0 else Config.integer("map.town_count") - main.world.towns.size()
		main.spawn_towns(n)
	if main.is_node_ready():
		setup.call()
	else:
		main.ready.connect(setup, CONNECT_ONE_SHOT)
	return main


## A tile next to one of the town's tiles where a station would serve that town.
static func free_near(main, t: Town) -> Vector2i:
	for tc in t.tiles:
		for n in Hex.neighbors(tc):
			if main.world.is_land(n) and not main.network.has(n) and main.world.town_near(n) == t:
				return n
	return Vector2i(-1, -1)


## Shortest land path (no water/rivers) avoiding existing track, or [] if none.
static func land_path(main, s: Vector2i, g: Vector2i, allow_track := false) -> Array:
	var prev := {s: s}
	var q: Array[Vector2i] = [s]
	var head := 0
	while head < q.size():
		var c: Vector2i = q[head]
		head += 1
		if c == g:
			break
		for n in Hex.neighbors(c):
			if prev.has(n):
				continue
			if main.world.is_land(n) and (allow_track or not main.network.has(n) or n == g):
				prev[n] = c
				q.append(n)
	if not prev.has(g):
		return []
	var out := []
	var c := g
	while c != s:
		out.push_front(c)
		c = prev[c]
	out.push_front(s)
	return out


## Two towns within max_d where the first makes something the second wants,
## plus a land path between station spots near each. {from, to, res, path}
static func find_trade_route(main, max_d := 14, min_len := 5) -> Dictionary:
	var best := {}
	for a: Town in main.world.towns:
		for b: Town in main.world.towns:
			if a == b or Hex.distance(a.center, b.center) > max_d:
				continue
			for r in a.production:
				if not b.demand.has(r):
					continue
				var s := free_near(main, a)
				var g := free_near(main, b)
				if s.x < 0 or g.x < 0:
					continue
				var path := land_path(main, s, g)
				if path.size() >= min_len and (best.is_empty() or path.size() < best["path"].size()):
					best = {"from": a, "to": b, "res": r, "path": path}
	return best


## Lay track along path as a drag would: each tile linked to the one before it.
static func build_path(main, path: Array) -> void:
	var prev := TrackNetwork.NO_CELL
	for c in path:
		main.place_track(c, prev)
		prev = c


## Two horizontal rows of n free buildable tiles, the second directly below the first (so
## every tile touches the other row), away from towns, with no track on or next to them.
static func parallel_rows(main, n: int) -> Array:
	for y in range(8, Hex.H - 9):
		for x in range(8, Hex.W - n - 8):
			var a := Hex.line(Vector2i(x, y), Vector2i(x + n - 1, y))
			var b := Hex.line(Vector2i(x, y + 1), Vector2i(x + n - 1, y + 1))
			var ok := true
			for c in a + b:
				ok = ok and main.world.is_land(c) and main.world.can_hold_track(c) \
					and main.world.town_near(c) == null and not main.stations.has(c)
				for q in Hex.neighbors(c) + [c]:
					ok = ok and not main.network.has(q)
				if not ok:
					break
			if ok:
				return [a, b]
	return []


## A straight row of n free land tiles away from towns and track.
static func straight_land(main, n: int, avoid_towns := true) -> Array:
	for y in range(8, Hex.H - 8, 2):
		for x in range(8, Hex.W - n - 8):
			var l := Hex.line(Vector2i(x, y), Vector2i(x + n - 1, y))
			var ok := true
			for c in l:
				if not main.world.is_land(c) or main.network.has(c) or (avoid_towns and main.world.town_near(c) != null):
					ok = false
					break
				for nb in Hex.neighbors(c):
					if main.network.has(nb):
						ok = false
			if ok:
				return l
	return []


## n free land tiles stepping through dirs in turn (e.g. [5, 4] = a vertical run down,
## [0, 1] = a 30° slope), away from towns and with no track on or next to them.
static func find_run(main, dirs: Array, n: int) -> Array:
	for y in range(8, Hex.H - 8, 2):
		for x in range(8, Hex.W - 8):
			var run := [Vector2i(x, y)]
			for i in n - 1:
				run.append(Hex.neighbor(run[-1], dirs[i % dirs.size()]))
			var ok := true
			for c in run:
				if not Hex.in_bounds(c) or not main.world.is_land(c) or main.network.has(c) or main.world.town_near(c) != null:
					ok = false
					break
				for nb in Hex.neighbors(c):
					if main.network.has(nb):
						ok = false
			if ok:
				return run
	return []


## Six free grass tiles around a centre, away from towns and track.
static func find_ring(main) -> Array:
	for y in range(8, Hex.H - 8):
		for x in range(8, Hex.W - 8):
			var c := Vector2i(x, y)
			if not main.world.is_land(c) or main.network.has(c) or main.world.town_near(c) != null:
				continue
			var ring := []
			for d in 6:
				ring.append(Hex.neighbor(c, d))
			var ok := true
			for r in ring:
				ok = ok and main.world.terrain_at(r) == GameData.Terrain.GRASS and not main.network.has(r)
				for n in Hex.neighbors(r):
					ok = ok and not main.network.has(n)
			if ok:
				return ring
	return []


static func run_until(tree: SceneTree, cond: Callable, max_frames: int, time_scale := 4.0) -> bool:
	Engine.time_scale = time_scale
	var hit := false
	for i in max_frames:
		if cond.call():
			hit = true
			break
		await tree.process_frame
	Engine.time_scale = 1.0
	return hit


static func finish(tree: SceneTree) -> void:
	print("FAILS: ", fails)
	tree.quit(fails)
